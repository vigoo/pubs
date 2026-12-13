///|
/// WGS84 geographic coordinates.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct GeoPoint {
  lat : Double
  lng : Double
}

///|
/// Typed venue category.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) enum PlaceCategory {
  CraftBeer
  RockClub
  PubBar
  Other
}

///|
pub fn PlaceCategory::to_wire(self : PlaceCategory) -> String {
  match self {
    CraftBeer => "craft_beer"
    RockClub => "rock_club"
    PubBar => "pub_bar"
    Other => "other"
  }
}

///|
/// Parse a wire category string (`craft_beer`, `craft-beer`, `rock_club`, `pub_bar`, `other`).
/// Returns `None` for empty strings, `"all"`, or unknown values so search filters never
/// silently collapse to `Other`.
pub fn PlaceCategory::from_wire(raw : String) -> PlaceCategory? {
  match raw.trim().to_owned().to_lower() {
    "craft_beer" | "craft-beer" | "craftbeer" => Some(CraftBeer)
    "rock_club" | "rock-club" | "rockclub" => Some(RockClub)
    "pub_bar" | "pub-bar" | "pubbar" => Some(PubBar)
    "other" => Some(Other)
    _ => None
  }
}

///|
/// Triage and lifecycle status of a venue.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) enum PlaceStatus {
  Inbox
  Included
  Ignored
  Deleted
}

///|
/// Provenance source of a venue record.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) enum PlaceSource {
  Timeline
  Untappd
  Exposure
  Manual
  Agent
}

///|
/// A single Untappd beer check-in recorded at a venue.
#derive.golem_schema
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
/// An Exposure travelogue mention linked to a venue.
#derive.golem_schema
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
/// Authoritative venue record stored inside `PubAgent` and projected into `CatalogAgent`.
#derive.golem_schema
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
  /// Track fields explicitly edited by a human so automated imports preserve manual edits.
  manually_edited : Bool
}

///|
/// Three-state patch field for optional String properties (distinguishes Keep vs Clear).
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) enum StringPatch {
  Keep
  Set(String)
  Clear
}

///|
/// Three-state patch field for optional GeoPoint coordinates.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) enum GeoPointPatch {
  Keep
  Set(GeoPoint)
  Clear
}

///|
/// Partial update request for editing a venue.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct PlacePatch {
  name : String?
  category : PlaceCategory?
  status : PlaceStatus?
  city : StringPatch
  country : StringPatch
  address : StringPatch
  location : GeoPointPatch
  website : StringPatch
  business_status : StringPatch
  flags : Array[String]?
  notes : StringPatch
}

///|
/// Input payload for manually creating a new venue.
#derive.golem_schema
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
/// Audit log entry stored inside `PubAgent` for every manual or AI-applied change.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct EditAuditEntry {
  timestamp : String
  actor : String
  action : String
  summary : String
}

///|
/// Deletion tombstone preventing future Untappd/Timeline syncs from resurrecting removed venues.
#derive.golem_schema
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
/// Reviewable AI enrichment proposal stored in `PubAgent` until applied or discarded.
#derive.golem_schema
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
/// Request payload for `POST /api/places/{id}/enrichment/apply`.
/// When `selected_fields` is `None`, all proposed fields are applied.
/// When `selected_fields` is `Some(fields)`, only those field keys are applied.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct ApplyEnrichmentRequest {
  selected_fields : Array[String]?
}

///|
/// Input for Quick-Add venue resolution by name (with optional city/country hint).
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct QuickAddRequest {
  query : String
  city_hint : String?
  country_hint : String?
}

///|
/// Pre-filled venue draft produced by `EnricherAgent` for review or one-click creation.
#derive.golem_schema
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
/// Lightweight pub summary stored in `TownAgent`.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct PubSummary {
  id : String
  name : String
  category : PlaceCategory
  status : PlaceStatus
  relevance_score : Int32
  untappd_checkin_count : Int32
  visit_count : Int32
  has_blog : Bool
  is_closed : Bool
}

///|
/// Lightweight town summary stored in `CountryAgent`.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct TownSummary {
  town_key : String
  name : String
  pub_count : Int32
  craft_beer_count : Int32
  rock_club_count : Int32
  pub_bar_count : Int32
}

///|
/// Lightweight country summary exposed by `CatalogAgent`.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct CountrySummary {
  country_key : String
  name : String
  pub_count : Int32
  town_count : Int32
}

///|
/// Public authentication mode metadata served by `GET /auth/config` so the SPA
/// knows whether to run OAuth2 PKCE, cookie redirect, or local `X-Test-Auth`.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct AuthClientConfig {
  auth_mode : String
  authorize_url : String?
  token_url : String?
}

///|
/// Authenticated caller session returned by `GET /api/auth/me`.
#derive.golem_schema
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
/// Durable user record stored inside `UserDirectoryAgent`.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct UserRecord {
  email : String
  name : String?
  picture : String?
  first_seen_at : String
  last_seen_at : String
  login_count : Int32
  banned : Bool
  banned_at : String?
  banned_by : String?
  ban_reason : String?
}

///|
/// Admin-facing user entry returned by `GET /api/admin/users` and ban/unban endpoints.
#derive.golem_schema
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
/// Internal result returned by `UserDirectoryAgent::record_and_check_user`.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct UserAccessCheck {
  allowed : Bool
  banned : Bool
  ban_reason : String?
  record : UserRecord
}

///|
/// Request payload for `POST /api/admin/users/ban`.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct BanUserRequest {
  email : String
  reason : String?
}

///|
/// Request payload for `POST /api/admin/users/unban`.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct UnbanUserRequest {
  email : String
}

///|
/// Result summary returned by batch import (`POST /api/import/catalog`).
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct ImportReport {
  imported : Int32
  updated : Int32
  merged_manually_edited : Int32
  skipped_tombstoned : Int32
  skipped_invalid : Int32
}

///|
/// Request payload for in-app Untappd CSV upload (`POST /api/sync/untappd-csv`).
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct UntappdCsvRequest {
  csv_text : String
}

///|
/// Request payload for manual Untappd RSS sync (`POST /api/sync/untappd-rss`).
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct UntappdRssRequest {
  rss_url : String?
}

///|
/// Request payload for configuring recurring Untappd RSS sync (`POST /api/sync/schedule`).
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct SyncScheduleRequest {
  rss_url : String?
  enabled : Bool
  interval_secs : Int32
}

///|
/// Observable status of `SyncAgent` (with RSS query key masked for security).
#derive.golem_schema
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
/// Non-secret sync schedule snapshot included in full catalog backups.
/// Intentionally omits the raw Untappd RSS `?key=` token so exported JSON backups
/// do not expose personal feed credentials.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct BackupSyncConfig {
  enabled : Bool
  interval_secs : Int32
  rss_url_masked : String?
}

///|
/// Full, versioned JSON backup of all durable Pubs catalog state:
/// active + ignored places, deletion tombstones, recoverable soft-deleted places,
/// manual ID sequence, and non-secret sync schedule settings.
#derive.golem_schema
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
/// Strategy for applying a JSON backup during restore.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) enum RestoreMode {
  ReplaceAll
  Merge
}

///|
/// Request payload for restoring a `BackupSnapshot` (`POST /api/admin/backup/restore`).
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct RestoreBackupRequest {
  backup : BackupSnapshot
  mode : RestoreMode
}

///|
/// Summary returned by `POST /api/admin/backup/restore`.
#derive.golem_schema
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
/// Structured domain error returned by HTTP/RPC endpoints.
/// Note: In Golem 1.6, `Result[T, ApiError]` serializes `Err(e)` as HTTP 500 with
/// JSON body `{"<Variant>": "<message>"}`. Frontend clients inspect the JSON
/// variant (`Forbidden`, `NotFound`, `Validation`, `Conflict`, `Upstream`) directly.
#derive.golem_schema
#derive(Debug, Eq, ToJson, FromJson)
pub(all) enum ApiError {
  Forbidden(String)
  NotFound(String)
  Validation(String)
  Conflict(String)
  Upstream(String)
}
