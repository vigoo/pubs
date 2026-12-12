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
/// Fetch and parse an official Untappd personal RSS feed (`https://untappd.com/rss/...`).
pub async fn fetch_and_parse_untappd_rss(
  rss_url : String,
) -> Result[Array[@untappd.ParsedUntappdVenue], ApiError] {
  let (authority, path) = match @untappd.parse_untappd_rss_url(rss_url) {
    Ok(pair) => pair
    Err(e) => return Err(Validation(e))
  }
  let (status, body) = match
    @transport.http_get_text(
      true,
      authority,
      path,
      [("User-Agent", "Pubs/1.0"), ("Accept", "application/rss+xml, application/xml, text/xml")],
      max_bytes=1_048_576,
    ) {
    Ok(r) => r
    Err(e) => return Err(Upstream("Failed to fetch Untappd RSS: \{e}"))
  }
  if status < 200 || status >= 300 {
    return Err(Upstream("Untappd RSS returned HTTP \{status}"))
  }
  match @untappd.parse_untappd_rss(body) {
    Ok(venues) => Ok(venues)
    Err(e) => Err(Upstream("Failed to parse Untappd RSS XML: \{e}"))
  }
}

///|
/// Single-tier lookup index (used for both active and `Ignored` venue tiers).
priv struct VenueTierIndex {
  by_full_key : Map[String, String]
  by_name_only : Map[String, Array[String]]
}

///|
fn VenueTierIndex::new() -> VenueTierIndex {
  { by_full_key: Map([]), by_name_only: Map([]) }
}

///|
fn VenueTierIndex::insert(
  self : Self,
  pid : String,
  ns : String,
  cs : String,
  cos : String,
) -> Unit {
  if !cs.is_empty() || !cos.is_empty() {
    let fk = "\{ns}|\{cs}|\{cos}"
    if !self.by_full_key.contains(fk) {
      self.by_full_key[fk] = pid
    }
  }
  match self.by_name_only.get(ns) {
    Some(arr) => arr.push(pid)
    None => self.by_name_only[ns] = [pid]
  }
}

///|
/// Two-tier index over existing active (primary) and `Ignored` (secondary) venues
/// so Untappd sync merges into existing entities and never resurrects ignored venues.
priv struct VenueIndex {
  active : VenueTierIndex
  ignored : VenueTierIndex
}

///|
fn VenueIndex::build(existing_places : Map[String, Place]) -> VenueIndex {
  let idx : VenueIndex = {
    active: VenueTierIndex::new(),
    ignored: VenueTierIndex::new(),
  }
  for pid, p in existing_places {
    if p.status == Deleted {
      continue
    }
    let ns = slug_key(p.name)
    if ns.is_empty() {
      continue
    }
    let cs = slug_key(p.city.unwrap_or(""))
    let cos = slug_key(@domain.normalize_country(p.country.unwrap_or("")))
    if is_active_place(p) {
      idx.active.insert(pid, ns, cs, cos)
    } else if p.status == Ignored {
      idx.ignored.insert(pid, ns, cs, cos)
    }
  }
  idx
}

///|
fn VenueIndex::resolve_id(self : Self, v : @untappd.ParsedUntappdVenue) -> String {
  let ns = slug_key(v.name)
  let cs = slug_key(v.city.unwrap_or(""))
  let cos = slug_key(@domain.normalize_country(v.country.unwrap_or("")))
  if !cs.is_empty() || !cos.is_empty() {
    let fk = "\{ns}|\{cs}|\{cos}"
    first_some(self.active.by_full_key.get(fk), self.ignored.by_full_key.get(fk)).unwrap_or(
      v.id,
    )
  } else {
    // RSS feed omits city/country: match active venue if unambiguous, else ignored venue
    match self.active.by_name_only.get(ns) {
      Some(ids) if ids.length() == 1 => ids[0]
      Some(_) => v.id
      None =>
        match self.ignored.by_name_only.get(ns) {
          Some(ids) if ids.length() == 1 => ids[0]
          _ => v.id
        }
    }
  }
}

///|
fn merge_untappd_venue_into_place(
  cur : Place,
  v : @untappd.ParsedUntappdVenue,
  beers : Array[BeerCheckin],
  loc : GeoPoint?,
) -> Place {
  let bm = merge_beer_checkins(
    cur.untappd_beers,
    beers,
    cur.untappd_unique_beers,
    0,
    cur.untappd_avg_rating,
    None,
  )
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
  {
    ..cur,
    sources: merged_sources,
    location: first_some(cur.location, loc),
    city: first_some(cur.city, v.city),
    country: first_some(cur.country, v.country),
    untappd_beers: bm.beers,
    untappd_checkin_count: cur.untappd_checkin_count + bm.added,
    untappd_unique_beers: bm.unique_beers,
    untappd_avg_rating: bm.avg_rating,
    photos: merged_photos,
    first_seen: min_opt_str(cur.first_seen, v.first_seen),
    last_seen: max_opt_str(cur.last_seen, v.last_seen),
  }
}

///|
fn new_place_from_untappd_venue(
  resolved_id : String,
  v : @untappd.ParsedUntappdVenue,
  beers : Array[BeerCheckin],
  loc : GeoPoint?,
) -> Place {
  let capped_beers : Array[BeerCheckin] = if beers.length() <= 2000 {
    beers
  } else {
    let out : Array[BeerCheckin] = []
    for i = 0; i < 2000; i = i + 1 {
      out.push(beers[i])
    }
    out
  }
  {
    id: resolved_id,
    status: Inbox,
    name: v.name,
    category: CraftBeer,
    relevance_score: 50 +
    (if capped_beers.length() > 5 { 20 } else { capped_beers.length() * 4 }),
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
    untappd_checkin_count: capped_beers.length(),
    untappd_unique_beers: v.unique_beers,
    untappd_avg_rating: v.avg_rating,
    untappd_beers: capped_beers,
    exposure_mentions: [],
    photos: v.photos,
    flags: [],
    notes: None,
    manually_edited: false,
  }
}

///|
/// Convert parsed Untappd CSV/RSS venues into `Place` records.
/// Matches against existing active venues (by name+city+country, or unique name when
/// city/country are absent in RSS) so new check-ins merge cleanly into existing
/// `google:...` / `manual:...` entities instead of creating duplicates.
pub fn untappd_venues_to_places(
  venues : Array[@untappd.ParsedUntappdVenue],
  existing_places : Map[String, Place],
) -> Array[Place] {
  let index = VenueIndex::build(existing_places)
  let resolved_map : Map[String, Place] = Map([])
  let resolved_order : Array[String] = []
  for v in venues {
    let resolved_id = index.resolve_id(v)
    let beers : Array[BeerCheckin] = v.checkins.map(fn(b) {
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
    })
    let loc : GeoPoint? = match (v.lat, v.lng) {
      (Some(la), Some(lo)) if is_valid_coords(la, lo) =>
        Some({ lat: la, lng: lo })
      _ => None
    }
    let existing = first_some(
      resolved_map.get(resolved_id),
      existing_places.get(resolved_id),
    )
    let place = match existing {
      Some(cur) => merge_untappd_venue_into_place(cur, v, beers, loc)
      None => new_place_from_untappd_venue(resolved_id, v, beers, loc)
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
/// Typed sync run outcome persisted seamlessly as its canonical wire string so
/// `SyncAgent`'s JSON snapshot remains 100% backward-compatible across revisions.
priv enum SyncRunOutcome {
  NeverRun
  OkManualCsv
  OkManualRss
  OkScheduled
  DisabledNoUrl
  Failed(String)
}

///|
fn SyncRunOutcome::to_wire(self : SyncRunOutcome) -> String {
  match self {
    NeverRun => "never_run"
    OkManualCsv => "ok_manual_csv"
    OkManualRss => "ok_manual_rss"
    OkScheduled => "ok_scheduled"
    DisabledNoUrl => "disabled_no_url"
    Failed(msg) => msg
  }
}

///|
fn SyncRunOutcome::from_wire(raw : String) -> SyncRunOutcome {
  match raw {
    "never_run" => NeverRun
    "ok_manual_csv" => OkManualCsv
    "ok_manual_rss" => OkManualRss
    "ok_scheduled" => OkScheduled
    "disabled_no_url" => DisabledNoUrl
    other => Failed(other)
  }
}

///|
impl ToJson for SyncRunOutcome with to_json(self) {
  ToJson::to_json(self.to_wire())
}

///|
impl @json.FromJson for SyncRunOutcome with from_json(json, path) {
  let s : String = @json.FromJson::from_json(json, path)
  SyncRunOutcome::from_wire(s)
}

///|
#derive.agent(snapshotting="every_n(10)")
#derive(ToJson, FromJson)
pub struct SyncAgent {
  priv mut rss_url : String?
  priv mut enabled : Bool
  priv mut interval_secs : Int64
  priv mut generation : Int
  priv mut consecutive_failures : Int
  priv mut last_sync_at : String?
  priv mut last_sync_status : SyncRunOutcome
  priv mut last_report : ImportReport?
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
    last_sync_status: NeverRun,
    last_report: None,
  }
}

///|
fn SyncAgent::to_status(self : Self) -> SyncStatus {
  {
    rss_configured: self.rss_url is Some(_),
    rss_url_masked: self.rss_url.map(@untappd.mask_rss_url),
    enabled: self.enabled,
    interval_secs: self.interval_secs.to_int(),
    generation: self.generation,
    consecutive_failures: self.consecutive_failures,
    last_sync_at: self.last_sync_at,
    last_sync_status: self.last_sync_status.to_wire(),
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
  self.last_sync_status = SyncRunOutcome::from_wire(status_msg)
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
        match @untappd.parse_untappd_rss_url(trimmed) {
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
      self.last_sync_status = DisabledNoUrl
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
          self.last_sync_status = OkScheduled
          self.last_report = Some(report)
        }
        Err(e) => {
          self.consecutive_failures += 1
          self.last_sync_at = Some(now_utc_iso())
          self.last_sync_status = Failed("error_import:\{repr(e)}")
        }
      }
    }
    Err(e) => {
      if !self.enabled || expected_generation != self.generation {
        return Ok(())
      }
      self.consecutive_failures += 1
      self.last_sync_at = Some(now_utc_iso())
      self.last_sync_status = Failed("error_fetch:\{repr(e)}")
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
