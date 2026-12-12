// ---------- Full JSON Backup & Restore (Editor-Only) ----------

///|
const BACKUP_FORMAT_TAG : String = "pubs-backup"

///|
const LEGACY_BACKUP_FORMAT_TAG : String = "hops-and-amps-backup"

///|
const BACKUP_SCHEMA_VERSION : Int32 = 1

///|
const MAX_BACKUP_PLACES : Int = 10_000

///|
const MAX_BACKUP_TOMBSTONES : Int = 10_000

///|
const SYNC_HYDRATE_PUB_THRESHOLD : Int = 60

///|
const SYNC_HYDRATE_COUNTRY_THRESHOLD : Int = 15

///|
const BG_HYDRATE_PUB_BATCH : Int = 40

///|
const BG_HYDRATE_COUNTRY_BATCH : Int = 12

///|
fn synthesize_deleted_place_from_tombstone(ts : TombstoneEntry) -> Place {
  {
    id: ts.pub_id,
    status: Deleted,
    name: ts.name,
    category: Other,
    relevance_score: 0,
    sources: [Manual],
    city: ts.city,
    country: ts.country,
    address: None,
    location: None,
    google_place_id: None,
    google_maps_uri: None,
    google_primary_type: None,
    google_types: [],
    business_status: None,
    website: None,
    visit_count: 0,
    first_seen: None,
    last_seen: None,
    total_duration_minutes: 0.0,
    untappd_checkin_count: 0,
    untappd_unique_beers: 0,
    untappd_avg_rating: None,
    untappd_beers: [],
    exposure_mentions: [],
    photos: [],
    flags: [],
    notes: None,
    manually_edited: true,
  }
}

///|
async fn CatalogAgent::hydrate_single_pub(
  self : Self,
  id : String,
  actor : String,
) -> Result[Unit, ApiError] {
  let (place_opt, tombstone_opt) : (Place?, TombstoneEntry?) = match
    self.places.get(id) {
    Some(p) => (Some(p), None)
    None =>
      match self.tombstones.get(id) {
        Some(ts) => {
          let del_place = match self.deleted_places.get(id) {
            Some(dp) => Some(dp)
            None => Some(synthesize_deleted_place_from_tombstone(ts))
          }
          (del_place, Some(ts))
        }
        None => (None, None)
      }
  }
  let rpc_res : Result[Unit, ApiError] = try {
    PubAgentClient::scoped(id, async fn(pub_agent) {
      pub_agent.restore_from_backup(place_opt, tombstone_opt, actor)
    })
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    err => Err(Upstream("PubAgent '\{id}' restore RPC failed: \{repr(err)}"))
  }
  match rpc_res {
    Ok(_) => {
      self.pending_pub_hydrations.remove(id)
      Ok(())
    }
    Err(e) => Err(e)
  }
}

///|
/// On-demand hydration barrier: if a `PubAgent` has pending backup restore state,
/// synchronize it immediately before any per-pub read/mutation executes.
async fn CatalogAgent::ensure_pub_hydrated(
  self : Self,
  id : String,
  actor : String,
) -> Result[Unit, ApiError] {
  if !self.pending_pub_hydrations.contains(id) {
    return Ok(())
  }
  self.hydrate_single_pub(id, actor)
}

///|
fn sanitize_tombstone_for_backup(
  raw : TombstoneEntry,
) -> Result[TombstoneEntry, ApiError] {
  let pid = raw.pub_id.trim().to_owned()
  if !@domain.is_safe_place_id(pid) {
    return Err(Validation("Invalid tombstone pub_id '\{raw.pub_id}'"))
  }
  let name = raw.name.trim().to_owned()
  if name.is_empty() {
    return Err(Validation("Tombstone '\{pid}' has an empty name"))
  }
  let keys : Array[String] = []
  for k in raw.identity_keys {
    let t = k.trim().to_owned()
    if !t.is_empty() && !keys.contains(t) && keys.length() < 32 {
      keys.push(t)
    }
  }
  let deleted_at = raw.deleted_at.trim().to_owned()
  let deleted_by = raw.deleted_by.trim().to_owned()
  let trim_opt = fn(opt : String?) -> String? {
    match opt {
      Some(s) => {
        let t = s.trim().to_owned()
        if t.is_empty() { None } else { Some(t) }
      }
      None => None
    }
  }
  Ok({
    pub_id: pid,
    name,
    city: trim_opt(raw.city),
    country: trim_opt(raw.country),
    deleted_at: if deleted_at.is_empty() { now_utc_iso() } else { deleted_at },
    deleted_by: if deleted_by.is_empty() { "backup" } else { deleted_by },
    previous_status: match raw.previous_status {
      Deleted => Included
      other => other
    },
    identity_keys: keys,
  })
}

///|
/// Export the complete catalog state (all active & ignored places, deletion tombstones,
/// recoverable soft-deleted places, manual sequence counter, and non-secret sync schedule)
/// as a versioned JSON `BackupSnapshot` (editor-only).
#derive.endpoint(get="/admin/backup")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::export_backup(
  self : Self,
  principal : @common.Principal,
) -> Result[BackupSnapshot, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let places : Array[Place] = []
  for _, p in self.places {
    places.push(p)
  }
  places.sort_by((a, b) => a.id.compare(b.id))

  let tombstones : Array[TombstoneEntry] = []
  let deleted_places : Array[Place] = []
  for pub_id, ts in self.tombstones {
    tombstones.push(ts)
    match self.deleted_places.get(pub_id) {
      Some(dp) => deleted_places.push({ ..dp, status: Deleted })
      None =>
        // Never query an unhydrated PubAgent whose stale pre-restore data hasn't been wiped yet
        if !self.pending_pub_hydrations.contains(pub_id) {
          // Best-effort fetch from PubAgent for tombstones created before v2 snapshot caching
          let fetched : Place? = try {
            match
              PubAgentClient::scoped(pub_id, async fn(pa) {
                pa.get_deleted_place()
              }) {
              Ok(Some(dp)) => Some({ ..dp, status: Deleted })
              _ => None
            }
          } catch {
            err if @asyncCore.is_being_cancelled() => raise err
            _ => None
          }
          if fetched is Some(dp) {
            self.deleted_places[pub_id] = dp
            deleted_places.push(dp)
          }
        }
    }
  }
  tombstones.sort_by((a, b) => a.pub_id.compare(b.pub_id))
  deleted_places.sort_by((a, b) => a.id.compare(b.id))

  let sync_config : BackupSyncConfig? = try {
    match SyncAgentClient::scoped(async fn(sync) { sync.get_status() }) {
      Ok(st) =>
        Some({
          enabled: st.enabled,
          interval_secs: st.interval_secs,
          rss_url_masked: st.rss_url_masked,
        })
      Err(_) => None
    }
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    _ => None
  }

  Ok({
    format: BACKUP_FORMAT_TAG,
    schema_version: BACKUP_SCHEMA_VERSION,
    exported_at: now_utc_iso(),
    exported_by: actor,
    next_manual_seq: self.next_manual_seq,
    places,
    tombstones,
    deleted_places,
    sync_config,
  })
}

///|
priv struct ValidatedBackup {
  places : Map[String, Place]
  tombstones : Map[String, TombstoneEntry]
  deleted_places : Map[String, Place]
  next_manual_seq : Int
}

///|
priv struct RestorePlan {
  next_places : Map[String, Place]
  next_tombstones : Map[String, TombstoneEntry]
  next_deleted : Map[String, Place]
  dirty_pubs : Map[String, Bool]
  dirty_countries : Map[String, String]
  places_removed : Int
}

///|
/// Validate and sanitize an entire incoming `BackupSnapshot` before mutating any state.
fn validate_backup_snapshot(
  backup : BackupSnapshot,
) -> Result[ValidatedBackup, ApiError] {
  let fmt = backup.format.trim().to_owned()
  if fmt != BACKUP_FORMAT_TAG && fmt != LEGACY_BACKUP_FORMAT_TAG {
    return Err(
      Validation(
        "Unrecognized backup format '\{backup.format}'. Expected '\{BACKUP_FORMAT_TAG}'.",
      ),
    )
  }
  if backup.schema_version != BACKUP_SCHEMA_VERSION {
    return Err(
      Validation(
        "Unsupported backup schema_version \{backup.schema_version} (supported: \{BACKUP_SCHEMA_VERSION}).",
      ),
    )
  }
  if backup.places.length() > MAX_BACKUP_PLACES {
    return Err(
      Validation(
        "Backup contains \{backup.places.length()} places (max \{MAX_BACKUP_PLACES}).",
      ),
    )
  }
  if backup.tombstones.length() > MAX_BACKUP_TOMBSTONES {
    return Err(
      Validation(
        "Backup contains \{backup.tombstones.length()} tombstones (max \{MAX_BACKUP_TOMBSTONES}).",
      ),
    )
  }
  if backup.deleted_places.length() > MAX_BACKUP_TOMBSTONES {
    return Err(
      Validation(
        "Backup contains \{backup.deleted_places.length()} deleted_places (max \{MAX_BACKUP_TOMBSTONES}).",
      ),
    )
  }
  if backup.next_manual_seq < 1 || backup.next_manual_seq > 1_000_000_000 {
    return Err(
      Validation("Backup next_manual_seq must be between 1 and 1000000000."),
    )
  }
  let clean_places : Map[String, Place] = Map([])
  for raw_p in backup.places {
    let p = match sanitize_place(raw_p) {
      Ok(ok_p) => ok_p
      Err(e) => return Err(e)
    }
    if p.status == Deleted {
      return Err(
        Validation(
          "Backup place '\{p.id}' has status Deleted; deleted venues belong in tombstones/deleted_places.",
        ),
      )
    }
    if clean_places.contains(p.id) {
      return Err(Validation("Backup contains duplicate place id '\{p.id}'."))
    }
    clean_places[p.id] = p
  }
  let clean_tombstones : Map[String, TombstoneEntry] = Map([])
  for raw_t in backup.tombstones {
    let ts = match sanitize_tombstone_for_backup(raw_t) {
      Ok(ok_t) => ok_t
      Err(e) => return Err(e)
    }
    if clean_tombstones.contains(ts.pub_id) {
      return Err(
        Validation("Backup contains duplicate tombstone pub_id '\{ts.pub_id}'."),
      )
    }
    if clean_places.contains(ts.pub_id) {
      return Err(
        Validation(
          "Backup contains venue '\{ts.pub_id}' in both places and tombstones.",
        ),
      )
    }
    clean_tombstones[ts.pub_id] = ts
  }
  let clean_deleted : Map[String, Place] = Map([])
  for raw_dp in backup.deleted_places {
    let dp = match sanitize_place(raw_dp) {
      Ok(ok_dp) => { ..ok_dp, status: Deleted }
      Err(e) => return Err(e)
    }
    if clean_deleted.contains(dp.id) {
      return Err(
        Validation("Backup contains duplicate deleted_places id '\{dp.id}'."),
      )
    }
    if clean_tombstones.contains(dp.id) {
      clean_deleted[dp.id] = dp
    }
  }
  Ok({
    places: clean_places,
    tombstones: clean_tombstones,
    deleted_places: clean_deleted,
    next_manual_seq: backup.next_manual_seq,
  })
}

///|
/// Pure diff planner computing next authoritative maps and dirty `PubAgent` / `CountryAgent`
/// targets for either `ReplaceAll` or `Merge` backup restore modes.
fn plan_restore_diff(
  cur_places : Map[String, Place],
  cur_tombstones : Map[String, TombstoneEntry],
  cur_deleted : Map[String, Place],
  validated : ValidatedBackup,
  mode : RestoreMode,
) -> RestorePlan {
  let next_places : Map[String, Place] = Map([])
  let next_tombstones : Map[String, TombstoneEntry] = Map([])
  let next_deleted : Map[String, Place] = Map([])
  match mode {
    ReplaceAll => {
      for id, p in validated.places {
        next_places[id] = p
      }
      for id, ts in validated.tombstones {
        next_tombstones[id] = ts
      }
      for id, dp in validated.deleted_places {
        next_deleted[id] = dp
      }
    }
    Merge => {
      for id, p in cur_places {
        next_places[id] = p
      }
      for id, ts in cur_tombstones {
        next_tombstones[id] = ts
      }
      for id, dp in cur_deleted {
        next_deleted[id] = dp
      }
      for id, ts in validated.tombstones {
        let prev_active = next_places.get(id)
        next_places.remove(id)
        next_tombstones[id] = ts
        match validated.deleted_places.get(id) {
          Some(dp) => next_deleted[id] = dp
          None =>
            if prev_active is Some(old_p) {
              next_deleted[id] = { ..old_p, status: Deleted }
            }
        }
      }
      for id, p in validated.places {
        next_tombstones.remove(id)
        next_deleted.remove(id)
        next_places[id] = p
      }
    }
  }

  let dirty_pubs : Map[String, Bool] = Map([])
  let dirty_countries : Map[String, String] = Map([])
  let mut places_removed = 0
  let mark_country = fn(p : Place) {
    let ck = place_country_key(p)
    if !dirty_countries.contains(ck) {
      dirty_countries[ck] = place_country_name(p)
    }
  }

  for id, old_p in cur_places {
    match next_places.get(id) {
      None => {
        places_removed += 1
        dirty_pubs[id] = true
        if is_active_place(old_p) {
          mark_country(old_p)
        }
      }
      Some(new_p) if new_p != old_p => {
        dirty_pubs[id] = true
        if is_active_place(old_p) {
          mark_country(old_p)
        }
        if is_active_place(new_p) {
          mark_country(new_p)
        }
      }
      _ => ()
    }
  }
  for id, new_p in next_places {
    if !cur_places.contains(id) {
      dirty_pubs[id] = true
      if is_active_place(new_p) {
        mark_country(new_p)
      }
    }
  }
  for id, old_ts in cur_tombstones {
    match next_tombstones.get(id) {
      None => dirty_pubs[id] = true
      Some(new_ts) if new_ts != old_ts ||
        cur_deleted.get(id) != next_deleted.get(id) => dirty_pubs[id] = true
      _ => ()
    }
  }
  for id, _ in next_tombstones {
    if !cur_tombstones.contains(id) {
      dirty_pubs[id] = true
    }
  }
  {
    next_places,
    next_tombstones,
    next_deleted,
    dirty_pubs,
    dirty_countries,
    places_removed,
  }
}

///|
/// Reconcile `SyncAgent` schedule after a `ReplaceAll` restore (keeping RSS paused when
/// credentials are not configured on the target instance).
async fn reconcile_sync_schedule(
  sc : BackupSyncConfig,
  warnings : Array[String],
) -> Bool {
  let cur_sync_res : Result[SyncStatus, ApiError] = try {
    SyncAgentClient::scoped(async fn(sync) { sync.get_status() })
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    err => Err(Upstream("SyncAgent RPC failed: \{repr(err)}"))
  }
  match cur_sync_res {
    Ok(cur_st) => {
      let want_enabled = if sc.enabled && !cur_st.rss_configured {
        warnings.push(
          "Scheduled Untappd RSS sync was kept paused because RSS feed credentials are omitted from backups. Re-enter your RSS URL in Sync to re-enable it.",
        )
        false
      } else {
        sc.enabled
      }
      let sched_req : SyncScheduleRequest = {
        rss_url: None,
        enabled: want_enabled,
        interval_secs: sc.interval_secs,
      }
      let upd_res : Result[SyncStatus, ApiError] = try {
        SyncAgentClient::scoped(async fn(sync) {
          sync.configure_schedule(sched_req)
        })
      } catch {
        err if @asyncCore.is_being_cancelled() => raise err
        err => Err(Upstream("SyncAgent schedule update failed: \{repr(err)}"))
      }
      match upd_res {
        Ok(_) => true
        Err(e) => {
          warnings.push("Could not restore sync schedule: \{repr(e)}")
          false
        }
      }
    }
    Err(e) => {
      warnings.push("Could not inspect current sync status: \{repr(e)}")
      false
    }
  }
}

///|
/// Schedule the next durable background hydration batch after `delay_secs`.
async fn schedule_hydration_batch(
  gen : Int,
  actor : String,
  delay_secs : Int64,
) -> Result[Unit, String] {
  try {
    CatalogAgentClient::scoped(client => {
      let now = @systemClock.now()
      client.schedule_hydrate_backup_batch(
        @systemClock.Instant::{ seconds: now.seconds + delay_secs, nanoseconds: 0 },
        gen,
        actor,
      )
    })
    Ok(())
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    err => Err(repr(err))
  }
}

///|
/// Restore the catalog from an exported JSON `BackupSnapshot` (editor-only).
/// Validates the entire backup up front before mutating any state, supports both
/// `ReplaceAll` (full snapshot restore) and `Merge` (non-destructive merge),
/// and synchronizes child `PubAgent`/`TownAgent`/`CountryAgent`/`SyncAgent` actors
/// cleanly (synchronously for small deltas, or via durable background chunks +
/// on-demand hydration barriers for large restores so HTTP requests never time out).
#derive.endpoint(post="/admin/backup/restore")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::restore_backup(
  self : Self,
  request : RestoreBackupRequest,
  principal : @common.Principal,
) -> Result[RestoreReport, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let validated = match validate_backup_snapshot(request.backup) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let plan = plan_restore_diff(
    self.places,
    self.tombstones,
    self.deleted_places,
    validated,
    request.mode,
  )

  // Commit authoritative CatalogAgent state atomically
  self.places.clear()
  for id, p in plan.next_places {
    self.places[id] = p
  }
  self.tombstones.clear()
  for id, ts in plan.next_tombstones {
    self.tombstones[id] = ts
  }
  self.deleted_places.clear()
  for id, dp in plan.next_deleted {
    self.deleted_places[id] = dp
  }
  match request.mode {
    ReplaceAll => self.next_manual_seq = validated.next_manual_seq
    Merge =>
      if validated.next_manual_seq > self.next_manual_seq {
        self.next_manual_seq = validated.next_manual_seq
      }
  }
  self.rebuild_tombstone_index()

  for id, _ in plan.dirty_pubs {
    self.pending_pub_hydrations[id] = true
  }
  for ck, cn in plan.dirty_countries {
    self.pending_country_rebuilds[ck] = cn
  }
  self.hydration_generation += 1
  self.hydration_fail_streak = 0
  let cur_gen = self.hydration_generation

  // Reconcile SyncAgent schedule on ReplaceAll only (Merge must not overwrite live sync schedules)
  let warnings : Array[String] = []
  let sync_schedule_updated = match (request.mode, request.backup.sync_config) {
    (ReplaceAll, Some(sc)) => reconcile_sync_schedule(sc, warnings)
    _ => false
  }

  // Hydrate child PubAgent/TownAgent/CountryAgent actors synchronously for small deltas,
  // or queue background hydration for large restores (or partial failures)
  if self.pending_pub_hydrations.length() <= SYNC_HYDRATE_PUB_THRESHOLD &&
    self.pending_country_rebuilds.length() <= SYNC_HYDRATE_COUNTRY_THRESHOLD {
    let pub_ids : Array[String] = []
    for id, _ in self.pending_pub_hydrations {
      pub_ids.push(id)
    }
    for id in pub_ids {
      if self.hydrate_single_pub(id, actor) is Err(e) {
        warnings.push("PubAgent '\{id}' hydration deferred: \{repr(e)}")
      }
    }
    let country_pairs : Array[(String, String)] = []
    for ck, cn in self.pending_country_rebuilds {
      country_pairs.push((ck, cn))
    }
    for pair in country_pairs {
      let (ck, cn) = pair
      if self.rebuild_single_country_hierarchy(ck, cn) is Err(e) {
        warnings.push("CountryAgent '\{ck}' rebuild deferred: \{repr(e)}")
      }
    }
  }
  let has_remaining = !self.pending_pub_hydrations.is_empty() ||
    !self.pending_country_rebuilds.is_empty()
  if has_remaining {
    if schedule_hydration_batch(cur_gen, actor, 1L) is Err(err_str) {
      warnings.push(
        "Background hydration scheduling failed (will hydrate on demand): \{err_str}",
      )
    }
  }

  Ok({
    places_restored: validated.places.length(),
    places_removed: plan.places_removed,
    tombstones_restored: validated.tombstones.length(),
    sync_schedule_updated,
    background_hydration_queued: has_remaining,
    warnings,
  })
}

///|
/// Internal durable background worker draining `pending_pub_hydrations` and
/// `pending_country_rebuilds` in bounded batches after a large backup restore.
/// Guarded by `require_internal_caller`, generation fencing (`hydration_generation`),
/// and bounded exponential backoff on zero-progress batches.
pub async fn CatalogAgent::hydrate_backup_batch(
  self : Self,
  expected_generation : Int,
  actor : String,
  principal : @common.Principal,
) -> Result[Unit, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if expected_generation != self.hydration_generation {
    return Ok(())
  }
  let mut did_work = false
  if !self.pending_pub_hydrations.is_empty() {
    let batch : Array[String] = []
    for id, _ in self.pending_pub_hydrations {
      batch.push(id)
      if batch.length() >= BG_HYDRATE_PUB_BATCH {
        break
      }
    }
    for id in batch {
      if expected_generation != self.hydration_generation {
        return Ok(())
      }
      if self.hydrate_single_pub(id, actor) is Ok(_) {
        did_work = true
      } else if self.pending_pub_hydrations.contains(id) {
        // Rotate failed ID to the back so permanently failing pubs cannot saturate the queue head.
        self.pending_pub_hydrations.remove(id)
        self.pending_pub_hydrations[id] = true
      }
    }
  }
  // Always drain countries too so a single stuck pub cannot starve hierarchy rebuilds.
  if !self.pending_country_rebuilds.is_empty() {
    let batch : Array[(String, String)] = []
    for ck, cn in self.pending_country_rebuilds {
      batch.push((ck, cn))
      if batch.length() >= BG_HYDRATE_COUNTRY_BATCH {
        break
      }
    }
    for pair in batch {
      if expected_generation != self.hydration_generation {
        return Ok(())
      }
      let (ck, cn) = pair
      if self.rebuild_single_country_hierarchy(ck, cn) is Ok(_) {
        did_work = true
      }
    }
  }
  if expected_generation != self.hydration_generation {
    return Ok(())
  }
  if !self.pending_pub_hydrations.is_empty() ||
    !self.pending_country_rebuilds.is_empty() {
    if did_work {
      self.hydration_fail_streak = 0
    } else {
      self.hydration_fail_streak += 1
    }
    // Cap consecutive zero-progress batches at 6 to prevent unbounded retry storms;
    // remaining pubs still hydrate on-demand via `ensure_pub_hydrated`.
    if self.hydration_fail_streak <= 6 {
      let delay : Int64 = if did_work {
        1L
      } else {
        let mut backoff = 5L
        let mut step = 1
        while step < self.hydration_fail_streak {
          backoff = backoff * 2L
          step += 1
        }
        backoff
      }
      let _ = schedule_hydration_batch(expected_generation, actor, delay)
    }
  }
  Ok(())
}
