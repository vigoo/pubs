///|
test "parse_timestamp_utc parses ISO-8601 offsets, basic offsets, and Untappd UTC" {
  let a = @timeutil.parse_timestamp_utc("2024-06-08T11:36:01.000-10:00")
  let b = @timeutil.parse_timestamp_utc("2024-06-08T21:36:01Z")
  let c = @timeutil.parse_timestamp_utc("2024-06-08 21:36:01")
  let d = @timeutil.parse_timestamp_utc("2024-06-08T11:36:01-1000")
  let e = @timeutil.parse_timestamp_utc("2024-06-08T11:36:01-10")
  assert_eq(a, b)
  assert_eq(b, c)
  assert_eq(c, d)
  assert_eq(d, e)
}

///|
test "parse_timestamp_utc rejects malformed dates, delimiters, and trailing garbage" {
  assert_eq(@timeutil.parse_timestamp_utc("2024X06Y08Z11Q36W01"), None)
  assert_eq(@timeutil.parse_timestamp_utc("2023-02-29T12:00:00Z"), None)
  assert_true(@timeutil.parse_timestamp_utc("2024-02-29T12:00:00Z") is Some(_))
  assert_eq(@timeutil.parse_timestamp_utc("2024-13-01T12:00:00Z"), None)
  assert_eq(@timeutil.parse_timestamp_utc("2024-06-08T25:00:00Z"), None)
  assert_eq(@timeutil.parse_timestamp_utc("2024-06-08T11:36:01GARBAGE"), None)
  assert_eq(@timeutil.parse_timestamp_utc("2024-06-08T11:36:01."), None)
  assert_eq(@timeutil.parse_timestamp_utc("2024-06-08T11:36:01+99:00"), None)
}

///|
test "compare_timestamps orders mixed ISO-8601 and Untappd timestamps chronologically" {
  // 19:00Z is BEFORE 20:15 UTC even though 'T' > ' ' lexicographically
  assert_true(
    @timeutil.compare_timestamps("2022-06-05T19:00:00Z", "2022-06-05 20:15:00") <
    0,
  )
  // 20:00+02:00 (18:00Z) is BEFORE 19:00+01:00 (18:00Z equal) / 19:30+01:00 (18:30Z)
  assert_true(
    @timeutil.compare_timestamps(
      "2024-10-27T20:00:00+02:00", "2024-10-27T19:30:00+01:00",
    ) <
    0,
  )
}

///|
test "utc_date_from_unix_ms formats epoch and modern dates accurately" {
  assert_eq(@timeutil.utc_date_from_unix_ms(0L), "1970-01-01")
  // 2026-12-10T00:00:00Z = 1796860800s
  assert_eq(@timeutil.utc_date_from_unix_ms(1796860800000L), "2026-12-10")
}

///|
test "duration_minutes_checked rejects invalid and inverted ranges" {
  assert_eq(
    @timeutil.duration_minutes_checked(
      "2024-06-08T13:06:01Z", "2024-06-08T11:36:01Z",
    ),
    None,
  )
  assert_eq(
    @timeutil.duration_minutes_checked("invalid", "2024-06-08T11:36:01Z"),
    None,
  )
  let d = @timeutil.duration_minutes(
    "2024-06-08T11:36:01.000-10:00", "2024-06-08T13:06:01.000-10:00",
  )
  assert_true((d - 90.0).abs() < 0.01)
}

///|
test "compare_timestamps satisfies strict weak ordering across valid and invalid timestamps" {
  let a = "2024-06-08T10:00:00+02:00" // 08:00Z
  let b = "2024-06-08 09:00:00" // 09:00Z
  let c = "2024-06-08-invalid" // unparseable
  assert_true(@timeutil.compare_timestamps(a, b) < 0)
  assert_true(@timeutil.compare_timestamps(b, c) < 0)
  // Transitivity: a < b and b < c implies a < c (never cyclic!)
  assert_true(@timeutil.compare_timestamps(a, c) < 0)
  assert_eq(@timeutil.min_timestamp(c, b), b)
  assert_eq(@timeutil.max_timestamp(c, b), b)
}
