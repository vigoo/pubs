///|
test "parse_geo_uri parses valid RFC 5870 URIs and rejects invalid/out-of-range coords" {
  let pt = @geo.parse_geo_uri("geo:47.505867,19.056677;u=35")
  assert_true(pt is Some(_))
  let p = pt.unwrap()
  assert_true((p.lat - 47.505867).abs() < 0.000001)
  assert_true((p.lng - 19.056677).abs() < 0.000001)
  assert_true(@geo.parse_geo_uri("geo:47.5,19.0,120.5") is Some(_))
  assert_eq(@geo.parse_geo_uri("invalid"), None)
  assert_eq(@geo.parse_geo_uri("geo:999.0,19.0"), None)
  assert_eq(@geo.parse_geo_uri("geo:NaN,19.0"), None)
}

///|
test "haversine_meters and high-latitude/antimeridian rough radius filter" {
  let a : @model.GeoPoint = { lat: 47.4979, lng: 19.0402, }
  let b : @model.GeoPoint = { lat: 47.4988, lng: 19.0402, }
  let d = @geo.haversine_meters(a, b)
  assert_true(d > 95.0 && d < 105.0)
  // High latitude (Tromsø, 69.65°N): 200m east-west
  let t1 : @model.GeoPoint = { lat: 69.65, lng: 18.95, }
  let t2 : @model.GeoPoint = { lat: 69.65, lng: 18.955, }
  assert_true(@geo.is_within_rough_radius(t1, t2, radius_meters=250.0))
  // Antimeridian wrap (±180°)
  let f1 : @model.GeoPoint = { lat: -16.5, lng: 179.9995, }
  let f2 : @model.GeoPoint = { lat: -16.5, lng: -179.9995, }
  assert_true(@geo.is_within_rough_radius(f1, f2, radius_meters=250.0))
}

///|
test "normalize_country, normalize_name, and levenshtein_bounded" {
  assert_eq(@geo.normalize_country("Espanya"), "Spain")
  assert_eq(@geo.normalize_country("Lëtzebuerg"), "Luxembourg")
  assert_eq(@geo.normalize_country("usa"), "United States")
  assert_eq(@geo.normalize_name("La Taberna Lúpulo"), "la taberna lupulo")
  assert_eq(@geo.normalize_name("An Talla Mòr"), "an talla mor")
  assert_eq(
    @geo.normalize_name("Gdańsk / Plzeň / Straße"),
    "gdansk plzen strasse",
  )
  assert_eq(@geo.normalize_name("Pivovarský dům"), "pivovarsky dum")
  assert_eq(@geo.normalize_name("Hội An"), "hoi an")
  assert_eq(@geo.normalize_name("香港"), "香港")
  assert_eq(@geo.levenshtein_bounded("colosseum", "collosseum", 2), 1)
  assert_eq(@geo.levenshtein_bounded("colosseum", "collosseum", 0), 1)
  assert_true(@geo.levenshtein_bounded("abc", "abc", -1) > -1)
  // Round 2: Cyrillic/Greek lowercasing, NFD combining marks, Icelandic, emojis, fullwidth
  assert_eq(@geo.normalize_name("БИРА"), @geo.normalize_name("бира"))
  assert_eq(
    @geo.normalize_name("ΑΘΗΝΑ"),
    @geo.normalize_name("αθηνα"),
  )
  assert_eq(@geo.normalize_name("Cafe\u{0301}"), "cafe")
  assert_eq(@geo.normalize_name("Craft Bar 🍺"), "craft bar")
  assert_eq(@geo.normalize_name("Þórðarson"), "thordarson")
  assert_eq(@geo.normalize_name("ＢＡＲ：１"), "bar 1")
  assert_eq(@geo.normalize_name("Paralŀel"), "parallel")
  assert_eq(@geo.normalize_country("TÜRKİYE"), "Turkey")
  assert_eq(@geo.normalize_country("O\u{0308}sterreich"), "Austria")
  assert_eq(@geo.normalize_country("ΕΛΛΑΔΑ"), "Greece")
}
