///|
/// Durable singleton agent managing Untappd RSS sync configuration, audit status,
/// and crash-resilient self-scheduled background polling via generation counters.
///
/// Acyclic RPC invariant:
/// - Manual HTTP sync (`POST /api/sync/untappd-rss`) runs inside `CatalogAgent`
///   and makes only leaf calls (`get_rss_url`, `record_sync_result`) to `SyncAgent`.
/// - Scheduled background sync (`SyncAgent::tick`) runs autonomously on its timer
///   and pushes parsed places to `CatalogAgent::import_scheduled_untappd_places`.
/// Neither agent ever waits cyclically on the other.

///|
const MIN_SYNC_INTERVAL_SECS : Int64 = 900L // 15 minutes

///|
const MAX_SYNC_INTERVAL_SECS : Int64 = 604_800L // 7 days

///|
const DEFAULT_SYNC_INTERVAL_SECS : Int64 = 21_600L // 6 hours

///|
const MAX_BACKOFF_SECS : Int64 = 86_400L // 24 hours

///|
/// Mask query parameters (e.g. `?key=...`) from an Untappd RSS URL before returning in status DTOs.
pub fn mask_rss_url(url : String) -> String {
  let chars = url.to_array()
  let sb = StringBuilder()
  for ch in chars {
    if ch == '?' {
      sb.write_string("?key=***")
      return sb.to_string()
    }
    sb.write_char(ch)
  }
  sb.to_string()
}

///|
/// Fetch and parse an official Untappd personal RSS feed (`https://untappd.com/rss/...`).
pub async fn fetch_and_parse_untappd_rss(
  rss_url : String,
) -> Result[Array[@core.ParsedUntappdVenue], ApiError] {
  let (authority, path) = match @core.parse_untappd_rss_url(rss_url) {
    Ok(pair) => pair
    Err(e) => return Err(Validation(e))
  }
  let (status, body) = match
    http_get_text(
      true,
      authority,
      path,
      [("User-Agent", "HopsAndAmps/1.0"), ("Accept", "application/rss+xml, application/xml, text/xml")],
      max_bytes=1_048_576,
    ) {
    Ok(r) => r
    Err(e) => return Err(Upstream("Failed to fetch Untappd RSS: \{e}"))
  }
  if status < 200 || status >= 300 {
    return Err(Upstream("Untappd RSS returned HTTP \{status}"))
  }
  match @core.parse_untappd_rss(body) {
    Ok(venues) => Ok(venues)
    Err(e) => Err(Upstream("Failed to parse Untappd RSS XML: \{e}"))
  }
}

///|
/// Convert parsed Untappd CSV/RSS venues into `Place` records.
/// Matches against existing active venues (by name+city+country, or unique name when
/// city/country are absent in RSS) so new check-ins merge cleanly into existing
/// `google:...` / `manual:...` entities instead of creating duplicates.
pub fn untappd_venues_to_places(
  venues : Array[@core.ParsedUntappdVenue],
  existing_places : Map[String, Place],
) -> Array[Place] {
  // Build lookup indexes of active venues (primary) and Ignored venues (secondary,
  // so Untappd CSV/RSS sync never resurrects an editor-Ignored venue as a duplicate Inbox pub).
  let by_full_key : Map[String, String] = Map([])
  let by_name_only : Map[String, Array[String]] = Map([])
  let ignored_by_full_key : Map[String, String] = Map([])
  let ignored_by_name_only : Map[String, Array[String]] = Map([])
  for pid, p in existing_places {
    if p.status == Deleted {
      continue
    }
    let ns = slug_key(p.name)
    if ns.is_empty() {
      continue
    }
    let cs = slug_key(p.city.unwrap_or(""))
    let cos = slug_key(@core.normalize_country(p.country.unwrap_or("")))
    if is_active_place(p) {
      if !cs.is_empty() || !cos.is_empty() {
        let fk = "\{ns}|\{cs}|\{cos}"
        if !by_full_key.contains(fk) {
          by_full_key[fk] = pid
        }
      }
      match by_name_only.get(ns) {
        Some(arr) => arr.push(pid)
        None => by_name_only[ns] = [pid]
      }
    } else if p.status == Ignored {
      if !cs.is_empty() || !cos.is_empty() {
        let fk = "\{ns}|\{cs}|\{cos}"
        if !ignored_by_full_key.contains(fk) {
          ignored_by_full_key[fk] = pid
        }
      }
      match ignored_by_name_only.get(ns) {
        Some(arr) => arr.push(pid)
        None => ignored_by_name_only[ns] = [pid]
      }
    }
  }

  // Coalesce multiple parsed venues resolving to the same target ID in one pass
  let resolved_map : Map[String, Place] = Map([])
  let resolved_order : Array[String] = []
  for v in venues {
    let ns = slug_key(v.name)
    let cs = slug_key(v.city.unwrap_or(""))
    let cos = slug_key(@core.normalize_country(v.country.unwrap_or("")))
    let resolved_id = if !cs.is_empty() || !cos.is_empty() {
      let fk = "\{ns}|\{cs}|\{cos}"
      match by_full_key.get(fk) {
        Some(existing_id) => existing_id
        None =>
          match ignored_by_full_key.get(fk) {
            Some(ignored_id) => ignored_id
            None => v.id
          }
      }
    } else {
      // RSS feed omits city/country: match active venue if unambiguous, else ignored venue
      match by_name_only.get(ns) {
        Some(ids) if ids.length() == 1 => ids[0]
        Some(_) => v.id
        None =>
          match ignored_by_name_only.get(ns) {
            Some(ids) if ids.length() == 1 => ids[0]
            _ => v.id
          }
      }
    }
    let beers : Array[BeerCheckin] = []
    for b in v.checkins {
      beers.push({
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
      })
    }
    let loc : GeoPoint? = match (v.lat, v.lng) {
      (Some(la), Some(lo)) if is_valid_coords(la, lo) =>
        Some({ lat: la, lng: lo })
      _ => None
    }
    let existing = match resolved_map.get(resolved_id) {
      Some(already) => Some(already)
      None => existing_places.get(resolved_id)
    }
    let place : Place = match existing {
      Some(cur) => {
        // Carry forward existing metadata & merge additive Untappd checkins
        let merged_beers = cur.untappd_beers.copy()
        let seen : Map[String, Bool] = Map([])
        for b in merged_beers {
          let k = if !b.checkin_id.is_empty() {
            b.checkin_id
          } else {
            "\{b.beer_name.to_lower()}|\{b.brewery_name.to_lower()}|\{b.created_at}"
          }
          seen[k] = true
        }
        let mut added = 0
        for b in beers {
          let k = if !b.checkin_id.is_empty() {
            b.checkin_id
          } else {
            "\{b.beer_name.to_lower()}|\{b.brewery_name.to_lower()}|\{b.created_at}"
          }
          if !seen.contains(k) {
            seen[k] = true
            merged_beers.push(b)
            added += 1
          }
        }
        let merged_sources = cur.sources.copy()
        if !merged_sources.contains(Untappd) {
          merged_sources.push(Untappd)
        }
        let merged_photos = cur.photos.copy()
        for ph in v.photos {
          if !merged_photos.contains(ph) && merged_photos.length() < 8 {
            merged_photos.push(ph)
          }
        }
        let unique_keys : Map[String, Bool] = Map([])
        let mut r_sum = 0.0
        let mut r_cnt = 0
        for b in merged_beers {
          if !b.beer_name.is_empty() {
            unique_keys["\{b.beer_name.to_lower()}|\{b.brewery_name.to_lower()}"] = true
          }
          if b.rating is Some(r) && !r.is_nan() && !r.is_inf() && r > 0.0 && r <= 5.0 {
            r_sum += r
            r_cnt += 1
          }
        }
        let next_unique = if unique_keys.length() > cur.untappd_unique_beers {
          unique_keys.length()
        } else {
          cur.untappd_unique_beers
        }
        let next_avg = if r_cnt > 0 {
          Some(r_sum / r_cnt.to_double())
        } else {
          cur.untappd_avg_rating
        }
        let next_last = match (cur.last_seen, v.last_seen) {
          (Some(a), Some(b)) => if b > a { Some(b) } else { Some(a) }
          (None, Some(b)) => Some(b)
          (a, None) => a
        }
        let next_first = match (cur.first_seen, v.first_seen) {
          (Some(a), Some(b)) => if b < a { Some(b) } else { Some(a) }
          (None, Some(b)) => Some(b)
          (a, None) => a
        }
        {
          ..cur,
          sources: merged_sources,
          location: match cur.location {
            Some(l) => Some(l)
            None => loc
          },
          city: match cur.city {
            Some(c) => Some(c)
            None => v.city
          },
          country: match cur.country {
            Some(c) => Some(c)
            None => v.country
          },
          untappd_beers: merged_beers,
          untappd_checkin_count: cur.untappd_checkin_count + added,
          untappd_unique_beers: next_unique,
          untappd_avg_rating: next_avg,
          photos: merged_photos,
          first_seen: next_first,
          last_seen: next_last,
        }
      }
      None =>
        {
          id: resolved_id,
          status: Inbox,
          name: v.name,
          category: CraftBeer,
          relevance_score: 50 + (if beers.length() > 5 { 20 } else { beers.length() * 4 }),
          sources: [Untappd],
          city: v.city,
          country: v.country,
          address: None,
          location: loc,
          google_place_id: None,
          google_maps_uri: None,
          google_primary_type: None,
          google_types: [],
          business_status: Some("OPERATIONAL"),
          website: None,
          visit_count: 0,
          first_seen: v.first_seen,
          last_seen: v.last_seen,
          total_duration_minutes: 0.0,
          untappd_checkin_count: beers.length(),
          untappd_unique_beers: v.unique_beers,
          untappd_avg_rating: v.avg_rating,
          untappd_beers: beers,
          exposure_mentions: [],
          photos: v.photos,
          flags: [],
          notes: None,
          manually_edited: false,
        }
    }
    if !resolved_map.contains(resolved_id) {
      resolved_order.push(resolved_id)
    }
    resolved_map[resolved_id] = place
  }
  let out : Array[Place] = []
  for rid in resolved_order {
    if resolved_map.get(rid) is Some(p) {
      out.push(p)
    }
  }
  out
}

///|
#derive.agent(snapshotting="every_n(10)")
#derive(ToJson, FromJson)
pub struct SyncAgent {
  mut rss_url : String?
  mut enabled : Bool
  mut interval_secs : Int64
  mut generation : Int
  mut consecutive_failures : Int
  mut last_sync_at : String?
  mut last_sync_status : String
  mut last_report : ImportReport?
}

///|
fn SyncAgent::new() -> SyncAgent {
  {
    rss_url: None,
    enabled: false,
    interval_secs: DEFAULT_SYNC_INTERVAL_SECS,
    generation: 0,
    consecutive_failures: 0,
    last_sync_at: None,
    last_sync_status: "never_run",
    last_report: None,
  }
}

///|
fn SyncAgent::to_status(self : Self) -> SyncStatus {
  {
    rss_configured: self.rss_url is Some(_),
    rss_url_masked: self.rss_url.map(mask_rss_url),
    enabled: self.enabled,
    interval_secs: self.interval_secs.to_int(),
    generation: self.generation,
    consecutive_failures: self.consecutive_failures,
    last_sync_at: self.last_sync_at,
    last_sync_status: self.last_sync_status,
    last_report: self.last_report,
  }
}

///|
fn clamp_interval(raw : Int64) -> Int64 {
  if raw <= 0L {
    DEFAULT_SYNC_INTERVAL_SECS
  } else if raw < MIN_SYNC_INTERVAL_SECS {
    MIN_SYNC_INTERVAL_SECS
  } else if raw > MAX_SYNC_INTERVAL_SECS {
    MAX_SYNC_INTERVAL_SECS
  } else {
    raw
  }
}

///|
fn pow2_i64(exp : Int) -> Int64 {
  let clamped = if exp < 0 { 0 } else if exp > 6 { 6 } else { exp }
  let mut res = 1L
  for _i = 0; _i < clamped; _i = _i + 1 {
    res = res * 2L
  }
  res
}

///|
/// Return observable sync status (internal/admin only; masks RSS query key).
pub fn SyncAgent::get_status(
  self : Self,
  principal : @common.Principal,
) -> Result[SyncStatus, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  Ok(self.to_status())
}

///|
/// Return stored RSS URL to `CatalogAgent` for manual sync (internal/admin only).
pub fn SyncAgent::get_rss_url(
  self : Self,
  principal : @common.Principal,
) -> Result[String?, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  Ok(self.rss_url)
}

///|
/// Record outcome of a manual CSV or RSS sync executed by `CatalogAgent`.
/// Only resets `consecutive_failures` when `reset_rss_backoff` is true (manual RSS success).
pub fn SyncAgent::record_sync_result(
  self : Self,
  status_msg : String,
  report : ImportReport?,
  reset_rss_backoff : Bool,
  principal : @common.Principal,
) -> Result[SyncStatus, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.last_sync_at = Some(now_utc_iso())
  self.last_sync_status = status_msg
  if report is Some(r) {
    self.last_report = Some(r)
    if reset_rss_backoff {
      self.consecutive_failures = 0
    }
  }
  Ok(self.to_status())
}

///|
/// Configure or disable the durable self-scheduled Untappd RSS sync.
/// Validates all fields BEFORE mutating state, and increments `generation` so any
/// prior scheduled tick exits cleanly as a no-op.
pub async fn SyncAgent::configure_schedule(
  self : Self,
  req : SyncScheduleRequest,
  principal : @common.Principal,
) -> Result[SyncStatus, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let next_rss_url : String? = match req.rss_url {
    Some(raw) => {
      let trimmed = raw.trim().to_owned()
      if trimmed.is_empty() {
        None
      } else {
        match @core.parse_untappd_rss_url(trimmed) {
          Ok(_) => Some(trimmed)
          Err(e) => return Err(Validation(e))
        }
      }
    }
    None => self.rss_url
  }
  if req.enabled && next_rss_url is None {
    return Err(
      Validation(
        "Provide a valid https://untappd.com/rss/... URL before enabling scheduled sync",
      ),
    )
  }
  self.rss_url = next_rss_url
  self.interval_secs = clamp_interval(req.interval_secs.to_int64())
  self.enabled = req.enabled
  self.generation += 1
  self.consecutive_failures = 0
  let cur_gen = self.generation
  if self.enabled {
    let delay = self.interval_secs
    SyncAgentClient::scoped(client => {
      let now = @systemClock.now()
      client.schedule_tick(
        @systemClock.Instant::{ seconds: now.seconds + delay, nanoseconds: 0 },
        cur_gen,
      )
    })
  }
  Ok(self.to_status())
}

///|
/// Durable self-scheduled background tick: fetches Untappd RSS, pushes venues to
/// `CatalogAgent` (catching RPC errors so the timer chain never dies), applies
/// exponential backoff on failures, and schedules the next tick.
pub async fn SyncAgent::tick(
  self : Self,
  expected_generation : Int,
  principal : @common.Principal,
) -> Result[Unit, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if !self.enabled || expected_generation != self.generation {
    return Ok(())
  }
  let url = match self.rss_url {
    Some(u) => u
    None => {
      self.enabled = false
      self.last_sync_status = "disabled_no_url"
      return Ok(())
    }
  }
  let mut succeeded = false
  match fetch_and_parse_untappd_rss(url) {
    Ok(venues) => {
      // Re-check enabled/generation right after network fetch before mutating CatalogAgent or self
      if !self.enabled || expected_generation != self.generation {
        return Ok(())
      }
      // Convert parsed RSS venues to Place stubs and push to CatalogAgent for resolution & merge
      let places_stub = untappd_venues_to_places(venues, Map([]))
      let rpc_res : Result[ImportReport, ApiError] = try {
        CatalogAgentClient::scoped(async fn(cat) {
          cat.import_scheduled_untappd_places(places_stub)
        })
      } catch {
        err if @asyncCore.is_being_cancelled() => raise err
        err => Err(Upstream("CatalogAgent RPC failed: \{repr(err)}"))
      }
      // Re-check enabled/generation after RPC before updating status/failure counters
      if !self.enabled || expected_generation != self.generation {
        return Ok(())
      }
      match rpc_res {
        Ok(report) => {
          succeeded = true
          self.consecutive_failures = 0
          self.last_sync_at = Some(now_utc_iso())
          self.last_sync_status = "ok_scheduled"
          self.last_report = Some(report)
        }
        Err(e) => {
          self.consecutive_failures += 1
          self.last_sync_at = Some(now_utc_iso())
          self.last_sync_status = "error_import:\{repr(e)}"
        }
      }
    }
    Err(e) => {
      if !self.enabled || expected_generation != self.generation {
        return Ok(())
      }
      self.consecutive_failures += 1
      self.last_sync_at = Some(now_utc_iso())
      self.last_sync_status = "error_fetch:\{repr(e)}"
    }
  }
  // Re-check enabled/generation in case schedule changed while awaiting I/O
  if !self.enabled || expected_generation != self.generation {
    return Ok(())
  }
  let delay = if succeeded {
    self.interval_secs
  } else {
    let cap = if self.interval_secs > MAX_BACKOFF_SECS {
      self.interval_secs
    } else {
      MAX_BACKOFF_SECS
    }
    let backoff = self.interval_secs * pow2_i64(self.consecutive_failures)
    if backoff > cap { cap } else { backoff }
  }
  let cur_gen = self.generation
  SyncAgentClient::scoped(client => {
    let now = @systemClock.now()
    client.schedule_tick(
      @systemClock.Instant::{ seconds: now.seconds + delay, nanoseconds: 0 },
      cur_gen,
    )
  })
  Ok(())
}
