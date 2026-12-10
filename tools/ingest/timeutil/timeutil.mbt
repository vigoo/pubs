///|
fn is_leap_year(year : Int32) -> Bool {
  (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

///|
fn days_in_month(year : Int32, month : Int32) -> Int32 {
  match month {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
    4 | 6 | 9 | 11 => 30
    2 => if is_leap_year(year) { 29 } else { 28 }
    _ => 0
  }
}

///|
/// Convert a Gregorian calendar date (year, month 1..12, day 1..31)
/// to days since Unix epoch 1970-01-01 using Howard Hinnant's algorithm.
fn days_from_civil(year : Int32, month : Int32, day : Int32) -> Int64 {
  let y = if month <= 2 { year - 1 } else { year }
  let era = if y >= 0 { y / 400 } else { (y - 399) / 400 }
  let yoe = y - era * 400
  let m_adj = if month > 2 { month - 3 } else { month + 9 }
  let doy = (153 * m_adj + 2) / 5 + day - 1
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
  era.to_int64() * 146097L + doe.to_int64() - 719468L
}

///|
/// Inverse of `days_from_civil`: convert days since 1970-01-01 to `(year, month, day)`.
fn civil_from_days(z : Int64) -> (Int32, Int32, Int32) {
  let z2 = z + 719468L
  let era = if z2 >= 0L { z2 / 146097L } else { (z2 - 146096L) / 146097L }
  let doe = (z2 - era * 146097L).to_int()
  let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
  let y = yoe + era.to_int() * 400
  let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp = (5 * doy + 2) / 153
  let d = doy - (153 * mp + 2) / 5 + 1
  let m = if mp < 10 { mp + 3 } else { mp - 9 }
  let year = if m <= 2 { y + 1 } else { y }
  (year, m, d)
}

///|
fn pad2(n : Int32) -> String {
  if n < 10 {
    "0\{n}"
  } else {
    "\{n}"
  }
}

///|
fn pad4(n : Int32) -> String {
  if n < 10 {
    "000\{n}"
  } else if n < 100 {
    "00\{n}"
  } else if n < 1000 {
    "0\{n}"
  } else {
    "\{n}"
  }
}

///|
/// Format a Unix timestamp in milliseconds as a UTC `YYYY-MM-DD` date string.
pub fn utc_date_from_unix_ms(ms : Int64) -> String {
  let secs = if ms >= 0L { ms / 1000L } else { (ms - 999L) / 1000L }
  let days = if secs >= 0L { secs / 86400L } else { (secs - 86399L) / 86400L }
  let (year, month, day) = civil_from_days(days)
  "\{pad4(year)}-\{pad2(month)}-\{pad2(day)}"
}

///|
/// Parse an exact fixed-width sequence of ASCII digits (no signs, no whitespace).
fn parse_digits(s : StringView, start : Int32, len : Int32) -> Int32? {
  if start < 0 || start + len > s.length() {
    return None
  }
  let mut acc = 0
  for i in 0..<len {
    let cu = s[start + i]
    if cu < '0' || cu > '9' {
      return None
    }
    acc = acc * 10 + (cu.to_int() - '0'.to_int())
  }
  Some(acc)
}

///|
/// Parse a strict ISO-8601 timestamp (`YYYY-MM-DDTHH:MM:SS[.fff](Z|+HH:MM|+HHMM|+HH)`)
/// or an Untappd UTC timestamp (`YYYY-MM-DD HH:MM:SS`) into UTC Unix seconds.
/// Rejects malformed delimiters, out-of-range dates/times, and trailing garbage.
pub fn parse_timestamp_utc(raw : StringView) -> Int64? {
  let s = raw.trim()
  let slen = s.length()
  guard slen >= 19 else { return None }
  // Validate delimiters: YYYY-MM-DD[T| ]HH:MM:SS
  if s[4] != '-' ||
    s[7] != '-' ||
    (s[10] != 'T' && s[10] != 't' && s[10] != ' ') ||
    s[13] != ':' ||
    s[16] != ':' {
    return None
  }
  guard parse_digits(s, 0, 4) is Some(year) &&
    parse_digits(s, 5, 2) is Some(month) &&
    parse_digits(s, 8, 2) is Some(day) &&
    parse_digits(s, 11, 2) is Some(hour) &&
    parse_digits(s, 14, 2) is Some(minute) &&
    parse_digits(s, 17, 2) is Some(second) else {
    return None
  }
  let max_day = days_in_month(year, month)
  if month < 1 ||
    month > 12 ||
    day < 1 ||
    day > max_day ||
    hour < 0 ||
    hour > 23 ||
    minute < 0 ||
    minute > 59 ||
    second < 0 ||
    second > 60 {
    return None
  }
  let eff_sec = if second == 60 { 59 } else { second }
  let days = days_from_civil(year, month, day)
  let base = days * 86400L +
    hour.to_int64() * 3600L +
    minute.to_int64() * 60L +
    eff_sec.to_int64()
  // Parse optional fractional seconds and timezone offset
  let mut idx = 19
  if idx < slen && s[idx] == '.' {
    idx += 1
    let frac_start = idx
    while idx < slen && s[idx] >= '0' && s[idx] <= '9' {
      idx += 1
    }
    // Reject bare trailing dot with no fractional digits
    if idx == frac_start {
      return None
    }
  }
  if idx == slen {
    return Some(base)
  }
  let tz_rem = slen - idx
  let first_tz = s[idx]
  if first_tz == 'Z' || first_tz == 'z' {
    return if tz_rem == 1 { Some(base) } else { None }
  }
  let sign : Int64 = if first_tz == '+' {
    1L
  } else if first_tz == '-' {
    -1L
  } else {
    return None
  }
  let (tzh, tzm) = if tz_rem == 6 && s[idx + 3] == ':' {
    // +HH:MM
    guard parse_digits(s, idx + 1, 2) is Some(h) &&
      parse_digits(s, idx + 4, 2) is Some(m) else {
      return None
    }
    (h, m)
  } else if tz_rem == 5 {
    // +HHMM
    guard parse_digits(s, idx + 1, 2) is Some(h) &&
      parse_digits(s, idx + 3, 2) is Some(m) else {
      return None
    }
    (h, m)
  } else if tz_rem == 3 {
    // +HH
    guard parse_digits(s, idx + 1, 2) is Some(h) else { return None }
    (h, 0)
  } else {
    return None
  }
  if tzh > 23 || tzm > 59 {
    return None
  }
  let offset_secs = sign * (tzh.to_int64() * 3600L + tzm.to_int64() * 60L)
  // Local time = UTC + offset => UTC = local - offset
  Some(base - offset_secs)
}

///|
/// Parse a date-only `YYYY-MM-DD` string as midnight UTC Unix seconds.
fn parse_date_only_utc(raw : StringView) -> Int64? {
  let s = raw.trim()
  guard s.length() == 10 && s[4] == '-' && s[7] == '-' else { return None }
  guard parse_digits(s, 0, 4) is Some(year) &&
    parse_digits(s, 5, 2) is Some(month) &&
    parse_digits(s, 8, 2) is Some(day) else {
    return None
  }
  let max_day = days_in_month(year, month)
  if month < 1 || month > 12 || day < 1 || day > max_day {
    return None
  }
  Some(days_from_civil(year, month, day) * 86400L)
}

///|
/// Return true if `s` parses as a valid timestamp or `YYYY-MM-DD` date.
pub fn is_parseable_timestamp(s : StringView) -> Bool {
  parse_timestamp_utc(s) is Some(_) || parse_date_only_utc(s) is Some(_)
}

///|
/// Compare two timestamp strings with a strict total order using UTC epoch seconds.
/// Handles mixed ISO-8601 (`T` + offset), Untappd (` ` UTC), and `YYYY-MM-DD` strings.
/// Parseable timestamps always sort before unparseable strings to prevent transitivity cycles.
pub fn compare_timestamps(a : StringView, b : StringView) -> Int32 {
  let ea = match parse_timestamp_utc(a) {
    Some(v) => Some(v)
    None => parse_date_only_utc(a)
  }
  let eb = match parse_timestamp_utc(b) {
    Some(v) => Some(v)
    None => parse_date_only_utc(b)
  }
  match (ea, eb) {
    (Some(x), Some(y)) => if x != y { x.compare(y) } else { a.compare(b) }
    (Some(_), None) => -1
    (None, Some(_)) => 1
    (None, None) => a.compare(b)
  }
}

///|
/// Return the chronologically earlier timestamp, preferring parseable values over unparseable/empty strings.
pub fn min_timestamp(a : String, b : String) -> String {
  if a.is_empty() {
    return b
  }
  if b.is_empty() {
    return a
  }
  match (is_parseable_timestamp(a), is_parseable_timestamp(b)) {
    (true, false) => a
    (false, true) => b
    _ => if compare_timestamps(a, b) <= 0 { a } else { b }
  }
}

///|
/// Return the chronologically later timestamp, preferring parseable values over unparseable/empty strings.
pub fn max_timestamp(a : String, b : String) -> String {
  if a.is_empty() {
    return b
  }
  if b.is_empty() {
    return a
  }
  match (is_parseable_timestamp(a), is_parseable_timestamp(b)) {
    (true, false) => a
    (false, true) => b
    _ => if compare_timestamps(a, b) >= 0 { a } else { b }
  }
}

///|
/// Compute duration in minutes between two timestamps, returning `None`
/// if either timestamp is unparseable or `end < start`.
pub fn duration_minutes_checked(
  start : StringView,
  end : StringView,
) -> Double? {
  match (parse_timestamp_utc(start), parse_timestamp_utc(end)) {
    (Some(a), Some(b)) if b >= a => Some((b - a).to_double() / 60.0)
    _ => None
  }
}

///|
/// Compute non-negative duration in minutes between two timestamps (0.0 on invalid/inverted input).
pub fn duration_minutes(start : StringView, end : StringView) -> Double {
  duration_minutes_checked(start, end).unwrap_or(0.0)
}
