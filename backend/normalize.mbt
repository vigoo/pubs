///|
/// Validate finite WGS84 coordinates.
pub fn is_valid_coords(lat : Double, lng : Double) -> Bool {
  @core.is_valid_coords(lat, lng)
}

///|
/// Strictly allowlist `http://` and `https://` URLs with non-empty host.
pub fn safe_http_url(raw : String) -> String? {
  @core.safe_http_url(raw)
}

///|
/// Lowercase URL-safe slug key used to deterministically identify CountryAgent / TownAgent / manual PubAgent.
pub fn slug_key(raw : String) -> String {
  @core.slug_key(raw)
}

///|
/// Active venues are those visible in the public catalog and counted in `TownAgent`/`CountryAgent`.
pub fn is_active_place(p : Place) -> Bool {
  p.status != Deleted && p.status != Ignored
}

///|
pub fn place_country_name(p : Place) -> String {
  match p.country {
    Some(c) if !c.trim().is_empty() => c.trim().to_owned()
    _ => "Unknown Country"
  }
}

///|
pub fn place_town_name(p : Place) -> String {
  match p.city {
    Some(c) if !c.trim().is_empty() => c.trim().to_owned()
    _ => "Other / Unspecified"
  }
}

///|
pub fn place_country_key(p : Place) -> String {
  let s = slug_key(place_country_name(p))
  if s.is_empty() { "unknown" } else { s }
}

///|
pub fn place_town_key(p : Place) -> String {
  let s = slug_key(place_town_name(p))
  if s.is_empty() { "unspecified" } else { s }
}

///|
pub fn is_place_closed(p : Place) -> Bool {
  match p.business_status {
    Some(bs) if bs.trim().to_owned().to_upper() == "CLOSED_PERMANENTLY" => true
    _ => p.flags.contains("permanently_closed")
  }
}

///|
pub fn place_to_summary(p : Place) -> PubSummary {
  {
    id: p.id,
    name: p.name,
    category: p.category,
    status: p.status,
    relevance_score: p.relevance_score,
    untappd_checkin_count: p.untappd_checkin_count,
    visit_count: p.visit_count,
    has_blog: !p.exposure_mentions.is_empty(),
    is_closed: is_place_closed(p),
  }
}

///|
/// Derive all durable identity keys for a place so deletion tombstones reliably
/// block re-import across Google Place IDs, Untappd keys, Exposure IDs, and name+city+country.
pub fn identity_keys_for_place(p : Place) -> Array[String] {
  let keys : Array[String] = [p.id.trim().to_owned()]
  if p.google_place_id is Some(pid) && !pid.trim().is_empty() {
    let gk = "google:\{pid.trim().to_owned()}"
    if !keys.contains(gk) {
      keys.push(gk)
    }
  }
  for m in p.exposure_mentions {
    let mid = m.id.trim().to_owned()
    if !mid.is_empty() {
      let ek = "exposure:\{mid}"
      if !keys.contains(ek) {
        keys.push(ek)
      }
    }
  }
  let name_slug = slug_key(p.name)
  let city_slug = slug_key(p.city.unwrap_or(""))
  let country_slug = slug_key(@core.normalize_country(p.country.unwrap_or("")))
  if !name_slug.is_empty() && (!city_slug.is_empty() || !country_slug.is_empty()) {
    let nk = "name:\{name_slug}|\{city_slug}|\{country_slug}"
    if !keys.contains(nk) {
      keys.push(nk)
    }
  }
  keys
}

///|
/// Sanitize and validate an incoming `Place` record (from import or creation).
/// Drops unsafe URLs, validates coordinates, trims strings, and normalizes flags.
pub fn sanitize_place(raw : Place) -> Result[Place, ApiError] {
  let id = raw.id.trim().to_owned()
  let name = raw.name.trim().to_owned()
  if !@core.is_safe_place_id(id) {
    return Err(
      Validation(
        "Venue id must be non-empty and contain no whitespace, control chars, '/', '?', '#', or '%'",
      ),
    )
  }
  if name.is_empty() {
    return Err(Validation("Venue name cannot be empty"))
  }
  let clean_opt_str = fn(v : String?) -> String? {
    match v {
      Some(s) => {
        let t = s.trim().to_owned()
        if t.is_empty() { None } else { Some(t) }
      }
      None => None
    }
  }
  let clean_opt_url = fn(v : String?) -> String? {
    match v {
      Some(s) => safe_http_url(s)
      None => None
    }
  }
  let clean_location = match raw.location {
    Some(loc) =>
      if is_valid_coords(loc.lat, loc.lng) {
        Some(loc)
      } else {
        return Err(Validation("Invalid WGS84 coordinates for venue '\{name}'"))
      }
    None => None
  }
  let clean_photos : Array[String] = []
  for ph in raw.photos {
    if safe_http_url(ph) is Some(u) && !clean_photos.contains(u) {
      clean_photos.push(u)
    }
  }
  let clean_beers : Array[BeerCheckin] = []
  for b in raw.untappd_beers {
    clean_beers.push({
      ..b,
      checkin_id: b.checkin_id.trim().to_owned(),
      beer_name: b.beer_name.trim().to_owned(),
      brewery_name: b.brewery_name.trim().to_owned(),
      beer_type: b.beer_type.trim().to_owned(),
      abv: @core.finite_double_opt(b.abv),
      rating: @core.finite_double_opt(b.rating),
      created_at: b.created_at.trim().to_owned(),
      photo_url: clean_opt_url(b.photo_url),
      checkin_url: clean_opt_url(b.checkin_url),
    })
  }
  let clean_mentions : Array[ExposureMention] = []
  for m in raw.exposure_mentions {
    clean_mentions.push({
      ..m,
      id: m.id.trim().to_owned(),
      name: m.name.trim().to_owned(),
      city: m.city.trim().to_owned(),
      country: m.country.trim().to_owned(),
      story_slug: m.story_slug.trim().to_owned(),
      story_title: m.story_title.trim().to_owned(),
      story_url: safe_http_url(m.story_url).unwrap_or(""),
      published: m.published.trim().to_owned(),
      website: clean_opt_url(m.website),
      excerpt: m.excerpt.trim().to_owned(),
    })
  }
  let clean_bs = match clean_opt_str(raw.business_status) {
    Some(bs) => Some(bs.to_upper())
    None => None
  }
  let clean_gp_id = match clean_opt_str(raw.google_place_id) {
    Some(gid) if @core.is_safe_google_place_id(gid) => Some(gid)
    _ => None
  }
  Ok({
    ..raw,
    id,
    name,
    city: clean_opt_str(raw.city),
    country: clean_opt_str(raw.country),
    address: clean_opt_str(raw.address),
    location: clean_location,
    google_place_id: clean_gp_id,
    google_primary_type: clean_opt_str(raw.google_primary_type),
    google_types: @core.normalize_google_types(raw.google_types),
    website: clean_opt_url(raw.website),
    google_maps_uri: clean_opt_url(raw.google_maps_uri),
    business_status: clean_bs,
    visit_count: if raw.visit_count < 0 { 0 } else { raw.visit_count },
    total_duration_minutes: @core.nonneg_finite_double(
      raw.total_duration_minutes,
    ),
    untappd_checkin_count: if raw.untappd_checkin_count < 0 {
      0
    } else {
      raw.untappd_checkin_count
    },
    untappd_unique_beers: if raw.untappd_unique_beers < 0 {
      0
    } else {
      raw.untappd_unique_beers
    },
    untappd_avg_rating: @core.finite_double_opt(raw.untappd_avg_rating),
    photos: clean_photos,
    untappd_beers: clean_beers,
    exposure_mentions: clean_mentions,
    flags: @core.normalize_flags(raw.flags),
    notes: clean_opt_str(raw.notes),
  })
}

///|
/// Current UTC wall-clock timestamp formatted as `YYYY-MM-DDTHH:MM:SSZ` using WASI system clock.
pub fn now_utc_iso() -> String {
  @core.format_utc_iso_from_epoch_secs(@systemClock.now().seconds)
}

///|
/// Apply a `PlacePatch` cleanly to a `Place`, validating URLs, coordinates, and status transitions.
pub fn apply_place_patch(
  p : Place,
  patch : PlacePatch,
  mark_manual~ : Bool = true,
) -> Result[Place, ApiError] {
  if patch.status is Some(Deleted) {
    return Err(
      Validation("Use DELETE /api/places/{id} to remove a venue with a tombstone"),
    )
  }
  let next_name = match patch.name {
    Some(n) => {
      let t = n.trim().to_owned()
      if t.is_empty() {
        return Err(Validation("Venue name cannot be empty"))
      }
      t
    }
    None => p.name
  }
  let next_website = match patch.website {
    Keep => p.website
    Clear => None
    Set(raw) => {
      let t = raw.trim().to_owned()
      if t.is_empty() {
        None
      } else {
        match safe_http_url(t) {
          Some(u) => Some(u)
          None => return Err(Validation("Website must be a valid http(s) URL"))
        }
      }
    }
  }
  let next_location = match patch.location {
    Keep => p.location
    Clear => None
    Set(loc) =>
      if is_valid_coords(loc.lat, loc.lng) {
        Some(loc)
      } else {
        return Err(Validation("Invalid WGS84 coordinates"))
      }
  }
  let apply_str_patch = fn(cur : String?, sp : StringPatch) -> String? {
    match sp {
      Keep => cur
      Clear => None
      Set(s) => {
        let t = s.trim().to_owned()
        if t.is_empty() { None } else { Some(t) }
      }
    }
  }
  let next_bs = match apply_str_patch(p.business_status, patch.business_status) {
    Some(bs) => Some(bs.to_upper())
    None => None
  }
  let next_flags = match patch.flags {
    Some(fl) => @core.normalize_flags(fl)
    None => p.flags
  }
  Ok({
    ..p,
    name: next_name,
    category: patch.category.unwrap_or(p.category),
    status: patch.status.unwrap_or(p.status),
    city: apply_str_patch(p.city, patch.city),
    country: apply_str_patch(p.country, patch.country),
    address: apply_str_patch(p.address, patch.address),
    location: next_location,
    website: next_website,
    business_status: next_bs,
    flags: next_flags,
    notes: apply_str_patch(p.notes, patch.notes),
    manually_edited: if mark_manual { true } else { p.manually_edited },
  })
}
