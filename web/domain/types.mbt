///|
/// WGS84 geographic coordinates.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct GeoPoint {
  lat : Double
  lng : Double
}

///|
/// High-level workspace mode (extensible for TriageInbox and AddPlace workflows).
#derive(Debug, Eq)
pub(all) enum WorkspaceMode {
  Browse
  TriageInbox
}

///|
/// Map interaction mode (extensible for picking coordinates when adding/editing a venue).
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
/// Typed venue category (forward-compatible with unknown backend variants).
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
    "craft_beer" => CraftBeer
    "rock_club" => RockClub
    "pub_bar" => PubBar
    other => Other(other.to_owned())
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
  Json::string(self.to_wire())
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
/// Triage/curation status of a catalog place (used by future inbox & editing workflows).
#derive(Debug, Eq)
pub(all) enum PlaceStatus {
  Inbox
  Included
  Ignored
  Other(String)
}

///|
pub fn PlaceStatus::from_wire(s : String) -> PlaceStatus {
  match s.trim().to_lower() {
    "inbox" => Inbox
    "included" => Included
    "ignored" => Ignored
    other => Other(other.to_owned())
  }
}

///|
pub fn PlaceStatus::to_wire(self : PlaceStatus) -> String {
  match self {
    Inbox => "inbox"
    Included => "included"
    Ignored => "ignored"
    Other(s) => s
  }
}

///|
pub impl ToJson for PlaceStatus with fn to_json(self : PlaceStatus) -> Json {
  Json::string(self.to_wire())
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
  Json::string(self.to_wire())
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
/// Primary place record shared between static catalog and future Golem backend API.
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
}

///|
/// Three-state patch field distinguishing "leave unchanged" from "explicitly clear to null".
#derive(Debug, Eq, ToJson, FromJson)
pub(all) enum PatchField[T] {
  Keep
  Set(T)
  Clear
}

///|
/// Partial update DTO for future non-readonly `PATCH /places/:id` Golem backend calls.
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
/// Input DTO for future manual `POST /places` creation.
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
/// Reviewable proposal returned by a future Golem agentic enrichment worker.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct EnrichmentProposal {
  job_id : String
  summary : String
  patch : PlacePatch
  sources_consulted : Array[String]
}

///|
/// Typed repository error distinguishing auth expiry, version conflicts, and network failures.
#derive(Debug, Eq)
pub(all) enum RepoError {
  Unauthorized
  Conflict(String)
  NotFound
  Network(String)
  Decode(String)
}

///|
pub fn RepoError::message(self : RepoError) -> String {
  match self {
    Unauthorized => "Sign-in required to perform this action."
    Conflict(msg) => "Conflict: \{msg}"
    NotFound => "The requested place was not found."
    Network(msg) => "Network error: \{msg}"
    Decode(msg) => "Catalog data error: \{msg}"
  }
}

///|
/// Feature capabilities advertised by the active `CatalogRepository`
/// (readonly static bundle vs authenticated Golem 1.6.4 backend).
#derive(Debug, Eq)
pub(all) struct RepoCapabilities {
  can_create : Bool
  can_edit : Bool
  can_triage : Bool
  can_enrich : Bool
}

///|
pub fn RepoCapabilities::read_only() -> RepoCapabilities {
  { can_create: false, can_edit: false, can_triage: false, can_enrich: false, }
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
/// Per-place async write/enrichment lifecycle for future non-readonly mode.
#derive(Debug, Eq)
pub(all) enum MutationState {
  Idle
  Saving
  Enriching(String)
  ProposalReady(EnrichmentProposal)
  Error(RepoError)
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
/// Revisions are allocated centrally so repository loads and optimistic local edits never collide.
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
/// Incrementally insert or update a single place (for optimistic edits / backend mutations)
/// without re-normalizing or re-indexing untouched places.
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
/// Decode a JSON array of `Place` records into a `CatalogSnapshot`.
pub fn decode_catalog_json(raw : String) -> Result[CatalogSnapshot, RepoError] {
  let parsed = @json.parse(raw) catch {
    err => return Err(Decode("Failed to parse catalog JSON: \{err}"))
  }
  let places : Array[Place] = @json.from_json(parsed) catch {
    err => return Err(Decode("Failed to decode catalog JSON: \{err}"))
  }
  Ok(CatalogSnapshot::from_places(places))
}
