///|
const MAX_IMPORT_BATCH_SIZE : Int = 200

///|
/// Shared internal import implementation honoring tombstones, sanitization,
/// manual-edit merging, and batched `CountryAgent` sync.
async fn CatalogAgent::import_places_internal(
  self : Self,
  places : Array[Place],
  actor : String,
) -> Result[ImportReport, ApiError] {
  let mut imported = 0
  let mut updated = 0
  let mut merged_manually_edited = 0
  let mut skipped_tombstoned = 0
  let mut skipped_invalid = 0
  // Track touched `(country_key, town_key)` -> `(country_key, country_name, town_summary)` to batch CountryAgent RPCs
  let touched_towns : Map[String, (@domain.CountryKey, String, TownSummary)] = Map([])

  let flush_touched_towns = async fn() -> Result[Unit, ApiError] {
    for _, item in touched_towns {
      let (ck, cn, ts) = item
      match with_country_agent(ck, async fn(c) { c.upsert_town(cn, ts) }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
    Ok(())
  }

  for raw in places {
    let sanitized = match sanitize_place(raw) {
      Ok(p) => p
      Err(_) => {
        skipped_invalid += 1
        continue
      }
    }
    if sanitized.status == Deleted {
      skipped_invalid += 1
      continue
    }
    if self.is_place_tombstoned(sanitized) {
      skipped_tombstoned += 1
      continue
    }
    let prev = self.places.get(sanitized.id)
    if prev is Some(old) && old == sanitized {
      // Exact idempotent no-op
      continue
    }
    let was_existing = prev is Some(_)
    let was_manual = match prev {
      Some(p) => p.manually_edited
      None => false
    }
    match self.ensure_pub_hydrated(sanitized.id, actor) {
      Ok(_) => ()
      Err(e) => {
        let _ = flush_touched_towns()
        return Err(e)
      }
    }
    let stored = match
      PubAgentClient::scoped(sanitized.id, async fn(pub_agent) {
        pub_agent.upsert_from_import(sanitized, actor)
      }) {
      Ok(p) => p
      Err(Conflict(_)) => {
        skipped_tombstoned += 1
        continue
      }
      Err(Validation(_)) => {
        skipped_invalid += 1
        continue
      }
      Err(e) => {
        let _ = flush_touched_towns()
        return Err(e)
      }
    }
    // Skip redundant TownAgent/CountryAgent RPCs and counter inflation if merge made zero changes
    if prev is Some(old) && stored == old {
      continue
    }
    // Update CatalogAgent projection immediately after PubAgent succeeds
    self.places[stored.id] = stored

    // Sync TownAgent immediately, defer CountryAgent update to batch end
    let prev_active = match prev {
      Some(old) => is_active_place(old)
      None => false
    }
    let next_active = is_active_place(stored)
    let next_ck = place_country_key_typed(stored)
    let next_tk = place_town_key_typed(stored)
    let next_cn = place_country_name(stored)
    let next_tn = place_town_name(stored)

    if prev is Some(old) && prev_active {
      let old_ck = place_country_key_typed(old)
      let old_tk = place_town_key_typed(old)
      if !next_active || old_ck != next_ck || old_tk != next_tk {
        let old_cn = place_country_name(old)
        match
          with_town_agent(old_ck, old_tk, async fn(t) { t.remove_pub(old.id) }) {
          Ok(ts) =>
            touched_towns["\{old_ck.as_str()}|\{old_tk.as_str()}"] = (
              old_ck, old_cn, ts,
            )
          Err(e) => {
            let _ = flush_touched_towns()
            return Err(e)
          }
        }
      }
    }
    if next_active {
      let summary = place_to_summary(stored)
      match
        with_town_agent(next_ck, next_tk, async fn(t) {
          t.upsert_pub(next_cn, next_tn, summary)
        }) {
        Ok(ts) =>
          touched_towns["\{next_ck.as_str()}|\{next_tk.as_str()}"] = (
            next_ck, next_cn, ts,
          )
        Err(e) => {
          let _ = flush_touched_towns()
          return Err(e)
        }
      }
    }

    if was_manual {
      merged_manually_edited += 1
    } else if was_existing {
      updated += 1
    } else {
      imported += 1
    }
  }

  // Flush deduplicated CountryAgent updates once per touched town
  match flush_touched_towns() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }

  Ok({
    imported,
    updated,
    merged_manually_edited,
    skipped_tombstoned,
    skipped_invalid,
  })
}

///|
/// Batch-import venues (used by `pubs-ingest push` and incremental sync),
/// strictly honoring deletion tombstones, sanitizing all URLs/coords, preserving
/// manual edits, and deduplicating `CountryAgent` updates per touched town.
#derive.endpoint(post="/import/catalog")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::import_catalog_batch(
  self : Self,
  places : Array[Place],
  principal : @common.Principal,
) -> Result[ImportReport, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  if places.length() > MAX_IMPORT_BATCH_SIZE {
    return Err(
      Validation(
        "Import batch exceeds maximum size of \{MAX_IMPORT_BATCH_SIZE} venues; chunk the upload",
      ),
    )
  }
  self.import_places_internal(places, actor)
}

// ---------- Phase 3: Incremental Untappd CSV/RSS Sync Endpoints (Editor-Only) ----------

///|
async fn try_record_sync_result(
  status_msg : String,
  report : ImportReport?,
  reset_rss_backoff : Bool,
) -> Unit {
  try {
    let _ = SyncAgentClient::scoped(async fn(sync) {
      sync.record_sync_result(status_msg, report, reset_rss_backoff)
    })
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    _ => ()
  }
}

///|
/// Shared pre-filter + bounded import for Untappd CSV/RSS sync paths:
/// skips unchanged active/ignored venues and already-tombstoned venues BEFORE
/// enforcing `MAX_IMPORT_BATCH_SIZE`, then rolls pre-filtered tombstones into `ImportReport`.
async fn CatalogAgent::import_synced_untappd_places(
  self : Self,
  all_places : Array[Place],
  actor : String,
  source_label : String,
) -> Result[ImportReport, ApiError] {
  let pending : Array[Place] = []
  let mut pre_skipped_tombstoned = 0
  for p in all_places {
    if self.is_place_tombstoned(p) {
      pre_skipped_tombstoned += 1
      continue
    }
    match self.places.get(p.id) {
      Some(old) if old == p => continue
      _ => pending.push(p)
    }
  }
  if pending.length() > MAX_IMPORT_BATCH_SIZE {
    return Err(
      Validation(
        "\{source_label} contains \{pending.length()} new/changed venues (max \{MAX_IMPORT_BATCH_SIZE} per sync). Use `pubs-ingest build` + `pubs-ingest push` for bulk historical imports, or upload a smaller slice.",
      ),
    )
  }
  let report = match self.import_places_internal(pending, actor) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  Ok({
    ..report,
    skipped_tombstoned: report.skipped_tombstoned + pre_skipped_tombstoned,
  })
}

///|
/// Import new check-ins and venues directly from an uploaded Untappd CSV export,
/// matching existing active/ignored venues by name+city+country and strictly respecting tombstones.
#derive.endpoint(post="/sync/untappd-csv")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::sync_untappd_csv(
  self : Self,
  request : UntappdCsvRequest,
  principal : @common.Principal,
) -> Result[ImportReport, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let parsed = match @untappd.parse_untappd_csv(request.csv_text) {
    Ok(v) => v
    Err(e) => return Err(Validation(e))
  }
  let all_places = untappd_venues_to_places(parsed, self.places)
  let report = match
    self.import_synced_untappd_places(all_places, actor, "Untappd CSV") {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  try_record_sync_result("ok_manual_csv", Some(report), false)
  Ok(report)
}

///|
/// Trigger an immediate Untappd personal RSS feed sync (using an explicit `rss_url`
/// or the saved URL in `SyncAgent`), strictly honoring deletion tombstones.
#derive.endpoint(post="/sync/untappd-rss")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::sync_untappd_rss(
  self : Self,
  request : UntappdRssRequest,
  principal : @common.Principal,
) -> Result[ImportReport, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let url = match request.rss_url {
    Some(u) if !u.trim().is_empty() => u.trim().to_owned()
    _ =>
      match SyncAgentClient::scoped(async fn(sync) { sync.get_rss_url() }) {
        Ok(Some(saved)) => saved
        Ok(None) =>
          return Err(
            Validation(
              "No Untappd RSS URL provided or saved. Pass `rss_url` or configure a schedule first.",
            ),
          )
        Err(e) => return Err(e)
      }
  }
  let parsed = match fetch_and_parse_untappd_rss(url) {
    Ok(v) => v
    Err(e) => {
      try_record_sync_result("error_manual_rss:\{repr(e)}", None, false)
      return Err(e)
    }
  }
  let places = untappd_venues_to_places(parsed, self.places)
  let report = match
    self.import_synced_untappd_places(places, actor, "Untappd RSS") {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  try_record_sync_result("ok_manual_rss", Some(report), true)
  Ok(report)
}

///|
/// Return current `SyncAgent` schedule and last sync report (editor-only; RSS key is masked).
#derive.endpoint(get="/sync/status")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::get_sync_status(
  self : Self,
  principal : @common.Principal,
) -> Result[SyncStatus, ApiError] {
  match require_editor(principal, self.allowed_editor_emails) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  SyncAgentClient::scoped(async fn(sync) { sync.get_status() })
}

///|
/// Configure or disable the durable self-scheduled Untappd RSS sync (`SyncAgent`).
#derive.endpoint(post="/sync/schedule")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::configure_sync_schedule(
  self : Self,
  request : SyncScheduleRequest,
  principal : @common.Principal,
) -> Result[SyncStatus, ApiError] {
  match require_editor(principal, self.allowed_editor_emails) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  SyncAgentClient::scoped(async fn(sync) { sync.configure_schedule(request) })
}

///|
/// Internal RPC entry point invoked exclusively by scheduled `SyncAgent::tick`
/// (not exposed via HTTP, restricted to same-component `SyncAgent` or Golem admin).
/// Converts incoming RSS stubs once and resolves/merges against `self.places` in O(P + V).
pub async fn CatalogAgent::import_scheduled_untappd_places(
  self : Self,
  places : Array[Place],
  principal : @common.Principal,
) -> Result[ImportReport, ApiError] {
  let actor = match require_sync_agent(principal) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let parsed_venues : Array[@untappd.ParsedUntappdVenue] = []
  for incoming in places {
    parsed_venues.push({
      id: incoming.id,
      name: incoming.name,
      city: incoming.city,
      country: incoming.country,
      lat: incoming.location.map(fn(l) { l.lat }),
      lng: incoming.location.map(fn(l) { l.lng }),
      checkins: incoming.untappd_beers.map(fn(b) {
        {
          checkin_id: b.checkin_id,
          beer_name: b.beer_name,
          brewery_name: b.brewery_name,
          beer_type: b.beer_type,
          abv: b.abv,
          rating: b.rating,
          serving_type: b.serving_type,
          created_at: b.created_at,
          checkin_url: b.checkin_url,
          photo_url: b.photo_url,
        }
      }),
      unique_beers: incoming.untappd_unique_beers,
      avg_rating: incoming.untappd_avg_rating,
      first_seen: incoming.first_seen,
      last_seen: incoming.last_seen,
      photos: incoming.photos,
    })
  }
  let resolved = untappd_venues_to_places(parsed_venues, self.places)
  self.import_synced_untappd_places(resolved, actor, "Scheduled Untappd RSS")
}
