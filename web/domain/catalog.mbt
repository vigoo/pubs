///|
/// Active filter state controlling sidebar hierarchy and map pins.
#derive(Debug, Eq)
pub(all) struct FilterState {
  query : String
  category : CategoryFilter
  only_untappd : Bool
  only_blog : Bool
  hide_closed : Bool
  hide_generic_towns : Bool
  selected_country : String?
  selected_town : String?
}

///|
pub fn FilterState::default() -> FilterState {
  {
    query: "",
    category: All,
    only_untappd: false,
    only_blog: false,
    hide_closed: false,
    hide_generic_towns: true,
    selected_country: None,
    selected_town: None,
  }
}

///|
/// Category counts computed under active base filters (search + toggles).
#derive(Debug, Eq)
pub(all) struct CategoryCounts {
  all : Int32
  craft_beer : Int32
  rock_club : Int32
  pub_bar : Int32
}

///|
/// Places grouped under a single town, sorted by relevance / activity.
pub(all) struct TownGroup {
  name : String
  places : Array[Place]
}

///|
/// Towns grouped under a single country.
pub(all) struct CountryGroup {
  name : String
  total : Int32
  towns : Array[TownGroup]
}

///|
/// Single-pass derived catalog view cached inside `AppState` and recomputed
/// ONLY when `catalog.rev`, `WorkspaceMode`, or `FilterState` changes (never on render).
pub struct CatalogView {
  version : Int32
  counts : CategoryCounts
  tree_places : Array[Place]
  map_places : Array[Place]
  visible_country_count : Int32
  country_tree : Array[CountryGroup]
}

///|
pub impl Eq for CatalogView with fn equal(
  self : CatalogView,
  other : CatalogView,
) -> Bool {
  self.version == other.version
}

///|
pub fn CatalogView::empty() -> CatalogView {
  {
    version: 0,
    counts: { all: 0, craft_beer: 0, rock_club: 0, pub_bar: 0, },
    tree_places: [],
    map_places: [],
    visible_country_count: 0,
    country_tree: [],
  }
}

///|
pub fn place_country(p : Place) -> String {
  match p.country {
    Some(c) if !c.trim().is_empty() => c.trim().to_owned()
    _ => "Unknown Country"
  }
}

///|
pub fn place_town(p : Place) -> String {
  match p.city {
    Some(c) if !c.trim().is_empty() => c.trim().to_owned()
    _ => "Other / Unspecified"
  }
}

///|
/// Clean human-readable `City, Country` label (handles empty city strings gracefully).
pub fn place_location_label(p : Place) -> String {
  let ci = match p.city {
    Some(s) if !s.trim().is_empty() => Some(s.trim().to_owned())
    _ => None
  }
  let co = match p.country {
    Some(s) if !s.trim().is_empty() => Some(s.trim().to_owned())
    _ => None
  }
  match (ci, co) {
    (Some(a), Some(b)) => "\{a}, \{b}"
    (None, Some(b)) => b
    (Some(a), None) => a
    (None, None) => "Location details pending"
  }
}

///|
pub fn is_closed(p : Place) -> Bool {
  p.business_status is Some("CLOSED_PERMANENTLY") ||
  p.flags.contains("permanently_closed")
}

///|
pub fn is_generic_town(p : Place) -> Bool {
  p.flags.contains("generic_town_venue")
}

///|
fn build_place_haystack(p : Place) -> String {
  let sb = StringBuilder()
  sb.write_string(normalize_text(p.name))
  sb.write_char(' ')
  sb.write_string(normalize_text(place_town(p)))
  sb.write_char(' ')
  sb.write_string(normalize_text(place_country(p)))
  if p.address is Some(addr) {
    sb.write_char(' ')
    sb.write_string(normalize_text(addr))
  }
  if p.notes is Some(nt) {
    sb.write_char(' ')
    sb.write_string(normalize_text(nt))
  }
  for b in p.untappd_beers {
    sb.write_char(' ')
    sb.write_string(normalize_text(b.beer_name))
    sb.write_char(' ')
    sb.write_string(normalize_text(b.brewery_name))
  }
  for m in p.exposure_mentions {
    sb.write_char(' ')
    sb.write_string(normalize_text(m.story_title))
  }
  sb.to_string()
}

///|
fn matches_category(cat : CategoryFilter, p : Place) -> Bool {
  match cat {
    All => true
    CraftBeer => p.category == CraftBeer
    RockClub => p.category == RockClub
    PubBar => p.category == PubBar
  }
}

///|
fn compare_places(a : Place, b : Place) -> Int32 {
  if b.relevance_score != a.relevance_score {
    b.relevance_score.compare(a.relevance_score)
  } else if b.untappd_checkin_count != a.untappd_checkin_count {
    b.untappd_checkin_count.compare(a.untappd_checkin_count)
  } else if b.visit_count != a.visit_count {
    b.visit_count.compare(a.visit_count)
  } else {
    a.name.compare(b.name)
  }
}

///|
fn matches_workspace_mode(mode : WorkspaceMode, status : PlaceStatus) -> Bool {
  match mode {
    Browse => status != Ignored && status != Deleted
    TriageInbox => status == Inbox
  }
}

///|
fn haystack_matches_tokens(haystack : String, tokens : Array[String]) -> Bool {
  for tok in tokens {
    if !haystack.contains(tok) {
      return false
    }
  }
  true
}

///|
/// Single-pass filter + category count + Country->Town->Place grouping over
/// the precomputed search index, scoped to `WorkspaceMode`.
pub fn compute_catalog_view(
  version : Int32,
  catalog : CatalogSnapshot,
  f : FilterState,
  mode~ : WorkspaceMode = Browse,
) -> CatalogView {
  let q_norm = normalize_text(f.query)
  let q_tokens : Array[String] = []
  if !q_norm.is_empty() {
    for part in q_norm.split(" ") {
      let tok = part.to_owned()
      if !tok.is_empty() {
        q_tokens.push(tok)
      }
    }
  }
  let has_q = !q_tokens.is_empty()
  let mut c_all = 0
  let mut c_beer = 0
  let mut c_rock = 0
  let mut c_pub = 0
  let tree_places : Array[Place] = []
  let map_places : Array[Place] = []
  let visible_countries : Map[String, Bool] = Map([])
  let by_country : Map[String, Map[String, Array[Place]]] = Map([])
  for entry in catalog.search_index {
    let p = catalog.places[entry.place_idx]
    if !matches_workspace_mode(mode, p.status) {
      continue
    }
    if f.hide_closed && is_closed(p) {
      continue
    }
    if f.hide_generic_towns && is_generic_town(p) {
      continue
    }
    if f.only_untappd && p.untappd_checkin_count == 0 {
      continue
    }
    if f.only_blog && p.exposure_mentions.is_empty() {
      continue
    }
    if has_q && !haystack_matches_tokens(entry.haystack, q_tokens) {
      continue
    }
    // Passed base filters: tally category counts
    c_all += 1
    match p.category {
      CraftBeer => c_beer += 1
      RockClub => c_rock += 1
      PubBar => c_pub += 1
      Other(_) => ()
    }
    if !matches_category(f.category, p) {
      continue
    }
    tree_places.push(p)
    let cn = place_country(p)
    let tn = place_town(p)
    let town_map = match by_country.get(cn) {
      Some(tm) => tm
      None => {
        let tm : Map[String, Array[Place]] = Map([])
        by_country[cn] = tm
        tm
      }
    }
    match town_map.get(tn) {
      Some(arr) => arr.push(p)
      None => town_map[tn] = [p]
    }
    let country_ok = match f.selected_country {
      Some(sc) => cn == sc
      None => true
    }
    let town_ok = match f.selected_town {
      Some(st) => tn == st
      None => true
    }
    if country_ok && town_ok {
      map_places.push(p)
      visible_countries[cn] = true
    }
  }
  let country_tree : Array[CountryGroup] = []
  for cn, town_map in by_country {
    let towns : Array[TownGroup] = []
    let mut total = 0
    for tn, plist in town_map {
      plist.sort_by(compare_places)
      total += plist.length()
      towns.push({ name: tn, places: plist, })
    }
    towns.sort_by((a, b) => {
      if b.places.length() != a.places.length() {
        b.places.length().compare(a.places.length())
      } else {
        a.name.compare(b.name)
      }
    })
    country_tree.push({ name: cn, total, towns, })
  }
  country_tree.sort_by((a, b) => {
    if b.total != a.total {
      b.total.compare(a.total)
    } else {
      a.name.compare(b.name)
    }
  })
  {
    version,
    counts: {
      all: c_all,
      craft_beer: c_beer,
      rock_club: c_rock,
      pub_bar: c_pub,
    },
    tree_places,
    map_places,
    visible_country_count: visible_countries.length(),
    country_tree,
  }
}

///|
/// Serialize visible places into a GeoJSON `FeatureCollection` string for MapLibre.
pub fn places_to_geojson(places : Array[Place]) -> String {
  let features : Array[Json] = []
  for p in places {
    guard p.location is Some(loc) else { continue }
    if !is_valid_coords(loc.lat, loc.lng) {
      continue
    }
    let props : Map[String, Json] = Map([
      ("id", Json::string(p.id)),
      ("name", Json::string(p.name)),
      ("category", Json::string(p.category.css_key())),
      ("city", Json::string(p.city.unwrap_or(""))),
      ("country", Json::string(p.country.unwrap_or(""))),
    ])
    let geom : Map[String, Json] = Map([
      ("type", Json::string("Point")),
      (
        "coordinates",
        Json::array([Json::number(loc.lng), Json::number(loc.lat)]),
      ),
    ])
    let feat : Map[String, Json] = Map([
      ("type", Json::string("Feature")),
      ("geometry", Json::object(geom)),
      ("properties", Json::object(props)),
    ])
    features.push(Json::object(feat))
  }
  let fc : Map[String, Json] = Map([
    ("type", Json::string("FeatureCollection")),
    ("features", Json::array(features)),
  ])
  Json::object(fc).stringify()
}

///|
/// Compute bounding box `(min_lng, min_lat, max_lng, max_lat)` for valid finite places.
/// Returns `None` if no valid coordinates exist or if span crosses >180° (antimeridian world view).
pub fn compute_bounds(
  places : Array[Place],
) -> (Double, Double, Double, Double)? {
  let mut has_any = false
  let mut min_lng = 180.0
  let mut max_lng = -180.0
  let mut min_lat = 90.0
  let mut max_lat = -90.0
  for p in places {
    if p.location is Some(loc) && is_valid_coords(loc.lat, loc.lng) {
      if !has_any {
        has_any = true
        min_lng = loc.lng
        max_lng = loc.lng
        min_lat = loc.lat
        max_lat = loc.lat
      } else {
        if loc.lng < min_lng {
          min_lng = loc.lng
        }
        if loc.lng > max_lng {
          max_lng = loc.lng
        }
        if loc.lat < min_lat {
          min_lat = loc.lat
        }
        if loc.lat > max_lat {
          max_lat = loc.lat
        }
      }
    }
  }
  if !has_any {
    return None
  }
  if max_lng - min_lng > 180.0 {
    return None
  }
  Some((min_lng, min_lat, max_lng, max_lat))
}
