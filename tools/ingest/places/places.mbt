///|
/// Field mask requested from Google Places API (New) to stay on the Essentials/Pro SKU tier
/// and avoid billing for unused fields.
pub const PLACES_FIELD_MASK : String = "id,displayName,primaryType,types,formattedAddress,addressComponents,location,googleMapsUri,websiteUri,businessStatus"

///|
/// Summary counts returned by `resolve_places_into_cache`.
#derive(Debug, Eq)
pub(all) struct ResolveStats {
  resolved : Int32
  not_found : Int32
  failed : Int32
  aborted_auth : Bool
}

///|
fn non_empty_trimmed(opt : String?) -> String? {
  match opt {
    Some(s) => {
      let t = s.trim().to_owned()
      if t.is_empty() { None } else { Some(t) }
    }
    None => None
  }
}

///|
fn truncate_err_body(s : String, max_len : Int) -> String {
  let chars = s.trim().to_owned().to_array()
  if chars.length() <= max_len {
    return s.trim().to_owned()
  }
  let sb = StringBuilder()
  for i = 0; i < max_len; i = i + 1 {
    sb.write_char(chars[i])
  }
  sb.write_string("...")
  sb.to_string()
}

///|
fn format_places_error(err : @gplaces.ApiError) -> String {
  match err {
    @gplaces.ApiError::Api(status~, body~, ..) =>
      "HTTP \{status}: \{truncate_err_body(body, 240)}"
    @gplaces.ApiError::Transport(te) => "transport error: \{repr(te)}"
    @gplaces.ApiError::Decode(status~, message~, ..) =>
      "decode error (HTTP \{status}): \{message}"
    @gplaces.ApiError::InvalidParam(name~, message~) =>
      "invalid parameter '\{name}': \{message}"
  }
}

///|
fn extract_address_parts(
  components : Array[@gpmodel.AddressComponent],
) -> (String?, String?, String?) {
  let mut locality : String? = None
  let mut postal_town : String? = None
  let mut sublocality1 : String? = None
  let mut admin2 : String? = None
  let mut admin1 : String? = None
  let mut country : String? = None
  let mut country_code : String? = None
  for c in components {
    let types = c.types.unwrap_or([])
    let long_text = non_empty_trimmed(c.long_text)
    let short_text = non_empty_trimmed(c.short_text)
    for t in types {
      match t {
        "locality" => if locality is None { locality = long_text }
        "postal_town" => if postal_town is None { postal_town = long_text }
        "sublocality_level_1" =>
          if sublocality1 is None {
            sublocality1 = long_text
          }
        "administrative_area_level_2" =>
          if admin2 is None {
            admin2 = long_text
          }
        "administrative_area_level_1" =>
          if admin1 is None {
            admin1 = long_text
          }
        "country" => {
          if country is None {
            country = long_text
          }
          if country_code is None {
            country_code = short_text
          }
        }
        _ => ()
      }
    }
  }
  let city = match locality {
    Some(x) => Some(x)
    None =>
      match postal_town {
        Some(x) => Some(x)
        None =>
          match sublocality1 {
            Some(x) => Some(x)
            None =>
              match admin2 {
                Some(x) => Some(x)
                None => admin1
              }
          }
      }
  }
  let norm_country = match country {
    Some(c) => Some(@geo.normalize_country(c))
    None => None
  }
  (city, norm_country, country_code)
}

///|
/// Convert a generated `@gpmodel.Place` into our compact `@model.CachedPlace`.
pub fn place_to_cached(
  place_id : String,
  p : @gpmodel.Place,
  fetched_at : String,
) -> @model.CachedPlace {
  let display_name = match p.display_name {
    Some(lt) => lt.text.unwrap_or("")
    None => ""
  }
  let (city, country, country_code) = extract_address_parts(
    p.address_components.unwrap_or([]),
  )
  let location : @model.GeoPoint? = match p.location {
    Some(ll) =>
      match (ll.latitude, ll.longitude) {
        (Some(lat), Some(lng)) if @geo.is_valid_coords(lat, lng) =>
          Some({ lat, lng, })
        _ => None
      }
    None => None
  }
  {
    place_id,
    display_name,
    primary_type: p.primary_type,
    types: p.types.unwrap_or([]),
    formatted_address: p.formatted_address,
    city,
    country,
    country_code,
    location,
    google_maps_uri: p.google_maps_uri,
    website_uri: p.website_uri,
    business_status: p.business_status,
    fetched_at,
  }
}

///|
fn not_found_cached(
  place_id : String,
  fetched_at : String,
) -> @model.CachedPlace {
  {
    place_id,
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
    fetched_at,
  }
}

///|
/// Distinguish an invalid/expired Google Place ID `400` from an auth/config `400`.
fn is_invalid_place_id_400(body : String) -> Bool {
  let lower = body.to_lower()
  if lower.contains("api_key") ||
    lower.contains("api key") ||
    lower.contains("permission") ||
    lower.contains("fieldmask") ||
    lower.contains("field mask") {
    return false
  }
  lower.contains("not a valid place id") ||
  lower.contains("invalid place id") ||
  (lower.contains("invalid_argument") && lower.contains("place"))
}

///|
fn is_auth_error(status : Int32, body : String) -> Bool {
  if status == 401 || status == 403 {
    return true
  }
  let lower = body.to_lower()
  lower.contains("api_key_invalid") || lower.contains("api key not valid")
}

///|
fn should_skip_cached(
  existing : @model.CachedPlace?,
  refresh_not_found_before : String?,
) -> Bool {
  match existing {
    None => false
    Some(cp) =>
      if cp.business_status == Some("NOT_FOUND") {
        match refresh_not_found_before {
          Some(cutoff) if !cutoff.is_empty() =>
            @timeutil.compare_timestamps(cp.fetched_at, cutoff) >= 0
          _ => true
        }
      } else {
        true
      }
  }
}

///|
/// Target-agnostic Google Places resolver using any `@runtime.Transport`
/// (native `CoreAsyncTransport`, Golem `wasi_http`, or `MockTransport`).
///
/// Mutates `cache` in place with bounded concurrency, deduplicates `places` by `place_id`,
/// uses lock-free opportunistic checkpoints (`try_acquire`) to avoid lock convoys,
/// protects the final flush from cooperative cancellation so billed responses are never lost,
/// and fails fast on authentication errors without poisoning `cache`.
pub async fn[T : @runtime.Transport] resolve_places_into_cache(
  places : Array[@model.TimelinePlace],
  cache~ : Map[String, @model.CachedPlace],
  transport~ : T,
  api_key~ : String,
  fetched_at~ : String,
  min_duration_minutes~ : Double = 0.0,
  limit~ : Int32 = 0,
  concurrency~ : Int32 = 8,
  delay_ms~ : Int32 = 0,
  checkpoint_every~ : Int32 = 50,
  refresh_not_found_before? : String,
  on_checkpoint? : async (Map[String, @model.CachedPlace]) -> Unit,
  on_log? : (String) -> Unit,
) -> ResolveStats {
  let log = fn(msg : String) { if on_log is Some(f) { f(msg) } }
  let client = @gplaces.GooglePlacesClient::new(transport)
  let seen_todo : Map[String, Bool] = Map([])
  let todo : Array[@model.TimelinePlace] = []
  for p in places {
    if p.place_id.is_empty() || seen_todo.contains(p.place_id) {
      continue
    }
    if should_skip_cached(cache.get(p.place_id), refresh_not_found_before) {
      continue
    }
    if p.max_duration_minutes < min_duration_minutes {
      continue
    }
    seen_todo[p.place_id] = true
    todo.push(p)
  }
  todo.sort_by((a, b) => {
    if b.visit_count != a.visit_count {
      b.visit_count.compare(a.visit_count)
    } else if b.total_duration_minutes != a.total_duration_minutes {
      b.total_duration_minutes.compare(a.total_duration_minutes)
    } else {
      a.place_id.compare(b.place_id)
    }
  })
  let target_count = if limit > 0 && limit < todo.length() {
    limit
  } else {
    todo.length()
  }
  let eff_concurrency = if concurrency < 1 { 1 } else { concurrency }
  log(
    "Places cache currently has \{cache.length()} entries; \{todo.length()} eligible unseen places; resolving \{target_count} (concurrency=\{eff_concurrency})...",
  )
  let mut resolved = 0
  let mut not_found = 0
  let mut failed = 0
  let mut processed = 0
  let mut unsaved = 0
  let mut aborted_auth = false
  let sem = @async.Semaphore(eff_concurrency)
  let save_lock = @async.Mutex()
  async fn flush_cache_blocking() -> Unit {
    guard on_checkpoint is Some(cb) else {
      unsaved = 0
      return
    }
    save_lock.acquire()
    defer save_lock.release()
    if unsaved > 0 {
      let batch = unsaved
      cb(cache)
      unsaved -= batch
    }
  }
  async fn try_checkpoint() -> Unit {
    guard on_checkpoint is Some(cb) else {
      unsaved = 0
      return
    }
    if !save_lock.try_acquire() {
      return
    }
    defer save_lock.release()
    if unsaved >= checkpoint_every {
      let batch = unsaved
      cb(cache)
      unsaved -= batch
    }
  }
  // Always flush billed progress even if the task group fails or is cancelled
  errdefer (if unsaved > 0 {
    @async.protect_from_cancel(() => flush_cache_blocking()) catch {
      err => log("  WARN cancellation checkpoint write failed: \{err}")
    }
  })
  @async.with_task_group(group => {
    for i in 0..<target_count {
      if aborted_auth || @async.is_being_cancelled() {
        break
      }
      let p = todo[i]
      sem.acquire()
      group.spawn_bg(() => {
        defer sem.release()
        if aborted_auth || @async.is_being_cancelled() {
          return
        }
        let mut last_label = "-"
        try {
          let resp = client.get_place(
            place_id=p.place_id,
            x_goog_api_key=api_key,
            x_goog_field_mask=PLACES_FIELD_MASK,
          )
          let cached = place_to_cached(p.place_id, resp, fetched_at)
          cache[p.place_id] = cached
          resolved += 1
          unsaved += 1
          processed += 1
          last_label = "\{cached.display_name} (\{cached.primary_type.unwrap_or("-")})"
        } catch {
          @gplaces.ApiError::Transport(@runtime.TransportError::Cancelled) =>
            return
          @gplaces.ApiError::Api(status=404, ..) => {
            cache[p.place_id] = not_found_cached(p.place_id, fetched_at)
            not_found += 1
            unsaved += 1
            processed += 1
            last_label = "NOT_FOUND (\{p.place_id})"
          }
          @gplaces.ApiError::Api(status~, body~, ..) if is_auth_error(
              status, body,
            ) => {
            aborted_auth = true
            failed += 1
            processed += 1
            log(
              "  ERROR: Auth/API-key failure (HTTP \{status}) — aborting remaining requests without poisoning cache.",
            )
          }
          @gplaces.ApiError::Api(status=400, body~, ..) if is_invalid_place_id_400(
              body,
            ) => {
            cache[p.place_id] = not_found_cached(p.place_id, fetched_at)
            not_found += 1
            unsaved += 1
            processed += 1
            last_label = "INVALID_PLACE_ID (\{p.place_id})"
          }
          err => {
            failed += 1
            processed += 1
            log(
              "  [\{processed}/\{target_count}] WARN \{p.place_id}: \{format_places_error(err)}",
            )
          }
        }
        if processed > 0 && (processed % 50 == 0 || processed == target_count) {
          log(
            "  [\{processed}/\{target_count}] resolved=\{resolved} not_found=\{not_found} failed=\{failed} | last: \{last_label}",
          )
        }
        if checkpoint_every > 0 && unsaved >= checkpoint_every {
          try_checkpoint() catch {
            err => log("  WARN checkpoint write failed: \{err}")
          }
        }
        if delay_ms > 0 && !aborted_auth {
          @async.sleep(delay_ms)
        }
      })
    }
  })
  if unsaved > 0 {
    flush_cache_blocking()
  }
  { resolved, not_found, failed, aborted_auth, }
}
