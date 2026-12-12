///|
/// Validate finite WGS84 coordinates.
pub fn is_valid_coords(lat : Double, lng : Double) -> Bool {
  @domain.is_valid_coords(lat, lng)
}

///|
/// Strictly allowlist `http://` and `https://` URLs with non-empty host.
pub fn safe_http_url(raw : String) -> String? {
  @domain.safe_http_url(raw)
}

///|
/// Lowercase URL-safe slug key used to deterministically identify CountryAgent / TownAgent / manual PubAgent.
pub fn slug_key(raw : String) -> String {
  @domain.slug_key(raw)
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
  @domain.CountryKey::from_name(place_country_name(p)).as_str()
}

///|
pub fn place_town_key(p : Place) -> String {
  @domain.TownKey::from_name(place_town_name(p)).as_str()
}

///|
pub fn place_country_key_typed(p : Place) -> @domain.CountryKey {
  @domain.CountryKey::from_name(place_country_name(p))
}

///|
pub fn place_town_key_typed(p : Place) -> @domain.TownKey {
  @domain.TownKey::from_name(place_town_name(p))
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
  let country_slug = slug_key(@domain.normalize_country(p.country.unwrap_or("")))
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
  let id = match @domain.PlaceId::parse(raw.id) {
    Ok(pid) => pid.as_str()
    Err(msg) => return Err(Validation(msg))
  }
  let name = raw.name.trim().to_owned()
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
  if name.length() > 300 {
    return Err(Validation("Venue name exceeds 300 characters"))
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
  let clean_opt_bounded = fn(s : String?, max_len : Int) -> String? {
    match clean_opt_str(s) {
      Some(v) => Some(@domain.truncate_chars(v, max_len))
      None => None
    }
  }
  let clean_rating = fn(v : Double?) -> Double? {
    match @domain.finite_double_opt(v) {
      Some(r) if r > 0.0 && r <= 5.0 => Some(r)
      _ => None
    }
  }
  let clean_abv = fn(v : Double?) -> Double? {
    match @domain.finite_double_opt(v) {
      Some(a) if a >= 0.0 && a <= 100.0 => Some(a)
      _ => None
    }
  }
  let clean_sources : Array[PlaceSource] = []
  let seen_sources : Map[String, Bool] = Map([])
  for src in raw.sources {
    if clean_sources.length() >= 8 {
      break
    }
    let key = repr(src)
    if !seen_sources.contains(key) {
      seen_sources[key] = true
      clean_sources.push(src)
    }
  }
  let clean_photos : Array[String] = []
  let seen_photos : Map[String, Bool] = Map([])
  for ph in raw.photos {
    if clean_photos.length() >= 32 {
      break
    }
    if safe_http_url(ph) is Some(u) && !seen_photos.contains(u) {
      seen_photos[u] = true
      clean_photos.push(u)
    }
  }
  let clean_beers : Array[BeerCheckin] = []
  for b in raw.untappd_beers {
    if clean_beers.length() >= 2000 {
      break
    }
    clean_beers.push({
      checkin_id: @domain.truncate_chars(b.checkin_id.trim().to_owned(), 128),
      beer_name: @domain.truncate_chars(b.beer_name.trim().to_owned(), 256),
      brewery_name: @domain.truncate_chars(b.brewery_name.trim().to_owned(), 256),
      beer_type: @domain.truncate_chars(b.beer_type.trim().to_owned(), 160),
      abv: clean_abv(b.abv),
      rating: clean_rating(b.rating),
      serving_type: clean_opt_bounded(b.serving_type, 80),
      created_at: @domain.truncate_chars(b.created_at.trim().to_owned(), 64),
      photo_url: clean_opt_url(b.photo_url),
      checkin_url: clean_opt_url(b.checkin_url),
    })
  }
  let clean_mentions : Array[ExposureMention] = []
  for m in raw.exposure_mentions {
    if clean_mentions.length() >= 100 {
      break
    }
    clean_mentions.push({
      ..m,
      id: @domain.truncate_chars(m.id.trim().to_owned(), 128),
      name: @domain.truncate_chars(m.name.trim().to_owned(), 256),
      city: @domain.truncate_chars(m.city.trim().to_owned(), 150),
      country: @domain.truncate_chars(m.country.trim().to_owned(), 150),
      story_slug: @domain.truncate_chars(m.story_slug.trim().to_owned(), 200),
      story_title: @domain.truncate_chars(m.story_title.trim().to_owned(), 300),
      story_url: safe_http_url(m.story_url).unwrap_or(""),
      published: @domain.truncate_chars(m.published.trim().to_owned(), 64),
      website: clean_opt_url(m.website),
      excerpt: @domain.truncate_chars(m.excerpt.trim().to_owned(), 4000),
    })
  }
  let clean_bs = match clean_opt_bounded(raw.business_status, 64) {
    Some(bs) => Some(bs.to_upper())
    None => None
  }
  let clean_gp_id = match clean_opt_str(raw.google_place_id) {
    Some(gid) if @domain.is_safe_google_place_id(gid) => Some(gid)
    _ => None
  }
  Ok({
    ..raw,
    id,
    name,
    sources: clean_sources,
    city: clean_opt_bounded(raw.city, 150),
    country: clean_opt_bounded(raw.country, 150),
    address: clean_opt_bounded(raw.address, 500),
    location: clean_location,
    google_place_id: clean_gp_id,
    google_primary_type: clean_opt_bounded(raw.google_primary_type, 100),
    google_types: @domain.normalize_google_types(raw.google_types),
    website: clean_opt_url(raw.website),
    google_maps_uri: clean_opt_url(raw.google_maps_uri),
    business_status: clean_bs,
    visit_count: if raw.visit_count < 0 { 0 } else { raw.visit_count },
    first_seen: clean_opt_bounded(raw.first_seen, 64),
    last_seen: clean_opt_bounded(raw.last_seen, 64),
    total_duration_minutes: @domain.nonneg_finite_double(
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
    untappd_avg_rating: clean_rating(raw.untappd_avg_rating),
    photos: clean_photos,
    untappd_beers: clean_beers,
    exposure_mentions: clean_mentions,
    flags: @domain.normalize_flags(raw.flags),
    notes: clean_opt_bounded(raw.notes, 10000),
  })
}

///|
/// Current UTC wall-clock timestamp formatted as `YYYY-MM-DDTHH:MM:SSZ` using WASI system clock.
pub fn now_utc_iso() -> String {
  @domain.format_utc_iso_from_epoch_secs(@systemClock.now().seconds)
}

///|
/// Return the first `Some` value among two optional values.
pub fn[T] first_some(a : T?, b : T?) -> T? {
  match a {
    Some(_) => a
    None => b
  }
}

///|
/// Return the lexicographically earlier optional timestamp (for `first_seen`).
pub fn min_opt_str(a : String?, b : String?) -> String? {
  match (a, b) {
    (Some(x), Some(y)) => if y < x { Some(y) } else { Some(x) }
    (None, Some(y)) => Some(y)
    (x, None) => x
  }
}

///|
/// Return the lexicographically later optional timestamp (for `last_seen`).
pub fn max_opt_str(a : String?, b : String?) -> String? {
  match (a, b) {
    (Some(x), Some(y)) => if y > x { Some(y) } else { Some(x) }
    (None, Some(y)) => Some(y)
    (x, None) => x
  }
}

///|
pub fn checkin_dedup_key(b : BeerCheckin) -> String {
  if !b.checkin_id.is_empty() {
    b.checkin_id
  } else {
    "\{b.beer_name.to_lower()}|\{b.brewery_name.to_lower()}|\{b.created_at}"
  }
}

///|
pub(all) struct BeerMergeResult {
  beers : Array[BeerCheckin]
  added : Int
  unique_beers : Int
  avg_rating : Double?
}

///|
/// Merge incoming Untappd `BeerCheckin`s onto an existing list with deduplication,
/// enforcing `max_beers` before counting `added`, and computing monotonic unique-beer
/// count and average rating over the stored capped list.
pub fn merge_beer_checkins(
  existing : Array[BeerCheckin],
  incoming : Array[BeerCheckin],
  existing_unique : Int,
  incoming_unique : Int,
  existing_avg : Double?,
  incoming_avg : Double?,
  max_beers~ : Int = 2000,
) -> BeerMergeResult {
  let merged : Array[BeerCheckin] = []
  let seen : Map[String, Bool] = Map([])
  for b in existing {
    if merged.length() >= max_beers {
      break
    }
    seen[checkin_dedup_key(b)] = true
    merged.push(b)
  }
  let mut added = 0
  for b in incoming {
    if merged.length() >= max_beers {
      break
    }
    let dk = checkin_dedup_key(b)
    if !seen.contains(dk) {
      seen[dk] = true
      merged.push(b)
      added += 1
    }
  }
  let unique_keys : Map[String, Bool] = Map([])
  let mut rating_sum = 0.0
  let mut rating_count = 0
  for b in merged {
    if !b.beer_name.is_empty() {
      unique_keys["\{b.beer_name.to_lower()}|\{b.brewery_name.to_lower()}"] = true
    }
    if b.rating is Some(r) && !r.is_nan() && !r.is_inf() && r > 0.0 && r <= 5.0 {
      rating_sum += r
      rating_count += 1
    }
  }
  let mut next_unique = unique_keys.length()
  if existing_unique > next_unique {
    next_unique = existing_unique
  }
  if incoming_unique > next_unique {
    next_unique = incoming_unique
  }
  let avg_rating = if rating_count > 0 {
    Some(rating_sum / rating_count.to_double())
  } else {
    first_some(existing_avg, incoming_avg)
  }
  { beers: merged, added, unique_beers: next_unique, avg_rating }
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
      if t.length() > 300 {
        return Err(Validation("Venue name exceeds 300 characters"))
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
  let apply_str_patch = fn(
    cur : String?,
    sp : StringPatch,
    max_len : Int,
  ) -> String? {
    match sp {
      Keep => cur
      Clear => None
      Set(s) => {
        let t = @domain.trim_truncate(s, max_len)
        if t.is_empty() { None } else { Some(t) }
      }
    }
  }
  let next_bs = match
    apply_str_patch(p.business_status, patch.business_status, 64) {
    Some(bs) => Some(bs.to_upper())
    None => None
  }
  let next_flags = match patch.flags {
    Some(fl) => @domain.normalize_flags(fl)
    None => p.flags
  }
  Ok({
    ..p,
    name: next_name,
    category: patch.category.unwrap_or(p.category),
    status: patch.status.unwrap_or(p.status),
    city: apply_str_patch(p.city, patch.city, 150),
    country: apply_str_patch(p.country, patch.country, 150),
    address: apply_str_patch(p.address, patch.address, 500),
    location: next_location,
    website: next_website,
    business_status: next_bs,
    flags: next_flags,
    notes: apply_str_patch(p.notes, patch.notes, 10000),
    manually_edited: if mark_manual { true } else { p.manually_edited },
  })
}
