///|
/// Format a Unix timestamp in milliseconds as a UTC `YYYY-MM-DD` date string.
pub fn utc_date_from_unix_ms(ms : Int64) -> String {
  let secs = if ms >= 0L { ms / 1000L } else { (ms - 999L) / 1000L }
  let m = @moondate.Moment::of_epoch(secs)
  match m.date() {
    Some(d) => d.to_string()
    None => "1970-01-01"
  }
}

///|
fn parse_moment(s : StringView) -> @moondate.Moment? {
  try Some(@moondate.parse(s)) catch {
    _ => try Some(@moondate.of_isoformat(s)) catch { _ => None }
  }
}

///|
/// Parse a strict ISO-8601 / RFC 3339 timestamp (`YYYY-MM-DDTHH:MM:SS[.fff](Z|+HH:MM|+HHMM|+HH)`)
/// or an Untappd UTC timestamp (`YYYY-MM-DD HH:MM:SS`) into UTC Unix seconds.
/// Rejects malformed delimiters, out-of-range dates/times, and trailing garbage.
pub fn parse_timestamp_utc(raw : StringView) -> Int64? {
  let s = raw.trim()
  guard s.length() >= 19 else { return None }
  match parse_moment(s) {
    Some(Zoned(_) as z) => z.epoch()
    Some(Plain(date~, time~)) =>
      @moondate.Moment::combine(date, time, zone=Utc).epoch()
    _ => None
  }
}

///|
/// Parse a date-only `YYYY-MM-DD` string as midnight UTC Unix seconds.
fn parse_date_only_utc(raw : StringView) -> Int64? {
  let s = raw.trim()
  guard s.length() == 10 else { return None }
  match (try Some(@moondate.parse(s)) catch { _ => None }) {
    Some(Day(date~)) =>
      @moondate.Moment::combine(date, @moondate.midnight, zone=Utc).epoch()
    _ => None
  }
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
