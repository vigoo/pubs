///|
/// Errors raised when parsing a Google Maps `Timeline.json` export.
#derive(Debug, Eq)
pub(all) suberror TimelineError {
  InvalidRootFormat(String)
  JsonError(String)
}

///|
priv struct PlaceAccum {
  place_id : String
  location : @model.GeoPoint
  visits : Array[@model.TimelineVisit]
  seen_visit_keys : Map[String, Bool]
  mut total_duration_minutes : Double
  mut max_duration_minutes : Double
  mut first_visit : String
  mut last_visit : String
  semantic_types : Map[String, Bool]
}

///|
fn parse_double_or(raw : String, fallback : Double) -> Double {
  let v : Double = @string.from_str(raw.trim()) catch { _ => return fallback }
  if @geo.is_finite(v) {
    v
  } else {
    fallback
  }
}

///|
fn parse_int_or(raw : String, fallback : Int32) -> Int32 {
  @string.from_str(raw.trim()) catch {
    _ => fallback
  }
}

///|
fn is_home_or_work(sem : String) -> Bool {
  match sem {
    "Home" | "Work" | "Inferred Home" | "Inferred Work" => true
    _ => false
  }
}

///|
fn is_pure_home_work(sems : Map[String, Bool]) -> Bool {
  if sems.is_empty() {
    return false
  }
  for sem, _ in sems {
    if !is_home_or_work(sem) {
      return false
    }
  }
  true
}

///|
/// Parse an iOS Google Maps `Timeline.json` export into aggregated places and trips.
pub fn parse_timeline(
  raw_json : String,
  include_home_work~ : Bool = false,
) -> @model.TimelineDataset raise TimelineError {
  let root = @json.parse(raw_json) catch {
    e => raise TimelineError::JsonError(e.to_string())
  }
  guard root is Array(items) else {
    raise TimelineError::InvalidRootFormat(
      "Timeline.json root must be a JSON array (iOS export format)",
    )
  }
  let accums : Map[String, PlaceAccum] = Map([])
  let trips : Array[@model.TimelineTrip] = []
  for item in items {
    guard item is Object(obj) else { continue }
    let start_time = match obj.get("startTime") {
      Some(String(s)) => s.trim().to_owned()
      _ => ""
    }
    let end_time = match obj.get("endTime") {
      Some(String(s)) => s.trim().to_owned()
      _ => ""
    }
    match obj.get("visit") {
      Some(Object(visit_obj)) => {
        guard visit_obj.get("topCandidate") is Some(Object(tc)) else {
          continue
        }
        guard tc.get("placeID") is Some(String(place_id_raw)) else { continue }
        let place_id = place_id_raw.trim().to_owned()
        if place_id.is_empty() {
          continue
        }
        guard tc.get("placeLocation") is Some(String(loc_str)) else { continue }
        guard @geo.parse_geo_uri(loc_str) is Some(location) else { continue }
        let sem = match tc.get("semanticType") {
          Some(String(s)) => s
          _ => "Unknown"
        }
        let prob = match tc.get("probability") {
          Some(String(s)) => parse_double_or(s, 0.0)
          Some(Number(n, ..)) => if @geo.is_finite(n) { n } else { 0.0 }
          _ => 0.0
        }
        let hier = match visit_obj.get("hierarchyLevel") {
          Some(String(s)) => parse_int_or(s, 0)
          Some(Number(n, ..)) => n.to_int()
          _ => 0
        }
        let dur = @timeutil.duration_minutes(start_time, end_time)
        let visit : @model.TimelineVisit = {
          start_time,
          end_time,
          duration_minutes: dur,
          probability: prob,
          semantic_type: sem,
          hierarchy_level: hier,
        }
        let visit_key = "\{start_time}|\{end_time}"
        match accums.get(place_id) {
          Some(acc) => {
            if acc.seen_visit_keys.contains(visit_key) {
              continue
            }
            acc.seen_visit_keys[visit_key] = true
            acc.visits.push(visit)
            acc.total_duration_minutes += dur
            if dur > acc.max_duration_minutes {
              acc.max_duration_minutes = dur
            }
            if !start_time.is_empty() {
              acc.first_visit = @timeutil.min_timestamp(
                acc.first_visit,
                start_time,
              )
              acc.last_visit = @timeutil.max_timestamp(
                acc.last_visit,
                start_time,
              )
            }
            acc.semantic_types[sem] = true
          }
          None => {
            let sems : Map[String, Bool] = Map([])
            sems[sem] = true
            let seen_visit_keys : Map[String, Bool] = Map([])
            seen_visit_keys[visit_key] = true
            accums[place_id] = {
              place_id,
              location,
              visits: [visit],
              seen_visit_keys,
              total_duration_minutes: dur,
              max_duration_minutes: dur,
              first_visit: start_time,
              last_visit: start_time,
              semantic_types: sems,
            }
          }
        }
      }
      _ => ()
    }
    match obj.get("timelineMemory") {
      Some(Object(mem_obj)) => {
        let dist = match mem_obj.get("distanceFromOriginKms") {
          Some(String(s)) => parse_double_or(s, 0.0)
          Some(Number(n, ..)) => if @geo.is_finite(n) { n } else { 0.0 }
          _ => 0.0
        }
        let dests : Array[String] = []
        match mem_obj.get("destinations") {
          Some(Array(arr)) =>
            for d in arr {
              match d {
                Object(dobj) =>
                  match dobj.get("identifier") {
                    Some(String(id)) if !id.is_empty() => dests.push(id)
                    _ => ()
                  }
                _ => ()
              }
            }
          _ => ()
        }
        trips.push({
          start_time,
          end_time,
          distance_km: dist,
          destination_ids: dests,
        })
      }
      _ => ()
    }
  }
  let places : Array[@model.TimelinePlace] = []
  let mut total_visits = 0
  let mut skipped_home_work_places = 0
  let mut skipped_home_work_visits = 0
  for _, acc in accums {
    if !include_home_work && is_pure_home_work(acc.semantic_types) {
      skipped_home_work_places += 1
      skipped_home_work_visits += acc.visits.length()
      continue
    }
    acc.visits.sort_by((a, b) => {
      let c1 = @timeutil.compare_timestamps(a.start_time, b.start_time)
      if c1 != 0 {
        return c1
      }
      let c2 = @timeutil.compare_timestamps(a.end_time, b.end_time)
      if c2 != 0 {
        return c2
      }
      a.hierarchy_level.compare(b.hierarchy_level)
    })
    let sem_list : Array[String] = []
    for sem, _ in acc.semantic_types {
      sem_list.push(sem)
    }
    sem_list.sort()
    total_visits += acc.visits.length()
    places.push({
      place_id: acc.place_id,
      location: acc.location,
      visits: acc.visits,
      visit_count: acc.visits.length(),
      total_duration_minutes: acc.total_duration_minutes,
      max_duration_minutes: acc.max_duration_minutes,
      first_visit: acc.first_visit,
      last_visit: acc.last_visit,
      semantic_types: sem_list,
    })
  }
  places.sort_by((a, b) => a.place_id.compare(b.place_id))
  trips.sort_by((a, b) => {
    let c1 = @timeutil.compare_timestamps(a.start_time, b.start_time)
    if c1 != 0 {
      c1
    } else {
      @timeutil.compare_timestamps(a.end_time, b.end_time)
    }
  })
  {
    places,
    trips,
    total_visits,
    skipped_home_work_places,
    skipped_home_work_visits,
  }
}
