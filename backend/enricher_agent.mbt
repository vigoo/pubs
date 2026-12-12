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
  (a.lat - b.lat).abs() < 0.0001 && wrapped_lng_delta(a.lng, b.lng) < 0.0001
}

///|
/// Reject matches that are implausibly far (> ~25 km) from an existing venue's
/// known WGS84 location, properly wrapping across the ±180° antimeridian and
/// accounting for latitude convergence.
fn coords_plausibly_near(existing : GeoPoint, lat : Double, lng : Double) -> Bool {
  let dlat_km = (existing.lat - lat).abs() * 111.32
  let abs_lat = existing.lat.abs()
  let cos_approx = if abs_lat >= 82.0 {
    0.15
  } else {
    let rad = abs_lat * 0.017453292519943295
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
fn candidate_point(gp : @llm.GooglePlaceCandidate?) -> GeoPoint? {
  gp.bind(fn(c) {
    match (c.location_lat, c.location_lng) {
      (Some(lat), Some(lng)) => Some(GeoPoint::{ lat, lng })
      _ => None
    }
  })
}

///|
fn llm_point(llm : @llm.ParsedEnrichment?) -> GeoPoint? {
  llm.bind(fn(l) {
    match (l.lat, l.lng) {
      (Some(lat), Some(lng)) => Some(GeoPoint::{ lat, lng })
      _ => None
    }
  })
}

///|
priv struct VenueResearchResult {
  gp_cand : @llm.GooglePlaceCandidate?
  llm_res : @llm.ParsedEnrichment?
  sources : Array[String]
  warnings : Array[String]
}

///|
/// Shared Google Places + web-grounded LLM research pipeline used by both
/// `enrich_existing` and `quick_add_draft`.
async fn research_venue(
  cfg : EnricherConfig,
  google_place_id : String?,
  text_query : String,
  existing_location : GeoPoint?,
  system_prompt : String,
  build_user_prompt : (@llm.GooglePlaceCandidate?) -> String,
  not_found_msg : String,
) -> Result[VenueResearchResult, ApiError] {
  let gp_key = read_optional_secret(cfg.google_places_api_key)
  let llm_key = read_optional_secret(cfg.llm_api_key)
  let any_provider_configured = gp_key is Some(_) || llm_key is Some(_)

  let mut gp_cand : @llm.GooglePlaceCandidate? = None
  let sources : Array[String] = []
  let warnings : Array[String] = []
  let mut config_error : String? = None

  if gp_key is Some(k) {
    let bias_lat_lng = existing_location.map(fn(loc) { (loc.lat, loc.lng) })
    let mut used_text_search = false
    let mut gp_result : Result[@llm.GooglePlaceCandidate?, String] = Ok(None)
    match google_place_id {
      Some(gid) if @domain.is_safe_google_place_id(gid.trim().to_owned()) => {
        gp_result = @transport.fetch_google_place_details(
          k,
          gid.trim().to_owned(),
        )
        if gp_result is Ok(None) {
          used_text_search = true
          warnings.push(
            "Stored Google Place ID returned 404; fell back to text search",
          )
          gp_result = @transport.search_google_place(k, text_query, bias_lat_lng~)
        }
      }
      _ => {
        used_text_search = true
        gp_result = @transport.search_google_place(k, text_query, bias_lat_lng~)
      }
    }
    match gp_result {
      Ok(Some(cand)) => {
        let accept_cand = if used_text_search {
          match (existing_location, cand.location_lat, cand.location_lng) {
            (Some(cur), Some(la), Some(lo)) => coords_plausibly_near(cur, la, lo)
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
        let user_prompt = build_user_prompt(gp_cand)
        match
          @transport.call_configured_llm(
            provider,
            model,
            k,
            system_prompt,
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
    return Err(NotFound(not_found_msg))
  }
  if config_error is Some(ce) {
    warnings.push("LLM config: \{ce}")
  }
  Ok({ gp_cand, llm_res, sources, warnings })
}

///|
fn build_location_query(
  primary : String,
  city : String?,
  country : String?,
) -> String {
  let parts : Array[String] = [primary]
  if city is Some(c) && !c.trim().is_empty() {
    parts.push(@domain.trim_truncate(c, 100))
  }
  if country is Some(co) && !co.trim().is_empty() {
    parts.push(@domain.trim_truncate(co, 100))
  }
  parts.join(", ")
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
  let res = match
    research_venue(
      self.config.value,
      place.google_place_id,
      build_location_query(place.name, place.city, place.country),
      place.location,
      @llm.ENRICH_SYSTEM_PROMPT,
      fn(gp) {
        @llm.build_enrichment_user_prompt(
          {
            name: place.name,
            category_wire: place.category.to_wire(),
            city: place.city,
            country: place.country,
            address: place.address,
            website: place.website,
            existing_notes: place.notes,
          },
          gp,
        )
      },
      "No matching venue data found from configured enrichment providers",
    ) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  let gp_cand = res.gp_cand
  let llm_res = res.llm_res
  let warnings = res.warnings

  // Merge Google Places (authoritative location/address/status/website) + LLM (notes/category/website fallback)
  let prop_name = match
    first_some(gp_cand.bind(fn(c) { c.name }), llm_res.bind(fn(l) { l.name })) {
    Some(n) if n != place.name => Some(n)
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
  let prop_location : GeoPointPatch = match
    (candidate_point(gp_cand), llm_point(llm_res)) {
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

  let patch : PlacePatch = {
    name: prop_name,
    category: prop_cat,
    status: None,
    city: diff_str_field(
      place.city,
      first_some(gp_cand.bind(fn(c) { c.city }), llm_res.bind(fn(l) { l.city })),
    ),
    country: diff_str_field(
      place.country,
      first_some(
        gp_cand.bind(fn(c) { c.country }),
        llm_res.bind(fn(l) { l.country }),
      ),
    ),
    address: diff_str_field(
      place.address,
      first_some(
        gp_cand.bind(fn(c) { c.address }),
        llm_res.bind(fn(l) { l.address }),
      ),
    ),
    location: prop_location,
    website: diff_str_field(
      place.website,
      first_some(
        gp_cand.bind(fn(c) { c.website }),
        llm_res.bind(fn(l) { l.website }),
      ),
    ),
    business_status: diff_str_field(
      place.business_status,
      first_some(
        gp_cand.bind(fn(c) { c.business_status }),
        llm_res.bind(fn(l) { l.business_status }),
      ),
    ),
    flags: None,
    notes: diff_str_field(place.notes, llm_res.bind(fn(l) { l.notes })),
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
    sources_consulted: res.sources,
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
  let res = match
    research_venue(
      self.config.value,
      None,
      build_location_query(query, req.city_hint, req.country_hint),
      None,
      @llm.QUICK_ADD_SYSTEM_PROMPT,
      fn(gp) {
        @llm.build_quick_add_user_prompt(
          {
            query: req.query,
            city_hint: req.city_hint,
            country_hint: req.country_hint,
          },
          gp,
        )
      },
      "No matching venue found for '\{query}'",
    ) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  let gp_cand = res.gp_cand
  let llm_res = res.llm_res

  let resolved_name = first_some(
    gp_cand.bind(fn(c) { c.name }),
    llm_res.bind(fn(l) { l.name }),
  ).unwrap_or(query)
  let resolved_category = match
    llm_res.bind(fn(l) { l.category }).bind(PlaceCategory::from_wire) {
    Some(c) => c
    None =>
      match gp_cand {
        Some(gp) => infer_category_from_google(gp)
        None => PubBar
      }
  }
  let city_hint_clean = req.city_hint.bind(fn(c) {
    let t = @domain.trim_truncate(c, 100)
    if t.is_empty() { None } else { Some(t) }
  })
  let country_hint_clean = req.country_hint.bind(fn(c) {
    let t = @domain.trim_truncate(c, 100)
    if t.is_empty() { None } else { Some(t) }
  })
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
      city: first_some(
        first_some(
          gp_cand.bind(fn(c) { c.city }),
          llm_res.bind(fn(l) { l.city }),
        ),
        city_hint_clean,
      ),
      country: first_some(
        first_some(
          gp_cand.bind(fn(c) { c.country }),
          llm_res.bind(fn(l) { l.country }),
        ),
        country_hint_clean,
      ),
      address: first_some(
        gp_cand.bind(fn(c) { c.address }),
        llm_res.bind(fn(l) { l.address }),
      ),
      location: first_some(candidate_point(gp_cand), llm_point(llm_res)),
      website: first_some(
        gp_cand.bind(fn(c) { c.website }),
        llm_res.bind(fn(l) { l.website }),
      ),
      notes: llm_res.bind(fn(l) { l.notes }),
    },
    google_place_id: gp_cand.bind(fn(c) { c.google_place_id }),
    google_maps_uri: gp_cand.bind(fn(c) { c.google_maps_uri }),
    google_primary_type: gp_cand.bind(fn(c) { c.primary_type }),
    google_types: gp_cand.map(fn(c) { c.types }).unwrap_or([]),
    business_status: first_some(
      first_some(
        gp_cand.bind(fn(c) { c.business_status }),
        llm_res.bind(fn(l) { l.business_status }),
      ),
      Some("OPERATIONAL"),
    ),
    summary,
    sources_consulted: res.sources,
    warnings: res.warnings,
    confidence,
  })
}
