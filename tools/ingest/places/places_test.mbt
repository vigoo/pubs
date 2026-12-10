///|
fn mk_tl_place(pid : String, visits : Int32) -> @model.TimelinePlace {
  {
    place_id: pid,
    location: { lat: 47.5, lng: 19.0, },
    visits: [],
    visit_count: visits,
    total_duration_minutes: visits.to_double() * 30.0,
    max_duration_minutes: 30.0,
    first_visit: "2024-06-01T18:00:00Z",
    last_visit: "2024-06-01T19:00:00Z",
    semantic_types: ["Unknown"],
  }
}

///|
test "place_to_cached extracts city fallback chain and validates coordinates" {
  let p = @gpmodel.Place::new(
    id="ChIJ_COLLOSSEUM",
    display_name=@gpmodel.LocalizedText::new(text="Collosseum"),
    primary_type="night_club",
    types=["night_club", "bar"],
    formatted_address="Košice, Slovakia",
    address_components=[
      @gpmodel.AddressComponent::new(
        long_text="Košice",
        short_text="Košice",
        types=["administrative_area_level_2"],
      ),
      @gpmodel.AddressComponent::new(
        long_text="Košický kraj",
        short_text="KI",
        types=["administrative_area_level_1"],
      ),
      @gpmodel.AddressComponent::new(long_text="Slovensko", short_text="SK", types=[
        "country",
      ]),
    ],
    location=@gpmodel.LatLng::new(latitude=48.7164, longitude=21.2611),
    business_status="OPERATIONAL",
  )
  let cp = @places.place_to_cached("ChIJ_COLLOSSEUM", p, "2026-12-10")
  assert_eq(cp.display_name, "Collosseum")
  assert_eq(cp.city, Some("Košice"))
  assert_eq(cp.country, Some("Slovakia"))
  assert_eq(cp.country_code, Some("SK"))
  assert_true(cp.location is Some(_))
}

///|
async test "resolve_places_into_cache handles 200, 404, invalid place_id 400, dedup, and checkpoints" {
  let mock = @mock.MockTransport::with_handler(req => {
    let url = req.url()
    if url.contains("PID_OK") {
      let body =
        #|{"id":"PID_OK","displayName":{"text":"Krak'n Town"},"primaryType":"bar","types":["bar"],"businessStatus":"OPERATIONAL"}
      @runtime.Response::new(
        status=200,
        headers=@runtime.Headers::of([("Content-Type", "application/json")]),
        body=@runtime.utf8_encode(body),
      )
    } else if url.contains("PID_404") {
      @runtime.Response::new(
        status=404,
        headers=@runtime.Headers::new(),
        body=@runtime.utf8_encode("{\"error\":{\"message\":\"Not found\"}}"),
      )
    } else if url.contains("PID_BAD") {
      @runtime.Response::new(
        status=400,
        headers=@runtime.Headers::new(),
        body=@runtime.utf8_encode(
          "{\"error\":{\"message\":\"Provided place ID is not a valid place ID\"}}",
        ),
      )
    } else {
      @runtime.Response::new(
        status=400,
        headers=@runtime.Headers::new(),
        body=@runtime.utf8_encode(
          "{\"error\":{\"message\":\"Invalid FieldMask\"}}",
        ),
      )
    }
  })
  let cache : Map[String, @model.CachedPlace] = Map([])
  let mut checkpoints = 0
  let stats = @places.resolve_places_into_cache(
    [
      mk_tl_place("PID_OK", 5),
      mk_tl_place("PID_OK", 5), // duplicate should be deduplicated
      mk_tl_place("PID_404", 4),
      mk_tl_place("PID_BAD", 3),
      mk_tl_place("PID_MASK_ERR", 2),
    ],
    cache~,
    transport=mock,
    api_key="test-key",
    fetched_at="2026-12-10",
    concurrency=1,
    checkpoint_every=2,
    on_checkpoint=_ => checkpoints += 1,
  )
  assert_eq(mock.request_count(), 4)
  assert_eq(stats.resolved, 1)
  assert_eq(stats.not_found, 2)
  assert_eq(stats.failed, 1)
  assert_eq(stats.aborted_auth, false)
  assert_true(checkpoints >= 2)
  assert_eq(cache.get("PID_OK").map(c => c.display_name), Some("Krak'n Town"))
  assert_eq(
    cache.get("PID_404").bind(c => c.business_status),
    Some("NOT_FOUND"),
  )
  assert_eq(
    cache.get("PID_BAD").bind(c => c.business_status),
    Some("NOT_FOUND"),
  )
  // FieldMask 400 must NOT tombstone the place
  assert_true(cache.get("PID_MASK_ERR") is None)
}

///|
async test "resolve_places_into_cache fails fast on auth errors without poisoning cache" {
  let mock = @mock.MockTransport::with_handler(_ => {
    @runtime.Response::new(
      status=400,
      headers=@runtime.Headers::new(),
      body=@runtime.utf8_encode(
        "{\"error\":{\"status\":\"INVALID_ARGUMENT\",\"message\":\"API key not valid. Please pass a valid API key.\",\"details\":[{\"reason\":\"API_KEY_INVALID\"}]}}",
      ),
    )
  })
  let cache : Map[String, @model.CachedPlace] = Map([])
  let stats = @places.resolve_places_into_cache(
    [mk_tl_place("PID_1", 3), mk_tl_place("PID_2", 2), mk_tl_place("PID_3", 1)],
    cache~,
    transport=mock,
    api_key="bad-key",
    fetched_at="2026-12-10",
    concurrency=1,
  )
  assert_eq(stats.aborted_auth, true)
  assert_eq(stats.not_found, 0)
  assert_eq(mock.request_count(), 1)
  assert_eq(cache.length(), 0)
}
