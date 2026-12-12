///|
/// Ephemeral AI + Google Places enrichment agent.
///
/// Combines Google Places API (New) structured lookups (direct Place Details when
/// `google_place_id` is known, or `places:searchText` with `locationBias`) with a
/// pluggable web-grounded LLM provider (`gemini` + Google Search Grounding default,
/// `openai` Responses API + web_search_preview, or `anthropic` Messages + web_search).
///
/// All methods are guarded by `require_internal_caller(principal)`.
#derive.agent("ephemeral")
pub struct EnricherAgent {
  config : @config.Config[EnricherConfig]
}

///|
fn EnricherAgent::new(config : @config.Config[EnricherConfig]) -> EnricherAgent {
  { config, }
}

///|
/// Safely reveal a configured secret, returning `None` if unset or blank.
/// Never logs or exposes the secret value.
fn read_optional_secret(secret : @config.Secret[String]) -> String? {
  let raw = try secret.get() catch {
    _ => return None
  }
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    None
  } else {
    Some(trimmed)
  }
}

///|
/// Validate `llm_provider` (and Gemini model name) up front so config mistakes return
/// `ApiError::Validation` instead of `ApiError::Upstream`.
fn validate_llm_config(cfg : EnricherConfig) -> Result[(String, String), String] {
  let provider = cfg.llm_provider.trim().to_owned().to_lower()
  let model_raw = cfg.llm_model.trim().to_owned()
  match provider {
    "" | "gemini" => {
      let model = if model_raw.is_empty() {
        "gemini-2.5-flash"
      } else {
        model_raw
      }
      if !@llm.is_safe_model_name(model) {
        return Err("Invalid Gemini model name configured")
      }
      Ok(("gemini", model))
    }
    "openai" => {
      let model = if model_raw.is_empty() { "gpt-4o-mini" } else { model_raw }
      Ok(("openai", model))
    }
    "anthropic" => {
      let model = if model_raw.is_empty() {
        "claude-sonnet-4-5"
      } else {
        model_raw
      }
      Ok(("anthropic", model))
    }
    other =>
      Err(
        "Unsupported llm_provider '\{other}'. Expected 'gemini', 'openai', or 'anthropic'.",
      )
  }
}

///|
/// Infer a catalog `PlaceCategory` from Google Places types when LLM did not specify one.
fn infer_category_from_google(gp : @llm.GooglePlaceCandidate) -> PlaceCategory {
  PlaceCategory::from_wire(@llm.infer_category_wire_from_google(gp)).unwrap_or(
    Other,
  )
}

///|
fn diff_str_field(current : String?, proposed : String?) -> StringPatch {
  match proposed {
    Some(val) => {
      let clean = val.trim().to_owned()
      if clean.is_empty() {
        Keep
      } else if current is Some(cur) && cur.trim().to_owned() == clean {
        Keep
      } else {
        Set(clean)
      }
    }
    None => Keep
  }
}

///|
fn wrapped_lng_delta(lng1 : Double, lng2 : Double) -> Double {
  let d = (lng1 - lng2).abs()
  if d > 180.0 { 360.0 - d } else { d }
}

///|
fn coords_close(a : GeoPoint, b : GeoPoint) -> Bool {
  let dlat = (a.lat - b.lat).abs()
  let dlng = wrapped_lng_delta(a.lng, b.lng)
  dlat < 0.0001 && dlng < 0.0001
}

///|
/// Reject matches that are implausibly far (> ~25 km) from an existing venue's
/// known WGS84 location, properly wrapping across the ±180° antimeridian and
/// accounting for latitude convergence.
fn coords_plausibly_near(existing : GeoPoint, lat : Double, lng : Double) -> Bool {
  let dlat_km = (existing.lat - lat).abs() * 111.32
  // Conservative latitude scale using cos approximation (clamped >= 0.15 near poles)
  let abs_lat = existing.lat.abs()
  let cos_approx = if abs_lat >= 82.0 {
    0.15
  } else {
    let rad = abs_lat * 0.017453292519943295
    // Taylor 1 - x^2/2 + x^4/24 is accurate within 0.001 for [0, 82 deg]
    let x2 = rad * rad
    let c = 1.0 - x2 / 2.0 + x2 * x2 / 24.0
    if c < 0.15 { 0.15 } else { c }
  }
  let dlng_km = wrapped_lng_delta(existing.lng, lng) * 111.32 * cos_approx
  dlat_km * dlat_km + dlng_km * dlng_km <= 625.0 // 25 km radius
}

///|
fn proposal_has_changes(
  patch : PlacePatch,
  gp_id : String?,
  gp_maps : String?,
  gp_pt : String?,
  gp_types : Array[String],
) -> Bool {
  patch.name is Some(_) ||
  patch.category is Some(_) ||
  patch.status is Some(_) ||
  !(patch.city is Keep) ||
  !(patch.country is Keep) ||
  !(patch.address is Keep) ||
  !(patch.location is Keep) ||
  !(patch.website is Keep) ||
  !(patch.business_status is Keep) ||
  patch.flags is Some(_) ||
  !(patch.notes is Keep) ||
  gp_id is Some(_) ||
  gp_maps is Some(_) ||
  gp_pt is Some(_) ||
  !gp_types.is_empty()
}

///|
/// Enrich an existing venue using Google Places + configured web-grounded LLM,
/// returning a reviewable `EnrichmentProposal` containing only changed fields.
pub async fn EnricherAgent::enrich_existing(
  self : Self,
  place : Place,
  principal : @common.Principal,
) -> Result[EnrichmentProposal, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let cfg = self.config.value
  let gp_key = read_optional_secret(cfg.google_places_api_key)
  let llm_key = read_optional_secret(cfg.llm_api_key)
  let any_provider_configured = gp_key is Some(_) || llm_key is Some(_)

  let mut gp_cand : @llm.GooglePlaceCandidate? = None
  let sources : Array[String] = []
  let warnings : Array[String] = []
  let mut config_error : String? = None

  if gp_key is Some(k) {
    let mut used_text_search = false
    let mut gp_result : Result[@llm.GooglePlaceCandidate?, String] = Ok(None)
    let build_text_query = fn() -> String {
      let query_parts : Array[String] = [place.name]
      if place.city is Some(c) && !c.trim().is_empty() {
        query_parts.push(c.trim().to_owned())
      }
      if place.country is Some(co) && !co.trim().is_empty() {
        query_parts.push(co.trim().to_owned())
      }
      query_parts.join(", ")
    }
    let bias_lat_lng = place.location.map(fn(loc) { (loc.lat, loc.lng) })
    match place.google_place_id {
      Some(gid) if @domain.is_safe_google_place_id(gid.trim().to_owned()) => {
        gp_result = @transport.fetch_google_place_details(
          k,
          gid.trim().to_owned(),
        )
        // Fallback to biased text search if Google rotated/retired the historical Place ID (404)
        if gp_result is Ok(None) {
          used_text_search = true
          warnings.push(
            "Stored Google Place ID returned 404; fell back to text search",
          )
          gp_result = @transport.search_google_place(
            k,
            build_text_query(),
            bias_lat_lng~,
          )
        }
      }
      _ => {
        used_text_search = true
        gp_result = @transport.search_google_place(
          k,
          build_text_query(),
          bias_lat_lng~,
        )
      }
    }
    match gp_result {
      Ok(Some(cand)) => {
        let accept_cand = if used_text_search {
          match (place.location, cand.location_lat, cand.location_lng) {
            (Some(cur), Some(la), Some(lo)) =>
              coords_plausibly_near(cur, la, lo)
            _ => true
          }
        } else {
          true
        }
        if accept_cand {
          gp_cand = Some(cand)
          if cand.google_maps_uri is Some(u) && !sources.contains(u) {
            sources.push(u)
          }
        } else {
          warnings.push(
            "Google Places match was >25km from existing coordinates and was ignored",
          )
        }
      }
      Ok(None) => ()
      Err(e) => warnings.push("Google Places: \{e}")
    }
  }

  let mut llm_res : @llm.ParsedEnrichment? = None
  if llm_key is Some(k) {
    match validate_llm_config(cfg) {
      Err(ce) => config_error = Some(ce)
      Ok((provider, model)) => {
        let user_prompt = @llm.build_enrichment_user_prompt(
          {
            name: place.name,
            category_wire: place.category.to_wire(),
            city: place.city,
            country: place.country,
            address: place.address,
            website: place.website,
            existing_notes: place.notes,
          },
          gp_cand,
        )
        match
          @transport.call_configured_llm(
            provider,
            model,
            k,
            @llm.ENRICH_SYSTEM_PROMPT,
            user_prompt,
          ) {
          Ok(parsed) => {
            llm_res = Some(parsed)
            for s in parsed.sources {
              if !sources.contains(s) {
                sources.push(s)
              }
            }
          }
          Err(e) => warnings.push("LLM: \{e}")
        }
      }
    }
  }

  if gp_cand is None && llm_res is None {
    if !any_provider_configured {
      return Err(
        Validation(
          "No enrichment API keys configured. Set 'llmApiKey' and/or 'googlePlacesApiKey' via `golem secret create`.",
        ),
      )
    }
    if config_error is Some(ce) && warnings.is_empty() {
      return Err(Validation(ce))
    }
    if !warnings.is_empty() {
      return Err(Upstream(warnings.join("; ")))
    }
    return Err(
      NotFound(
        "No matching venue data found from configured enrichment providers",
      ),
    )
  }
  if config_error is Some(ce) {
    warnings.push("LLM config: \{ce}")
  }

  // Merge Google Places (authoritative location/address/status/website) + LLM (notes/category/website fallback)
  let prop_name : String? = match
    (gp_cand.bind(fn(c) { c.name }), llm_res.bind(fn(l) { l.name })) {
    (Some(n), _) if n != place.name => Some(n)
    (None, Some(n)) if n != place.name => Some(n)
    _ => None
  }
  let llm_cat = llm_res.bind(fn(l) { l.category }).bind(PlaceCategory::from_wire)
  let prop_cat : PlaceCategory? = match llm_cat {
    Some(c) if c != place.category => Some(c)
    Some(_) => None
    None =>
      match gp_cand {
        Some(gp) if place.category == Other => {
          let inferred = infer_category_from_google(gp)
          if inferred != Other { Some(inferred) } else { None }
        }
        _ => None
      }
  }
  let prop_city = match
    (gp_cand.bind(fn(c) { c.city }), llm_res.bind(fn(l) { l.city })) {
    (Some(c), _) => Some(c)
    (None, Some(c)) => Some(c)
    (None, None) => None
  }
  let prop_country = match
    (gp_cand.bind(fn(c) { c.country }), llm_res.bind(fn(l) { l.country })) {
    (Some(c), _) => Some(c)
    (None, Some(c)) => Some(c)
    (None, None) => None
  }
  let prop_address = match
    (gp_cand.bind(fn(c) { c.address }), llm_res.bind(fn(l) { l.address })) {
    (Some(a), _) => Some(a)
    (None, Some(a)) => Some(a)
    (None, None) => None
  }
  let prop_website = match
    (gp_cand.bind(fn(c) { c.website }), llm_res.bind(fn(l) { l.website })) {
    (Some(w), _) => Some(w)
    (None, Some(w)) => Some(w)
    (None, None) => None
  }
  let prop_status = match
    (
      gp_cand.bind(fn(c) { c.business_status }),
      llm_res.bind(fn(l) { l.business_status }),
    ) {
    (Some(s), _) => Some(s)
    (None, Some(s)) => Some(s)
    (None, None) => None
  }
  let prop_location : GeoPointPatch = match
    (
      gp_cand.bind(fn(c) {
        match (c.location_lat, c.location_lng) {
          (Some(la), Some(lo)) => Some(GeoPoint::{ lat: la, lng: lo })
          _ => None
        }
      }),
      llm_res.bind(fn(l) {
        match (l.lat, l.lng) {
          (Some(la), Some(lo)) => Some(GeoPoint::{ lat: la, lng: lo })
          _ => None
        }
      }),
    ) {
    (Some(pt), _) =>
      match place.location {
        Some(cur) if coords_close(cur, pt) => Keep
        _ => Set(pt)
      }
    (None, Some(pt)) =>
      match place.location {
        Some(cur) if coords_close(cur, pt) => Keep
        Some(cur) if !coords_plausibly_near(cur, pt.lat, pt.lng) => {
          warnings.push(
            "LLM-proposed coordinates were >25km from existing location and were ignored",
          )
          Keep
        }
        _ => Set(pt)
      }
    (None, None) => Keep
  }
  let prop_notes = llm_res.bind(fn(l) { l.notes })

  let patch : PlacePatch = {
    name: prop_name,
    category: prop_cat,
    status: None,
    city: diff_str_field(place.city, prop_city),
    country: diff_str_field(place.country, prop_country),
    address: diff_str_field(place.address, prop_address),
    location: prop_location,
    website: diff_str_field(place.website, prop_website),
    business_status: diff_str_field(place.business_status, prop_status),
    flags: None,
    notes: diff_str_field(place.notes, prop_notes),
  }
  // Never overwrite google_place_id on a venue whose entity ID is already `google:...`
  let gp_id = if place.id.has_prefix("google:") {
    None
  } else {
    match gp_cand.bind(fn(c) { c.google_place_id }) {
      Some(gid) if place.google_place_id != Some(gid) => Some(gid)
      _ => None
    }
  }
  let gp_maps = match gp_cand.bind(fn(c) { c.google_maps_uri }) {
    Some(uri) if place.google_maps_uri != Some(uri) => Some(uri)
    _ => None
  }
  let gp_pt = match gp_cand.bind(fn(c) { c.primary_type }) {
    Some(pt) if place.google_primary_type != Some(pt) => Some(pt)
    _ => None
  }
  let gp_types : Array[String] = match gp_cand {
    Some(c) if !c.types.is_empty() && c.types != place.google_types => c.types
    _ => []
  }
  let has_changes = proposal_has_changes(patch, gp_id, gp_maps, gp_pt, gp_types)
  let now = now_utc_iso()
  let summary = if !has_changes {
    "Venue details are already up to date (no changes proposed)"
  } else {
    match llm_res {
      Some(l) => l.summary
      None => "Enriched structured details from Google Places"
    }
  }
  Ok({
    job_id: "enrich:\{place.id}:\{now}",
    summary,
    patch,
    google_place_id: gp_id,
    google_maps_uri: gp_maps,
    google_primary_type: gp_pt,
    google_types: gp_types,
    has_changes,
    sources_consulted: sources,
    warnings,
    generated_at: now,
  })
}

///|
/// Resolve a new venue by name (and optional city/country hint) into a pre-filled
/// `QuickAddDraft` for review or one-click creation.
pub async fn EnricherAgent::quick_add_draft(
  self : Self,
  req : QuickAddRequest,
  principal : @common.Principal,
) -> Result[QuickAddDraft, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let query = @domain.trim_truncate(req.query, 200)
  if query.is_empty() {
    return Err(Validation("Venue search query cannot be empty"))
  }
  let cfg = self.config.value
  let gp_key = read_optional_secret(cfg.google_places_api_key)
  let llm_key = read_optional_secret(cfg.llm_api_key)
  let any_provider_configured = gp_key is Some(_) || llm_key is Some(_)

  let mut gp_cand : @llm.GooglePlaceCandidate? = None
  let sources : Array[String] = []
  let warnings : Array[String] = []
  let mut config_error : String? = None

  if gp_key is Some(k) {
    let parts : Array[String] = [query]
    if req.city_hint is Some(c) && !c.trim().is_empty() {
      parts.push(@domain.trim_truncate(c, 100))
    }
    if req.country_hint is Some(co) && !co.trim().is_empty() {
      parts.push(@domain.trim_truncate(co, 100))
    }
    match @transport.search_google_place(k, parts.join(", ")) {
      Ok(Some(cand)) => {
        gp_cand = Some(cand)
        if cand.google_maps_uri is Some(u) && !sources.contains(u) {
          sources.push(u)
        }
      }
      Ok(None) => ()
      Err(e) => warnings.push("Google Places: \{e}")
    }
  }

  let mut llm_res : @llm.ParsedEnrichment? = None
  if llm_key is Some(k) {
    match validate_llm_config(cfg) {
      Err(ce) => config_error = Some(ce)
      Ok((provider, model)) => {
        let user_prompt = @llm.build_quick_add_user_prompt(
          {
            query: req.query,
            city_hint: req.city_hint,
            country_hint: req.country_hint,
          },
          gp_cand,
        )
        match
          @transport.call_configured_llm(
            provider,
            model,
            k,
            @llm.QUICK_ADD_SYSTEM_PROMPT,
            user_prompt,
          ) {
          Ok(parsed) => {
            llm_res = Some(parsed)
            for s in parsed.sources {
              if !sources.contains(s) {
                sources.push(s)
              }
            }
          }
          Err(e) => warnings.push("LLM: \{e}")
        }
      }
    }
  }

  if gp_cand is None && llm_res is None {
    if !any_provider_configured {
      return Err(
        Validation(
          "No enrichment API keys configured. Set 'llmApiKey' and/or 'googlePlacesApiKey' via `golem secret create`.",
        ),
      )
    }
    if config_error is Some(ce) && warnings.is_empty() {
      return Err(Validation(ce))
    }
    if !warnings.is_empty() {
      return Err(Upstream(warnings.join("; ")))
    }
    return Err(NotFound("No matching venue found for '\{query}'"))
  }
  if config_error is Some(ce) {
    warnings.push("LLM config: \{ce}")
  }

  let resolved_name = match
    (gp_cand.bind(fn(c) { c.name }), llm_res.bind(fn(l) { l.name })) {
    (Some(n), _) => n
    (None, Some(n)) => n
    (None, None) => query
  }
  let llm_cat = llm_res.bind(fn(l) { l.category }).bind(PlaceCategory::from_wire)
  let resolved_category = match llm_cat {
    Some(c) => c
    None =>
      match gp_cand {
        Some(gp) => infer_category_from_google(gp)
        None => PubBar
      }
  }
  let resolved_city = match
    (
      gp_cand.bind(fn(c) { c.city }),
      llm_res.bind(fn(l) { l.city }),
      req.city_hint,
    ) {
    (Some(c), _, _) => Some(c)
    (None, Some(c), _) => Some(c)
    (None, None, Some(c)) if !c.trim().is_empty() =>
      Some(@domain.trim_truncate(c, 100))
    _ => None
  }
  let resolved_country = match
    (
      gp_cand.bind(fn(c) { c.country }),
      llm_res.bind(fn(l) { l.country }),
      req.country_hint,
    ) {
    (Some(c), _, _) => Some(c)
    (None, Some(c), _) => Some(c)
    (None, None, Some(c)) if !c.trim().is_empty() =>
      Some(@domain.trim_truncate(c, 100))
    _ => None
  }
  let resolved_address = match
    (gp_cand.bind(fn(c) { c.address }), llm_res.bind(fn(l) { l.address })) {
    (Some(a), _) => Some(a)
    (None, Some(a)) => Some(a)
    (None, None) => None
  }
  let resolved_website = match
    (gp_cand.bind(fn(c) { c.website }), llm_res.bind(fn(l) { l.website })) {
    (Some(w), _) => Some(w)
    (None, Some(w)) => Some(w)
    (None, None) => None
  }
  let resolved_location : GeoPoint? = match
    (
      gp_cand.bind(fn(c) {
        match (c.location_lat, c.location_lng) {
          (Some(la), Some(lo)) => Some(GeoPoint::{ lat: la, lng: lo })
          _ => None
        }
      }),
      llm_res.bind(fn(l) {
        match (l.lat, l.lng) {
          (Some(la), Some(lo)) => Some(GeoPoint::{ lat: la, lng: lo })
          _ => None
        }
      }),
    ) {
    (Some(pt), _) => Some(pt)
    (None, Some(pt)) => Some(pt)
    (None, None) => None
  }
  let resolved_bs = match
    (
      gp_cand.bind(fn(c) { c.business_status }),
      llm_res.bind(fn(l) { l.business_status }),
    ) {
    (Some(s), _) => Some(s)
    (None, Some(s)) => Some(s)
    (None, None) => Some("OPERATIONAL")
  }
  let confidence = match (gp_cand, llm_res) {
    (Some(_), Some(_)) => "high"
    (Some(_), None) | (None, Some(_)) => "medium"
    (None, None) => "low"
  }
  let summary = match llm_res {
    Some(l) => l.summary
    None => "Resolved venue details from Google Places"
  }
  Ok({
    input: {
      name: resolved_name,
      category: resolved_category,
      city: resolved_city,
      country: resolved_country,
      address: resolved_address,
      location: resolved_location,
      website: resolved_website,
      notes: llm_res.bind(fn(l) { l.notes }),
    },
    google_place_id: gp_cand.bind(fn(c) { c.google_place_id }),
    google_maps_uri: gp_cand.bind(fn(c) { c.google_maps_uri }),
    google_primary_type: gp_cand.bind(fn(c) { c.primary_type }),
    google_types: gp_cand.map(fn(c) { c.types }).unwrap_or([]),
    business_status: resolved_bs,
    summary,
    sources_consulted: sources,
    warnings,
    confidence,
  })
}
