///|
/// Pure Google Places API (New) model mapping, status normalization, and category inference.

///|
#derive(Debug, Eq)
pub(all) struct GooglePlaceCandidate {
  google_place_id : String?
  name : String?
  city : String?
  country : String?
  address : String?
  location_lat : Double?
  location_lng : Double?
  website : String?
  google_maps_uri : String?
  primary_type : String?
  types : Array[String]
  business_status : String?
}

///|
pub fn GooglePlaceCandidate::is_empty(self : GooglePlaceCandidate) -> Bool {
  self.google_place_id is None &&
  self.name is None &&
  self.city is None &&
  self.country is None &&
  self.address is None &&
  self.location_lat is None &&
  self.location_lng is None &&
  self.website is None &&
  self.google_maps_uri is None &&
  self.primary_type is None &&
  self.types.is_empty() &&
  self.business_status is None
}

///|
fn non_empty_trimmed_opt(opt : String?) -> String? {
  match opt {
    Some(s) => {
      let t = s.trim().to_owned()
      if t.is_empty() { None } else { Some(t) }
    }
    None => None
  }
}

///|
/// Normalize and strictly allowlist Google-style `business_status` values.
pub fn normalize_business_status(raw : String) -> String? {
  let norm = raw
    .trim()
    .to_owned()
    .to_upper()
    .replace_all(old=" ", new="_")
    .replace_all(old="-", new="_")
  match norm {
    "OPERATIONAL" | "OPEN" | "ACTIVE" => Some("OPERATIONAL")
    "CLOSED_TEMPORARILY" | "TEMPORARILY_CLOSED" => Some("CLOSED_TEMPORARILY")
    "CLOSED_PERMANENTLY" | "PERMANENTLY_CLOSED" | "CLOSED" =>
      Some("CLOSED_PERMANENTLY")
    _ => None
  }
}

///|
/// Convert an OpenAPI-decoded `@gpModel.Place` into our normalized `GooglePlaceCandidate`,
/// validating `google_place_id` (`is_safe_google_place_id`), normalizing `types`
/// (`normalize_google_types`), sanitizing URLs/business_status, and resolving `city`
/// by explicit component priority (`locality` > `postal_town` > `sublocality_level_1`
/// > `administrative_area_level_2`) independent of array order.
pub fn google_place_model_to_candidate(
  p : @gpModel.Place,
) -> GooglePlaceCandidate {
  let name = match p.display_name {
    Some(dn) => non_empty_trimmed_opt(dn.text)
    None => None
  }
  let (lat, lng) = match p.location {
    Some(loc) =>
      match (loc.latitude, loc.longitude) {
        (Some(la), Some(lo)) if @domain.is_valid_coords(la, lo) =>
          (Some(la), Some(lo))
        _ => (None, None)
      }
    None => (None, None)
  }
  let mut locality : String? = None
  let mut postal_town : String? = None
  let mut sublocality : String? = None
  let mut admin2 : String? = None
  let mut country : String? = None
  for comp in p.address_components.unwrap_or([]) {
    let ctypes = comp.types.unwrap_or([])
    let long_text = non_empty_trimmed_opt(comp.long_text)
    if locality is None && ctypes.contains("locality") {
      locality = long_text
    }
    if postal_town is None && ctypes.contains("postal_town") {
      postal_town = long_text
    }
    if sublocality is None && ctypes.contains("sublocality_level_1") {
      sublocality = long_text
    }
    if admin2 is None && ctypes.contains("administrative_area_level_2") {
      admin2 = long_text
    }
    if country is None && ctypes.contains("country") {
      country = long_text
    }
  }
  let city = match (locality, postal_town, sublocality, admin2) {
    (Some(c), _, _, _) => Some(c)
    (None, Some(c), _, _) => Some(c)
    (None, None, Some(c), _) => Some(c)
    (None, None, None, Some(c)) => Some(c)
    (None, None, None, None) => None
  }
  let website = match non_empty_trimmed_opt(p.website_uri) {
    Some(w) => @domain.safe_http_url(w)
    None => None
  }
  let google_maps_uri = match non_empty_trimmed_opt(p.google_maps_uri) {
    Some(u) => @domain.safe_http_url(u)
    None => None
  }
  let business_status = match non_empty_trimmed_opt(p.business_status) {
    Some(bs) => normalize_business_status(bs)
    None => None
  }
  let clean_gp_id = match non_empty_trimmed_opt(p.id) {
    Some(gid) if @domain.is_safe_google_place_id(gid) => Some(gid)
    _ => None
  }
  {
    google_place_id: clean_gp_id,
    name,
    city,
    country,
    address: non_empty_trimmed_opt(p.formatted_address),
    location_lat: lat,
    location_lng: lng,
    website,
    google_maps_uri,
    primary_type: non_empty_trimmed_opt(p.primary_type),
    types: @domain.normalize_google_types(p.types.unwrap_or([])),
    business_status,
  }
}

///|
/// Infer a catalog category wire string (`"craft_beer"`, `"rock_club"`, `"pub_bar"`,
/// or `"other"`) from Google Places types when an LLM did not specify one.
pub fn infer_category_wire_from_google(gp : GooglePlaceCandidate) -> String {
  let all : Array[String] = []
  if gp.primary_type is Some(pt) {
    all.push(pt.to_lower())
  }
  for t in gp.types {
    all.push(t.to_lower())
  }
  let name_lower = gp.name.unwrap_or("").to_lower()
  if all.contains("brewery") ||
    all.contains("brewpub") ||
    name_lower.contains("craft beer") ||
    name_lower.contains("brew") ||
    name_lower.contains("taproom") {
    return "craft_beer"
  }
  if all.contains("live_music_venue") ||
    all.contains("concert_hall") ||
    all.contains("night_club") ||
    name_lower.contains("rock") ||
    name_lower.contains("metal") {
    return "rock_club"
  }
  if all.contains("pub") ||
    all.contains("bar") ||
    all.contains("beer_garden") ||
    all.contains("beer_hall") {
    return "pub_bar"
  }
  "other"
}
