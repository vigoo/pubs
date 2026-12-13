///|
/// WGS84 geographic coordinates.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct GeoPoint {
  lat : Double
  lng : Double
}

///|
/// High-level workspace mode (Browse curated/active places vs TriageInbox).
#derive(Debug, Eq)
pub(all) enum WorkspaceMode {
  Browse
  TriageInbox
}

///|
/// Map interaction mode (Browse pins vs PickCoord when editing/adding a venue).
#derive(Debug, Eq)
pub(all) enum MapMode {
  Browse
  PickCoord
}

///|
pub fn MapMode::to_wire(self : MapMode) -> String {
  match self {
    Browse => "browse"
    PickCoord => "pick_coord"
  }
}

///|
/// Typed venue category (compatible with both Golem PascalCase and legacy snake_case JSON).
#derive(Debug, Eq)
pub(all) enum PlaceCategory {
  CraftBeer
  RockClub
  PubBar
  Other(String)
}

///|
pub fn PlaceCategory::from_wire(s : String) -> PlaceCategory {
  match s.trim().to_lower() {
    "craft_beer" | "craft-beer" | "craftbeer" => CraftBeer
    "rock_club" | "rock-club" | "rockclub" => RockClub
    "pub_bar" | "pub-bar" | "pubbar" => PubBar
    "other" => Other("other")
    other => Other(other.to_owned())
  }
}

///|
/// Golem 1.6 HTTP JSON wire representation (PascalCase enum variants).
pub fn PlaceCategory::to_backend_wire(self : PlaceCategory) -> String {
  match self {
    CraftBeer => "CraftBeer"
    RockClub => "RockClub"
    PubBar => "PubBar"
    Other(_) => "Other"
  }
}

///|
pub fn PlaceCategory::to_wire(self : PlaceCategory) -> String {
  match self {
    CraftBeer => "craft_beer"
    RockClub => "rock_club"
    PubBar => "pub_bar"
    Other(s) => s
  }
}

///|
pub fn PlaceCategory::css_key(self : PlaceCategory) -> String {
  match self {
    CraftBeer => "craft_beer"
    RockClub => "rock_club"
    PubBar => "pub_bar"
    Other(_) => "other"
  }
}

///|
pub fn PlaceCategory::label(self : PlaceCategory) -> String {
  match self {
    CraftBeer => "Craft Beer"
    RockClub => "Rock Club"
    PubBar => "Pub & Bar"
    Other(_) => "Place"
  }
}

///|
pub impl ToJson for PlaceCategory with fn to_json(self : PlaceCategory) -> Json {
  Json::string(self.to_backend_wire())
}

///|
pub impl @json.FromJson for PlaceCategory with fn from_json(
  json : Json,
  path : @json.DecodeContext,
) -> PlaceCategory raise @json.JsonDecodeError {
  let s : String = @json.from_json(json, path~)
  PlaceCategory::from_wire(s)
}

///|
/// Triage and lifecycle status of a catalog place.
#derive(Debug, Eq)
pub(all) enum PlaceStatus {
  Inbox
  Included
  Ignored
  Deleted
  Other(String)
}

///|
pub fn PlaceStatus::from_wire(s : String) -> PlaceStatus {
  match s.trim().to_lower() {
    "inbox" => Inbox
    "included" => Included
    "ignored" => Ignored
    "deleted" => Deleted
    other => Other(other.to_owned())
  }
}

///|
pub fn PlaceStatus::to_backend_wire(self : PlaceStatus) -> String {
  match self {
    Inbox => "Inbox"
    Included => "Included"
    Ignored => "Ignored"
    Deleted => "Deleted"
    Other(_) => "Inbox"
  }
}

///|
pub fn PlaceStatus::to_wire(self : PlaceStatus) -> String {
  match self {
    Inbox => "inbox"
    Included => "included"
    Ignored => "ignored"
    Deleted => "deleted"
    Other(s) => s
  }
}

///|
pub fn PlaceStatus::label(self : PlaceStatus) -> String {
  match self {
    Inbox => "Inbox"
    Included => "Curated"
    Ignored => "Ignored"
    Deleted => "Deleted"
    Other(s) => s
  }
}

///|
pub impl ToJson for PlaceStatus with fn to_json(self : PlaceStatus) -> Json {
  Json::string(self.to_backend_wire())
}

///|
pub impl @json.FromJson for PlaceStatus with fn from_json(
  json : Json,
  path : @json.DecodeContext,
) -> PlaceStatus raise @json.JsonDecodeError {
  let s : String = @json.from_json(json, path~)
  PlaceStatus::from_wire(s)
}

///|
/// Provenance source of a place record.
#derive(Debug, Eq)
pub(all) enum PlaceSource {
  Timeline
  Untappd
  Exposure
  Manual
  Agent
  Other(String)
}

///|
pub fn PlaceSource::from_wire(s : String) -> PlaceSource {
  match s.trim().to_lower() {
    "timeline" => Timeline
    "untappd" => Untappd
    "exposure" => Exposure
    "manual" => Manual
    "agent" => Agent
    other => Other(other.to_owned())
  }
}

///|
pub fn PlaceSource::to_backend_wire(self : PlaceSource) -> String {
  match self {
    Timeline => "Timeline"
    Untappd => "Untappd"
    Exposure => "Exposure"
    Manual => "Manual"
    Agent => "Agent"
    Other(s) => s
  }
}

///|
pub fn PlaceSource::to_wire(self : PlaceSource) -> String {
  match self {
    Timeline => "timeline"
    Untappd => "untappd"
    Exposure => "exposure"
    Manual => "manual"
    Agent => "agent"
    Other(s) => s
  }
}

///|
pub fn PlaceSource::label(self : PlaceSource) -> String {
  match self {
    Timeline => "Google Timeline"
    Untappd => "Untappd"
    Exposure => "Exposure Blog"
    Manual => "Manual Entry"
    Agent => "Agent Enriched"
    Other(s) => s
  }
}

///|
pub impl ToJson for PlaceSource with fn to_json(self : PlaceSource) -> Json {
  Json::string(self.to_backend_wire())
}

///|
pub impl @json.FromJson for PlaceSource with fn from_json(
  json : Json,
  path : @json.DecodeContext,
) -> PlaceSource raise @json.JsonDecodeError {
  let s : String = @json.from_json(json, path~)
  PlaceSource::from_wire(s)
}

///|
/// OpenFreeMap / MapLibre basemap theme.
#derive(Debug, Eq)
pub(all) enum MapStyle {
  Dark
  Fiord
  Liberty
}

///|
pub fn MapStyle::to_wire(self : MapStyle) -> String {
  match self {
    Dark => "dark"
    Fiord => "fiord"
    Liberty => "liberty"
  }
}

///|
/// A single Untappd beer check-in.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct BeerCheckin {
  checkin_id : String
  beer_name : String
  brewery_name : String
  beer_type : String
  abv : Double?
  rating : Double?
  serving_type : String?
  created_at : String
  checkin_url : String?
  photo_url : String?
}

///|
/// An Exposure travelogue mention linked to a place.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct ExposureMention {
  id : String
  name : String
  named : Bool
  category : PlaceCategory
  city : String
  country : String
  story_slug : String
  story_title : String
  story_url : String
  published : String
  website : String?
  excerpt : String
}

///|
/// Primary place record shared between static catalog and live Golem 1.6 backend API.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct Place {
  id : String
  status : PlaceStatus
  name : String
  category : PlaceCategory
  relevance_score : Int32
  sources : Array[PlaceSource]
  city : String?
  country : String?
  address : String?
  location : GeoPoint?
  google_place_id : String?
  google_maps_uri : String?
  google_primary_type : String?
  google_types : Array[String]
  business_status : String?
  website : String?
  visit_count : Int32
  first_seen : String?
  last_seen : String?
  total_duration_minutes : Double
  untappd_checkin_count : Int32
  untappd_unique_beers : Int32
  untappd_avg_rating : Double?
  untappd_beers : Array[BeerCheckin]
  exposure_mentions : Array[ExposureMention]
  photos : Array[String]
  flags : Array[String]
  notes : String?
  manually_edited : Bool?
}

///|
/// Three-state patch field distinguishing "leave unchanged" from "explicitly clear to null".
/// Uses Golem 1.6's HTTP JSON enum representation: `"Keep"`, `"Clear"`, or `{"Set": value}`.
#derive(Debug, Eq)
pub(all) enum PatchField[T] {
  Keep
  Set(T)
  Clear
}

///|
pub impl[T : ToJson] ToJson for PatchField[T] with fn to_json(
  self : PatchField[T],
) -> Json {
  match self {
    Keep => Json::string("Keep")
    Clear => Json::string("Clear")
    Set(v) => Json::object(Map([("Set", ToJson::to_json(v))]))
  }
}

///|
pub impl[T : @json.FromJson] @json.FromJson for PatchField[T] with fn from_json(
  json : Json,
  path : @json.DecodeContext,
) -> PatchField[T] raise @json.JsonDecodeError {
  match json {
    String("Keep") => Keep
    String("Clear") => Clear
    Object(obj) =>
      match obj.get("Set") {
        Some(v) => Set(@json.from_json(v, path~))
        None =>
          raise @json.JsonDecodeError((path, "Expected 'Keep', 'Clear', or {'Set': ...}"))
      }
    _ =>
      raise @json.JsonDecodeError((path, "Expected 'Keep', 'Clear', or {'Set': ...}"))
  }
}

///|
/// Partial update DTO for `PATCH /api/places/{id}` Golem backend calls.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct PlacePatch {
  name : String?
  category : PlaceCategory?
  status : PlaceStatus?
  city : PatchField[String]
  country : PatchField[String]
  address : PatchField[String]
  location : PatchField[GeoPoint]
  website : PatchField[String]
  business_status : PatchField[String]
  flags : Array[String]?
  notes : PatchField[String]
}

///|
pub fn PlacePatch::keep_all() -> PlacePatch {
  {
    name: None,
    category: None,
    status: None,
    city: Keep,
    country: Keep,
    address: Keep,
    location: Keep,
    website: Keep,
    business_status: Keep,
    flags: None,
    notes: Keep,
  }
}

///|
/// Input DTO for manual `POST /api/places` creation.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct CreatePlaceInput {
  name : String
  category : PlaceCategory
  city : String?
  country : String?
  address : String?
  location : GeoPoint?
  website : String?
  notes : String?
}

///|
/// Reviewable proposal returned by `POST /api/places/{id}/enrich` & `GET /api/places/{id}/enrichment`.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct EnrichmentProposal {
  job_id : String
  summary : String
  patch : PlacePatch
  google_place_id : String?
  google_maps_uri : String?
  google_primary_type : String?
  google_types : Array[String]
  has_changes : Bool
  sources_consulted : Array[String]
  warnings : Array[String]
  generated_at : String
}

///|
/// Quick-add resolution request for `POST /api/places/quick-add/preview`.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct QuickAddRequest {
  query : String
  city_hint : String?
  country_hint : String?
}

///|
/// Pre-filled venue draft returned by `POST /api/places/quick-add/preview`.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct QuickAddDraft {
  input : CreatePlaceInput
  google_place_id : String?
  google_maps_uri : String?
  google_primary_type : String?
  google_types : Array[String]
  business_status : String?
  summary : String
  sources_consulted : Array[String]
  warnings : Array[String]
  confidence : String
}

///|
/// Deletion tombstone returned by `DELETE /api/places/{id}` & `GET /api/tombstones`.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct TombstoneEntry {
  pub_id : String
  name : String
  city : String?
  country : String?
  deleted_at : String
  deleted_by : String
  previous_status : PlaceStatus
  identity_keys : Array[String]
}

///|
/// Authenticated caller session returned by `GET /api/auth/me`.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct SessionInfo {
  authenticated : Bool
  email : String?
  name : String?
  picture : String?
  can_edit : Bool
  banned : Bool
  ban_reason : String?
}

///|
pub fn SessionInfo::anonymous() -> SessionInfo {
  {
    authenticated: false,
    email: None,
    name: None,
    picture: None,
    can_edit: false,
    banned: false,
    ban_reason: None,
  }
}

///|
/// Admin-facing user entry returned by `GET /api/admin/users` and ban/unban endpoints.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct UserListEntry {
  email : String
  name : String?
  picture : String?
  first_seen_at : String
  last_seen_at : String
  login_count : Int32
  is_admin : Bool
  banned : Bool
  banned_at : String?
  banned_by : String?
  ban_reason : String?
}

///|
/// Summary report returned by Untappd CSV/RSS sync endpoints.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct ImportReport {
  imported : Int32
  updated : Int32
  merged_manually_edited : Int32
  skipped_tombstoned : Int32
  skipped_invalid : Int32
}

///|
/// Observable status of `SyncAgent` returned by `GET /api/sync/status`.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct SyncStatus {
  rss_configured : Bool
  rss_url_masked : String?
  enabled : Bool
  interval_secs : Int32
  generation : Int32
  consecutive_failures : Int32
  last_sync_at : String?
  last_sync_status : String
  last_report : ImportReport?
}

///|
/// Request payload for `POST /api/sync/schedule`.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct SyncScheduleRequest {
  rss_url : String?
  enabled : Bool
  interval_secs : Int32
}

///|
/// Non-secret sync schedule settings persisted inside a `BackupSnapshot`.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct BackupSyncConfig {
  enabled : Bool
  interval_secs : Int32
  rss_url_masked : String?
}

///|
/// Full catalog backup snapshot returned by `GET /api/admin/backup` and accepted by
/// `POST /api/admin/backup/restore`.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct BackupSnapshot {
  format : String
  schema_version : Int32
  exported_at : String
  exported_by : String
  next_manual_seq : Int32
  places : Array[Place]
  tombstones : Array[TombstoneEntry]
  deleted_places : Array[Place]
  sync_config : BackupSyncConfig?
}

///|
/// Restore mode for `POST /api/admin/backup/restore`.
#derive(Debug, Eq)
pub(all) enum RestoreMode {
  ReplaceAll
  Merge
}

///|
/// Summary report returned by `POST /api/admin/backup/restore`.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct RestoreReport {
  places_restored : Int32
  places_removed : Int32
  tombstones_restored : Int32
  sync_schedule_updated : Bool
  background_hydration_queued : Bool
  warnings : Array[String]
}

///|
/// Typed repository error distinguishing auth expiry, RBAC, validation, conflicts, and network failures.
#derive(Debug, Eq)
pub(all) enum RepoError {
  Unauthorized
  Forbidden(String)
  Validation(String)
  Conflict(String)
  NotFound(String)
  Upstream(String)
  Network(String)
  Decode(String)
}

///|
pub fn RepoError::message(self : RepoError) -> String {
  match self {
    Unauthorized => "Sign-in required to perform this action."
    Forbidden(msg) =>
      if msg.trim().is_empty() {
        "Your account does not have editor permissions."
      } else {
        msg
      }
    Validation(msg) => msg
    Conflict(msg) => msg
    NotFound(msg) =>
      if msg.trim().is_empty() {
        "The requested place was not found."
      } else {
        msg
      }
    Upstream(msg) => msg
    Network(msg) => "Network error: \{msg}"
    Decode(msg) => "Data error: \{msg}"
  }
}

///|
/// Parse an HTTP status + Golem `ApiError` JSON body (`{"Validation": "..."}`, etc.) into `RepoError`.
pub fn parse_api_error_response(status : Int32, raw_body : String) -> RepoError {
  if status == 401 {
    return Unauthorized
  }
  let trimmed = raw_body.trim().to_owned()
  if !trimmed.is_empty() {
    let parsed : Json? = try Some(@json.parse(trimmed)) catch { _ => None }
    if parsed is Some(Object(obj)) {
      if obj.get("Forbidden") is Some(String(m)) {
        return Forbidden(m)
      }
      if obj.get("Validation") is Some(String(m)) {
        return Validation(m)
      }
      if obj.get("Conflict") is Some(String(m)) {
        return Conflict(m)
      }
      if obj.get("NotFound") is Some(String(m)) {
        return NotFound(m)
      }
      if obj.get("Upstream") is Some(String(m)) {
        return Upstream(m)
      }
      if obj.get("errors") is Some(Array(errs)) {
        let msgs : Array[String] = []
        for e in errs {
          if e is String(s) && !s.trim().is_empty() {
            msgs.push(s.trim().to_owned())
          }
        }
        if !msgs.is_empty() {
          return Validation(msgs.join("; "))
        }
      }
      if obj.get("error") is Some(String(m)) {
        return if status == 403 {
          Forbidden(m)
        } else {
          Network("HTTP \{status}: \{m}")
        }
      }
      if obj.get("message") is Some(String(m)) {
        return if status == 403 {
          Forbidden(m)
        } else {
          Network("HTTP \{status}: \{m}")
        }
      }
    }
  }
  if status == 403 {
    return Forbidden("Editor permissions required.")
  }
  if status == 404 {
    return NotFound("The requested resource was not found.")
  }
  if trimmed.is_empty() {
    Network("Server returned HTTP \{status}")
  } else {
    Network("HTTP \{status}: \{trimmed}")
  }
}

///|
/// Feature capabilities advertised by the active `CatalogRepository` + `SessionInfo`.
#derive(Debug, Eq)
pub(all) struct RepoCapabilities {
  can_create : Bool
  can_edit : Bool
  can_delete : Bool
  can_triage : Bool
  can_enrich : Bool
  can_sync : Bool
}

///|
pub fn RepoCapabilities::read_only() -> RepoCapabilities {
  {
    can_create: false,
    can_edit: false,
    can_delete: false,
    can_triage: false,
    can_enrich: false,
    can_sync: false,
  }
}

///|
pub fn RepoCapabilities::editor() -> RepoCapabilities {
  {
    can_create: true,
    can_edit: true,
    can_delete: true,
    can_triage: true,
    can_enrich: true,
    can_sync: true,
  }
}

///|
pub fn RepoCapabilities::from_session(session : SessionInfo) -> RepoCapabilities {
  if session.authenticated && session.can_edit && !session.banned {
    RepoCapabilities::editor()
  } else {
    RepoCapabilities::read_only()
  }
}

///|
/// Async catalog load lifecycle (supports both embedded and HTTP backend sources).
#derive(Debug, Eq)
pub(all) enum LoadState {
  Loading
  Ready
  Failed(RepoError)
}

///|
/// Category filter pill selection.
#derive(Debug, Eq)
pub(all) enum CategoryFilter {
  All
  CraftBeer
  RockClub
  PubBar
}

///|
/// Internal pre-normalized search record computed once per catalog revision.
#derive(Debug)
priv struct SearchEntry {
  place_idx : Int32
  haystack : String
}

///|
let catalog_rev_counter : Ref[Int32] = { val: 0, }

///|
fn next_catalog_rev() -> Int32 {
  catalog_rev_counter.val += 1
  catalog_rev_counter.val
}

///|
fn normalize_place_for_snapshot(p : Place) -> Place {
  if p.untappd_beers.length() <= 1 {
    return p
  }
  let sorted_beers = p.untappd_beers.copy()
  sorted_beers.sort_by((a, b) => {
    let c = b.created_at.compare(a.created_at)
    if c != 0 {
      c
    } else {
      b.checkin_id.compare(a.checkin_id)
    }
  })
  { ..p, untappd_beers: sorted_beers, }
}

///|
/// Revision-stamped catalog snapshot with O(1) `Eq`, O(1) ID lookup,
/// deduplicated IDs, pre-sorted beer check-ins, and a precomputed search index.
#derive(Debug)
pub struct CatalogSnapshot {
  rev : Int32
  places : Array[Place]
  by_id : Map[String, Place]
  priv search_index : Array[SearchEntry]
}

///|
pub impl Eq for CatalogSnapshot with fn equal(
  self : CatalogSnapshot,
  other : CatalogSnapshot,
) -> Bool {
  self.rev == other.rev
}

///|
pub fn CatalogSnapshot::empty() -> CatalogSnapshot {
  { rev: 0, places: [], by_id: Map([]), search_index: [], }
}

///|
/// Build a deduplicated, search-indexed snapshot with a fresh monotonic revision.
pub fn CatalogSnapshot::from_places(
  raw_places : Array[Place],
) -> CatalogSnapshot {
  let places : Array[Place] = []
  let by_id : Map[String, Place] = Map([])
  let idx_by_id : Map[String, Int32] = Map([])
  let search_index : Array[SearchEntry] = []
  for raw in raw_places {
    let p = normalize_place_for_snapshot(raw)
    match idx_by_id.get(p.id) {
      Some(existing_idx) => {
        places[existing_idx] = p
        by_id[p.id] = p
        search_index[existing_idx] = {
          place_idx: existing_idx,
          haystack: build_place_haystack(p),
        }
      }
      None => {
        let idx = places.length()
        places.push(p)
        by_id[p.id] = p
        idx_by_id[p.id] = idx
        search_index.push({ place_idx: idx, haystack: build_place_haystack(p), })
      }
    }
  }
  { rev: next_catalog_rev(), places, by_id, search_index, }
}

///|
pub fn CatalogSnapshot::get(self : CatalogSnapshot, id : String) -> Place? {
  self.by_id.get(id)
}

///|
/// Incrementally insert or update a single place without re-normalizing untouched places.
pub fn CatalogSnapshot::upsert_place(
  self : CatalogSnapshot,
  raw : Place,
) -> CatalogSnapshot {
  let p = normalize_place_for_snapshot(raw)
  let places = self.places.copy()
  let search_index = self.search_index.copy()
  let by_id : Map[String, Place] = Map([])
  for k, v in self.by_id {
    by_id[k] = v
  }
  by_id[p.id] = p
  let mut found_idx : Int32? = None
  for i, existing in places {
    if existing.id == p.id {
      found_idx = Some(i)
      break
    }
  }
  match found_idx {
    Some(i) => {
      places[i] = p
      search_index[i] = { place_idx: i, haystack: build_place_haystack(p), }
    }
    None => {
      let idx = places.length()
      places.push(p)
      search_index.push({ place_idx: idx, haystack: build_place_haystack(p), })
    }
  }
  { rev: next_catalog_rev(), places, by_id, search_index, }
}

///|
/// Incrementally remove a single place by ID without re-normalizing untouched places.
pub fn CatalogSnapshot::remove_place(
  self : CatalogSnapshot,
  id : String,
) -> CatalogSnapshot {
  if !self.by_id.contains(id) {
    return self
  }
  let places : Array[Place] = []
  let by_id : Map[String, Place] = Map([])
  let search_index : Array[SearchEntry] = []
  for entry in self.search_index {
    let p = self.places[entry.place_idx]
    if p.id == id {
      continue
    }
    let next_idx = places.length()
    places.push(p)
    by_id[p.id] = p
    search_index.push({ place_idx: next_idx, haystack: entry.haystack, })
  }
  { rev: next_catalog_rev(), places, by_id, search_index, }
}

///|
/// Recursively strip `null`-valued keys from JSON objects before decoding with
/// MoonBit RC1's `#derive(FromJson)`, which treats omitted keys as `None` but
/// rejects explicit `null` values on `T?` struct fields.
pub fn strip_null_object_fields(j : Json) -> Json {
  match j {
    Object(map) => {
      let out : Map[String, Json] = Map([])
      for k, v in map {
        if !(v is Null) {
          out[k] = strip_null_object_fields(v)
        }
      }
      Json::object(out)
    }
    Array(arr) => Json::array(arr.map(strip_null_object_fields))
    other => other
  }
}

///|
/// Decode a JSON array of `Place` records into a `CatalogSnapshot`.
pub fn decode_catalog_json(raw : String) -> Result[CatalogSnapshot, RepoError] {
  let parsed = @json.parse(raw) catch {
    err => return Err(Decode("Failed to parse catalog JSON: \{err}"))
  }
  let normalized = strip_null_object_fields(parsed)
  let places : Array[Place] = @json.from_json(normalized) catch {
    err => return Err(Decode("Failed to decode catalog JSON: \{err}"))
  }
  Ok(CatalogSnapshot::from_places(places))
}

///|
/// Decode and validate a user-uploaded backup JSON file into a `BackupSnapshot`.
pub fn decode_backup_json(raw : String) -> Result[BackupSnapshot, RepoError] {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    return Err(Validation("Backup file is empty."))
  }
  let parsed = @json.parse(trimmed) catch {
    err => return Err(Validation("Invalid JSON file: \{err}"))
  }
  let normalized = strip_null_object_fields(parsed)
  let snap : BackupSnapshot = @json.from_json(normalized) catch {
    err =>
      return Err(Validation("JSON does not match the Pubs backup schema: \{err}"))
  }
  if snap.format != "pubs-backup" && snap.format != "hops-and-amps-backup" {
    return Err(
      Validation(
        "Unsupported backup format '\{snap.format}' (expected 'pubs-backup').",
      ),
    )
  }
  if snap.schema_version != 1 {
    return Err(
      Validation(
        "Unsupported backup schema_version \{snap.schema_version} (expected 1).",
      ),
    )
  }
  if snap.next_manual_seq < 1 || snap.next_manual_seq > 1_000_000_000 {
    return Err(
      Validation(
        "Backup next_manual_seq must be between 1 and 1000000000.",
      ),
    )
  }
  if snap.places.length() > 10_000 {
    return Err(
      Validation("Backup contains \{snap.places.length()} places (max 10000)."),
    )
  }
  if snap.tombstones.length() > 10_000 {
    return Err(
      Validation(
        "Backup contains \{snap.tombstones.length()} tombstones (max 10000).",
      ),
    )
  }
  if snap.deleted_places.length() > 10_000 {
    return Err(
      Validation(
        "Backup contains \{snap.deleted_places.length()} deleted_places (max 10000).",
      ),
    )
  }
  for p in snap.places {
    if p.status is Other(bad) {
      return Err(
        Validation("Place '\{p.id}' has unknown status '\{bad}'."),
      )
    }
    if p.category is Other(bad) && bad != "other" {
      return Err(
        Validation("Place '\{p.id}' has unknown category '\{bad}'."),
      )
    }
    for src in p.sources {
      if src is Other(bad) {
        return Err(
          Validation("Place '\{p.id}' has unknown source '\{bad}'."),
        )
      }
    }
    for m in p.exposure_mentions {
      if m.category is Other(bad) && bad != "other" {
        return Err(
          Validation(
            "Place '\{p.id}' exposure mention has unknown category '\{bad}'.",
          ),
        )
      }
    }
  }
  for t in snap.tombstones {
    if t.previous_status is Other(bad) {
      return Err(
        Validation("Tombstone '\{t.pub_id}' has unknown previous_status '\{bad}'."),
      )
    }
  }
  for dp in snap.deleted_places {
    if dp.status is Other(bad) {
      return Err(
        Validation("Deleted place '\{dp.id}' has unknown status '\{bad}'."),
      )
    }
    if dp.category is Other(bad) && bad != "other" {
      return Err(
        Validation("Deleted place '\{dp.id}' has unknown category '\{bad}'."),
      )
    }
    for src in dp.sources {
      if src is Other(bad) {
        return Err(
          Validation("Deleted place '\{dp.id}' has unknown source '\{bad}'."),
        )
      }
    }
    for m in dp.exposure_mentions {
      if m.category is Other(bad) && bad != "other" {
        return Err(
          Validation(
            "Deleted place '\{dp.id}' exposure mention has unknown category '\{bad}'.",
          ),
        )
      }
    }
  }
  Ok(snap)
}

///|
/// Build a filesystem-safe `.json` filename from an ISO-8601 `exported_at` timestamp.
pub fn backup_download_filename(exported_at : String) -> String {
  let date_part = if exported_at.length() >= 10 {
    let buf = StringBuilder()
    let mut n = 0
    for c in exported_at {
      if n >= 10 {
        break
      }
      if (c >= '0' && c <= '9') || c == '-' {
        buf.write_char(c)
      }
      n += 1
    }
    buf.to_string()
  } else {
    ""
  }
  if date_part.is_empty() {
    "pubs-backup.json"
  } else {
    "pubs-backup-\{date_part}.json"
  }
}
