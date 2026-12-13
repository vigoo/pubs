///|
fn make_place(
  id~ : String,
  name~ : String,
  category~ : @domain.PlaceCategory,
  status~ : @domain.PlaceStatus = Inbox,
  city? : String,
  country? : String,
  location? : @domain.GeoPoint,
  relevance_score~ : Int32 = 80,
  untappd_checkin_count~ : Int32 = 0,
  visit_count~ : Int32 = 1,
  notes? : String,
) -> @domain.Place {
  {
    id,
    status,
    name,
    category,
    relevance_score,
    sources: [Timeline],
    city,
    country,
    address: None,
    location,
    google_place_id: None,
    google_maps_uri: None,
    google_primary_type: None,
    google_types: [],
    business_status: Some("OPERATIONAL"),
    website: None,
    visit_count,
    first_seen: None,
    last_seen: None,
    total_duration_minutes: 60.0,
    untappd_checkin_count,
    untappd_unique_beers: untappd_checkin_count,
    untappd_avg_rating: None,
    untappd_beers: [],
    exposure_mentions: [],
    photos: [],
    flags: [],
    notes,
    manually_edited: None,
  }
}

///|
test "safe_http_url strictly allows http/https with host and blocks XSS schemes" {
  assert_eq(
    @domain.safe_http_url("https://example.com/pub?a=1"),
    Some("https://example.com/pub?a=1"),
  )
  assert_eq(
    @domain.safe_http_url("  http://pub.example  "),
    Some("http://pub.example"),
  )
  assert_eq(@domain.safe_http_url("https://"), None)
  assert_eq(@domain.safe_http_url("https:///path"), None)
  assert_eq(@domain.safe_http_url("javascript:alert(1)"), None)
  assert_eq(@domain.safe_http_url("JAVASCRIPT:alert(1)"), None)
  assert_eq(
    @domain.safe_http_url("data:text/html,<script>alert(1)</script>"),
    None,
  )
  assert_eq(@domain.safe_http_url("vbscript:msgbox(1)"), None)
  assert_eq(@domain.safe_http_url("https://evil.com/\nfoo"), None)
  assert_eq(@domain.safe_http_url("https://evil.com/a\u{00A0}b"), None)
  assert_eq(@domain.safe_http_url(""), None)
}

///|
test "format_one_decimal handles positive, negative, zero, NaN, and huge doubles" {
  assert_eq(@domain.format_one_decimal(4.26), "4.3")
  assert_eq(@domain.format_one_decimal(0.0), "0.0")
  assert_eq(@domain.format_one_decimal(-1.26), "-1.3")
  assert_eq(@domain.format_one_decimal(-0.04), "0.0")
  assert_eq(@domain.format_one_decimal(0.0 / 0.0), "—")
  assert_eq(@domain.format_one_decimal(1.0e20), "—")
}

///|
test "short_date extracts ISO YYYY-MM-DD prefixes safely" {
  assert_eq(@domain.short_date("2024-06-08T19:30:00Z"), "2024-06-08")
  assert_eq(@domain.short_date("  2024-06-08 20:15:00  "), "2024-06-08")
  assert_eq(@domain.short_date("June 2024"), "June 2024")
  assert_eq(@domain.short_date("   "), "")
}

///|
test "normalize_text folds European diacritics, NFD marks, Cyrillic, Greek, and Icelandic" {
  assert_eq(
    @domain.normalize_text("Gdańsk Plzeň Straße Hội An"),
    "gdansk plzen strasse hoi an",
  )
  assert_eq(@domain.normalize_text("Élesztő"), "eleszto")
  assert_eq(@domain.normalize_text("Cafe\u{0301} 🍺"), "cafe")
  assert_eq(
    @domain.normalize_text("БИРА"),
    @domain.normalize_text("бира"),
  )
  assert_eq(
    @domain.normalize_text("ΑΘΗΝΑ"),
    @domain.normalize_text("αθηνα"),
  )
  assert_eq(@domain.normalize_text("Þórðarson"), "thordarson")
}

///|
test "place_location_label handles blank city strings without dropping country" {
  let p = make_place(
    id="1",
    name="Pub",
    category=CraftBeer,
    city="",
    country="Hungary",
  )
  assert_eq(@domain.place_location_label(p), "Hungary")
}

///|
test "CatalogSnapshot allocates unique monotonic revs, deduplicates IDs, and supports upsert/remove" {
  let p1 = make_place(id="p1", name="Old Name", category=CraftBeer)
  let p1_dup = make_place(id="p1", name="New Name", category=CraftBeer)
  let p2 = make_place(id="p2", name="Rock Spot", category=RockClub)
  let s1 = @domain.CatalogSnapshot::from_places([p1, p1_dup])
  let s2 = @domain.CatalogSnapshot::from_places([p1_dup])
  // Centrally allocated revs never collide across distinct snapshots
  assert_true(s1 != s2)
  assert_eq(s1.places.length(), 1)
  assert_eq(s1.get("p1").map(p => p.name), Some("New Name"))
  let s3 = s1.upsert_place(p2)
  assert_true(s3 != s1)
  assert_eq(s3.places.length(), 2)
  assert_eq(s3.get("p2").map(p => p.name), Some("Rock Spot"))
  let s4 = s3.remove_place("p1")
  assert_eq(s4.places.length(), 1)
  assert_true(s4.get("p1") is None)
  assert_true(s4.get("p2") is Some(_))
}

///|
test "compute_catalog_view supports multi-word cross-field search, WorkspaceMode filtering, and town sorting" {
  let p1 = make_place(
    id="p1",
    name="Alpha Pub",
    category=CraftBeer,
    city="Gdańsk",
    country="Poland",
    location={ lat: 54.35, lng: 18.65, },
    relevance_score=60,
    untappd_checkin_count=1,
  )
  let p2 = make_place(
    id="p2",
    name="Zeta Taproom",
    category=CraftBeer,
    status=Included,
    city="Gdańsk",
    country="Poland",
    location={ lat: 54.36, lng: 18.66, },
    relevance_score=95,
    untappd_checkin_count=8,
    notes="Best stout in Tricity",
  )
  let p3 = make_place(
    id="p3",
    name="Ignored Mall",
    category=CraftBeer,
    status=Ignored,
    city="Gdańsk",
    country="Poland",
  )
  let snap = @domain.CatalogSnapshot::from_places([p1, p2, p3])
  // Browse mode hides Ignored places
  let view = @domain.compute_catalog_view(
    1,
    snap,
    @domain.FilterState::default(),
    mode=Browse,
  )
  assert_eq(view.counts.all, 2)
  assert_eq(view.visible_country_count, 1)
  assert_eq(view.country_tree[0].towns[0].places[0].id, "p2")
  // TriageInbox mode shows only Inbox places
  let inbox_view = @domain.compute_catalog_view(
    2,
    snap,
    @domain.FilterState::default(),
    mode=TriageInbox,
  )
  assert_eq(inbox_view.tree_places.length(), 1)
  assert_eq(inbox_view.tree_places[0].id, "p1")
  // Multi-word cross-field search ("gdansk stout") matches across city + notes
  let q_view = @domain.compute_catalog_view(3, snap, {
    ..@domain.FilterState::default(),
    query: "gdansk stout",
  })
  assert_eq(q_view.tree_places.length(), 1)
  assert_eq(q_view.tree_places[0].id, "p2")
}

///|
test "compute_bounds and places_to_geojson handle empty, invalid, and >180 degree spans" {
  assert_eq(@domain.compute_bounds([]), None)
  let bad = make_place(id="b", name="Bad", category=PubBar, location={
    lat: 999.0,
    lng: 0.0,
  })
  assert_eq(@domain.compute_bounds([bad]), None)
  assert_eq(
    @domain.places_to_geojson([bad]),
    "{\"type\":\"FeatureCollection\",\"features\":[]}",
  )
  let west = make_place(id="w", name="SF", category=CraftBeer, location={
    lat: 37.77,
    lng: -122.42,
  })
  let east = make_place(id="e", name="Tokyo", category=RockClub, location={
    lat: 35.68,
    lng: 139.76,
  })
  // Span > 180° returns None so caller resets to world view
  assert_eq(@domain.compute_bounds([west, east]), None)
  assert_true(@domain.compute_bounds([west]) is Some(_))
}

///|
test "decode_catalog_json rejects malformed JSON cleanly" {
  assert_true(@domain.decode_catalog_json("{not valid") is Err(Decode(_)))
  assert_true(@domain.decode_catalog_json("[]") is Ok(_))
}

///|
test "Golem wire JSON codecs round-trip PascalCase enums, snake_case legacy enums, and PatchField" {
  assert_eq(@domain.PlaceCategory::from_wire("CraftBeer"), CraftBeer)
  assert_eq(@domain.PlaceCategory::from_wire("craft_beer"), CraftBeer)
  assert_eq(ToJson::to_json(@domain.PlaceCategory::RockClub).stringify(), "\"RockClub\"")
  assert_eq(@domain.PlaceStatus::from_wire("Included"), Included)
  assert_eq(@domain.PlaceStatus::from_wire("Deleted"), Deleted)
  assert_eq(ToJson::to_json(@domain.PlaceStatus::Included).stringify(), "\"Included\"")
  let keep : @domain.PatchField[String] = Keep
  let clear : @domain.PatchField[String] = Clear
  let set_v : @domain.PatchField[String] = Set("Livorno")
  assert_eq(ToJson::to_json(keep).stringify(), "\"Keep\"")
  assert_eq(ToJson::to_json(clear).stringify(), "\"Clear\"")
  assert_eq(ToJson::to_json(set_v).stringify(), "{\"Set\":\"Livorno\"}")
  let dec_set : @domain.PatchField[String] = @json.from_json(
    @json.parse("{\"Set\":\"Pisa\"}"),
  )
  assert_eq(dec_set, Set("Pisa"))
  let dec_keep : @domain.PatchField[String] = @json.from_json(
    @json.parse("\"Keep\""),
  )
  assert_eq(dec_keep, Keep)
}

///|
test "parse_api_error_response maps Golem ApiError JSON variants and HTTP codes" {
  assert_eq(@domain.parse_api_error_response(401, ""), Unauthorized)
  assert_eq(
    @domain.parse_api_error_response(500, "{\"Forbidden\":\"Not allowlisted\"}"),
    Forbidden("Not allowlisted"),
  )
  assert_eq(
    @domain.parse_api_error_response(500, "{\"Validation\":\"Name required\"}"),
    Validation("Name required"),
  )
  assert_eq(
    @domain.parse_api_error_response(500, "{\"Conflict\":\"Duplicate place\"}"),
    Conflict("Duplicate place"),
  )
  assert_eq(
    @domain.parse_api_error_response(500, "{\"NotFound\":\"Missing\"}"),
    NotFound("Missing"),
  )
  assert_eq(
    @domain.parse_api_error_response(500, "{\"Upstream\":\"LLM timeout\"}"),
    Upstream("LLM timeout"),
  )
}

///|
test "format_coord formats coordinates to 6 decimals safely" {
  assert_eq(@domain.format_coord(43.5535), "43.553500")
  assert_eq(@domain.format_coord(-4.225), "-4.225000")
  assert_eq(@domain.format_coord(0.0), "0.000000")
  assert_eq(@domain.format_coord(999.0), "")
}

///|
test "strip_null_object_fields decodes Golem explicit-null JSON payloads for Place and SessionInfo" {
  let sess_json = "{\"authenticated\":true,\"can_edit\":true,\"banned\":false,\"ban_reason\":null,\"email\":\"editor@local.test\",\"name\":\"Local Editor\",\"picture\":null}"
  let sess : @domain.SessionInfo = @json.from_json(
    @domain.strip_null_object_fields(@json.parse(sess_json)),
  )
  assert_eq(sess.authenticated, true)
  assert_eq(sess.can_edit, true)
  assert_eq(sess.banned, false)
  assert_eq(sess.ban_reason, None)
  assert_eq(sess.picture, None)
  let place_json = "[{\"id\":\"p1\",\"status\":\"Inbox\",\"name\":\"Fans\",\"category\":\"RockClub\",\"relevance_score\":80,\"sources\":[\"Timeline\"],\"city\":\"Sofia\",\"country\":\"Bulgaria\",\"address\":null,\"location\":{\"lat\":42.69,\"lng\":23.32},\"google_place_id\":null,\"google_maps_uri\":null,\"google_primary_type\":null,\"google_types\":[],\"business_status\":null,\"website\":null,\"visit_count\":1,\"first_seen\":null,\"last_seen\":null,\"total_duration_minutes\":30.0,\"untappd_checkin_count\":0,\"untappd_unique_beers\":0,\"untappd_avg_rating\":null,\"untappd_beers\":[],\"exposure_mentions\":[],\"photos\":[],\"flags\":[],\"notes\":null,\"manually_edited\":false}]"
  let snap = @domain.decode_catalog_json(place_json)
  assert_true(snap is Ok(_))
  if snap is Ok(s) {
    assert_eq(s.places.length(), 1)
    assert_eq(s.places[0].name, "Fans")
    assert_eq(s.places[0].website, None)
  }
}

///|
test "parse_api_error_response maps Golem HTTP 400 ErrorsBody into Validation" {
  assert_eq(
    @domain.parse_api_error_response(
      400,
      "{\"code\":\"BadRequest\",\"errors\":[\"missing field name\",\"invalid category\"]}",
    ),
    Validation("missing field name; invalid category"),
  )
}

///|
test "decode_backup_json validates format, schema_version, and explicit nulls" {
  let valid_json = "{\"format\":\"pubs-backup\",\"schema_version\":1,\"exported_at\":\"2026-12-12T13:20:22Z\",\"exported_by\":\"editor@local.test\",\"next_manual_seq\":4,\"places\":[{\"id\":\"p1\",\"status\":\"Included\",\"name\":\"Piano B\",\"category\":\"CraftBeer\",\"relevance_score\":90,\"sources\":[\"Manual\"],\"city\":\"Livorno\",\"country\":\"Italy\",\"address\":null,\"location\":{\"lat\":43.5535,\"lng\":10.3085},\"google_place_id\":null,\"google_maps_uri\":null,\"google_primary_type\":null,\"google_types\":[],\"business_status\":null,\"website\":null,\"visit_count\":0,\"first_seen\":null,\"last_seen\":null,\"total_duration_minutes\":0.0,\"untappd_checkin_count\":0,\"untappd_unique_beers\":0,\"untappd_avg_rating\":null,\"untappd_beers\":[],\"exposure_mentions\":[],\"photos\":[],\"flags\":[],\"notes\":null,\"manually_edited\":true}],\"tombstones\":[],\"deleted_places\":[],\"sync_config\":{\"enabled\":false,\"interval_secs\":3600,\"rss_url_masked\":null}}"
  let ok = @domain.decode_backup_json(valid_json)
  assert_true(ok is Ok(_))
  if ok is Ok(snap) {
    assert_eq(snap.places.length(), 1)
    assert_eq(snap.places[0].name, "Piano B")
    assert_eq(snap.next_manual_seq, 4)
    assert_true(snap.sync_config is Some(_))
  }
  assert_true(@domain.decode_backup_json("   ") is Err(Validation(_)))
  let wrong_fmt = valid_json.replace(
    old="pubs-backup",
    new="other-backup",
  )
  assert_true(@domain.decode_backup_json(wrong_fmt) is Err(Validation(_)))
  let wrong_ver = valid_json.replace(
    old="\"schema_version\":1",
    new="\"schema_version\":99",
  )
  assert_true(@domain.decode_backup_json(wrong_ver) is Err(Validation(_)))
  let bad_cat = valid_json.replace(old="\"CraftBeer\"", new="\"CraftBeeer\"")
  assert_true(@domain.decode_backup_json(bad_cat) is Err(Validation(_)))
}

///|
test "backup_download_filename sanitizes ISO timestamps safely" {
  assert_eq(
    @domain.backup_download_filename("2026-12-12T13:20:22Z"),
    "pubs-backup-2026-12-12.json",
  )
  assert_eq(@domain.backup_download_filename(""), "pubs-backup.json")
}
