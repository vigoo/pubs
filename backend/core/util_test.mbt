///|
test "is_valid_coords accepts valid bounds and rejects NaN/Inf/out-of-range" {
  assert_true(@core.is_valid_coords(0.0, 0.0))
  assert_true(@core.is_valid_coords(43.5485, 10.3106))
  assert_true(@core.is_valid_coords(-90.0, 180.0))
  assert_true(@core.is_valid_coords(90.0, -180.0))
  assert_false(@core.is_valid_coords(90.1, 0.0))
  assert_false(@core.is_valid_coords(-90.1, 0.0))
  assert_false(@core.is_valid_coords(0.0, 180.1))
  assert_false(@core.is_valid_coords(0.0, -180.1))
  assert_false(@core.is_valid_coords(0.0 / 0.0, 10.0))
  assert_false(@core.is_valid_coords(1.0 / 0.0, 10.0))
}

///|
test "safe_http_url allows http/https and rejects unsafe schemes, userinfo, backslashes, quotes" {
  assert_eq(
    @core.safe_http_url("  https://example.com/pub?a=1  "),
    Some("https://example.com/pub?a=1"),
  )
  assert_eq(
    @core.safe_http_url("http://pubs.local:9006"),
    Some("http://pubs.local:9006"),
  )
  assert_eq(@core.safe_http_url("javascript:alert(1)"), None)
  assert_eq(@core.safe_http_url("data:text/html,hi"), None)
  assert_eq(@core.safe_http_url("https:///no-host"), None)
  assert_eq(@core.safe_http_url("https://"), None)
  assert_eq(@core.safe_http_url("https://:443/path"), None)
  assert_eq(@core.safe_http_url("https://user@evil.com"), None)
  assert_eq(@core.safe_http_url("https://\\evil.com"), None)
  assert_eq(@core.safe_http_url("https://example.com/a\"b"), None)
  assert_eq(@core.safe_http_url("https://example.com/has space"), None)
  assert_eq(@core.safe_http_url("   "), None)
}

///|
test "slug_key normalizes ASCII, folds Latin diacritics, and differentiates non-Latin scripts" {
  assert_eq(@core.slug_key("  United States  "), "united-states")
  assert_eq(@core.slug_key("Piano B -- Craft Beer!"), "piano-b-craft-beer")
  assert_eq(@core.slug_key("Other / Unspecified"), "other-unspecified")
  assert_eq(@core.slug_key("!!!"), "")
  // European diacritics
  assert_eq(@core.slug_key("München"), "munchen")
  assert_eq(@core.slug_key("Łódź"), "lodz")
  assert_eq(@core.slug_key("Győr"), "gyor")
  assert_eq(@core.slug_key("Pécs"), "pecs")
  assert_eq(@core.slug_key("São Paulo"), "sao-paulo")
  assert_eq(@core.slug_key("Straße"), "strasse")
  assert_eq(@core.slug_key("Brașov"), "brasov")
  assert_eq(@core.slug_key("Constanța"), "constanta")
  assert_eq(@core.slug_key("Paralŀel"), "parallel")
  // Non-Latin scripts produce non-empty distinct hashes
  let tokyo = @core.slug_key("東京")
  let osaka = @core.slug_key("大阪")
  let moscow = @core.slug_key("Москва")
  assert_true(tokyo.has_prefix("u-"))
  assert_true(osaka.has_prefix("u-"))
  assert_true(moscow.has_prefix("u-"))
  assert_true(tokyo != osaka)
  assert_true(tokyo != moscow)
  assert_true(osaka != moscow)
  // Determinism
  assert_eq(@core.slug_key("東京"), tokyo)
}

///|
test "is_email_allowlisted matches case-insensitively, trims, and supports comma/semicolon lists" {
  let allowed = ["Editor@Local.Test", "  friend@example.com, second@example.com ; third@example.com "]
  assert_true(@core.is_email_allowlisted("editor@local.test", allowed))
  assert_true(@core.is_email_allowlisted("  FRIEND@EXAMPLE.COM", allowed))
  assert_true(@core.is_email_allowlisted("second@example.com", allowed))
  assert_true(@core.is_email_allowlisted("THIRD@EXAMPLE.COM", allowed))
  assert_false(@core.is_email_allowlisted("stranger@example.com", allowed))
  assert_false(@core.is_email_allowlisted("   ", allowed))
}

///|
test "normalize_flags trims, drops empties, and deduplicates" {
  assert_eq(
    @core.normalize_flags([" closed ", "", "  ", "closed", "craft_beer"]),
    ["closed", "craft_beer"],
  )
}

///|
test "is_safe_place_id and is_safe_google_place_id reject path traversal and bad chars" {
  assert_true(@core.is_safe_place_id("google:ChIJ123_abc-9"))
  assert_true(@core.is_safe_place_id("manual:piano-b-1"))
  assert_false(@core.is_safe_place_id(""))
  assert_false(@core.is_safe_place_id("."))
  assert_false(@core.is_safe_place_id(".."))
  assert_false(@core.is_safe_place_id("a/b"))
  assert_false(@core.is_safe_place_id("a\\b"))
  assert_false(@core.is_safe_place_id("a?b=1"))
  assert_false(@core.is_safe_place_id("a#frag"))
  assert_false(@core.is_safe_place_id("a%20b"))
  assert_false(@core.is_safe_place_id("has space"))

  assert_true(@core.is_safe_google_place_id("ChIJ123_abc-9="))
  assert_false(@core.is_safe_google_place_id(""))
  assert_false(@core.is_safe_google_place_id(".."))
  assert_false(@core.is_safe_google_place_id("google:ChIJ123"))
  assert_false(@core.is_safe_google_place_id("ChIJ123/../x"))
}

///|
test "finite_double_opt and nonneg_finite_double sanitize NaN/Inf/negative" {
  assert_eq(@core.finite_double_opt(Some(4.25)), Some(4.25))
  assert_eq(@core.finite_double_opt(Some(0.0 / 0.0)), None)
  assert_eq(@core.finite_double_opt(Some(1.0 / 0.0)), None)
  assert_eq(@core.finite_double_opt(None), None)
  assert_eq(@core.nonneg_finite_double(12.5), 12.5)
  assert_eq(@core.nonneg_finite_double(-5.0), 0.0)
  assert_eq(@core.nonneg_finite_double(0.0 / 0.0), 0.0)
  assert_eq(@core.nonneg_finite_double(1.0 / 0.0), 0.0)
}

///|
test "format_utc_iso_from_epoch_secs handles epoch, pre-1970, leap year, and century dates" {
  assert_eq(@core.format_utc_iso_from_epoch_secs(0L), "1970-01-01T00:00:00Z")
  assert_eq(@core.format_utc_iso_from_epoch_secs(-86400L), "1969-12-31T00:00:00Z")
  assert_eq(
    @core.format_utc_iso_from_epoch_secs(1700000000L),
    "2023-11-14T22:13:20Z",
  )
  assert_eq(
    @core.format_utc_iso_from_epoch_secs(1709210096L),
    "2024-02-29T12:34:56Z",
  )
  // 2100-03-01T00:00:00Z (2100 is NOT a leap year) = 4107542400
  assert_eq(
    @core.format_utc_iso_from_epoch_secs(4107542400L),
    "2100-03-01T00:00:00Z",
  )
}
