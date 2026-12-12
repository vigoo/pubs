///|
priv struct VenueAccum {
  key : String
  name : String
  city : String
  state : String
  country_raw : String
  country : String
  mut location : @model.GeoPoint?
  checkins : Array[@model.BeerCheckin]
  unique_beer_keys : Map[String, Bool]
  photo_set : Map[String, Bool]
  mut rating_sum : Double
  mut rating_count : Int32
  mut first_checkin : String
  mut last_checkin : String
}

///|
let venue_word_indicators : Array[String] = [
  "pub", "bar", "brewery", "brewhouse", "brewpub", "taproom", "taphouse", "cafe",
  "caffe", "coffee", "club", "lounge", "tavern", "taberna", "inn", "hotel", "hostel",
  "restaurant", "bistro", "kitchen", "grill", "pizza", "pizzeria", "beer", "craft",
  "hops", "kocsma", "sorozo", "sorfozde", "sorhaz", "sormuvhaz", "brauhaus", "brauerei",
  "pivovar", "biergarten", "birrificio", "cerveceria", "saloon", "tap", "cantina",
  "hall", "house", "cellar", "garden", "market", "store", "shop", "distillery", "winery",
]

///|
fn parse_finite_double(raw : String) -> Double? {
  let trimmed = raw.trim()
  if trimmed.is_empty() {
    return None
  }
  let v : Double = @string.from_str(trimmed) catch { _ => return None }
  if @geo.is_finite(v) {
    Some(v)
  } else {
    None
  }
}

///|
fn non_empty_opt(raw : String) -> String? {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    None
  } else {
    Some(trimmed)
  }
}

///|
fn is_home_venue(name : String) -> Bool {
  let lower = @geo.normalize_name(name)
  lower == "untappd at home" || lower == "home"
}

///|
fn looks_like_generic_town(name : String, city : String) -> Bool {
  let n_norm = @geo.normalize_name(name)
  let c_norm = @geo.normalize_name(city)
  if !c_norm.is_empty() && n_norm == c_norm {
    return true
  }
  if !city.is_empty() {
    return false
  }
  // Blank city: only flag as a generic town if the name does NOT contain real venue words
  for part in n_norm.split(" ") {
    let tok = part.to_owned()
    if venue_word_indicators.contains(tok) {
      return false
    }
  }
  for
    stem in ["sorozo", "sorfozde", "brewery", "brewhouse", "taproom", "kocsma"] {
    if n_norm.contains(stem) {
      return false
    }
  }
  true
}

///|
/// Errors raised when parsing a malformed or wrong-format Untappd CSV export.
#derive(Debug, Eq)
pub(all) suberror UntappdError {
  MissingRequiredHeaders(String)
  MalformedCsv(String)
}

///|
/// Parse an Untappd GDPR / Insider CSV export and group check-ins by venue.
/// Raises `UntappdError::MalformedCsv` on invalid CSV syntax or
/// `UntappdError::MissingRequiredHeaders` if required Untappd columns are absent.
pub fn parse_untappd(
  csv_text : String,
) -> @model.UntappdDataset raise UntappdError {
  let rows = @csv.parse_rows(csv_text) catch {
    @csv.CsvError::ParseError(msg) => raise UntappdError::MalformedCsv(msg)
  }
  if rows.is_empty() {
    return {
      venues: [],
      total_checkins: 0,
      skipped_no_venue: 0,
      skipped_home: 0,
    }
  }
  let headers = rows[0].map(h => h.trim().to_owned())
  let missing : Array[String] = []
  for req in ["venue_name", "beer_name", "created_at"] {
    if !headers.contains(req) {
      missing.push(req)
    }
  }
  if !missing.is_empty() {
    let cols = missing.join(", ")
    raise UntappdError::MissingRequiredHeaders(
      "Untappd CSV is missing required column(s): \{cols}",
    )
  }
  let records : Array[Map[String, String]] = []
  for r in 1..<rows.length() {
    let row = rows[r]
    let rec : Map[String, String] = Map([])
    for c in 0..<headers.length() {
      let val = if c < row.length() { row[c] } else { "" }
      rec[headers[c]] = val
    }
    records.push(rec)
  }
  let accums : Map[String, VenueAccum] = Map([])
  let seen_checkins : Map[String, Bool] = Map([])
  let mut skipped_no_venue = 0
  let mut skipped_home = 0
  let mut valid_total = 0
  for rec in records {
    let checkin_id = rec.get("checkin_id").unwrap_or("").trim().to_owned()
    if !checkin_id.is_empty() {
      if seen_checkins.contains(checkin_id) {
        continue
      }
      seen_checkins[checkin_id] = true
    }
    valid_total += 1
    let vname = rec.get("venue_name").unwrap_or("").trim().to_owned()
    if vname.is_empty() {
      skipped_no_venue += 1
      continue
    }
    if is_home_venue(vname) {
      skipped_home += 1
      continue
    }
    let vcity = rec.get("venue_city").unwrap_or("").trim().to_owned()
    let vstate = rec.get("venue_state").unwrap_or("").trim().to_owned()
    let vcountry_raw = rec.get("venue_country").unwrap_or("").trim().to_owned()
    let vcountry = @geo.normalize_country(vcountry_raw)
    let loc : @model.GeoPoint? = match
      (
        parse_finite_double(rec.get("venue_lat").unwrap_or("")),
        parse_finite_double(rec.get("venue_lng").unwrap_or("")),
      ) {
      (Some(lat), Some(lng)) if @geo.is_valid_coords(lat, lng) &&
        !(lat == 0.0 && lng == 0.0) => Some({ lat, lng, })
      _ => None
    }
    let beer_name = rec.get("beer_name").unwrap_or("").trim().to_owned()
    let brewery_name = rec.get("brewery_name").unwrap_or("").trim().to_owned()
    let beer_type = rec.get("beer_type").unwrap_or("").trim().to_owned()
    let abv = parse_finite_double(rec.get("beer_abv").unwrap_or(""))
    let rating_raw = parse_finite_double(rec.get("rating_score").unwrap_or(""))
    let rating = match rating_raw {
      Some(r) if r > 0.0 && r <= 5.0 => Some(r)
      _ => None
    }
    let serving_type = non_empty_opt(rec.get("serving_type").unwrap_or(""))
    let created_at = rec.get("created_at").unwrap_or("").trim().to_owned()
    let checkin_url = non_empty_opt(rec.get("checkin_url").unwrap_or(""))
    let photo_url = non_empty_opt(rec.get("photo_url").unwrap_or(""))
    let checkin : @model.BeerCheckin = {
      checkin_id,
      beer_name,
      brewery_name,
      beer_type,
      abv,
      rating,
      serving_type,
      created_at,
      checkin_url,
      photo_url,
    }
    let norm_vname = @geo.normalize_name(vname)
    let key_name = if norm_vname.is_empty() {
      vname.to_lower()
    } else {
      norm_vname
    }
    let key = "\{key_name}|\{@geo.normalize_name(vcity)}|\{@geo.normalize_name(vcountry)}"
    let beer_key = "\{@geo.normalize_name(brewery_name)}::\{@geo.normalize_name(beer_name)}"
    match accums.get(key) {
      Some(acc) => {
        acc.checkins.push(checkin)
        if acc.location is None && loc is Some(_) {
          acc.location = loc
        }
        acc.unique_beer_keys[beer_key] = true
        if photo_url is Some(p) {
          acc.photo_set[p] = true
        }
        if rating is Some(r) {
          acc.rating_sum += r
          acc.rating_count += 1
        }
        if !created_at.is_empty() {
          acc.first_checkin = @timeutil.min_timestamp(
            acc.first_checkin,
            created_at,
          )
          acc.last_checkin = @timeutil.max_timestamp(
            acc.last_checkin,
            created_at,
          )
        }
      }
      None => {
        let unique_beer_keys : Map[String, Bool] = Map([])
        unique_beer_keys[beer_key] = true
        let photo_set : Map[String, Bool] = Map([])
        if photo_url is Some(p) {
          photo_set[p] = true
        }
        let (rating_sum, rating_count) = match rating {
          Some(r) => (r, 1)
          None => (0.0, 0)
        }
        accums[key] = {
          key,
          name: vname,
          city: vcity,
          state: vstate,
          country_raw: vcountry_raw,
          country: vcountry,
          location: loc,
          checkins: [checkin],
          unique_beer_keys,
          photo_set,
          rating_sum,
          rating_count,
          first_checkin: created_at,
          last_checkin: created_at,
        }
      }
    }
  }
  let venues : Array[@model.UntappdVenue] = []
  for _, acc in accums {
    acc.checkins.sort_by((a, b) => {
      let c = @timeutil.compare_timestamps(a.created_at, b.created_at)
      if c != 0 {
        c
      } else {
        a.checkin_id.compare(b.checkin_id)
      }
    })
    let photos : Array[String] = []
    for p, _ in acc.photo_set {
      photos.push(p)
    }
    photos.sort()
    let avg_rating = if acc.rating_count > 0 {
      Some(acc.rating_sum / acc.rating_count.to_double())
    } else {
      None
    }
    venues.push({
      key: acc.key,
      name: acc.name,
      city: acc.city,
      state: acc.state,
      country_raw: acc.country_raw,
      country: acc.country,
      location: acc.location,
      checkin_count: acc.checkins.length(),
      unique_beers: acc.unique_beer_keys.length(),
      avg_rating,
      first_checkin: acc.first_checkin,
      last_checkin: acc.last_checkin,
      checkins: acc.checkins,
      photos,
      is_generic_town: looks_like_generic_town(acc.name, acc.city),
    })
  }
  venues.sort_by((a, b) => a.key.compare(b.key))
  { venues, total_checkins: valid_total, skipped_no_venue, skipped_home, }
}
