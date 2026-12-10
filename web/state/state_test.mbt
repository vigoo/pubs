///|
fn sample_snapshot() -> @domain.CatalogSnapshot {
  let p1 : @domain.Place = {
    id: "p1",
    status: Inbox,
    name: "Black Isle Bar",
    category: CraftBeer,
    relevance_score: 100,
    sources: [Timeline, Untappd, Exposure],
    city: Some("Inverness"),
    country: Some("United Kingdom"),
    address: Some("68 Church St"),
    location: Some({ lat: 57.479, lng: -4.225, }),
    google_place_id: None,
    google_maps_uri: Some("https://maps.google.com/?cid=1"),
    google_primary_type: Some("pub"),
    google_types: ["pub"],
    business_status: Some("OPERATIONAL"),
    website: None,
    visit_count: 5,
    first_seen: Some("2022-05-02"),
    last_seen: Some("2023-07-26"),
    total_duration_minutes: 900.0,
    untappd_checkin_count: 17,
    untappd_unique_beers: 14,
    untappd_avg_rating: Some(4.2),
    untappd_beers: [],
    exposure_mentions: [],
    photos: [],
    flags: [],
    notes: None,
  }
  let p2 : @domain.Place = {
    ..p1,
    id: "p2",
    name: "Legends",
    category: RockClub,
    city: Some("Edinburgh"),
    location: Some({ lat: 55.948, lng: -3.189, }),
    untappd_checkin_count: 2,
  }
  let p3 : @domain.Place = {
    ..p1,
    id: "p3",
    name: "No Coords Bar",
    category: PubBar,
    city: Some("Nowhere"),
    country: Some("Atlantis"),
    location: None,
    untappd_checkin_count: 0,
  }
  @domain.CatalogSnapshot::from_places([p1, p2, p3])
}

///|
test "init decouples InitMap + LoadCatalog, rejects stale request_id, and supports RetryLoadCatalog" {
  let (s0, e0) = @state.init_state()
  assert_eq(e0, [InitMap(Dark), LoadCatalog(1)])
  assert_eq(s0.load_state, Loading)
  // Stale request ID is ignored
  let (s_stale, e_stale) = @state.update(
    s0,
    CatalogLoaded(99, sample_snapshot()),
  )
  assert_eq(s_stale.load_state, Loading)
  assert_eq(e_stale, [])
  // Failure + retry increments request_id cleanly
  let (s_fail, _) = @state.update(s0, CatalogLoadFailed(1, Network("offline")))
  assert_true(s_fail.load_state is Failed(Network(_)))
  let (s_retry, e_retry) = @state.update(s_fail, RetryLoadCatalog)
  assert_eq(s_retry.load_state, Loading)
  assert_eq(s_retry.load_request_id, 2)
  assert_eq(e_retry, [LoadCatalog(2)])
  // Matching request_id succeeds and emits SyncMap (not InitMap)
  let (s1, e1) = @state.update(s_retry, CatalogLoaded(2, sample_snapshot()))
  assert_eq(s1.load_state, Ready)
  assert_eq(s1.derived.counts.all, 3)
  assert_true(e1.length() == 1 && e1[0] is SyncMap(_, ""))
}

///|
test "SelectCountry, SelectTown, SetCategory relaxation, and coord-less ResetMapView fallback" {
  let (s0, _) = @state.init_state()
  let (s1, _) = @state.update(s0, CatalogLoaded(1, sample_snapshot()))
  // Drill into Inverness
  let (s2, _) = @state.update(s1, SelectTown("United Kingdom", "Inverness"))
  assert_eq(s2.derived.map_places.length(), 1)
  // Switch to RockClub -> Inverness has 0 rock clubs -> relaxes to United Kingdom (Legends)
  let (s3, _) = @state.update(s2, SetCategory(RockClub))
  assert_eq(s3.filters.selected_country, Some("United Kingdom"))
  assert_eq(s3.filters.selected_town, None)
  assert_eq(s3.derived.map_places.length(), 1)
  assert_eq(s3.derived.map_places[0].id, "p2")
  // Selecting a country with only coord-less places falls back to ResetMapView instead of stalling camera
  let (s4, _) = @state.update(s1, SelectCountry("Atlantis"))
  let (_, e_atl) = @state.update(s4, ClearLocation)
  assert_true(e_atl.contains(ResetMapView(false)))
  let (_, e_atl2) = @state.update(s1, SelectCountry("Atlantis"))
  assert_true(e_atl2.contains(ResetMapView(false)))
}

///|
test "SelectPlace guards hidden places, closes on Escape/ToggleMobileSidebar, and reconciles on reload" {
  let (s0, _) = @state.init_state()
  let (s1, _) = @state.update(s0, CatalogLoaded(1, sample_snapshot()))
  let (s2, e2) = @state.update(s1, SelectPlace("p1"))
  assert_eq(s2.detail, Viewing("p1"))
  assert_true(e2.contains(SetMapSelected("p1")))
  assert_true(e2.contains(ScrollSidebarToPlace("p1")))
  assert_true(e2.contains(FocusDetailPanel))
  assert_true(e2.contains(SetBodyDetailOpen(true)))
  // Opening mobile sidebar closes detail so the two mobile sheets never collide
  let (s2_mob, e2_mob) = @state.update(s2, ToggleMobileSidebar)
  assert_eq(s2_mob.mobile_sidebar_open, true)
  assert_eq(s2_mob.detail, Closed)
  assert_true(e2_mob.contains(SetBodyDetailOpen(false)))
  // Filtering to RockClub hides p1; trying to select p1 is rejected
  let (s3, _) = @state.update(s2, SetCategory(RockClub))
  assert_eq(s3.detail, Closed)
  let (s3_hidden, e3_hidden) = @state.update(s3, SelectPlace("p1"))
  assert_eq(s3_hidden.detail, Closed)
  assert_eq(e3_hidden, [])
  // Escape closes an open detail drawer and restores focus
  let (s4, _) = @state.update(s3, SelectPlace("p2"))
  assert_eq(s4.detail, Viewing("p2"))
  let (s5, e5) = @state.update(s4, EscapePressed)
  assert_eq(s5.detail, Closed)
  assert_eq(e5, [
    SetMapSelected(""),
    SetBodyDetailOpen(false),
    RestorePlaceFocus("p2"),
  ])
  // Reloading catalog without p2 automatically closes Viewing("p2")
  let (s6, e6) = @state.update(
    s4,
    CatalogLoaded(1, @domain.CatalogSnapshot::from_places([])),
  )
  assert_eq(s6.detail, Closed)
  assert_true(e6.contains(SetBodyDetailOpen(false)))
}

///|
test "SetMapStyle allows retry after MapError and clears error banner" {
  let (s0, _) = @state.init_state()
  let (s1, _) = @state.update(s0, MapError("Tiles failed"))
  assert_eq(s1.map_error, Some("Tiles failed"))
  let (s2, e2) = @state.update(s1, SetMapStyle(Dark))
  assert_eq(s2.map_error, None)
  assert_eq(e2, [SetMapStyle(Dark)])
}
