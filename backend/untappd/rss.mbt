///|
/// Untappd Personal RSS XML feed parser.

///|
/// Parse an Untappd RSS title of the form:
///   "<User> is drinking a <Beer> by <Brewery> at <Venue>"
///   "<User> is drinking an <Beer> by <Brewery> at <Venue>"
/// Finds `" by "` first, then takes the FIRST `" at "` after `" by "` so beer names
/// containing `" at "` (without a venue) do NOT fabricate fake venues, and venue names
/// containing `" at "` preserve their full name.
pub fn parse_untappd_rss_title(title : String) -> (String, String, String)? {
  let clean = title.trim().to_owned()
  let chars = clean.to_array()
  let marker_idx = match find_in_chars(chars, " is drinking an ".to_array(), 0) {
    Some(idx) => Some((idx, 16))
    None =>
      match find_in_chars(chars, " is drinking a ".to_array(), 0) {
        Some(idx) => Some((idx, 15))
        None => None
      }
  }
  let (m_idx, m_len) = match marker_idx {
    Some(p) => p
    None => return None
  }
  let rest_str = slice_from_chars(chars, m_idx + m_len, chars.length())
  let rest = rest_str.to_array()
  // Find " by " first; require " at " strictly AFTER " by " so beer names with " at " never spoof a venue
  let by_needle = " by ".to_array()
  let at_needle = " at ".to_array()
  let by_idx = match find_in_chars(rest, by_needle, 0) {
    Some(bi) => bi
    None => return None
  }
  let after_by_start = by_idx + 4
  let at_idx = match find_in_chars(rest, at_needle, after_by_start) {
    Some(ai) => ai
    None => return None
  }
  let beer = slice_from_chars(rest, 0, by_idx).trim().to_owned()
  let brewery = slice_from_chars(rest, after_by_start, at_idx).trim().to_owned()
  let venue = slice_from_chars(rest, at_idx + 4, rest.length()).trim().to_owned()
  if beer.is_empty() || venue.is_empty() || is_home_untappd_venue(venue) {
    return None
  }
  Some((beer, brewery, venue))
}

///|
fn extract_checkin_id_from_url(url : String) -> String {
  let chars = url.to_array()
  match find_in_chars(chars, "/checkin/".to_array(), 0) {
    Some(pos) => {
      let sb = StringBuilder()
      for i = pos + 9; i < chars.length(); i = i + 1 {
        let ch = chars[i]
        if ch >= '0' && ch <= '9' {
          sb.write_char(ch)
        } else {
          break
        }
      }
      sb.to_string()
    }
    None => ""
  }
}

///|
/// Parse an Untappd personal RSS XML feed in O(N) time into venue-grouped check-in batches
/// with normalized UTC ISO-8601 timestamps and populated `first_seen`/`last_seen`.
pub fn parse_untappd_rss(
  xml_text : String,
) -> Result[Array[ParsedUntappdVenue], String] {
  if !xml_text.contains("<rss") && !xml_text.contains("<item") {
    return Err("Response does not look like an Untappd RSS XML feed")
  }
  // Convert entire XML once to Array[Char] -> O(N) scan across all items!
  let xml_chars = xml_text.to_array()
  let xml_len = xml_chars.length()
  let item_open = "<item".to_array()
  let item_close = "</item>".to_array()

  let accums : Map[String, VenueAccum] = Map([])
  let seen_checkins : Map[String, Bool] = Map([])
  let mut pos = 0
  let mut items_seen = 0
  for ;; {
    if items_seen >= 500 {
      break
    }
    let item_start = match find_in_chars(xml_chars, item_open, pos) {
      Some(idx) => idx
      None => break
    }
    let after_name = item_start + 5
    if after_name >= xml_len {
      break
    }
    let next_ch = xml_chars[after_name]
    if !(next_ch == '>' ||
      next_ch == ' ' ||
      next_ch == '\t' ||
      next_ch == '\n' ||
      next_ch == '\r' ||
      next_ch == '/') {
      pos = after_name
      continue
    }
    let mut gt = -1
    for j = after_name; j < xml_len; j = j + 1 {
      if xml_chars[j] == '>' {
        gt = j
        break
      }
    }
    if gt < 0 {
      break
    }
    if gt > after_name && xml_chars[gt - 1] == '/' {
      pos = gt + 1
      continue
    }
    let item_end = match find_in_chars(xml_chars, item_close, gt + 1) {
      Some(idx) => idx
      None => break
    }
    items_seen += 1
    let block_chars : Array[Char] = []
    for j = gt + 1; j < item_end; j = j + 1 {
      block_chars.push(xml_chars[j])
    }
    pos = item_end + 7

    let title = match extract_xml_tag_chars(block_chars, "title") {
      Some(t) => t
      None => continue
    }
    let (beer, brewery, venue) = match parse_untappd_rss_title(title) {
      Some(triple) => triple
      None => continue
    }
    let link = extract_xml_tag_chars(block_chars, "link").bind(
      @domain.safe_http_url,
    )
    let guid = extract_xml_tag_chars(block_chars, "guid").unwrap_or("")
    let pub_date_raw = extract_xml_tag_chars(block_chars, "pubDate").unwrap_or(
      "",
    )
    let iso_opt = @domain.parse_rfc2822_to_utc_iso(pub_date_raw)
    let created_at = iso_opt.unwrap_or(pub_date_raw)
    let photo_url = extract_enclosure_url_chars(block_chars)
    let checkin_id = {
      let from_link = match link {
        Some(u) => extract_checkin_id_from_url(u)
        None => ""
      }
      if !from_link.is_empty() {
        from_link
      } else {
        let from_guid = extract_checkin_id_from_url(guid)
        if !from_guid.is_empty() { from_guid } else { guid }
      }
    }

    let vid = untappd_venue_id(venue, "", "")
    let dedup_key = if !checkin_id.is_empty() {
      "id:\{checkin_id}"
    } else {
      "fb:\{vid}|\{beer.to_lower()}|\{brewery.to_lower()}|\{created_at}"
    }
    if seen_checkins.contains(dedup_key) {
      continue
    }
    seen_checkins[dedup_key] = true

    let acc = match accums.get(vid) {
      Some(a) => a
      None => {
        let a : VenueAccum = {
          id: vid,
          name: venue,
          city: None,
          country: None,
          lat: None,
          lng: None,
          checkins: [],
          unique_beers: Map([]),
          photos: [],
          rating_sum: 0.0,
          rating_count: 0,
          first_seen: None,
          last_seen: None,
        }
        accums[vid] = a
        a
      }
    }
    if photo_url is Some(ph) &&
      !acc.photos.contains(ph) &&
      acc.photos.length() < 8 {
      acc.photos.push(ph)
    }
    if iso_opt is Some(iso_ts) {
      acc.first_seen = match acc.first_seen {
        Some(cur) if cur <= iso_ts => Some(cur)
        _ => Some(iso_ts)
      }
      acc.last_seen = match acc.last_seen {
        Some(cur) if cur >= iso_ts => Some(cur)
        _ => Some(iso_ts)
      }
    }
    acc.unique_beers["\{beer.to_lower()}|\{brewery.to_lower()}"] = true
    acc.checkins.push({
      checkin_id,
      beer_name: beer,
      brewery_name: brewery,
      beer_type: "",
      abv: None,
      rating: None,
      serving_type: None,
      created_at,
      checkin_url: link,
      photo_url,
    })
  }

  let out : Array[ParsedUntappdVenue] = []
  for _, acc in accums {
    out.push({
      id: acc.id,
      name: acc.name,
      city: acc.city,
      country: acc.country,
      lat: acc.lat,
      lng: acc.lng,
      checkins: acc.checkins,
      unique_beers: acc.unique_beers.length(),
      avg_rating: None,
      first_seen: acc.first_seen,
      last_seen: acc.last_seen,
      photos: acc.photos,
    })
  }
  out.sort_by((a, b) => a.id.compare(b.id))
  Ok(out)
}
