///|
/// Pure target-independent Untappd CSV export & Untappd Personal RSS XML parsers,
/// RFC 2822 / CSV timestamp normalizers, and strict SSRF-safe Untappd RSS URL validation.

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
const MAX_CSV_INPUT_CHARS : Int = 4_000_000

///|
const MAX_CSV_ROWS : Int = 25_000

///|
/// Strictly validate an Untappd personal RSS feed URL against SSRF and path traversal.
/// Accepts ONLY `https://untappd.com/rss/...` (exact host `untappd.com`, HTTPS,
/// safe ASCII URI characters, no `..`, `%2e`, `%2f`, or `//` in path).
/// Returns `(authority, path_with_query)`.
pub fn parse_untappd_rss_url(raw : String) -> Result[(String, String), String] {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    return Err("Untappd RSS URL cannot be empty")
  }
  if trimmed.length() > 1024 {
    return Err("Untappd RSS URL is too long")
  }
  for ch in trimmed {
    let cp = ch.to_int()
    if cp < 0x21 ||
      cp > 0x7E ||
      ch == '\\' ||
      ch == '#' ||
      ch == '<' ||
      ch == '>' ||
      ch == '"' ||
      ch == '{' ||
      ch == '}' ||
      ch == '|' ||
      ch == '^' ||
      ch == '`' {
      return Err("Untappd RSS URL contains invalid characters")
    }
  }
  let prefix = "https://untappd.com"
  let lower = trimmed.to_lower()
  if !lower.has_prefix(prefix) {
    return Err(
      "Only official Untappd RSS URLs starting with https://untappd.com/rss/ are permitted",
    )
  }
  let chars = trimmed.to_array()
  let plen = prefix.to_array().length()
  if chars.length() <= plen || chars[plen] != '/' {
    return Err(
      "Only official Untappd RSS URLs starting with https://untappd.com/rss/ are permitted",
    )
  }
  let sb = StringBuilder()
  for i = plen; i < chars.length(); i = i + 1 {
    sb.write_char(chars[i])
  }
  let path_with_query = sb.to_string()
  let path_only_sb = StringBuilder()
  for ch in path_with_query {
    if ch == '?' {
      break
    }
    path_only_sb.write_char(ch)
  }
  let path_only = path_only_sb.to_string()
  let path_lower = path_only.to_lower()
  if !path_lower.has_prefix("/rss/") ||
    path_only.length() <= 5 ||
    path_lower.contains("//") ||
    path_lower.contains("..") ||
    path_lower.contains("%") {
    return Err(
      "Untappd RSS URL path must start with /rss/<feed> without traversal or percent-encoding",
    )
  }
  for seg in path_only.split("/") {
    if seg == "." || seg == ".." {
      return Err("Untappd RSS URL path cannot contain dot segments")
    }
  }
  Ok(("untappd.com", path_with_query))
}

///|
fn is_ascii_digit(ch : Char) -> Bool {
  ch >= '0' && ch <= '9'
}

///|
/// Parse strictly unsigned ASCII decimal digits `[0-9]+` (rejects signs and whitespace).
fn parse_uint_ascii(s : String) -> Int? {
  let chars = s.to_array()
  if chars.is_empty() || chars.length() > 9 {
    return None
  }
  let mut val = 0
  for ch in chars {
    if !is_ascii_digit(ch) {
      return None
    }
    val = val * 10 + (ch.to_int() - '0'.to_int())
  }
  Some(val)
}

///|
fn is_leap_year(year : Int) -> Bool {
  (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

///|
fn days_in_month(year : Int, month : Int) -> Int {
  match month {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
    4 | 6 | 9 | 11 => 30
    2 => if is_leap_year(year) { 29 } else { 28 }
    _ => 0
  }
}

///|
/// Return true if `s` looks like a canonical ISO-8601 date/timestamp (`YYYY-MM-DD...`).
fn is_iso_timestamp_like(s : String) -> Bool {
  let c = s.to_array()
  c.length() >= 10 &&
  is_ascii_digit(c[0]) &&
  is_ascii_digit(c[1]) &&
  is_ascii_digit(c[2]) &&
  is_ascii_digit(c[3]) &&
  c[4] == '-' &&
  is_ascii_digit(c[5]) &&
  is_ascii_digit(c[6]) &&
  c[7] == '-' &&
  is_ascii_digit(c[8]) &&
  is_ascii_digit(c[9])
}

///|
/// Normalize Untappd CSV timestamp `"YYYY-MM-DD HH:MM:SS"` into canonical UTC ISO-8601
/// `"YYYY-MM-DDTHH:MM:SSZ"` after verifying all digit positions.
pub fn normalize_csv_timestamp_to_iso(raw : String) -> String {
  let trimmed = raw.trim().to_owned()
  let c = trimmed.to_array()
  if c.length() == 19 &&
    is_iso_timestamp_like(trimmed) &&
    c[10] == ' ' &&
    is_ascii_digit(c[11]) &&
    is_ascii_digit(c[12]) &&
    c[13] == ':' &&
    is_ascii_digit(c[14]) &&
    is_ascii_digit(c[15]) &&
    c[16] == ':' &&
    is_ascii_digit(c[17]) &&
    is_ascii_digit(c[18]) {
    let sb = StringBuilder()
    for i = 0; i < 19; i = i + 1 {
      sb.write_char(if i == 10 { 'T' } else { c[i] })
    }
    sb.write_char('Z')
    sb.to_string()
  } else {
    trimmed
  }
}

///|
/// Convert civil date `(year, month 1..12, day 1..31)` to days since 1970-01-01
/// (Howard Hinnant's days-from-civil algorithm).
fn days_from_civil(year : Int, month : Int, day : Int) -> Int64 {
  let y = (if month <= 2 { year - 1 } else { year }).to_int64()
  let era = (if y >= 0L { y } else { y - 399L }) / 400L
  let yoe = (y - era * 400L).to_int()
  let m_adj = if month > 2 { month - 3 } else { month + 9 }
  let doy = (153 * m_adj + 2) / 5 + day - 1
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
  era * 146097L + doe.to_int64() - 719468L
}

///|
/// Split a string on any ASCII whitespace (`' '`, `'\t'`, `'\r'`, `'\n'`).
fn split_ascii_ws(s : String) -> Array[String] {
  let out : Array[String] = []
  let mut cur = StringBuilder()
  let mut has_chars = false
  for ch in s {
    if ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' {
      if has_chars {
        out.push(cur.to_string())
        cur = StringBuilder()
        has_chars = false
      }
    } else {
      cur.write_char(ch)
      has_chars = true
    }
  }
  if has_chars {
    out.push(cur.to_string())
  }
  out
}

///|
/// Parse an RFC 2822 RSS `pubDate` (e.g. `"Fri, 10 Dec 2026 20:00:00 +0000"` or `"-0500"`)
/// into canonical UTC ISO-8601 (`"2026-12-10T20:00:00Z"`). Validates calendar days/leap years
/// and strict timezone offsets, returning `None` on invalid or unrecognized inputs.
pub fn parse_rfc2822_to_utc_iso(raw : String) -> String? {
  let mut s = raw.trim().to_owned()
  if s.is_empty() {
    return None
  }
  let chars = s.to_array()
  for i = 0; i < chars.length(); i = i + 1 {
    if chars[i] == ',' {
      s = slice_from_chars(chars, i + 1, chars.length()).trim().to_owned()
      break
    }
  }
  let toks = split_ascii_ws(s)
  if toks.length() < 4 || toks.length() > 5 {
    return None
  }
  let month = match toks[1].to_lower() {
    "jan" => 1
    "feb" => 2
    "mar" => 3
    "apr" => 4
    "may" => 5
    "jun" => 6
    "jul" => 7
    "aug" => 8
    "sep" => 9
    "oct" => 10
    "nov" => 11
    "dec" => 12
    _ => return None
  }
  let year = match parse_uint_ascii(toks[2]) {
    Some(y) if y >= 1970 && y <= 2999 => y
    Some(y) if toks[2].length() == 2 =>
      if y < 50 { 2000 + y } else { 1900 + y }
    _ => return None
  }
  let max_day = days_in_month(year, month)
  let day = match parse_uint_ascii(toks[0]) {
    Some(d) if d >= 1 && d <= max_day => d
    _ => return None
  }
  let time_parts : Array[String] = []
  for tp in toks[3].split(":") {
    time_parts.push(tp.to_owned())
  }
  if time_parts.length() != 2 && time_parts.length() != 3 {
    return None
  }
  let hour = match parse_uint_ascii(time_parts[0]) {
    Some(h) if h >= 0 && h <= 23 => h
    _ => return None
  }
  let minute = match parse_uint_ascii(time_parts[1]) {
    Some(m) if m >= 0 && m <= 59 => m
    _ => return None
  }
  let second = if time_parts.length() == 3 {
    match parse_uint_ascii(time_parts[2]) {
      Some(sec) if sec >= 0 && sec <= 60 => if sec == 60 { 59 } else { sec }
      _ => return None
    }
  } else {
    0
  }
  let mut tz_offset_secs : Int64 = 0L
  if toks.length() == 5 {
    let tz = toks[4].to_upper()
    let tzc = tz.to_array()
    if tzc.length() == 5 && (tzc[0] == '+' || tzc[0] == '-') {
      let sign : Int64 = if tzc[0] == '+' { 1L } else { -1L }
      let tzh = match parse_uint_ascii(slice_from_chars(tzc, 1, 3)) {
        Some(h) if h <= 23 => h
        _ => return None
      }
      let tzm = match parse_uint_ascii(slice_from_chars(tzc, 3, 5)) {
        Some(m) if m <= 59 => m
        _ => return None
      }
      tz_offset_secs = sign * (tzh.to_int64() * 3600L + tzm.to_int64() * 60L)
    } else if tz == "GMT" || tz == "UT" || tz == "UTC" || tz == "Z" {
      tz_offset_secs = 0L
    } else if tz == "EST" {
      tz_offset_secs = -18000L
    } else if tz == "EDT" {
      tz_offset_secs = -14400L
    } else if tz == "CST" {
      tz_offset_secs = -21600L
    } else if tz == "CDT" {
      tz_offset_secs = -18000L
    } else if tz == "MST" {
      tz_offset_secs = -25200L
    } else if tz == "MDT" {
      tz_offset_secs = -21600L
    } else if tz == "PST" {
      tz_offset_secs = -28800L
    } else if tz == "PDT" {
      tz_offset_secs = -25200L
    } else {
      return None
    }
  }
  let local_secs = days_from_civil(year, month, day) * 86400L +
    hour.to_int64() * 3600L +
    minute.to_int64() * 60L +
    second.to_int64()
  let utc_secs = local_secs - tz_offset_secs
  Some(format_utc_iso_from_epoch_secs(utc_secs))
}

///|
/// RFC 4180 CSV parser handling quoted fields, `""` escaped quotes, embedded newlines,
/// UTF-8 BOM, CRLF/LF line endings, size caps, and unterminated quote detection.
pub fn parse_csv_rows(input : String) -> Result[Array[Array[String]], String] {
  // Check length BEFORE allocating Array[Char]
  if input.length() > MAX_CSV_INPUT_CHARS {
    return Err("CSV payload exceeds maximum allowed size")
  }
  let chars = input.to_array()
  let n = chars.length()
  let mut i = 0
  if n > 0 && chars[0] == '\u{feff}' {
    i = 1
  }
  let rows : Array[Array[String]] = []
  let mut cur_row : Array[String] = []
  let mut field = StringBuilder()
  let mut in_quotes = false
  let mut field_started = false

  while i < n {
    let ch = chars[i]
    if in_quotes {
      if ch == '"' {
        if i + 1 < n && chars[i + 1] == '"' {
          field.write_char('"')
          i += 2
          continue
        } else {
          in_quotes = false
          i += 1
          continue
        }
      } else {
        field.write_char(ch)
        i += 1
        continue
      }
    } else if ch == '"' && !field_started {
      in_quotes = true
      field_started = true
      i += 1
      continue
    } else if ch == ',' {
      cur_row.push(field.to_string())
      field = StringBuilder()
      field_started = false
      i += 1
      continue
    } else if ch == '\r' || ch == '\n' {
      if ch == '\r' && i + 1 < n && chars[i + 1] == '\n' {
        i += 2
      } else {
        i += 1
      }
      cur_row.push(field.to_string())
      field = StringBuilder()
      field_started = false
      if !(cur_row.length() == 1 && cur_row[0].trim().is_empty()) {
        rows.push(cur_row)
        if rows.length() > MAX_CSV_ROWS {
          return Err("CSV exceeds maximum row limit (\{MAX_CSV_ROWS})")
        }
      }
      cur_row = []
      continue
    } else {
      field.write_char(ch)
      field_started = true
      i += 1
      continue
    }
  }
  if in_quotes {
    return Err("Unterminated quoted field in CSV")
  }
  if field_started || !cur_row.is_empty() {
    cur_row.push(field.to_string())
    if !(cur_row.length() == 1 && cur_row[0].trim().is_empty()) {
      rows.push(cur_row)
      if rows.length() > MAX_CSV_ROWS {
        return Err("CSV exceeds maximum row limit (\{MAX_CSV_ROWS})")
      }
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
  finite_double_opt(Some(v))
}

///|
fn is_home_untappd_venue(name : String) -> Bool {
  let lower = name.trim().to_owned().to_lower()
  lower.is_empty() || lower == "untappd at home" || lower == "home"
}

///|
fn untappd_venue_id(name : String, city : String, country : String) -> String {
  let ns = slug_key(name)
  let cs = slug_key(city)
  let cos = slug_key(country)
  let base = if ns.is_empty() { "venue" } else { ns }
  if cs.is_empty() && cos.is_empty() {
    "untappd:\{base}"
  } else {
    "untappd:\{base}-\{cs}-\{cos}"
  }
}

///|
priv struct CsvVenueAccum {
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

  let accums : Map[String, CsvVenueAccum] = Map([])
  let seen_checkins : Map[String, Bool] = Map([])

  for r = 1; r < rows.length(); r = r + 1 {
    let row = rows[r]
    let vname = get_col(row, "venue_name")
    if is_home_untappd_venue(vname) {
      continue
    }
    let vcity = get_col(row, "venue_city")
    let vcountry = normalize_country(get_col(row, "venue_country"))
    let vid = untappd_venue_id(vname, vcity, vcountry)
    let checkin_id = get_col(row, "checkin_id")
    let beer_name = get_col(row, "beer_name")
    let brewery_name = get_col(row, "brewery_name")
    let created_at = normalize_csv_timestamp_to_iso(get_col(row, "created_at"))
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
        let a : CsvVenueAccum = {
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
        (Some(la), Some(lo)) if is_valid_coords(la, lo) &&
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
    let checkin_url = safe_http_url(get_col(row, "checkin_url"))
    let photo_url = safe_http_url(get_col(row, "photo_url"))
    if photo_url is Some(ph) &&
      !acc.photos.contains(ph) &&
      acc.photos.length() < 8 {
      acc.photos.push(ph)
    }
    if is_iso_timestamp_like(created_at) {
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

///|
/// O(1)-slice helper on pre-converted `Array[Char]` (eliminates O(N * items) allocations).
fn find_in_chars(
  haystack : Array[Char],
  needle : Array[Char],
  from_idx : Int,
) -> Int? {
  let hlen = haystack.length()
  let nlen = needle.length()
  if nlen == 0 || from_idx < 0 || from_idx + nlen > hlen {
    return None
  }
  for i = from_idx; i <= hlen - nlen; i = i + 1 {
    let mut matched = true
    for j = 0; j < nlen; j = j + 1 {
      if haystack[i + j] != needle[j] {
        matched = false
        break
      }
    }
    if matched {
      return Some(i)
    }
  }
  None
}

///|
fn slice_from_chars(chars : Array[Char], start : Int, end : Int) -> String {
  let sb = StringBuilder()
  let lo = if start < 0 { 0 } else { start }
  let hi = if end > chars.length() { chars.length() } else { end }
  for i = lo; i < hi; i = i + 1 {
    sb.write_char(chars[i])
  }
  sb.to_string()
}

///|
/// Parse a numeric HTML/XML character reference body (`#39`, `#x27`, `#8217`) to `Char`.
fn parse_numeric_entity(body : String) -> Char? {
  let chars = body.to_array()
  if chars.length() < 2 || chars[0] != '#' {
    return None
  }
  let mut val = 0
  if chars[1] == 'x' || chars[1] == 'X' {
    if chars.length() < 3 || chars.length() > 8 {
      return None
    }
    for i = 2; i < chars.length(); i = i + 1 {
      let c = chars[i]
      let digit = if c >= '0' && c <= '9' {
        c.to_int() - '0'.to_int()
      } else if c >= 'a' && c <= 'f' {
        10 + c.to_int() - 'a'.to_int()
      } else if c >= 'A' && c <= 'F' {
        10 + c.to_int() - 'A'.to_int()
      } else {
        return None
      }
      val = val * 16 + digit
    }
  } else {
    if chars.length() > 8 {
      return None
    }
    for i = 1; i < chars.length(); i = i + 1 {
      let c = chars[i]
      if c >= '0' && c <= '9' {
        val = val * 10 + (c.to_int() - '0'.to_int())
      } else {
        return None
      }
    }
  }
  if val > 0 && val <= 0x10FFFF && !(val >= 0xD800 && val <= 0xDFFF) {
    Some(val.unsafe_to_char())
  } else {
    None
  }
}

///|
/// Single-pass XML/HTML entity decoder (no double-unescaping of `&amp;lt;`),
/// returning `<![CDATA[...]]>` bodies verbatim without entity decoding.
fn decode_xml_text(raw : String) -> String {
  let s = raw.trim().to_owned()
  if s.has_prefix("<![CDATA[") && s.has_suffix("]]>") {
    return s
      .strip_prefix("<![CDATA[")
      .unwrap()
      .strip_suffix("]]>")
      .unwrap()
      .trim()
      .to_owned()
  }
  let chars = s.to_array()
  let n = chars.length()
  let sb = StringBuilder()
  let mut i = 0
  while i < n {
    if chars[i] == '&' {
      let mut semi = -1
      let limit = if i + 12 < n { i + 12 } else { n }
      for j = i + 1; j < limit; j = j + 1 {
        if chars[j] == ';' {
          semi = j
          break
        }
        if chars[j] == '&' || chars[j].is_whitespace() {
          break
        }
      }
      if semi > i + 1 {
        let ent = slice_from_chars(chars, i + 1, semi)
        let decoded : Char? = match ent {
          "amp" => Some('&')
          "lt" => Some('<')
          "gt" => Some('>')
          "quot" => Some('"')
          "apos" => Some('\'')
          _ => parse_numeric_entity(ent)
        }
        if decoded is Some(ch) {
          sb.write_char(ch)
          i = semi + 1
          continue
        }
      }
    }
    sb.write_char(chars[i])
    i += 1
  }
  sb.to_string().trim().to_owned()
}

///|
/// Extract an XML element body matching `<tag>` OR `<tag attr="...">` up to `</tag>`.
fn extract_xml_tag_chars(block : Array[Char], tag : String) -> String? {
  let open_prefix = "<\{tag}".to_array()
  let close_tag = "</\{tag}>".to_array()
  let n = block.length()
  let mut search_from = 0
  for ;; {
    let start = match find_in_chars(block, open_prefix, search_from) {
      Some(s) => s
      None => return None
    }
    let after_name = start + open_prefix.length()
    if after_name >= n {
      return None
    }
    let next_ch = block[after_name]
    if next_ch == '>' ||
      next_ch == ' ' ||
      next_ch == '\t' ||
      next_ch == '\n' ||
      next_ch == '\r' ||
      next_ch == '/' {
      // Find closing '>' of the opening tag
      let mut gt = -1
      for j = after_name; j < n; j = j + 1 {
        if block[j] == '>' {
          gt = j
          break
        }
      }
      if gt < 0 {
        return None
      }
      // Self-closing tag `<tag .../>` has no body
      if gt > after_name && block[gt - 1] == '/' {
        search_from = gt + 1
        continue
      }
      let body_start = gt + 1
      match find_in_chars(block, close_tag, body_start) {
        Some(e) => return Some(decode_xml_text(slice_from_chars(block, body_start, e)))
        None => return None
      }
    }
    search_from = after_name
  }
}

///|
/// Extract `<enclosure ... url="..." />` or `url='...'`, strictly bounded to the `<enclosure>` tag.
fn extract_enclosure_url_chars(block : Array[Char]) -> String? {
  let needle = "<enclosure".to_array()
  let start = match find_in_chars(block, needle, 0) {
    Some(s) => s
    None => return None
  }
  let mut gt = -1
  for j = start + needle.length(); j < block.length(); j = j + 1 {
    if block[j] == '>' {
      gt = j
      break
    }
  }
  if gt < 0 {
    return None
  }
  let tag_chars : Array[Char] = []
  for j = start; j <= gt; j = j + 1 {
    tag_chars.push(block[j])
  }
  for quote_pair in [("url=\"", '"'), ("url='", '\'')] {
    let (attr_open, qch) = quote_pair
    let open_arr = attr_open.to_array()
    let mut from = 0
    for ;; {
      match find_in_chars(tag_chars, open_arr, from) {
        Some(u_start) => {
          // Ensure attribute name boundary (preceded by whitespace, not e.g. `data-url=`)
          let boundary_ok = u_start > 0 &&
            (tag_chars[u_start - 1] == ' ' ||
              tag_chars[u_start - 1] == '\t' ||
              tag_chars[u_start - 1] == '\n' ||
              tag_chars[u_start - 1] == '\r')
          if boundary_ok {
            let val_start = u_start + open_arr.length()
            for k = val_start; k < tag_chars.length(); k = k + 1 {
              if tag_chars[k] == qch {
                let raw_url = decode_xml_text(
                  slice_from_chars(tag_chars, val_start, k),
                )
                return safe_http_url(raw_url)
              }
            }
            break
          }
          from = u_start + 1
        }
        None => break
      }
    }
  }
  None
}

///|
/// Parse an Untappd RSS title of the form:
///   "<User> is drinking a <Beer> by <Brewery> at <Venue>"
///   "<User> is drinking an <Beer> by <Brewery> at <Venue>"
/// Finds `" by "` first, then takes the FIRST `" at "` after `" by "` so beer names
/// containing `" at "` (without a venue) do NOT fabricate fake venues, and venue names
/// containing `" at "` preserve their full name.
pub fn parse_untappd_rss_title(title : String) -> (String, String, String)? {
  let clean = title.trim().to_owned()
  let chars = clean.to_array()
  let marker_idx = match find_in_chars(chars, " is drinking an ".to_array(), 0) {
    Some(idx) => Some((idx, 16))
    None =>
      match find_in_chars(chars, " is drinking a ".to_array(), 0) {
        Some(idx) => Some((idx, 15))
        None => None
      }
  }
  let (m_idx, m_len) = match marker_idx {
    Some(p) => p
    None => return None
  }
  let rest_str = slice_from_chars(chars, m_idx + m_len, chars.length())
  let rest = rest_str.to_array()
  // Find " by " first; require " at " strictly AFTER " by " so beer names with " at " never spoof a venue
  let by_needle = " by ".to_array()
  let at_needle = " at ".to_array()
  let by_idx = match find_in_chars(rest, by_needle, 0) {
    Some(bi) => bi
    None => return None
  }
  let after_by_start = by_idx + 4
  let at_idx = match find_in_chars(rest, at_needle, after_by_start) {
    Some(ai) => ai
    None => return None
  }
  let beer = slice_from_chars(rest, 0, by_idx).trim().to_owned()
  let brewery = slice_from_chars(rest, after_by_start, at_idx).trim().to_owned()
  let venue = slice_from_chars(rest, at_idx + 4, rest.length()).trim().to_owned()
  if beer.is_empty() || venue.is_empty() || is_home_untappd_venue(venue) {
    return None
  }
  Some((beer, brewery, venue))
}

///|
fn extract_checkin_id_from_url(url : String) -> String {
  let chars = url.to_array()
  match find_in_chars(chars, "/checkin/".to_array(), 0) {
    Some(pos) => {
      let sb = StringBuilder()
      for i = pos + 9; i < chars.length(); i = i + 1 {
        let ch = chars[i]
        if ch >= '0' && ch <= '9' {
          sb.write_char(ch)
        } else {
          break
        }
      }
      sb.to_string()
    }
    None => ""
  }
}

///|
/// Parse an Untappd personal RSS XML feed in O(N) time into venue-grouped check-in batches
/// with normalized UTC ISO-8601 timestamps and populated `first_seen`/`last_seen`.
pub fn parse_untappd_rss(
  xml_text : String,
) -> Result[Array[ParsedUntappdVenue], String] {
  if !xml_text.contains("<rss") && !xml_text.contains("<item") {
    return Err("Response does not look like an Untappd RSS XML feed")
  }
  // Convert entire XML once to Array[Char] -> O(N) scan across all items!
  let xml_chars = xml_text.to_array()
  let xml_len = xml_chars.length()
  let item_open = "<item".to_array()
  let item_close = "</item>".to_array()

  let accums : Map[String, CsvVenueAccum] = Map([])
  let seen_checkins : Map[String, Bool] = Map([])
  let mut pos = 0
  let mut items_seen = 0
  for ;; {
    if items_seen >= 500 {
      break
    }
    let item_start = match find_in_chars(xml_chars, item_open, pos) {
      Some(idx) => idx
      None => break
    }
    let after_name = item_start + 5
    if after_name >= xml_len {
      break
    }
    let next_ch = xml_chars[after_name]
    if !(next_ch == '>' ||
      next_ch == ' ' ||
      next_ch == '\t' ||
      next_ch == '\n' ||
      next_ch == '\r' ||
      next_ch == '/') {
      pos = after_name
      continue
    }
    let mut gt = -1
    for j = after_name; j < xml_len; j = j + 1 {
      if xml_chars[j] == '>' {
        gt = j
        break
      }
    }
    if gt < 0 {
      break
    }
    if gt > after_name && xml_chars[gt - 1] == '/' {
      pos = gt + 1
      continue
    }
    let item_end = match find_in_chars(xml_chars, item_close, gt + 1) {
      Some(idx) => idx
      None => break
    }
    items_seen += 1
    let block_chars : Array[Char] = []
    for j = gt + 1; j < item_end; j = j + 1 {
      block_chars.push(xml_chars[j])
    }
    pos = item_end + 7

    let title = match extract_xml_tag_chars(block_chars, "title") {
      Some(t) => t
      None => continue
    }
    let (beer, brewery, venue) = match parse_untappd_rss_title(title) {
      Some(triple) => triple
      None => continue
    }
    let link = extract_xml_tag_chars(block_chars, "link").bind(safe_http_url)
    let guid = extract_xml_tag_chars(block_chars, "guid").unwrap_or("")
    let pub_date_raw = extract_xml_tag_chars(block_chars, "pubDate").unwrap_or(
      "",
    )
    let iso_opt = parse_rfc2822_to_utc_iso(pub_date_raw)
    let created_at = iso_opt.unwrap_or(pub_date_raw)
    let photo_url = extract_enclosure_url_chars(block_chars)
    let checkin_id = {
      let from_link = match link {
        Some(u) => extract_checkin_id_from_url(u)
        None => ""
      }
      if !from_link.is_empty() {
        from_link
      } else {
        let from_guid = extract_checkin_id_from_url(guid)
        if !from_guid.is_empty() { from_guid } else { guid }
      }
    }

    let vid = untappd_venue_id(venue, "", "")
    let dedup_key = if !checkin_id.is_empty() {
      "id:\{checkin_id}"
    } else {
      "fb:\{vid}|\{beer.to_lower()}|\{brewery.to_lower()}|\{created_at}"
    }
    if seen_checkins.contains(dedup_key) {
      continue
    }
    seen_checkins[dedup_key] = true

    let acc = match accums.get(vid) {
      Some(a) => a
      None => {
        let a : CsvVenueAccum = {
          id: vid,
          name: venue,
          city: None,
          country: None,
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
    if photo_url is Some(ph) &&
      !acc.photos.contains(ph) &&
      acc.photos.length() < 8 {
      acc.photos.push(ph)
    }
    if iso_opt is Some(iso_ts) {
      acc.first_seen = match acc.first_seen {
        Some(cur) if cur <= iso_ts => Some(cur)
        _ => Some(iso_ts)
      }
      acc.last_seen = match acc.last_seen {
        Some(cur) if cur >= iso_ts => Some(cur)
        _ => Some(iso_ts)
      }
    }
    acc.unique_beers["\{beer.to_lower()}|\{brewery.to_lower()}"] = true
    acc.checkins.push({
      checkin_id,
      beer_name: beer,
      brewery_name: brewery,
      beer_type: "",
      abv: None,
      rating: None,
      serving_type: None,
      created_at,
      checkin_url: link,
      photo_url,
    })
  }

  let out : Array[ParsedUntappdVenue] = []
  for _, acc in accums {
    out.push({
      id: acc.id,
      name: acc.name,
      city: acc.city,
      country: acc.country,
      lat: acc.lat,
      lng: acc.lng,
      checkins: acc.checkins,
      unique_beers: acc.unique_beers.length(),
      avg_rating: None,
      first_seen: acc.first_seen,
      last_seen: acc.last_seen,
      photos: acc.photos,
    })
  }
  out.sort_by((a, b) => a.id.compare(b.id))
  Ok(out)
}
