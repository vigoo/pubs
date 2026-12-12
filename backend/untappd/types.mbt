///|
/// Shared types and venue accumulation helpers for Untappd CSV & RSS parsers.

///|
#derive(Debug, Eq)
pub(all) struct ParsedBeerCheckin {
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
#derive(Debug, Eq)
pub(all) struct ParsedUntappdVenue {
  id : String
  name : String
  city : String?
  country : String?
  lat : Double?
  lng : Double?
  checkins : Array[ParsedBeerCheckin]
  unique_beers : Int
  avg_rating : Double?
  first_seen : String?
  last_seen : String?
  photos : Array[String]
}

///|
priv struct VenueAccum {
  id : String
  name : String
  city : String?
  country : String?
  mut lat : Double?
  mut lng : Double?
  checkins : Array[ParsedBeerCheckin]
  unique_beers : Map[String, Bool]
  photos : Array[String]
  mut rating_sum : Double
  mut rating_count : Int
  mut first_seen : String?
  mut last_seen : String?
}

///|
fn is_home_untappd_venue(name : String) -> Bool {
  let lower = name.trim().to_owned().to_lower()
  lower.is_empty() || lower == "untappd at home" || lower == "home"
}

///|
fn untappd_venue_id(name : String, city : String, country : String) -> String {
  let ns = @domain.slug_key(name)
  let cs = @domain.slug_key(city)
  let cos = @domain.slug_key(country)
  let base = if ns.is_empty() { "venue" } else { ns }
  if cs.is_empty() && cos.is_empty() {
    "untappd:\{base}"
  } else {
    "untappd:\{base}-\{cs}-\{cos}"
  }
}
