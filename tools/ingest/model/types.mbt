///|
/// Geographic coordinates in WGS84 decimal degrees.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct GeoPoint {
  lat : Double
  lng : Double
}

///|
/// A single Google Maps Timeline visit interval.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct TimelineVisit {
  start_time : String
  end_time : String
  duration_minutes : Double
  probability : Double
  semantic_type : String
  hierarchy_level : Int32
}

///|
/// Aggregated Google Maps Timeline visits for one Google Place ID.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct TimelinePlace {
  place_id : String
  location : GeoPoint
  visits : Array[TimelineVisit]
  visit_count : Int32
  total_duration_minutes : Double
  max_duration_minutes : Double
  first_visit : String
  last_visit : String
  semantic_types : Array[String]
}

///|
/// Automatically detected trip block from Timeline `timelineMemory`.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct TimelineTrip {
  start_time : String
  end_time : String
  distance_km : Double
  destination_ids : Array[String]
}

///|
/// Parsed Google Maps Timeline export dataset.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct TimelineDataset {
  places : Array[TimelinePlace]
  trips : Array[TimelineTrip]
  total_visits : Int32
  skipped_home_work_places : Int32
  skipped_home_work_visits : Int32
}

///|
/// A single Untappd beer check-in record.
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
/// Aggregated Untappd check-ins for a single physical venue.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct UntappdVenue {
  key : String
  name : String
  city : String
  state : String
  country_raw : String
  country : String
  location : GeoPoint?
  checkin_count : Int32
  unique_beers : Int32
  avg_rating : Double?
  first_checkin : String
  last_checkin : String
  checkins : Array[BeerCheckin]
  photos : Array[String]
  is_generic_town : Bool
}

///|
/// Parsed Untappd CSV check-in dataset.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct UntappdDataset {
  venues : Array[UntappdVenue]
  total_checkins : Int32
  skipped_no_venue : Int32
  skipped_home : Int32
}

///|
/// Travelogue story metadata from Exposure (`vigoo.exposure.co`).
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct ExposureStory {
  slug : String
  title : String
  url : String
  published : String
  cover_image : String?
}

///|
/// A named or unnamed venue mention extracted from an Exposure travel story.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct ExposureMention {
  id : String
  name : String
  named : Bool
  category : String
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
/// Curated Exposure blog mentions dataset.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct ExposureDataset {
  source : String
  scanned_at : String
  total_stories : Int32
  stories : Array[ExposureStory]
  mentions : Array[ExposureMention]
}

///|
/// Cached Google Places API (New) Place Details response.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct CachedPlace {
  place_id : String
  display_name : String
  primary_type : String?
  types : Array[String]
  formatted_address : String?
  city : String?
  country : String?
  country_code : String?
  location : GeoPoint?
  google_maps_uri : String?
  website_uri : String?
  business_status : String?
  fetched_at : String
}

///|
/// Unified catalog/triage candidate merged across Timeline, Untappd, and Exposure.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct PlaceCandidate {
  id : String
  status : String
  name : String
  category : String
  relevance_score : Int32
  sources : Array[String]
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
  timeline_visits : Array[TimelineVisit]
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
/// Summary statistics for a generated merged database.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct DatabaseStats {
  total_candidates : Int32
  craft_beer_count : Int32
  rock_club_count : Int32
  pub_bar_count : Int32
  other_count : Int32
  from_timeline : Int32
  from_untappd : Int32
  from_exposure : Int32
  merged_timeline_untappd : Int32
  matched_exposure_named : Int32
  resolved_google_places : Int32
  unresolved_google_places : Int32
  total_timeline_visits : Int32
  total_untappd_checkins : Int32
  total_trips : Int32
}

///|
/// Top-level persisted catalog & candidate inbox database.
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct Database {
  schema_version : Int32
  stats : DatabaseStats
  candidates : Array[PlaceCandidate]
  unmatched_exposure_mentions : Array[ExposureMention]
  trips : Array[TimelineTrip]
  stories : Array[ExposureStory]
}
