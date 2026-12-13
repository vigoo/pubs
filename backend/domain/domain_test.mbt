///|
test "is_valid_coords accepts valid bounds and rejects NaN/Inf/out-of-range" {
  assert_true(@domain.is_valid_coords(0.0, 0.0))
  assert_true(@domain.is_valid_coords(43.5485, 10.3106))
  assert_true(@domain.is_valid_coords(-90.0, 180.0))
  assert_true(@domain.is_valid_coords(90.0, -180.0))
  assert_false(@domain.is_valid_coords(90.1, 0.0))
  assert_false(@domain.is_valid_coords(-90.1, 0.0))
  assert_false(@domain.is_valid_coords(0.0, 180.1))
  assert_false(@domain.is_valid_coords(0.0, -180.1))
  assert_false(@domain.is_valid_coords(0.0 / 0.0, 10.0))
  assert_false(@domain.is_valid_coords(1.0 / 0.0, 10.0))
}

///|
test "safe_http_url allows http/https and rejects unsafe schemes, userinfo, backslashes, quotes" {
  assert_eq(
    @domain.safe_http_url("  https://example.com/pub?a=1  "),
    Some("https://example.com/pub?a=1"),
  )
  assert_eq(
    @domain.safe_http_url("http://pubs.local:9006"),
    Some("http://pubs.local:9006"),
  )
  assert_eq(@domain.safe_http_url("javascript:alert(1)"), None)
  assert_eq(@domain.safe_http_url("data:text/html,hi"), None)
  assert_eq(@domain.safe_http_url("https:///no-host"), None)
  assert_eq(@domain.safe_http_url("https://"), None)
  assert_eq(@domain.safe_http_url("https://:443/path"), None)
  assert_eq(@domain.safe_http_url("https://user@evil.com"), None)
  assert_eq(@domain.safe_http_url("https://\\evil.com"), None)
  assert_eq(@domain.safe_http_url("https://example.com/a\"b"), None)
  assert_eq(@domain.safe_http_url("https://example.com/has space"), None)
  assert_eq(@domain.safe_http_url("   "), None)
}

///|
test "slug_key normalizes ASCII, folds Latin diacritics, and differentiates non-Latin scripts" {
  assert_eq(@domain.slug_key("  United States  "), "united-states")
  assert_eq(@domain.slug_key("Piano B -- Craft Beer!"), "piano-b-craft-beer")
  assert_eq(@domain.slug_key("Other / Unspecified"), "other-unspecified")
  assert_eq(@domain.slug_key("!!!"), "")
  // European diacritics
  assert_eq(@domain.slug_key("München"), "munchen")
  assert_eq(@domain.slug_key("Łódź"), "lodz")
  assert_eq(@domain.slug_key("Győr"), "gyor")
  assert_eq(@domain.slug_key("Pécs"), "pecs")
  assert_eq(@domain.slug_key("São Paulo"), "sao-paulo")
  assert_eq(@domain.slug_key("Straße"), "strasse")
  assert_eq(@domain.slug_key("Brașov"), "brasov")
  assert_eq(@domain.slug_key("Constanța"), "constanta")
  assert_eq(@domain.slug_key("Paralŀel"), "parallel")
  // Non-Latin scripts produce non-empty distinct hashes
  let tokyo = @domain.slug_key("東京")
  let osaka = @domain.slug_key("大阪")
  let moscow = @domain.slug_key("Москва")
  assert_true(tokyo.has_prefix("u-"))
  assert_true(osaka.has_prefix("u-"))
  assert_true(moscow.has_prefix("u-"))
  assert_true(tokyo != osaka)
  assert_true(tokyo != moscow)
  assert_true(osaka != moscow)
  // Determinism
  assert_eq(@domain.slug_key("東京"), tokyo)
}

///|
test "truncate_chars and trim_truncate handle Unicode safely" {
  assert_eq(@domain.truncate_chars("  hello world  ", 5), "  hel")
  assert_eq(@domain.trim_truncate("  hello world  ", 5), "hello")
  assert_eq(@domain.truncate_chars("🍺🍻🍺", 2), "🍺🍻")
  assert_eq(@domain.truncate_chars("abc", 0), "")
}

///|
test "is_email_allowlisted matches case-insensitively, trims, and supports comma/semicolon lists" {
  let allowed = [
    "Editor@Local.Test", "  friend@example.com, second@example.com ; third@example.com ",
  ]
  assert_true(@domain.is_email_allowlisted("editor@local.test", allowed))
  assert_true(@domain.is_email_allowlisted("  FRIEND@EXAMPLE.COM", allowed))
  assert_true(@domain.is_email_allowlisted("second@example.com", allowed))
  assert_true(@domain.is_email_allowlisted("THIRD@EXAMPLE.COM", allowed))
  assert_false(@domain.is_email_allowlisted("stranger@example.com", allowed))
  assert_false(@domain.is_email_allowlisted("   ", allowed))
}

///|
test "normalize_flags trims, drops empties, and deduplicates" {
  assert_eq(
    @domain.normalize_flags([" closed ", "", "  ", "closed", "craft_beer"]),
    ["closed", "craft_beer"],
  )
}

///|
test "normalize_country folds Title-Case and uppercase non-ASCII country names" {
  assert_eq(@domain.normalize_country("Österreich"), "Austria")
  assert_eq(@domain.normalize_country("Česko"), "Czechia")
  assert_eq(@domain.normalize_country("Česká republika"), "Czechia")
  assert_eq(@domain.normalize_country("MAGYARORSZÁG"), "Hungary")
  assert_eq(@domain.normalize_country("Ελλάδα"), "Greece")
  assert_eq(@domain.normalize_country("Ελλα\u{0301}δα"), "Greece")
  assert_eq(@domain.normalize_country("日本"), "Japan")
}

///|
test "is_safe_place_id and is_safe_google_place_id reject path traversal and bad chars" {
  assert_true(@domain.is_safe_place_id("google:ChIJ123_abc-9"))
  assert_true(@domain.is_safe_place_id("manual:piano-b-1"))
  assert_false(@domain.is_safe_place_id(""))
  assert_false(@domain.is_safe_place_id("."))
  assert_false(@domain.is_safe_place_id(".."))
  assert_false(@domain.is_safe_place_id("a/b"))
  assert_false(@domain.is_safe_place_id("a\\b"))
  assert_false(@domain.is_safe_place_id("a?b=1"))
  assert_false(@domain.is_safe_place_id("a#frag"))
  assert_false(@domain.is_safe_place_id("a%20b"))
  assert_false(@domain.is_safe_place_id("has space"))

  assert_true(@domain.is_safe_google_place_id("ChIJ123_abc-9="))
  assert_false(@domain.is_safe_google_place_id(""))
  assert_false(@domain.is_safe_google_place_id(".."))
  assert_false(@domain.is_safe_google_place_id("google:ChIJ123"))
  assert_false(@domain.is_safe_google_place_id("ChIJ123/../x"))
}

///|
test "finite_double_opt and nonneg_finite_double sanitize NaN/Inf/negative" {
  assert_eq(@domain.finite_double_opt(Some(4.25)), Some(4.25))
  assert_eq(@domain.finite_double_opt(Some(0.0 / 0.0)), None)
  assert_eq(@domain.finite_double_opt(Some(1.0 / 0.0)), None)
  assert_eq(@domain.finite_double_opt(None), None)
  assert_eq(@domain.nonneg_finite_double(12.5), 12.5)
  assert_eq(@domain.nonneg_finite_double(-5.0), 0.0)
  assert_eq(@domain.nonneg_finite_double(0.0 / 0.0), 0.0)
  assert_eq(@domain.nonneg_finite_double(1.0 / 0.0), 0.0)
}

///|
test "format_utc_iso_from_epoch_secs handles epoch, pre-1970, leap year, and century dates" {
  assert_eq(@domain.format_utc_iso_from_epoch_secs(0L), "1970-01-01T00:00:00Z")
  assert_eq(
    @domain.format_utc_iso_from_epoch_secs(-86400L),
    "1969-12-31T00:00:00Z",
  )
  assert_eq(
    @domain.format_utc_iso_from_epoch_secs(1700000000L),
    "2023-11-14T22:13:20Z",
  )
  assert_eq(
    @domain.format_utc_iso_from_epoch_secs(1709210096L),
    "2024-02-29T12:34:56Z",
  )
  // 2100-03-01T00:00:00Z (2100 is NOT a leap year) = 4107542400
  assert_eq(
    @domain.format_utc_iso_from_epoch_secs(4107542400L),
    "2100-03-01T00:00:00Z",
  )
}

///|
test "parse_rfc2822_to_utc_iso and normalize_csv_timestamp_to_iso validate dates and TZs" {
  assert_eq(
    @domain.parse_rfc2822_to_utc_iso("Fri, 10 Dec 2026 20:00:00 +0000"),
    Some("2026-12-10T20:00:00Z"),
  )
  assert_eq(
    @domain.parse_rfc2822_to_utc_iso("Fri, 10 Dec 2026 20:00:00 -0500"),
    Some("2026-12-11T01:00:00Z"),
  )
  assert_eq(@domain.parse_rfc2822_to_utc_iso("29 Feb 2025 12:00:00 +0000"), None)
  assert_eq(
    @domain.parse_rfc2822_to_utc_iso("29 Feb 2024 12:00:00 GMT"),
    Some("2024-02-29T12:00:00Z"),
  )
  assert_eq(@domain.parse_rfc2822_to_utc_iso("10 Dec 2026 20:00:00 BOGUS"), None)
  assert_eq(@domain.parse_rfc2822_to_utc_iso("10 Dec 2026 20:00:00 +9999"), None)
  assert_eq(
    @domain.parse_rfc2822_to_utc_iso("10 Dec 26 20:00:00 +0000"),
    Some("2026-12-10T20:00:00Z"),
  )
  assert_eq(
    @domain.parse_rfc2822_to_utc_iso("Fri,\t10\tDEC\t2026\t20:00:00\t+0000"),
    Some("2026-12-10T20:00:00Z"),
  )
  assert_eq(
    @domain.parse_rfc2822_to_utc_iso("10 Dec 2026 20:00:00 +0000 JUNK +0000"),
    None,
  )
  assert_eq(
    @domain.parse_rfc2822_to_utc_iso("10 Dec 2026 20:00:00+9999 +0000"),
    None,
  )
  assert_eq(
    @domain.parse_rfc2822_to_utc_iso("10 Dec 2026 2:3:4 +0000"),
    None,
  )
  assert_eq(
    @domain.normalize_csv_timestamp_to_iso("2026-05-01 20:00:00"),
    "2026-05-01T20:00:00Z",
  )
  assert_eq(
    @domain.normalize_csv_timestamp_to_iso("abcd-ef-gh ij:kl:mn"),
    "abcd-ef-gh ij:kl:mn",
  )
}

///|
test "PlaceId, CountryKey, and TownKey enforce domain key invariants" {
  assert_eq(@domain.PlaceId::parse("  manual:pub-1  ").map(@domain.PlaceId::as_str), Ok("manual:pub-1"))
  assert_true(@domain.PlaceId::parse("../bad") is Err(_))
  assert_eq(@domain.CountryKey::from_name("United States").as_str(), "united-states")
  assert_eq(@domain.CountryKey::from_name("   ").as_str(), "unknown")
  assert_eq(@domain.TownKey::from_name("München").as_str(), "munchen")
  assert_eq(@domain.TownKey::from_name("!!!").as_str(), "unspecified")
}

///|
test "normalize_selected_enrichment_fields validates, deduplicates, and rejects empty/unknown" {
  assert_eq(@domain.normalize_selected_enrichment_fields(None), Ok(None))
  assert_true(@domain.enrichment_field_selected(None, "website"))
  assert_eq(
    @domain.normalize_selected_enrichment_fields(
      Some([" website ", "notes", "website", ""]),
    ),
    Ok(Some(["website", "notes"])),
  )
  assert_true(
    @domain.enrichment_field_selected(Some(["website", "notes"]), "website"),
  )
  assert_false(
    @domain.enrichment_field_selected(Some(["website", "notes"]), "address"),
  )
  assert_true(@domain.normalize_selected_enrichment_fields(Some([])) is Err(_))
  assert_true(
    @domain.normalize_selected_enrichment_fields(Some(["  "])) is Err(_),
  )
  assert_true(
    @domain.normalize_selected_enrichment_fields(Some(["website", "bogus"]))
    is Err(_),
  )
}

///|
test "normalize_user_email validates and normalizes addresses" {
  assert_eq(
    @domain.normalize_user_email("  Alice.Smith@Example.COM "),
    Ok("alice.smith@example.com"),
  )
  assert_true(@domain.normalize_user_email("") is Err(_))
  assert_true(@domain.normalize_user_email("no-at-sign") is Err(_))
  assert_true(@domain.normalize_user_email("a@b@c.com") is Err(_))
  assert_true(@domain.normalize_user_email("a@localhost") is Err(_))
  assert_true(@domain.normalize_user_email("a@.example.com") is Err(_))
  assert_true(@domain.normalize_user_email("a b@example.com") is Err(_))
  assert_true(@domain.normalize_user_email("🍺@.com") is Err(_))
  assert_eq(@domain.normalize_user_email("🍺🍺@a.b"), Ok("🍺🍺@a.b"))
}
