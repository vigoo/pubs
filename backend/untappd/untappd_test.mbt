///|
test "parse_untappd_rss_url allows official Untappd RSS and blocks SSRF & encoded traversal" {
  assert_eq(
    @untappd.parse_untappd_rss_url("https://untappd.com/rss/user/vigoo?key=abc123"),
    Ok(("untappd.com", "/rss/user/vigoo?key=abc123")),
  )
  assert_true(
    @untappd.parse_untappd_rss_url("http://untappd.com/rss/user/vigoo") is Err(_),
  )
  assert_true(
    @untappd.parse_untappd_rss_url("https://evil.com/rss/user/vigoo") is Err(_),
  )
  assert_true(
    @untappd.parse_untappd_rss_url("https://untappd.com.evil.com/rss/x") is Err(_),
  )
  assert_true(@untappd.parse_untappd_rss_url("https://untappd.com/admin") is Err(_))
  assert_true(
    @untappd.parse_untappd_rss_url("https://untappd.com/rss/../secret") is Err(_),
  )
  assert_true(
    @untappd.parse_untappd_rss_url("https://untappd.com/rss/%2e%2e/secret") is Err(_),
  )
  assert_true(
    @untappd.parse_untappd_rss_url("https://untappd.com/rss/%2E%2E/secret") is Err(_),
  )
  assert_true(@untappd.parse_untappd_rss_url("https://untappd.com/rss/") is Err(_))
  assert_true(
    @untappd.parse_untappd_rss_url("http://127.0.0.1:9881/rss/x") is Err(_),
  )
}

///|
test "mask_rss_url redacts query secret while preserving feed path" {
  assert_eq(
    @untappd.mask_rss_url("https://untappd.com/rss/user/vigoo?key=supersecret"),
    "https://untappd.com/rss/user/vigoo?key=***",
  )
  assert_eq(
    @untappd.mask_rss_url("https://untappd.com/rss/user/vigoo"),
    "https://untappd.com/rss/user/vigoo",
  )
}

///|
test "parse_untappd_csv normalizes countries & timestamps, rejects unterminated quotes" {
  let body =
    #|beer_name,brewery_name,beer_type,beer_abv,venue_name,venue_city,venue_country,venue_lat,venue_lng,rating_score,created_at,checkin_url,checkin_id,photo_url,serving_type
    #|"Hazy ""Double"" IPA",BrewDog,IPA,8.2,"Piano B, Livorno",Livorno,Italia,43.5535,10.3112,4.25,2026-05-01 20:00:00,https://untappd.com/user/v/checkin/101,101,https://assets.untappd.com/p1.jpg,Draft
    #|"Hazy ""Double"" IPA",BrewDog,IPA,8.2,"Piano B, Livorno",Livorno,Italia,43.5535,10.3112,4.25,2026-05-01 20:00:00,https://untappd.com/user/v/checkin/101,101,https://assets.untappd.com/p1.jpg,Draft
    #|Stout,Mikkeller,Stout,7.0,"Piano B, Livorno",Livorno,Italy,43.5535,10.3112,4.75,2026-05-02 21:00:00,https://untappd.com/user/v/checkin/102,102,javascript:bad,Can
    #|Home Lager,Local,Lager,5.0,Untappd at Home,Budapest,Magyarország,47.5,19.0,3.5,2026-05-03 18:00:00,https://untappd.com/user/v/checkin/103,103,,Bottle
  let csv = "\u{feff}" + body
  let res = @untappd.parse_untappd_csv(csv)
  guard res is Ok(venues) else { fail("expected Ok") }
  assert_eq(venues.length(), 1)
  let v = venues[0]
  assert_eq(v.name, "Piano B, Livorno")
  assert_eq(v.city, Some("Livorno"))
  assert_eq(v.country, Some("Italy"))
  assert_eq(v.checkins.length(), 2)
  assert_eq(v.first_seen, Some("2026-05-01T20:00:00Z"))
  assert_eq(v.last_seen, Some("2026-05-02T21:00:00Z"))
  assert_eq(v.avg_rating, Some(4.5))
  assert_eq(v.photos, ["https://assets.untappd.com/p1.jpg"])

  // Unterminated quote must fail cleanly
  assert_true(@untappd.parse_csv_rows("a,b\n\"unterminated,x") is Err(_))
}

///|
test "parse_untappd_rss handles guid attributes, numeric entities, multi-'at' titles, and UTC timestamps" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<rss version="2.0"><channel>
    #|  <item>
    #|    <title>vigoo is drinking an Imperial Stout by Mad Scientist at O&#x27;Malley&#x27;s at the Pier &amp;amp; Tap</title>
    #|    <guid isPermaLink="true">https://untappd.com/user/vigoo/checkin/999111</guid>
    #|    <pubDate>Fri, 10 Dec 2026 20:00:00 +0000</pubDate>
    #|    <enclosure url='https://assets.untappd.com/photo999.jpg' type='image/jpeg' />
    #|  </item>
    #|  <item>
    #|    <title>vigoo is drinking a Party at the Moon Tower by Great Brewery</title>
    #|    <link>https://untappd.com/user/vigoo/checkin/999114</link>
    #|    <pubDate>Fri, 10 Dec 2026 20:30:00 +0000</pubDate>
    #|  </item>
    #|  <item>
    #|    <title>vigoo is drinking a Pilsner by Local Brewery at Untappd at Home</title>
    #|    <link>https://untappd.com/user/vigoo/checkin/999112</link>
    #|    <pubDate>Fri, 10 Dec 2026 21:00:00 +0000</pubDate>
    #|  </item>
    #|</channel></rss>
  let res = @untappd.parse_untappd_rss(xml)
  guard res is Ok(venues) else { fail("expected Ok") }
  assert_eq(venues.length(), 1)
  let v = venues[0]
  // Single-pass decode: &amp;amp; -> &amp; (no double-unescaping), &#x27; -> '; numeric checkin_id extracted from guid URL!
  assert_eq(v.name, "O'Malley's at the Pier &amp; Tap")
  assert_eq(v.checkins.length(), 1)
  assert_eq(v.checkins[0].checkin_id, "999111")
  assert_eq(v.checkins[0].beer_name, "Imperial Stout")
  assert_eq(v.checkins[0].brewery_name, "Mad Scientist")
  assert_eq(v.checkins[0].created_at, "2026-12-10T20:00:00Z")
  assert_eq(v.first_seen, Some("2026-12-10T20:00:00Z"))
  assert_eq(v.last_seen, Some("2026-12-10T20:00:00Z"))
  assert_eq(v.photos, ["https://assets.untappd.com/photo999.jpg"])
}
