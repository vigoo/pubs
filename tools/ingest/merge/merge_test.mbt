///|
test "build_database merges Timeline, Untappd, and Exposure with chronological first_seen/last_seen" {
  let timeline : @model.TimelineDataset = {
    places: [
      {
        place_id: "ChIJ_BLACK_ISLE",
        location: { lat: 57.4791, lng: -4.2248, },
        visits: [
          {
            start_time: "2022-06-05T19:00:00Z",
            end_time: "2022-06-05T22:00:00Z",
            duration_minutes: 180.0,
            probability: 0.95,
            semantic_type: "Unknown",
            hierarchy_level: 0,
          },
        ],
        visit_count: 1,
        total_duration_minutes: 180.0,
        max_duration_minutes: 180.0,
        first_visit: "2022-06-05T19:00:00Z",
        last_visit: "2022-06-05T19:00:00Z",
        semantic_types: ["Unknown"],
      },
    ],
    trips: [],
    total_visits: 1,
    skipped_home_work_places: 0,
    skipped_home_work_visits: 0,
  }
  let untappd : @model.UntappdDataset = {
    venues: [
      {
        key: "black isle bar and rooms|inverness|united kingdom",
        name: "Black Isle Bar and Rooms",
        city: "Inverness",
        state: "Highland",
        country_raw: "United Kingdom",
        country: "United Kingdom",
        location: Some({ lat: 57.4792, lng: -4.2249, }),
        checkin_count: 3,
        unique_beers: 3,
        avg_rating: Some(4.25),
        first_checkin: "2022-06-05 20:15:00",
        last_checkin: "2022-06-05 21:30:00",
        checkins: [
          {
            checkin_id: "1",
            beer_name: "Goldeneye",
            brewery_name: "Black Isle",
            beer_type: "Pale Ale",
            abv: Some(5.6),
            rating: Some(4.25),
            serving_type: Some("Draft"),
            created_at: "2022-06-05 20:15:00",
            checkin_url: None,
            photo_url: None,
          },
        ],
        photos: [],
        is_generic_town: false,
      },
    ],
    total_checkins: 3,
    skipped_no_venue: 0,
    skipped_home: 0,
  }
  let exposure : @model.ExposureDataset = {
    source: "https://vigoo.exposure.co",
    scanned_at: "2026-12-10",
    total_stories: 1,
    stories: [],
    mentions: [
      {
        id: "exp-black-isle-inverness",
        name: "Black Isle Bar",
        named: true,
        category: "craft_beer",
        city: "Inverness",
        country: "United Kingdom",
        story_slug: "scotland",
        story_title: "Skócia",
        story_url: "https://vigoo.exposure.co/scotland",
        published: "2022-06-12",
        website: None,
        excerpt: "Lots of beers and haggis pizza.",
      },
    ],
  }
  let db = @merge.build_database(
    timeline~,
    untappd~,
    exposure~,
    places_cache=Map([]),
  )
  assert_eq(db.candidates.length(), 1)
  let c = db.candidates[0]
  assert_eq(c.id, "google:ChIJ_BLACK_ISLE")
  assert_eq(c.sources, ["timeline", "untappd", "exposure"])
  assert_eq(c.category, "craft_beer")
  // Chronological order: 19:00Z < 21:30 UTC
  assert_eq(c.first_seen, Some("2022-06-05T19:00:00Z"))
  assert_eq(c.last_seen, Some("2022-06-05 21:30:00"))
  assert_eq(c.exposure_mentions.length(), 1)
  assert_eq(db.stats.merged_timeline_untappd, 1)
  assert_eq(db.stats.matched_exposure_named, 1)
}

///|
test "token-set, space-collapsed, and typo Exposure matching plus brewery-before-rock" {
  let timeline : @model.TimelineDataset = {
    places: [
      {
        place_id: "ChIJ_BAR_PSY",
        location: { lat: 35.694, lng: 139.703, },
        visits: [],
        visit_count: 2,
        total_duration_minutes: 120.0,
        max_duration_minutes: 60.0,
        first_visit: "2018-02-01T12:00:00Z",
        last_visit: "2018-02-14T12:00:00Z",
        semantic_types: ["Unknown"],
      },
      {
        place_id: "ChIJ_ROCK_BREW",
        location: { lat: 33.767, lng: -118.192, },
        visits: [],
        visit_count: 1,
        total_duration_minutes: 60.0,
        max_duration_minutes: 60.0,
        first_visit: "2018-01-20T12:00:00Z",
        last_visit: "2018-01-20T12:00:00Z",
        semantic_types: ["Unknown"],
      },
      {
        place_id: "ChIJ_COLLOSSEUM",
        location: { lat: 48.716, lng: 21.261, },
        visits: [],
        visit_count: 1,
        total_duration_minutes: 90.0,
        max_duration_minutes: 90.0,
        first_visit: "2025-07-01T21:00:00Z",
        last_visit: "2025-07-01T21:00:00Z",
        semantic_types: ["Unknown"],
      },
    ],
    trips: [],
    total_visits: 4,
    skipped_home_work_places: 0,
    skipped_home_work_visits: 0,
  }
  let cache : Map[String, @model.CachedPlace] = Map([
    (
      "ChIJ_BAR_PSY",
      {
        place_id: "ChIJ_BAR_PSY",
        display_name: "BAR PSY",
        primary_type: Some("bar"),
        types: ["bar"],
        formatted_address: None,
        city: Some("Tokyo"),
        country: Some("Japan"),
        country_code: Some("JP"),
        location: None,
        google_maps_uri: None,
        website_uri: None,
        business_status: Some("OPERATIONAL"),
        fetched_at: "2026-12-10",
      },
    ),
    (
      "ChIJ_ROCK_BREW",
      {
        place_id: "ChIJ_ROCK_BREW",
        display_name: "Rock Bottom Restaurant & Brewery",
        primary_type: Some("bar_and_grill"),
        types: ["bar_and_grill"],
        formatted_address: None,
        city: Some("Long Beach"),
        country: Some("United States"),
        country_code: Some("US"),
        location: None,
        google_maps_uri: None,
        website_uri: None,
        business_status: Some("OPERATIONAL"),
        fetched_at: "2026-12-10",
      },
    ),
    (
      "ChIJ_COLLOSSEUM",
      {
        place_id: "ChIJ_COLLOSSEUM",
        display_name: "Collosseum",
        primary_type: Some("night_club"),
        types: ["night_club"],
        formatted_address: None,
        city: Some("Košice"),
        country: Some("Slovakia"),
        country_code: Some("SK"),
        location: None,
        google_maps_uri: None,
        website_uri: None,
        business_status: Some("OPERATIONAL"),
        fetched_at: "2026-12-10",
      },
    ),
  ])
  let untappd : @model.UntappdDataset = {
    venues: [
      {
        key: "rich kat|central|hong kong",
        name: "Rich Kat 猫員外",
        city: "Central",
        state: "",
        country_raw: "Hong Kong",
        country: "Hong Kong",
        location: Some({ lat: 22.28, lng: 114.15, }),
        checkin_count: 2,
        unique_beers: 2,
        avg_rating: None,
        first_checkin: "2026-02-10 20:00:00",
        last_checkin: "2026-02-12 21:00:00",
        checkins: [],
        photos: [],
        is_generic_town: false,
      },
    ],
    total_checkins: 2,
    skipped_no_venue: 0,
    skipped_home: 0,
  }
  let exposure : @model.ExposureDataset = {
    source: "https://vigoo.exposure.co",
    scanned_at: "2026-12-10",
    total_stories: 3,
    stories: [],
    mentions: [
      {
        id: "exp-psy-bar-tokyo",
        name: "Psy Bar",
        named: true,
        category: "rock_club",
        city: "Tokyo",
        country: "Japan",
        story_slug: "japan",
        story_title: "Japán",
        story_url: "https://vigoo.exposure.co/japan",
        published: "2018-02-16",
        website: None,
        excerpt: "Kabukicho rock bar",
      },
      {
        id: "exp-colosseum-kosice",
        name: "Colosseum",
        named: true,
        category: "rock_club",
        city: "Košice",
        country: "Slovakia",
        story_slug: "lengyel-tura",
        story_title: "Lengyel túra",
        story_url: "https://vigoo.exposure.co/lengyel-tura",
        published: "2025-07-09",
        website: None,
        excerpt: "Rock club",
      },
      {
        id: "exp-richkat-hongkong",
        name: "Richkat Brewery",
        named: true,
        category: "craft_beer",
        city: "Hong Kong",
        country: "Hong Kong",
        story_slug: "hongkong",
        story_title: "Hongkong",
        story_url: "https://vigoo.exposure.co/hongkong",
        published: "2026-02-15",
        website: None,
        excerpt: "500 HUF bill",
      },
    ],
  }
  let db = @merge.build_database(
    timeline~,
    untappd~,
    exposure~,
    places_cache=cache,
  )
  assert_eq(db.stats.matched_exposure_named, 3)
  let mut psy_ok = false
  let mut brew_ok = false
  let mut col_ok = false
  let mut rich_ok = false
  for c in db.candidates {
    if c.id == "google:ChIJ_BAR_PSY" {
      psy_ok = c.sources.contains("exposure") && c.category == "rock_club"
    }
    if c.id == "google:ChIJ_ROCK_BREW" {
      brew_ok = c.category == "craft_beer"
    }
    if c.id == "google:ChIJ_COLLOSSEUM" {
      col_ok = c.sources.contains("exposure") && c.category == "rock_club"
    }
    if c.name == "Rich Kat 猫員外" {
      rich_ok = c.sources.contains("exposure")
    }
  }
  assert_true(psy_ok)
  assert_true(brew_ok)
  assert_true(col_ok)
  assert_true(rich_ok)
}

///|
test "Livorno regressions and triage status preservation across ID shifts" {
  let timeline : @model.TimelineDataset = {
    places: [
      {
        place_id: "ChIJ_MALL",
        location: { lat: 43.541, lng: 10.305, },
        visits: [],
        visit_count: 1,
        total_duration_minutes: 45.0,
        max_duration_minutes: 45.0,
        first_visit: "2026-12-08T15:00:00Z",
        last_visit: "2026-12-08T15:45:00Z",
        semantic_types: ["Unknown"],
      },
      {
        place_id: "ChIJ_QUARTIERE",
        location: { lat: 43.5535, lng: 10.3073, },
        visits: [
          {
            start_time: "2026-12-08T22:45:00Z",
            end_time: "2026-12-09T00:15:00Z",
            duration_minutes: 90.0,
            probability: 0.9,
            semantic_type: "Unknown",
            hierarchy_level: 0,
          },
        ],
        visit_count: 1,
        total_duration_minutes: 90.0,
        max_duration_minutes: 90.0,
        first_visit: "2026-12-08T22:45:00Z",
        last_visit: "2026-12-08T22:45:00Z",
        semantic_types: ["Unknown"],
      },
      {
        place_id: "ChIJ_DEAD_TOMBSTONE",
        location: { lat: 43.5534, lng: 10.3072, },
        visits: [],
        visit_count: 1,
        total_duration_minutes: 30.0,
        max_duration_minutes: 30.0,
        first_visit: "2026-12-08T23:00:00Z",
        last_visit: "2026-12-08T23:00:00Z",
        semantic_types: ["Unknown"],
      },
    ],
    trips: [],
    total_visits: 3,
    skipped_home_work_places: 0,
    skipped_home_work_visits: 0,
  }
  let cache : Map[String, @model.CachedPlace] = Map([
    (
      "ChIJ_MALL",
      {
        place_id: "ChIJ_MALL",
        display_name: "Centro Commerciale Porta a Mare",
        primary_type: Some("shopping_mall"),
        types: ["shopping_mall", "point_of_interest"],
        formatted_address: None,
        city: Some("Livorno"),
        country: Some("Italy"),
        country_code: Some("IT"),
        location: None,
        google_maps_uri: None,
        website_uri: None,
        business_status: Some("OPERATIONAL"),
        fetched_at: "2026-12-10",
      },
    ),
    (
      "ChIJ_QUARTIERE",
      {
        place_id: "ChIJ_QUARTIERE",
        display_name: "Quartiere Venezia, Livorno",
        primary_type: Some("community_center"),
        types: ["community_center", "event_venue"],
        formatted_address: None,
        city: Some("Livorno"),
        country: Some("Italy"),
        country_code: Some("IT"),
        location: None,
        google_maps_uri: None,
        website_uri: None,
        business_status: Some("OPERATIONAL"),
        fetched_at: "2026-12-10",
      },
    ),
    (
      "ChIJ_DEAD_TOMBSTONE",
      {
        place_id: "ChIJ_DEAD_TOMBSTONE",
        display_name: "",
        primary_type: None,
        types: [],
        formatted_address: None,
        city: None,
        country: None,
        country_code: None,
        location: None,
        google_maps_uri: None,
        website_uri: None,
        business_status: Some("NOT_FOUND"),
        fetched_at: "2026-12-10",
      },
    ),
  ])
  let untappd : @model.UntappdDataset = {
    venues: [
      {
        key: "piano b craft bar|livorno|italy",
        name: "Piano B - Craft Bar",
        city: "Livorno",
        state: "Toscana",
        country_raw: "Italia",
        country: "Italy",
        location: Some({ lat: 43.5534, lng: 10.3072, }),
        checkin_count: 2,
        unique_beers: 2,
        avg_rating: None,
        first_checkin: "2026-12-08 23:05:19",
        last_checkin: "2026-12-08 23:48:48",
        checkins: [
          {
            checkin_id: "1",
            beer_name: "Alba",
            brewery_name: "Birrificio",
            beer_type: "IPA",
            abv: None,
            rating: None,
            serving_type: None,
            created_at: "2026-12-08 23:05:19",
            checkin_url: None,
            photo_url: None,
          },
        ],
        photos: [],
        is_generic_town: false,
      },
    ],
    total_checkins: 2,
    skipped_no_venue: 0,
    skipped_home: 0,
  }
  // Simulate a prior DB where Piano B was triaged under a different ID format
  let prev_db = @merge.build_database(
    timeline={
      places: [],
      trips: [],
      total_visits: 0,
      skipped_home_work_places: 0,
      skipped_home_work_visits: 0,
    },
    untappd~,
    exposure={
      source: "",
      scanned_at: "",
      total_stories: 0,
      stories: [],
      mentions: [],
    },
    places_cache=Map([]),
  )
  let triaged_prev : @model.Database = {
    ..prev_db,
    candidates: prev_db.candidates.map(c => {
      ..c,
      id: "legacy:piano-b",
      status: "included",
      notes: Some("Loved the IPAs!"),
    }),
  }
  let db = @merge.build_database(
    timeline~,
    untappd~,
    exposure={
      source: "",
      scanned_at: "",
      total_stories: 0,
      stories: [],
      mentions: [],
    },
    places_cache=cache,
    existing=triaged_prev,
  )
  let mut mall_cat = ""
  let mut quartiere_cat = ""
  let mut piano_b_ok = false
  for c in db.candidates {
    if c.id == "google:ChIJ_MALL" {
      mall_cat = c.category
    }
    if c.id == "google:ChIJ_QUARTIERE" {
      quartiere_cat = c.category
    }
    if c.name == "Piano B - Craft Bar" {
      piano_b_ok = c.category == "craft_beer" &&
        c.untappd_checkin_count == 2 &&
        c.status == "included" &&
        c.notes == Some("Loved the IPAs!")
    }
  }
  assert_eq(mall_cat, "other")
  assert_eq(quartiere_cat, "other")
  assert_true(piano_b_ok)
}

///|
test "Round 2 regressions: triage isolation for same-name chains, no neighbor proximity hijack, and generic town separation" {
  // 1. Two BrewDog locations in different UK cities must NOT cross-contaminate status or notes
  let tl : @model.TimelineDataset = {
    places: [
      {
        place_id: "ChIJ_BD_LON",
        location: { lat: 51.51, lng: -0.12, },
        visits: [],
        visit_count: 1,
        total_duration_minutes: 60.0,
        max_duration_minutes: 60.0,
        first_visit: "2024-01-01T18:00:00Z",
        last_visit: "2024-01-01T19:00:00Z",
        semantic_types: ["Unknown"],
      },
      {
        place_id: "ChIJ_BD_EDI",
        location: { lat: 55.95, lng: -3.19, },
        visits: [],
        visit_count: 1,
        total_duration_minutes: 60.0,
        max_duration_minutes: 60.0,
        first_visit: "2024-02-01T18:00:00Z",
        last_visit: "2024-02-01T19:00:00Z",
        semantic_types: ["Unknown"],
      },
      // 2. Named bar next door visited in 2019 (15m away from an Untappd check-in in 2024)
      {
        place_id: "ChIJ_SZIMPLA",
        location: { lat: 47.4970, lng: 19.0630, },
        visits: [
          {
            start_time: "2019-05-01T18:00:00Z",
            end_time: "2019-05-01T20:00:00Z",
            duration_minutes: 120.0,
            probability: 0.9,
            semantic_type: "Unknown",
            hierarchy_level: 0,
          },
        ],
        visit_count: 1,
        total_duration_minutes: 120.0,
        max_duration_minutes: 120.0,
        first_visit: "2019-05-01T18:00:00Z",
        last_visit: "2019-05-01T20:00:00Z",
        semantic_types: ["Unknown"],
      },
    ],
    trips: [],
    total_visits: 3,
    skipped_home_work_places: 0,
    skipped_home_work_visits: 0,
  }
  let cache : Map[String, @model.CachedPlace] = Map([
    (
      "ChIJ_BD_LON",
      {
        place_id: "ChIJ_BD_LON",
        display_name: "BrewDog",
        primary_type: Some("bar"),
        types: ["bar"],
        formatted_address: None,
        city: Some("London"),
        country: Some("United Kingdom"),
        country_code: Some("GB"),
        location: None,
        google_maps_uri: None,
        website_uri: None,
        business_status: Some("OPERATIONAL"),
        fetched_at: "2026-12-10",
      },
    ),
    (
      "ChIJ_BD_EDI",
      {
        place_id: "ChIJ_BD_EDI",
        display_name: "BrewDog",
        primary_type: Some("bar"),
        types: ["bar"],
        formatted_address: None,
        city: Some("Edinburgh"),
        country: Some("United Kingdom"),
        country_code: Some("GB"),
        location: None,
        google_maps_uri: None,
        website_uri: None,
        business_status: Some("OPERATIONAL"),
        fetched_at: "2026-12-10",
      },
    ),
    (
      "ChIJ_SZIMPLA",
      {
        place_id: "ChIJ_SZIMPLA",
        display_name: "Szimpla Kert",
        primary_type: Some("bar"),
        types: ["bar"],
        formatted_address: None,
        city: Some("Budapest"),
        country: Some("Hungary"),
        country_code: Some("HU"),
        location: None,
        google_maps_uri: None,
        website_uri: None,
        business_status: Some("OPERATIONAL"),
        fetched_at: "2026-12-10",
      },
    ),
  ])
  let untappd : @model.UntappdDataset = {
    venues: [
      {
        key: "koleves|budapest|hungary",
        name: "Kőleves",
        city: "Budapest",
        state: "",
        country_raw: "Hungary",
        country: "Hungary",
        location: Some({ lat: 47.4971, lng: 19.0630, }), // ~11m from Szimpla Kert, 5 years later
        checkin_count: 1,
        unique_beers: 1,
        avg_rating: None,
        first_checkin: "2024-06-01 20:00:00",
        last_checkin: "2024-06-01 20:00:00",
        checkins: [],
        photos: [],
        is_generic_town: false,
      },
      {
        key: "budapest|budapest|hungary",
        name: "Budapest",
        city: "Budapest",
        state: "",
        country_raw: "Hungary",
        country: "Hungary",
        location: Some({ lat: 47.4970, lng: 19.0630, }), // exact coords of Szimpla, but generic town
        checkin_count: 1,
        unique_beers: 1,
        avg_rating: None,
        first_checkin: "2019-05-01 19:00:00",
        last_checkin: "2019-05-01 19:00:00",
        checkins: [],
        photos: [],
        is_generic_town: true,
      },
    ],
    total_checkins: 2,
    skipped_no_venue: 0,
    skipped_home: 0,
  }
  let empty_exp : @model.ExposureDataset = {
    source: "",
    scanned_at: "",
    total_stories: 0,
    stories: [],
    mentions: [],
  }
  let base_db = @merge.build_database(
    timeline=tl,
    untappd~,
    exposure=empty_exp,
    places_cache=cache,
  )
  // Mark London BrewDog as included (no notes), Edinburgh BrewDog as inbox with notes
  let prev_db : @model.Database = {
    ..base_db,
    candidates: base_db.candidates.map(c => {
      if c.id == "google:ChIJ_BD_LON" {
        { ..c, status: "included", notes: None, }
      } else if c.id == "google:ChIJ_BD_EDI" {
        { ..c, status: "inbox", notes: Some("Edinburgh branch"), }
      } else {
        c
      }
    }),
  }
  let rebuilt = @merge.build_database(
    timeline=tl,
    untappd~,
    exposure=empty_exp,
    places_cache=cache,
    existing=prev_db,
  )
  let mut lon_ok = false
  let mut edi_ok = false
  let mut szimpla_ok = false
  let mut koleves_ok = false
  for c in rebuilt.candidates {
    if c.id == "google:ChIJ_BD_LON" {
      lon_ok = c.status == "included" && c.notes is None
    }
    if c.id == "google:ChIJ_BD_EDI" {
      edi_ok = c.status == "inbox" && c.notes == Some("Edinburgh branch")
    }
    if c.id == "google:ChIJ_SZIMPLA" {
      szimpla_ok = c.untappd_checkin_count == 0
    }
    if c.name == "Kőleves" {
      koleves_ok = c.untappd_checkin_count == 1 &&
        !c.sources.contains("timeline")
    }
  }
  assert_true(lon_ok)
  assert_true(edi_ok)
  assert_true(szimpla_ok)
  assert_true(koleves_ok)
}
