///|
/// Streaming RFC 4180 CSV parser and Untappd GDPR / Insider CSV export grouping.

///|
const MAX_CSV_INPUT_CHARS : Int = 4_000_000

///|
const MAX_CSV_ROWS : Int = 25_000

///|
fn map_csv_refused(err : @mooncsv.Refused) -> String {
  match err {
    @mooncsv.Refused::UnterminatedQuote(line~, ..) =>
      "Unterminated quoted field in CSV (line \{line})"
    @mooncsv.Refused::BareQuote(line~, ..) =>
      "Malformed quote in CSV (line \{line})"
    @mooncsv.Refused::Exceeded(kind~, limit~, ..) =>
      "CSV \{kind} exceeds maximum allowed limit (\{limit})"
    other => "Invalid CSV payload: \{other}"
  }
}

///|
/// Streaming RFC 4180 CSV parser backed by `moonbitstack/mooncsv` (`StreamReader`).
/// Feeds 64 KiB UTF-8 chunks and aborts immediately when `MAX_CSV_ROWS` is exceeded so
/// a compact 4 MB payload with millions of empty lines cannot exhaust Wasm memory.
pub fn parse_csv_rows(input : String) -> Result[Array[Array[String]], String] {
  if input.length() > MAX_CSV_INPUT_CHARS {
    return Err("CSV payload exceeds maximum allowed size")
  }
  let clean : StringView = match input.strip_prefix("\u{feff}") {
    Some(rest) => rest
    None => input[:]
  }
  let dialect : @mooncsv.Dialect = {
    ..@mooncsv.Dialect::csv(),
    has_header: false,
    flexible_arity: true,
    max_field_bytes: 1_048_576,
    max_record_bytes: 4_194_304,
  }
  let reader = @mooncsv.StreamReader::new(dialect~) catch {
    err => return Err(map_csv_refused(err))
  }
  let bytes = @utf8.encode(clean)
  let total = bytes.length()
  let chunk_size = 65536
  let rows : Array[Array[String]] = []
  let push_record = fn(br : @mooncsv.ByteRecord) -> Result[Unit, String] {
    let sr = br.to_string_record() catch {
      err => return Err(map_csv_refused(err))
    }
    let fields = sr.fields().to_owned()
    if fields.length() == 1 && fields[0].trim().is_empty() {
      return Ok(())
    }
    rows.push(fields)
    if rows.length() > MAX_CSV_ROWS {
      return Err("CSV exceeds maximum row limit (\{MAX_CSV_ROWS})")
    }
    Ok(())
  }
  let mut offset = 0
  while offset < total {
    let end = if offset + chunk_size < total { offset + chunk_size } else { total }
    let recs = reader.push(bytes[offset:end]) catch {
      err => return Err(map_csv_refused(err))
    }
    for br in recs {
      match push_record(br) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
    offset = end
  }
  let last = reader.finish() catch { err => return Err(map_csv_refused(err)) }
  if last is Some(br) {
    match push_record(br) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(rows)
}

///|
fn parse_opt_finite_double(raw : String) -> Double? {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    return None
  }
  let v : Double = @string.from_str(trimmed) catch { _ => return None }
  @domain.finite_double_opt(Some(v))
}

///|
/// Parse an Untappd GDPR / Insider CSV export into venue-grouped check-in batches.
/// Normalizes localized country names and timestamps to UTC ISO-8601, filters out
/// `"Untappd at Home"`, deduplicates check-ins, and validates coordinates & URLs.
pub fn parse_untappd_csv(
  csv_text : String,
) -> Result[Array[ParsedUntappdVenue], String] {
  let rows = match parse_csv_rows(csv_text) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  if rows.is_empty() {
    return Ok([])
  }
  let headers : Array[String] = []
  for h in rows[0] {
    headers.push(h.trim().to_owned().to_lower())
  }
  for req in ["venue_name", "beer_name", "created_at"] {
    if !headers.contains(req) {
      return Err("Untappd CSV is missing required column '\{req}'")
    }
  }
  let col_idx : Map[String, Int] = Map([])
  for idx = 0; idx < headers.length(); idx = idx + 1 {
    col_idx[headers[idx]] = idx
  }
  let get_col = fn(row : Array[String], name : String) -> String {
    match col_idx.get(name) {
      Some(idx) if idx < row.length() => row[idx].trim().to_owned()
      _ => ""
    }
  }

  let accums : Map[String, VenueAccum] = Map([])
  let seen_checkins : Map[String, Bool] = Map([])

  for r = 1; r < rows.length(); r = r + 1 {
    let row = rows[r]
    let vname = get_col(row, "venue_name")
    if is_home_untappd_venue(vname) {
      continue
    }
    let vcity = get_col(row, "venue_city")
    let vcountry = @domain.normalize_country(get_col(row, "venue_country"))
    let vid = untappd_venue_id(vname, vcity, vcountry)
    let checkin_id = get_col(row, "checkin_id")
    let beer_name = get_col(row, "beer_name")
    let brewery_name = get_col(row, "brewery_name")
    let created_at = @domain.normalize_csv_timestamp_to_iso(
      get_col(row, "created_at"),
    )
    let dedup_key = if !checkin_id.is_empty() {
      "id:\{checkin_id}"
    } else {
      "fb:\{vid}|\{beer_name.to_lower()}|\{brewery_name.to_lower()}|\{created_at}"
    }
    if seen_checkins.contains(dedup_key) {
      continue
    }
    seen_checkins[dedup_key] = true
    let acc = match accums.get(vid) {
      Some(a) => a
      None => {
        let a : VenueAccum = {
          id: vid,
          name: vname,
          city: if vcity.is_empty() { None } else { Some(vcity) },
          country: if vcountry.is_empty() { None } else { Some(vcountry) },
          lat: None,
          lng: None,
          checkins: [],
          unique_beers: Map([]),
          photos: [],
          rating_sum: 0.0,
          rating_count: 0,
          first_seen: None,
          last_seen: None,
        }
        accums[vid] = a
        a
      }
    }
    if acc.lat is None {
      match
        (
          parse_opt_finite_double(get_col(row, "venue_lat")),
          parse_opt_finite_double(get_col(row, "venue_lng")),
        ) {
        (Some(la), Some(lo)) if @domain.is_valid_coords(la, lo) &&
          !(la == 0.0 && lo == 0.0) => {
          acc.lat = Some(la)
          acc.lng = Some(lo)
        }
        _ => ()
      }
    }
    let beer_type = get_col(row, "beer_type")
    let abv = match parse_opt_finite_double(get_col(row, "beer_abv")) {
      Some(a) if a >= 0.0 && a <= 100.0 => Some(a)
      _ => None
    }
    let rating = match parse_opt_finite_double(get_col(row, "rating_score")) {
      Some(rv) if rv > 0.0 && rv <= 5.0 => {
        acc.rating_sum += rv
        acc.rating_count += 1
        Some(rv)
      }
      _ => None
    }
    let serving_raw = get_col(row, "serving_type")
    let serving_type = if serving_raw.is_empty() {
      None
    } else {
      Some(serving_raw)
    }
    let checkin_url = @domain.safe_http_url(get_col(row, "checkin_url"))
    let photo_url = @domain.safe_http_url(get_col(row, "photo_url"))
    if photo_url is Some(ph) &&
      !acc.photos.contains(ph) &&
      acc.photos.length() < 8 {
      acc.photos.push(ph)
    }
    if @domain.is_iso_timestamp_like(created_at) {
      acc.first_seen = match acc.first_seen {
        Some(cur) if cur <= created_at => Some(cur)
        _ => Some(created_at)
      }
      acc.last_seen = match acc.last_seen {
        Some(cur) if cur >= created_at => Some(cur)
        _ => Some(created_at)
      }
    }
    if !beer_name.is_empty() {
      acc.unique_beers["\{beer_name.to_lower()}|\{brewery_name.to_lower()}"] = true
    }
    acc.checkins.push({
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
    })
  }

  let out : Array[ParsedUntappdVenue] = []
  for _, acc in accums {
    let avg_rating = if acc.rating_count > 0 {
      Some(acc.rating_sum / acc.rating_count.to_double())
    } else {
      None
    }
    out.push({
      id: acc.id,
      name: acc.name,
      city: acc.city,
      country: acc.country,
      lat: acc.lat,
      lng: acc.lng,
      checkins: acc.checkins,
      unique_beers: acc.unique_beers.length(),
      avg_rating,
      first_seen: acc.first_seen,
      last_seen: acc.last_seen,
      photos: acc.photos,
    })
  }
  out.sort_by((a, b) => a.id.compare(b.id))
  Ok(out)
}
