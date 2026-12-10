///|
let strong_brewery_stems : Array[String] = [
  "brewery", "brewhouse", "brewpub", "brewing", "sorfozde", "taproom", "taphouse",
  "alehouse", "brauerei", "brauhaus", "pivovar", "biergarten",
]

///|
let rock_words : Array[String] = ["rock", "metal", "punk", "rockbar", "rockpub"]

///|
let rock_phrases : Array[String] = [
  "hard rock", "live music", "music club", "rock club", "rock kocsma", "metal pub",
  "metal club",
]

///|
let beer_stems : Array[String] = [
  "sorozo", "sormuvhaz", "sorhaz", "brewdog", "mikkeller", "cerveceria", "birrificio",
]

///|
let beer_words : Array[String] = [
  "craft", "beer", "beers", "hops", "birra", "pivo", "ale", "ipa", "stout",
]

///|
let pub_stems : Array[String] = ["kocsma"]

///|
let pub_words : Array[String] = ["pub", "bar", "tavern", "taberna", "taverne"]

///|
priv struct IndexedTimelinePlace {
  place : @model.TimelinePlace
  visit_windows : Array[(Int64, Int64)]
}

///|
fn index_timeline_places(
  places : Array[@model.TimelinePlace],
) -> Array[IndexedTimelinePlace] {
  let out : Array[IndexedTimelinePlace] = []
  for p in places {
    let windows : Array[(Int64, Int64)] = []
    for v in p.visits {
      match
        (
          @timeutil.parse_timestamp_utc(v.start_time),
          @timeutil.parse_timestamp_utc(v.end_time),
        ) {
        (Some(s), Some(e)) => windows.push((s, e))
        _ => ()
      }
    }
    out.push({ place: p, visit_windows: windows, })
  }
  out
}

///|
fn is_non_venue_google_type(primary : String?, types : Array[String]) -> Bool {
  match primary {
    Some("shopping_mall")
    | Some("supermarket")
    | Some("discount_supermarket")
    | Some("hypermarket")
    | Some("grocery_store")
    | Some("food_store")
    | Some("hotel")
    | Some("motel")
    | Some("hostel")
    | Some("bed_and_breakfast")
    | Some("campground")
    | Some("resort_hotel")
    | Some("lodging")
    | Some("premise")
    | Some("street_address")
    | Some("route")
    | Some("transit_station")
    | Some("train_station")
    | Some("subway_station")
    | Some("bus_stop")
    | Some("transit_stop")
    | Some("bus_station")
    | Some("airport")
    | Some("international_airport")
    | Some("domestic_airport")
    | Some("park")
    | Some("city_park")
    | Some("national_park")
    | Some("swimming_pool")
    | Some("real_estate_agency")
    | Some("apartment_complex")
    | Some("community_center")
    | Some("cultural_landmark")
    | Some("historical_landmark")
    | Some("parking")
    | Some("gas_station")
    | Some("hospital")
    | Some("school")
    | Some("university")
    | Some("bank")
    | Some("pharmacy")
    | Some("department_store")
    | Some("clothing_store")
    | Some("electronics_store")
    | Some("museum")
    | Some("church")
    | Some("place_of_worship")
    | Some("sports_complex")
    | Some("gym")
    | Some("amusement_center")
    | Some("tourist_attraction")
    | Some("beach")
    | Some("marina")
    | Some("store") => true
    None =>
      types.contains("premise") ||
      types.contains("street_address") ||
      types.contains("route") ||
      types.contains("locality") ||
      types.contains("sublocality")
    _ => false
  }
}

///|
fn is_google_craft_beer_type(t : String) -> Bool {
  t == "brewery" || t == "brewpub" || t == "beer_hall" || t == "beer_garden"
}

///|
fn is_google_rock_club_type(t : String) -> Bool {
  t == "night_club" || t == "live_music_venue" || t == "concert_hall"
}

///|
fn is_google_pub_bar_type(t : String) -> Bool {
  t == "bar" ||
  t == "pub" ||
  t == "irish_pub" ||
  t == "bar_and_grill" ||
  t == "wine_bar" ||
  t == "cocktail_bar" ||
  t == "lounge_bar" ||
  t == "gastropub" ||
  t.has_suffix("_bar") ||
  t.has_suffix("_pub")
}

///|
fn is_drink_food_club_google_type(
  primary : String?,
  types : Array[String],
) -> Bool {
  if is_non_venue_google_type(primary, types) {
    return false
  }
  let primary_ok = match primary {
    Some(pt) =>
      is_google_craft_beer_type(pt) ||
      is_google_rock_club_type(pt) ||
      is_google_pub_bar_type(pt) ||
      pt == "restaurant" ||
      pt == "bistro" ||
      pt == "cafe" ||
      pt == "coffee_shop" ||
      pt == "steak_house" ||
      pt == "diner" ||
      pt == "liquor_store" ||
      pt == "food_court" ||
      pt.has_suffix("_restaurant")
    None => false
  }
  if primary_ok {
    return true
  }
  for t in types {
    if is_google_craft_beer_type(t) ||
      is_google_rock_club_type(t) ||
      is_google_pub_bar_type(t) ||
      t == "restaurant" {
      return true
    }
  }
  false
}

///|
fn find_matching_timeline_place(
  venue : @model.UntappdVenue,
  indexed : Array[IndexedTimelinePlace],
  places_cache : Map[String, @model.CachedPlace],
) -> String? {
  // Never let generic town-centroid Untappd check-ins attach to a specific nearby venue
  if venue.is_generic_town {
    return None
  }
  guard venue.location is Some(vloc) else { return None }
  let checkin_epochs : Array[Int64] = []
  for c in venue.checkins {
    if @timeutil.parse_timestamp_utc(c.created_at) is Some(ts) {
      checkin_epochs.push(ts)
    }
  }
  let margin : Int64 = 1800L // 30 minutes
  let mut best_name_pid : String? = None
  let mut best_name_score = 0
  let mut best_name_dist = 1_000_000.0
  let mut best_ts_pid : String? = None
  let mut best_ts_hits = 0
  let mut best_ts_dist = 1_000_000.0
  let mut best_geo_pid : String? = None
  let mut best_geo_dist = 25.0 // strict 25m proximity-only fallback ONLY for unresolved places
  for item in indexed {
    let p = item.place
    if !@geo.is_within_rough_radius(vloc, p.location, radius_meters=250.0) {
      continue
    }
    let dist = @geo.haversine_meters(vloc, p.location)
    if dist > 250.0 {
      continue
    }
    let cached = places_cache.get(p.place_id)
    let mut has_known_name = false
    match cached {
      Some(cp) => {
        // Never allow retired/NOT_FOUND Google tombstones to swallow real Untappd venues
        if cp.business_status == Some("NOT_FOUND") {
          continue
        }
        let non_venue = is_non_venue_google_type(cp.primary_type, cp.types)
        if !cp.display_name.is_empty() {
          has_known_name = true
          let nscore = name_matches_mention(cp.display_name, venue.name)
          // For non-venues (e.g. a hotel with a pub inside), only accept an exact name match
          let min_name = if non_venue { 95 } else { 65 }
          if nscore >= min_name &&
            (
              nscore > best_name_score ||
              (nscore == best_name_score && dist < best_name_dist)
            ) {
            best_name_score = nscore
            best_name_dist = dist
            best_name_pid = Some(p.place_id)
          }
        }
        if !is_drink_food_club_google_type(cp.primary_type, cp.types) {
          continue
        }
      }
      None => ()
    }
    // 2. Timestamp overlap + tight proximity (<= 25m if named differently, <= 40m if unresolved)
    let ts_max_dist = if has_known_name { 25.0 } else { 40.0 }
    if dist <= ts_max_dist {
      let mut hits = 0
      for ts in checkin_epochs {
        let mut matched = false
        for w in item.visit_windows {
          let (ws, we) = w
          if ts >= ws - margin && ts <= we + margin {
            matched = true
            break
          }
        }
        if matched {
          hits += 1
        }
      }
      if hits > 0 &&
        (hits > best_ts_hits || (hits == best_ts_hits && dist < best_ts_dist)) {
        best_ts_hits = hits
        best_ts_dist = dist
        best_ts_pid = Some(p.place_id)
      }
    }
    // 3. Proximity-only fallback ONLY for unresolved places (never overwrite a distinct named bar next door)
    if !has_known_name && dist < best_geo_dist {
      best_geo_dist = dist
      best_geo_pid = Some(p.place_id)
    }
  }
  match best_name_pid {
    Some(pid) => Some(pid)
    None =>
      match best_ts_pid {
        Some(pid) => Some(pid)
        None => best_geo_pid
      }
  }
}

///|
fn has_any_stem(text : String, stems : Array[String]) -> Bool {
  for kw in stems {
    if text.contains(kw) {
      return true
    }
  }
  false
}

///|
fn has_any_word(tokens : Array[String], words : Array[String]) -> Bool {
  for w in words {
    if tokens.contains(w) {
      return true
    }
  }
  false
}

///|
fn has_any_phrase(norm : String, phrases : Array[String]) -> Bool {
  let padded = " \{norm} "
  for ph in phrases {
    if padded.contains(" \{ph} ") {
      return true
    }
  }
  false
}

///|
fn split_words(norm : String) -> Array[String] {
  let out : Array[String] = []
  for part in norm.split(" ") {
    let tok = part.to_owned()
    if !tok.is_empty() {
      out.push(tok)
    }
  }
  out
}

///|
fn classify_category(
  name : String,
  google_primary : String?,
  google_types : Array[String],
  has_untappd : Bool,
  is_generic_town : Bool,
  exposure_mentions : Array[@model.ExposureMention],
) -> String {
  // 1. Explicit human category from Exposure blog wins
  for m in exposure_mentions {
    if m.category == "rock_club" {
      return "rock_club"
    }
  }
  for m in exposure_mentions {
    if m.category == "craft_beer" {
      return "craft_beer"
    }
  }
  // Never classify obvious non-venue Google places unless backed by Untappd/Exposure.
  if !has_untappd &&
    exposure_mentions.is_empty() &&
    is_non_venue_google_type(google_primary, google_types) {
    return "other"
  }
  let norm = @geo.normalize_name(name)
  let words = split_words(norm)
  // 2. Explicit brewery / brewpub check before generic "rock" word
  if has_any_stem(norm, strong_brewery_stems) {
    return "craft_beer"
  }
  if google_primary is Some(pt) && is_google_craft_beer_type(pt) {
    return "craft_beer"
  }
  // 3. Rock / metal / live music cues (whole words & phrases)
  if has_any_word(words, rock_words) || has_any_phrase(norm, rock_phrases) {
    return "rock_club"
  }
  if google_primary is Some(pt) && is_google_rock_club_type(pt) {
    return "rock_club"
  }
  let suppress_secondary_club = match google_primary {
    Some("opera_house")
    | Some("performing_arts_theater")
    | Some("cafe")
    | Some("coffee_shop")
    | Some("bistro")
    | Some("bakery")
    | Some("ice_cream_shop")
    | Some("restaurant")
    | Some("irish_pub") => true
    Some(pt) if pt.has_suffix("_restaurant") => true
    _ => false
  }
  if !suppress_secondary_club {
    for t in google_types {
      if t == "live_music_venue" || t == "night_club" {
        return "rock_club"
      }
    }
  }
  // 4. Craft beer / beer bar cues
  if has_any_stem(norm, beer_stems) || has_any_word(words, beer_words) {
    return "craft_beer"
  }
  for t in google_types {
    if is_google_craft_beer_type(t) {
      return "craft_beer"
    }
  }
  if has_untappd && !is_generic_town {
    return "craft_beer"
  }
  // 5. General pub / bar cues
  if google_primary is Some(pt) && is_google_pub_bar_type(pt) {
    return "pub_bar"
  }
  if has_any_stem(norm, pub_stems) || has_any_word(words, pub_words) {
    return "pub_bar"
  }
  for t in google_types {
    if is_google_pub_bar_type(t) {
      return "pub_bar"
    }
  }
  for m in exposure_mentions {
    if m.category == "pub_bar" {
      return "pub_bar"
    }
  }
  "other"
}

///|
fn compute_relevance_score(
  category : String,
  has_untappd : Bool,
  untappd_checkins : Int32,
  is_generic_town : Bool,
  exposure_count : Int32,
  google_primary : String?,
  google_types : Array[String],
  visit_count : Int32,
  total_duration_minutes : Double,
) -> Int32 {
  let mut score = match category {
    "rock_club" => 45
    "craft_beer" => 40
    "pub_bar" => 25
    _ => 0
  }
  if has_untappd {
    if is_generic_town {
      score += 5
    } else {
      score += 30
      if untappd_checkins >= 3 {
        score += 5
      }
      if untappd_checkins >= 10 {
        score += 5
      }
    }
  }
  if exposure_count > 0 {
    score += 25
  }
  let has_google_venue_type = match google_primary {
    Some(pt) if is_google_craft_beer_type(pt) ||
      is_google_rock_club_type(pt) ||
      is_google_pub_bar_type(pt) => true
    _ => {
      let mut found = false
      for t in google_types {
        if is_google_craft_beer_type(t) ||
          is_google_rock_club_type(t) ||
          is_google_pub_bar_type(t) {
          found = true
          break
        }
      }
      found
    }
  }
  if has_google_venue_type {
    score += 20
  }
  if visit_count >= 2 {
    score += 5
  }
  if total_duration_minutes >= 30.0 {
    score += 5
  }
  if score > 100 {
    100
  } else if score < 0 {
    0
  } else {
    score
  }
}

///|
fn non_empty_ts(s : String) -> String? {
  let t = s.trim().to_owned()
  if t.is_empty() {
    None
  } else {
    Some(t)
  }
}

///|
fn min_opt_ts(a : String?, b : String?) -> String? {
  match (a, b) {
    (Some(x), Some(y)) => Some(@timeutil.min_timestamp(x, y))
    (Some(x), None) => Some(x)
    (None, Some(y)) => Some(y)
    (None, None) => None
  }
}

///|
fn max_opt_ts(a : String?, b : String?) -> String? {
  match (a, b) {
    (Some(x), Some(y)) => Some(@timeutil.max_timestamp(x, y))
    (Some(x), None) => Some(x)
    (None, Some(y)) => Some(y)
    (None, None) => None
  }
}

///|
fn slugify_part(raw : String) -> String {
  @geo.normalize_name(raw).replace_all(old=" ", new="-")
}

///|
fn untappd_candidate_id(uv : @model.UntappdVenue) -> String {
  let n = slugify_part(uv.name)
  let c = slugify_part(uv.city)
  let co = slugify_part(uv.country)
  "untappd:\{n}--\{c}--\{co}"
}

///|
fn significant_tokens(norm : String) -> Array[String] {
  let out : Array[String] = []
  for part in norm.split(" ") {
    let tok = part.to_owned()
    if tok.is_empty() {
      continue
    }
    match tok {
      "the" | "la" | "el" | "le" | "les" | "a" | "an" | "de" | "of" | "and" =>
        continue
      _ => out.push(tok)
    }
  }
  out
}

///|
fn all_tokens_in(needles : Array[String], haystack : Array[String]) -> Bool {
  if needles.is_empty() {
    return false
  }
  for n in needles {
    if !haystack.contains(n) {
      return false
    }
  }
  true
}

///|
let generic_venue_stop_words : Array[String] = [
  "brewery", "brewhouse", "brewpub", "bar", "pub", "club", "cafe", "caffe", "coffee",
  "beer", "craft", "rock", "taproom", "taphouse", "restaurant", "bistro", "tavern",
  "taberna", "inn", "hotel", "house", "hall", "shop", "store", "lounge", "music",
  "live", "venue", "kocsma", "sorozo", "sorfozde",
]

///|
fn core_tokens(toks : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for t in toks {
    if !generic_venue_stop_words.contains(t) {
      out.push(t)
    }
  }
  out
}

///|
/// Match two venue names symmetrically (normalized, token-set, non-generic phrase,
/// space-collapsed compound/core, or bounded typo).
fn name_matches_mention(cand_name : String, mention_name : String) -> Int32 {
  let cn = @geo.normalize_name(cand_name)
  let mn = @geo.normalize_name(mention_name)
  if cn.is_empty() || mn.is_empty() {
    return 0
  }
  if cn == mn {
    return 100
  }
  let ctoks = significant_tokens(cn)
  let mtoks = significant_tokens(mn)
  let c_core_toks = core_tokens(ctoks)
  let m_core_toks = core_tokens(mtoks)
  // 1. Exact token-set match ("Psy Bar" <-> "BAR PSY", "Colonial Pub" <-> "Pub Colonial")
  if !ctoks.is_empty() &&
    ctoks.length() == mtoks.length() &&
    all_tokens_in(ctoks, mtoks) &&
    all_tokens_in(mtoks, ctoks) {
    return 95
  }
  // 2. Word-boundary phrase containment (guarded against purely generic venue words)
  if mn.length() >= 4 && !m_core_toks.is_empty() && has_any_phrase(cn, [mn]) {
    return 82
  }
  if cn.length() >= 4 && !c_core_toks.is_empty() && has_any_phrase(mn, [cn]) {
    return 75
  }
  // 3. Symmetric space-collapsed compound & core match ("richkat" <-> "rich kat")
  let c_compact = cn.replace_all(old=" ", new="")
  let m_compact = mn.replace_all(old=" ", new="")
  let c_core = c_core_toks.join("")
  let m_core = m_core_toks.join("")
  if (
      m_compact.length() >= 5 &&
      !m_core_toks.is_empty() &&
      c_compact.contains(m_compact)
    ) ||
    (
      c_compact.length() >= 5 &&
      !c_core_toks.is_empty() &&
      m_compact.contains(c_compact)
    ) {
    return 72
  }
  if (m_core.length() >= 6 && c_compact.contains(m_core)) ||
    (c_core.length() >= 6 && m_compact.contains(c_core)) {
    return 68
  }
  // 4. Multi-token subset match requiring at least one distinctive non-generic token
  if ctoks.length() >= 2 &&
    !c_core_toks.is_empty() &&
    all_tokens_in(ctoks, mtoks) {
    return 65
  }
  if mtoks.length() >= 2 &&
    !m_core_toks.is_empty() &&
    all_tokens_in(mtoks, ctoks) {
    return 65
  }
  // 5. Bounded edit-distance match on single/short names ("Colosseum" <-> "Collosseum")
  if c_compact.length() >= 7 &&
    m_compact.length() >= 7 &&
    !c_core_toks.is_empty() &&
    !m_core_toks.is_empty() {
    let min_len = if c_compact.length() < m_compact.length() {
      c_compact.length()
    } else {
      m_compact.length()
    }
    let max_d = if min_len >= 9 { 2 } else { 1 }
    if @geo.levenshtein_bounded(c_compact, m_compact, max_d) <= max_d {
      return 66
    }
  }
  0
}

///|
fn country_compatible_strict(
  cand_country : String?,
  mention_country : String,
) -> (Bool, Bool) {
  let b = @geo.normalize_name(@geo.normalize_country(mention_country))
  match cand_country {
    Some(cc) => {
      let a = @geo.normalize_name(@geo.normalize_country(cc))
      if a.is_empty() {
        (b.is_empty(), false)
      } else if b.is_empty() {
        (true, false)
      } else {
        (a == b, a == b)
      }
    }
    None => (b.is_empty(), false)
  }
}

///|
priv struct TriageEntry {
  prev_id : String
  status : String
  notes : String?
}

///|
priv struct SavedTriage {
  exact_by_key : Map[String, TriageEntry]
  name_by_key : Map[String, TriageEntry]
  ambiguous_name_keys : Map[String, Bool]
  claimed_prev_ids : Map[String, Bool]
}

///|
fn name_triage_key(name : String, city : String?, country : String?) -> String? {
  let nn = @geo.normalize_name(name)
  let nc = match country {
    Some(co) => @geo.normalize_name(@geo.normalize_country(co))
    None => ""
  }
  if nn.is_empty() || nc.is_empty() {
    return None
  }
  let ncity = match city {
    Some(ci) => @geo.normalize_name(ci)
    None => ""
  }
  Some("name:\{nn}|\{ncity}|\{nc}")
}

///|
fn index_existing_triage(existing : @model.Database?) -> SavedTriage {
  let exact_by_key : Map[String, TriageEntry] = Map([])
  let name_by_key : Map[String, TriageEntry] = Map([])
  let ambiguous_name_keys : Map[String, Bool] = Map([])
  if existing is Some(prev) {
    for c in prev.candidates {
      let has_status = c.status != "inbox"
      let has_notes = c.notes is Some(n) && !n.trim().is_empty()
      if !has_status && !has_notes {
        continue
      }
      let entry : TriageEntry = {
        prev_id: c.id,
        status: c.status,
        notes: if has_notes {
          c.notes
        } else {
          None
        },
      }
      let exact_keys : Array[String] = [c.id]
      if c.google_place_id is Some(pid) && !pid.is_empty() {
        exact_keys.push("google:\{pid}")
      }
      for m in c.exposure_mentions {
        exact_keys.push("exposure:\{m.id}")
      }
      for k in exact_keys {
        if !exact_by_key.contains(k) {
          exact_by_key[k] = entry
        }
      }
      if name_triage_key(c.name, c.city, c.country) is Some(nk) {
        if name_by_key.contains(nk) {
          ambiguous_name_keys[nk] = true
        } else {
          name_by_key[nk] = entry
        }
      }
    }
  }
  { exact_by_key, name_by_key, ambiguous_name_keys, claimed_prev_ids: Map([]), }
}

///|
fn claim_exact_triage(
  saved : SavedTriage,
  keys : Array[String],
) -> TriageEntry? {
  for k in keys {
    if saved.exact_by_key.get(k) is Some(entry) {
      if !saved.claimed_prev_ids.contains(entry.prev_id) {
        saved.claimed_prev_ids[entry.prev_id] = true
        return Some(entry)
      }
    }
  }
  None
}

///|
fn claim_name_triage(saved : SavedTriage, key : String) -> TriageEntry? {
  if saved.ambiguous_name_keys.contains(key) {
    return None
  }
  if saved.name_by_key.get(key) is Some(entry) {
    if !saved.claimed_prev_ids.contains(entry.prev_id) {
      saved.claimed_prev_ids[entry.prev_id] = true
      return Some(entry)
    }
  }
  None
}

///|
/// Build a deterministic merged candidate database from all three sources
/// plus optional cached Google Places details and an optional previous database
/// (preserving manual triage status and notes across candidate ID shifts).
pub fn build_database(
  timeline~ : @model.TimelineDataset,
  untappd~ : @model.UntappdDataset,
  exposure~ : @model.ExposureDataset,
  places_cache~ : Map[String, @model.CachedPlace],
  existing? : @model.Database,
) -> @model.Database {
  let saved = index_existing_triage(existing)
  // 1. Index timeline places & match Untappd venues to timeline placeIDs
  let indexed_tl = index_timeline_places(timeline.places)
  let untappd_by_pid : Map[String, Array[@model.UntappdVenue]] = Map([])
  let unlinked_untappd : Array[@model.UntappdVenue] = []
  for v in untappd.venues {
    match find_matching_timeline_place(v, indexed_tl, places_cache) {
      Some(pid) =>
        match untappd_by_pid.get(pid) {
          Some(arr) => arr.push(v)
          None => untappd_by_pid[pid] = [v]
        }
      None => unlinked_untappd.push(v)
    }
  }
  let merged_timeline_untappd = untappd_by_pid.length()
  // 2. Create candidates from Timeline places (enriched by Places cache + linked Untappd)
  let candidates : Array[@model.PlaceCandidate] = []
  let candidate_alt_names : Array[Array[String]] = []
  let candidate_exact_triage_keys : Array[Array[String]] = []
  let mut resolved_google_places = 0
  let mut unresolved_google_places = 0
  for p in timeline.places {
    let id = "google:\{p.place_id}"
    let cached = places_cache.get(p.place_id)
    let linked_untappd = untappd_by_pid.get(p.place_id).unwrap_or([])
    let has_untappd = !linked_untappd.is_empty()
    let sources : Array[String] = ["timeline"]
    if has_untappd {
      sources.push("untappd")
    }
    // Combine linked untappd venues; pick primary Untappd metadata by highest checkin_count
    let beers : Array[@model.BeerCheckin] = []
    let unique_beer_keys : Map[String, Bool] = Map([])
    let alt_names : Array[String] = []
    let triage_keys : Array[String] = [id]
    let photo_map : Map[String, Bool] = Map([])
    let mut u_checkins = 0
    let mut u_rating_sum = 0.0
    let mut u_rating_cnt = 0
    let mut u_first : String? = None
    let mut u_last : String? = None
    let mut best_uv : @model.UntappdVenue? = None
    let mut all_generic_town = has_untappd
    for uv in linked_untappd {
      alt_names.push(uv.name)
      triage_keys.push(untappd_candidate_id(uv))
      u_checkins += uv.checkin_count
      if !uv.is_generic_town {
        all_generic_town = false
      }
      best_uv = match best_uv {
        None => Some(uv)
        Some(prev) => {
          let better = (!uv.is_generic_town && prev.is_generic_town) ||
            (
              uv.is_generic_town == prev.is_generic_town &&
              (
                uv.checkin_count > prev.checkin_count ||
                (uv.checkin_count == prev.checkin_count && uv.key < prev.key)
              )
            )
          if better {
            Some(uv)
          } else {
            Some(prev)
          }
        }
      }
      u_first = min_opt_ts(u_first, non_empty_ts(uv.first_checkin))
      u_last = max_opt_ts(u_last, non_empty_ts(uv.last_checkin))
      for b in uv.checkins {
        beers.push(b)
        let bk = "\{@geo.normalize_name(b.brewery_name)}::\{@geo.normalize_name(b.beer_name)}"
        unique_beer_keys[bk] = true
        if b.rating is Some(r) {
          u_rating_sum += r
          u_rating_cnt += 1
        }
      }
      for ph in uv.photos {
        photo_map[ph] = true
      }
    }
    let u_unique = unique_beer_keys.length()
    let u_name : String? = match best_uv {
      Some(uv) => Some(uv.name)
      None => None
    }
    let u_city : String? = match best_uv {
      Some(uv) if !uv.city.is_empty() => Some(uv.city)
      _ => None
    }
    let u_country : String? = match best_uv {
      Some(uv) if !uv.country.is_empty() => Some(uv.country)
      _ => None
    }
    beers.sort_by((a, b) => {
      let c = @timeutil.compare_timestamps(a.created_at, b.created_at)
      if c != 0 {
        c
      } else {
        a.checkin_id.compare(b.checkin_id)
      }
    })
    let photos : Array[String] = []
    for ph, _ in photo_map {
      photos.push(ph)
    }
    photos.sort()
    let u_avg_rating = if u_rating_cnt > 0 {
      Some(u_rating_sum / u_rating_cnt.to_double())
    } else {
      None
    }
    let flags : Array[String] = []
    if all_generic_town {
      flags.push("generic_town_venue")
    }
    let (
      name,
      city,
      country,
      address,
      g_maps_uri,
      g_primary,
      g_types,
      biz_status,
      website,
    ) = match cached {
      Some(cp) => {
        if cp.business_status is Some("NOT_FOUND") {
          unresolved_google_places += 1
          flags.push("place_not_found")
        } else {
          resolved_google_places += 1
          if cp.business_status is Some("CLOSED_PERMANENTLY") {
            flags.push("permanently_closed")
          }
        }
        let best_name = if !cp.display_name.is_empty() {
          cp.display_name
        } else {
          u_name.unwrap_or("Unknown (\{p.place_id})")
        }
        let best_city = match cp.city {
          Some(c) if !c.is_empty() => Some(c)
          _ => u_city
        }
        let best_country = match cp.country {
          Some(c) if !c.is_empty() => Some(@geo.normalize_country(c))
          _ => u_country
        }
        (
          best_name,
          best_city,
          best_country,
          cp.formatted_address,
          cp.google_maps_uri,
          cp.primary_type,
          cp.types,
          cp.business_status,
          cp.website_uri,
        )
      }
      None => {
        unresolved_google_places += 1
        flags.push("needs_place_resolution")
        let best_name = u_name.unwrap_or("Unknown (\{p.place_id})")
        (
          best_name,
          u_city,
          u_country,
          None,
          Some("https://www.google.com/maps/place/?q=place_id:\{p.place_id}"),
          None,
          [],
          None,
          None,
        )
      }
    }
    let first_seen = min_opt_ts(non_empty_ts(p.first_visit), u_first)
    let last_seen = max_opt_ts(non_empty_ts(p.last_visit), u_last)
    let category = classify_category(
      name,
      g_primary,
      g_types,
      has_untappd,
      all_generic_town,
      [],
    )
    let relevance_score = compute_relevance_score(
      category,
      has_untappd,
      u_checkins,
      all_generic_town,
      0,
      g_primary,
      g_types,
      p.visit_count,
      p.total_duration_minutes,
    )
    candidates.push({
      id,
      status: "inbox",
      name,
      category,
      relevance_score,
      sources,
      city,
      country,
      address,
      location: Some(p.location),
      google_place_id: Some(p.place_id),
      google_maps_uri: g_maps_uri,
      google_primary_type: g_primary,
      google_types: g_types,
      business_status: biz_status,
      website,
      visit_count: p.visit_count,
      first_seen,
      last_seen,
      total_duration_minutes: p.total_duration_minutes,
      timeline_visits: p.visits,
      untappd_checkin_count: u_checkins,
      untappd_unique_beers: u_unique,
      untappd_avg_rating: u_avg_rating,
      untappd_beers: beers,
      exposure_mentions: [],
      photos,
      flags,
      notes: None,
    })
    candidate_alt_names.push(alt_names)
    candidate_exact_triage_keys.push(triage_keys)
  }
  // 3. Create candidates from unlinked Untappd venues (with deterministic ID collision guard)
  let used_untappd_ids : Map[String, Int32] = Map([])
  for uv in unlinked_untappd {
    let base_id = untappd_candidate_id(uv)
    let id = match used_untappd_ids.get(base_id) {
      Some(cnt) => {
        used_untappd_ids[base_id] = cnt + 1
        "\{base_id}-\{cnt + 1}"
      }
      None => {
        used_untappd_ids[base_id] = 1
        base_id
      }
    }
    let flags : Array[String] = []
    if uv.is_generic_town {
      flags.push("generic_town_venue")
    }
    let category = classify_category(
      uv.name,
      None,
      [],
      true,
      uv.is_generic_town,
      [],
    )
    let relevance_score = compute_relevance_score(
      category,
      true,
      uv.checkin_count,
      uv.is_generic_town,
      0,
      None,
      [],
      0,
      0.0,
    )
    candidates.push({
      id,
      status: "inbox",
      name: uv.name,
      category,
      relevance_score,
      sources: ["untappd"],
      city: if uv.city.is_empty() {
        None
      } else {
        Some(uv.city)
      },
      country: if uv.country.is_empty() {
        None
      } else {
        Some(uv.country)
      },
      address: None,
      location: uv.location,
      google_place_id: None,
      google_maps_uri: None,
      google_primary_type: None,
      google_types: [],
      business_status: None,
      website: None,
      visit_count: 0,
      first_seen: non_empty_ts(uv.first_checkin),
      last_seen: non_empty_ts(uv.last_checkin),
      total_duration_minutes: 0.0,
      timeline_visits: [],
      untappd_checkin_count: uv.checkin_count,
      untappd_unique_beers: uv.unique_beers,
      untappd_avg_rating: uv.avg_rating,
      untappd_beers: uv.checkins,
      exposure_mentions: [],
      photos: uv.photos,
      flags,
      notes: None,
    })
    candidate_alt_names.push([])
    candidate_exact_triage_keys.push([id])
  }
  // 4. Match Exposure mentions ONLY against existing Timeline/Untappd candidates (frozen base_count)
  let base_count = candidates.length()
  let unmatched_exposure : Array[@model.ExposureMention] = []
  let standalone_by_id : Map[String, Array[@model.ExposureMention]] = Map([])
  let mut matched_exposure_named = 0
  for m in exposure.mentions {
    if !m.named {
      unmatched_exposure.push(m)
      continue
    }
    let mut best_idx : Int32? = None
    let mut best_score = 0
    let mut best_tie = 0
    let m_city_norm = @geo.normalize_name(m.city)
    for i in 0..<base_count {
      let c = candidates[i]
      let (compat, country_exact) = country_compatible_strict(
        c.country,
        m.country,
      )
      let mut base = name_matches_mention(c.name, m.name)
      for alt in candidate_alt_names[i] {
        let s = name_matches_mention(alt, m.name)
        if s > base {
          base = s
        }
      }
      if base == 0 {
        continue
      }
      // Require country match unless candidate has no country AND exact name + city match
      let city_match = match c.city {
        Some(cc) => {
          let cc_norm = @geo.normalize_name(cc)
          !cc_norm.is_empty() &&
          !m_city_norm.is_empty() &&
          (
            cc_norm == m_city_norm ||
            has_any_phrase(cc_norm, [m_city_norm]) ||
            has_any_phrase(m_city_norm, [cc_norm])
          )
        }
        None => false
      }
      if !compat {
        if !(c.country is None && base >= 95 && city_match) {
          continue
        }
      }
      let mut total = base
      if city_match {
        total += 30
      }
      if country_exact {
        total += 10
      }
      let tie = c.untappd_checkin_count * 10 + c.visit_count
      if total > best_score || (total == best_score && tie > best_tie) {
        best_score = total
        best_tie = tie
        best_idx = Some(i)
      }
    }
    match best_idx {
      Some(idx) => {
        matched_exposure_named += 1
        let c = candidates[idx]
        let new_sources = c.sources.copy()
        if !new_sources.contains("exposure") {
          new_sources.push("exposure")
        }
        let new_mentions = c.exposure_mentions.copy()
        let mut already_present = false
        for em in new_mentions {
          if em.id == m.id {
            already_present = true
            break
          }
        }
        if !already_present {
          new_mentions.push(m)
        }
        let exp_key = "exposure:\{m.id}"
        if !candidate_exact_triage_keys[idx].contains(exp_key) {
          candidate_exact_triage_keys[idx].push(exp_key)
        }
        let new_city = match c.city {
          Some(ci) if !ci.is_empty() => Some(ci)
          _ => if m.city.is_empty() { None } else { Some(m.city) }
        }
        let new_country = match c.country {
          Some(co) if !co.is_empty() => Some(co)
          _ =>
            if m.country.is_empty() {
              None
            } else {
              Some(@geo.normalize_country(m.country))
            }
        }
        let new_website = match c.website {
          Some(w) if !w.is_empty() => Some(w)
          _ => m.website
        }
        let has_untappd = c.untappd_checkin_count > 0
        let is_generic = c.flags.contains("generic_town_venue")
        let new_cat = classify_category(
          c.name,
          c.google_primary_type,
          c.google_types,
          has_untappd,
          is_generic,
          new_mentions,
        )
        let new_rel = compute_relevance_score(
          new_cat,
          has_untappd,
          c.untappd_checkin_count,
          is_generic,
          new_mentions.length(),
          c.google_primary_type,
          c.google_types,
          c.visit_count,
          c.total_duration_minutes,
        )
        candidates[idx] = {
          ..c,
          city: new_city,
          country: new_country,
          sources: new_sources,
          website: new_website,
          category: new_cat,
          relevance_score: new_rel,
          exposure_mentions: new_mentions,
        }
      }
      None =>
        match standalone_by_id.get(m.id) {
          Some(arr) => arr.push(m)
          None => standalone_by_id[m.id] = [m]
        }
    }
  }
  // Append deduplicated standalone Exposure candidates (backfilling fields across all mentions)
  let standalone_keys : Array[String] = []
  for k, _ in standalone_by_id {
    standalone_keys.push(k)
  }
  standalone_keys.sort()
  for key in standalone_keys {
    let mentions_arr = standalone_by_id[key]
    let m = mentions_arr[0]
    let id = "exposure:\{m.id}"
    let mut first_pub : String? = None
    let mut last_pub : String? = None
    let mut best_city : String? = None
    let mut best_country : String? = None
    let mut best_website : String? = None
    for em in mentions_arr {
      first_pub = min_opt_ts(first_pub, non_empty_ts(em.published))
      last_pub = max_opt_ts(last_pub, non_empty_ts(em.published))
      if best_city is None && !em.city.is_empty() {
        best_city = Some(em.city)
      }
      if best_country is None && !em.country.is_empty() {
        best_country = Some(@geo.normalize_country(em.country))
      }
      if best_website is None && em.website is Some(w) && !w.is_empty() {
        best_website = Some(w)
      }
    }
    let cat = classify_category(m.name, None, [], false, false, mentions_arr)
    let rel = compute_relevance_score(
      cat,
      false,
      0,
      false,
      mentions_arr.length(),
      None,
      [],
      0,
      0.0,
    )
    candidates.push({
      id,
      status: "inbox",
      name: m.name,
      category: cat,
      relevance_score: rel,
      sources: ["exposure"],
      city: best_city,
      country: best_country,
      address: None,
      location: None,
      google_place_id: None,
      google_maps_uri: None,
      google_primary_type: None,
      google_types: [],
      business_status: None,
      website: best_website,
      visit_count: 0,
      first_seen: first_pub,
      last_seen: last_pub,
      total_duration_minutes: 0.0,
      timeline_visits: [],
      untappd_checkin_count: 0,
      untappd_unique_beers: 0,
      untappd_avg_rating: None,
      untappd_beers: [],
      exposure_mentions: mentions_arr,
      photos: [],
      flags: ["exposure_only"],
      notes: None,
    })
    candidate_exact_triage_keys.push([id])
  }
  // 4b. Apply preserved triage atomically in two passes (exact IDs first, then unambiguous name+city+country)
  let triage_assigned : Array[Bool] = Array::make(candidates.length(), false)
  for i in 0..<candidates.length() {
    if claim_exact_triage(saved, candidate_exact_triage_keys[i]) is Some(entry) {
      let c = candidates[i]
      candidates[i] = { ..c, status: entry.status, notes: entry.notes, }
      triage_assigned[i] = true
    }
  }
  for i in 0..<candidates.length() {
    if triage_assigned[i] {
      continue
    }
    let c = candidates[i]
    if name_triage_key(c.name, c.city, c.country) is Some(nk) {
      if claim_name_triage(saved, nk) is Some(entry) {
        candidates[i] = { ..c, status: entry.status, notes: entry.notes, }
        triage_assigned[i] = true
      }
    }
  }
  // 5. Sort candidates deterministically by relevance, Untappd check-ins, visits, id
  candidates.sort_by((a, b) => {
    if b.relevance_score != a.relevance_score {
      b.relevance_score.compare(a.relevance_score)
    } else if b.untappd_checkin_count != a.untappd_checkin_count {
      b.untappd_checkin_count.compare(a.untappd_checkin_count)
    } else if b.visit_count != a.visit_count {
      b.visit_count.compare(a.visit_count)
    } else {
      a.id.compare(b.id)
    }
  })
  // 6. Compute stats
  let mut craft_beer_count = 0
  let mut rock_club_count = 0
  let mut pub_bar_count = 0
  let mut other_count = 0
  let mut from_timeline = 0
  let mut from_untappd = 0
  let mut from_exposure = 0
  for c in candidates {
    match c.category {
      "craft_beer" => craft_beer_count += 1
      "rock_club" => rock_club_count += 1
      "pub_bar" => pub_bar_count += 1
      _ => other_count += 1
    }
    if c.sources.contains("timeline") {
      from_timeline += 1
    }
    if c.sources.contains("untappd") {
      from_untappd += 1
    }
    if c.sources.contains("exposure") {
      from_exposure += 1
    }
  }
  let stats : @model.DatabaseStats = {
    total_candidates: candidates.length(),
    craft_beer_count,
    rock_club_count,
    pub_bar_count,
    other_count,
    from_timeline,
    from_untappd,
    from_exposure,
    merged_timeline_untappd,
    matched_exposure_named,
    resolved_google_places,
    unresolved_google_places,
    total_timeline_visits: timeline.total_visits,
    total_untappd_checkins: untappd.total_checkins,
    total_trips: timeline.trips.length(),
  }
  {
    schema_version: 1,
    stats,
    candidates,
    unmatched_exposure_mentions: unmatched_exposure,
    trips: timeline.trips,
    stories: exposure.stories,
  }
}
