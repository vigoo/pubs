///|
/// Pure UTC ISO-8601 and RFC 2822 / CSV timestamp parsing & formatting backed by `moonbitstack/moondate`.

///|
/// Format Unix epoch seconds into UTC ISO-8601 (`YYYY-MM-DDTHH:MM:SSZ`)
/// using `moonbitstack/moondate`.
pub fn format_utc_iso_from_epoch_secs(total_secs : Int64) -> String {
  @moondate.Moment::of_epoch(total_secs).isoformat(fraction=0)
}

///|
/// Return true if `s` is a valid hyphenated ISO-8601 / RFC 3339 date or timestamp
/// (rejecting bare clock times like `"12:30:00"` and compact `"20260501"` dates).
pub fn is_iso_timestamp_like(s : String) -> Bool {
  let trimmed = s.trim()
  if trimmed.length() < 10 || trimmed[4] != '-' || trimmed[7] != '-' {
    return false
  }
  match (try Some(@moondate.parse(trimmed)) catch { _ => None }) {
    Some(Zoned(date~, ..) | Plain(date~, ..) | Day(date~)) =>
      date.year >= 1970 && date.year <= 2999
    _ => false
  }
}

///|
/// Normalize Untappd CSV timestamp `"YYYY-MM-DD HH:MM:SS"` (or any RFC 3339 timestamp / ISO date)
/// into canonical UTC ISO-8601 `"YYYY-MM-DDTHH:MM:SSZ"` (or `"YYYY-MM-DD"`) via `moonbitstack/moondate`.
pub fn normalize_csv_timestamp_to_iso(raw : String) -> String {
  let trimmed = raw.trim().to_owned()
  match (try Some(@moondate.parse(trimmed)) catch { _ => None }) {
    Some(Plain(date~, time~)) if date.year >= 1970 && date.year <= 2999 =>
      @moondate.Moment::combine(date, time, zone=Utc).isoformat(fraction=0)
    Some(Zoned(date~, ..) as z) if date.year >= 1970 && date.year <= 2999 =>
      match z.epoch() {
        Some(ep) => format_utc_iso_from_epoch_secs(ep)
        None => trimmed
      }
    Some(Day(date~)) if date.year >= 1970 && date.year <= 2999 =>
      date.to_string()
    _ => trimmed
  }
}

///|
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
fn normalize_rfc2822_month(raw : String) -> String? {
  match raw.to_lower() {
    "jan" => Some("Jan")
    "feb" => Some("Feb")
    "mar" => Some("Mar")
    "apr" => Some("Apr")
    "may" => Some("May")
    "jun" => Some("Jun")
    "jul" => Some("Jul")
    "aug" => Some("Aug")
    "sep" => Some("Sep")
    "oct" => Some("Oct")
    "nov" => Some("Nov")
    "dec" => Some("Dec")
    _ => None
  }
}

///|
fn all_ascii_digits(s : String) -> Bool {
  if s.is_empty() {
    return false
  }
  for ch in s {
    if ch < '0' || ch > '9' {
      return false
    }
  }
  true
}

///|
/// Parse an RFC 2822 RSS `pubDate` (e.g. `"Fri, 10 Dec 2026 20:00:00 +0000"`, `"-0500"`, or `"GMT"`)
/// into canonical UTC ISO-8601 (`"2026-12-10T20:00:00Z"`) using `moonbitstack/moondate`.
/// Splits on all ASCII whitespace, normalizes month casing, dispatches exact 2-digit vs 4-digit
/// year layouts, strictly bounds numeric TZ offsets (`HH <= 23 && MM <= 59`), and rejects trailing garbage.
pub fn parse_rfc2822_to_utc_iso(raw : String) -> String? {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    return None
  }
  let no_dow = match trimmed.split_once(",") {
    Some((_, rest)) => rest.trim().to_owned()
    None => trimmed
  }
  let parts = split_ascii_ws(no_dow)
  if parts.length() != 5 {
    return None
  }
  // parts: [day, month, year, HH:MM[:SS], tz]
  let day_tok = parts[0]
  if (day_tok.length() != 1 && day_tok.length() != 2) || !all_ascii_digits(day_tok) {
    return None
  }
  let mon_tok = match normalize_rfc2822_month(parts[1]) {
    Some(m) => m
    None => return None
  }
  let year_tok = parts[2]
  if !all_ascii_digits(year_tok) ||
    (year_tok.length() != 2 && year_tok.length() != 4) {
    return None
  }
  let time_tok = parts[3]
  let tc = time_tok.to_array()
  let has_secs = if tc.length() == 8 && tc[2] == ':' && tc[5] == ':' {
    let mut ok = true
    for idx in [0, 1, 3, 4, 6, 7] {
      if tc[idx] < '0' || tc[idx] > '9' {
        ok = false
        break
      }
    }
    if !ok {
      return None
    }
    true
  } else if tc.length() == 5 && tc[2] == ':' {
    let mut ok = true
    for idx in [0, 1, 3, 4] {
      if tc[idx] < '0' || tc[idx] > '9' {
        ok = false
        break
      }
    }
    if !ok {
      return None
    }
    false
  } else {
    return None
  }
  let tz_upper = parts[4].to_upper()
  let tz_norm = match tz_upper {
    "GMT" | "UT" | "UTC" | "Z" => "+0000"
    "EST" => "-0500"
    "EDT" => "-0400"
    "CST" => "-0600"
    "CDT" => "-0500"
    "MST" => "-0700"
    "MDT" => "-0600"
    "PST" => "-0800"
    "PDT" => "-0700"
    _ => {
      // Strictly validate numeric offsets (`±HHMM`, HH <= 23, MM <= 59) because
      // `moondate::parse_layout("-0700")` accepts out-of-range offsets like `+9999`.
      let tzc = tz_upper.to_array()
      if tzc.length() != 5 || (tzc[0] != '+' && tzc[0] != '-') {
        return None
      }
      for k = 1; k < 5; k = k + 1 {
        if tzc[k] < '0' || tzc[k] > '9' {
          return None
        }
      }
      let hh = (tzc[1].to_int() - '0'.to_int()) * 10 +
        (tzc[2].to_int() - '0'.to_int())
      let mm = (tzc[3].to_int() - '0'.to_int()) * 10 +
        (tzc[4].to_int() - '0'.to_int())
      if hh > 23 || mm > 59 {
        return None
      }
      tz_upper
    }
  }
  let normalized = "\{day_tok} \{mon_tok} \{year_tok} \{time_tok} \{tz_norm}"
  let day_fmt = if day_tok.length() == 2 { "02" } else { "2" }
  let year_fmt = if year_tok.length() == 2 { "06" } else { "2006" }
  let time_fmt = if has_secs { "15:04:05" } else { "15:04" }
  let layout = "\{day_fmt} Jan \{year_fmt} \{time_fmt} -0700"
  match (try Some(@moondate.parse_layout(normalized, layout)) catch {
    _ => None
  }) {
    Some(m) =>
      match (m.date(), m.epoch()) {
        (Some(d), Some(ep)) if d.year >= 1970 && d.year <= 2999 =>
          Some(format_utc_iso_from_epoch_secs(ep))
        _ => None
      }
    None => None
  }
}
