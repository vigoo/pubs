///|
test "parse_untappd deduplicates checkins, preserves missing coords as None, and distinguishes real blank-city bars from towns" {
  let csv =
    #|beer_name,brewery_name,beer_type,beer_abv,rating_score,venue_name,venue_city,venue_state,venue_country,venue_lat,venue_lng,created_at,checkin_id
    #|Alba,Brewery A,IPA,6.2,4.5,Beach Bar,,,España,,,2024-07-01 20:00:00,101
    #|Alba,Brewery A,IPA,6.2,4.5,Beach Bar,,,España,,,2024-07-01 20:00:00,101
    #|Lager,Brewery B,Lager,5.0,0,Kosd,,,Magyarország,47.8,19.1,2024-07-02 20:00:00,102
    #|Stout,Brewery C,Stout,7.0,4.0,Untappd at Home,,,Magyarország,47.8,19.1,2024-07-03 20:00:00,103
  let ds = @untappd.parse_untappd(csv)
  assert_eq(ds.total_checkins, 3)
  assert_eq(ds.skipped_home, 1)
  assert_eq(ds.venues.length(), 2)
  let mut beach_ok = false
  let mut kosd_ok = false
  for v in ds.venues {
    if v.name == "Beach Bar" {
      beach_ok = v.location is None &&
        !v.is_generic_town &&
        v.country == "Spain" &&
        v.checkin_count == 1
    }
    if v.name == "Kosd" {
      kosd_ok = v.is_generic_town && v.country == "Hungary"
    }
  }
  assert_true(beach_ok)
  assert_true(kosd_ok)
}

///|
test "parse_untappd rejects CSV missing required Untappd columns" {
  let bad_csv = "foo,bar,baz\n1,2,3\n"
  let failed = try {
    let _ = @untappd.parse_untappd(bad_csv)
    false
  } catch {
    @untappd.UntappdError::MissingRequiredHeaders(_) => true
    @untappd.UntappdError::MalformedCsv(_) => false
  }
  assert_true(failed)
}
