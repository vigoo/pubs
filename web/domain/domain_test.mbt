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
