///|
/// Pure target-independent parsers for Google Places API (New) and LLM providers
/// (Gemini with Google Search Grounding, OpenAI Responses/Chat, Anthropic Messages).

///|
#derive(Debug, Eq)
pub(all) struct GooglePlaceCandidate {
  google_place_id : String?
  name : String?
  city : String?
  country : String?
  address : String?
  location_lat : Double?
  location_lng : Double?
  website : String?
  google_maps_uri : String?
  primary_type : String?
  types : Array[String]
  business_status : String?
}

///|
#derive(Debug, Eq)
pub(all) struct ParsedEnrichment {
  name : String?
  category : String?
  city : String?
  country : String?
  address : String?
  website : String?
  business_status : String?
  notes : String?
  lat : Double?
  lng : Double?
  summary : String
  sources : Array[String]
}

///|
pub fn GooglePlaceCandidate::is_empty(self : GooglePlaceCandidate) -> Bool {
  self.google_place_id is None &&
  self.name is None &&
  self.city is None &&
  self.country is None &&
  self.address is None &&
  self.location_lat is None &&
  self.location_lng is None &&
  self.website is None &&
  self.google_maps_uri is None &&
  self.primary_type is None &&
  self.types.is_empty() &&
  self.business_status is None
}

///|
/// Normalize and strictly allowlist Google-style `business_status` values.
pub fn normalize_business_status(raw : String) -> String? {
  let norm = raw.trim()
    .to_owned()
    .to_upper()
    .replace_all(old=" ", new="_")
    .replace_all(old="-", new="_")
  match norm {
    "OPERATIONAL" | "OPEN" | "ACTIVE" => Some("OPERATIONAL")
    "CLOSED_TEMPORARILY" | "TEMPORARILY_CLOSED" => Some("CLOSED_TEMPORARILY")
    "CLOSED_PERMANENTLY" | "PERMANENTLY_CLOSED" | "CLOSED" =>
      Some("CLOSED_PERMANENTLY")
    _ => None
  }
}

///|
/// Scan a single balanced `{ ... }` span starting at `start_idx` in `chars`,
/// returning `(slice, next_index_after_closing_brace)` or `None`.
fn scan_balanced_braces(chars : Array[Char], start_idx : Int) -> (String, Int)? {
  let n = chars.length()
  if start_idx < 0 || start_idx >= n || chars[start_idx] != '{' {
    return None
  }
  let mut depth = 0
  let mut in_string = false
  let mut escaped = false
  for i = start_idx; i < n; i = i + 1 {
    let ch = chars[i]
    if in_string {
      if escaped {
        escaped = false
      } else if ch == '\\' {
        escaped = true
      } else if ch == '"' {
        in_string = false
      }
    } else if ch == '"' {
      in_string = true
    } else if ch == '{' {
      depth += 1
    } else if ch == '}' {
      depth -= 1
      if depth == 0 {
        let sb = StringBuilder()
        for j = start_idx; j <= i; j = j + 1 {
          sb.write_char(chars[j])
        }
        return Some((sb.to_string(), i + 1))
      }
    }
  }
  None
}

///|
fn is_enrichment_object(m : Map[String, Json]) -> Bool {
  m.contains("summary") ||
  m.contains("name") ||
  m.contains("notes") ||
  m.contains("website") ||
  m.contains("category") ||
  m.contains("address") ||
  m.contains("city") ||
  m.contains("country") ||
  m.contains("business_status")
}

///|
/// Extract the best valid JSON object `{ ... }` from raw LLM output in bounded time.
/// Prefers the last object containing expected enrichment keys, then the last non-empty
/// JSON object, and finally `{}` — so trailing `{}` in prose never clobbers the payload
/// and pathological unbalanced `{` input cannot cause O(N^2) blowup.
pub fn extract_json_object(raw : String) -> String? {
  let chars = raw.to_array()
  let n = chars.length()
  let mut last_close = -1
  for idx = n - 1; idx >= 0; idx = idx - 1 {
    if chars[idx] == '}' {
      last_close = idx
      break
    }
  }
  if last_close < 0 {
    return None
  }
  let mut best_enrichment : String? = None
  let mut best_non_empty : String? = None
  let mut best_any : String? = None
  let mut attempts = 0
  let mut i = 0
  while i < last_close && attempts < 64 {
    if chars[i] == '{' {
      attempts += 1
      match scan_balanced_braces(chars, i) {
        Some((candidate, next_idx)) =>
          match (try Some(@json.parse(candidate)) catch { _ => None }) {
            Some(Object(m)) => {
              best_any = Some(candidate)
              if !m.is_empty() {
                best_non_empty = Some(candidate)
                if is_enrichment_object(m) {
                  best_enrichment = Some(candidate)
                }
              }
              i = next_idx
              continue
            }
            _ => ()
          }
        None => ()
      }
    }
    i += 1
  }
  match (best_enrichment, best_non_empty, best_any) {
    (Some(s), _, _) => Some(s)
    (None, Some(s), _) => Some(s)
    (None, None, Some(s)) => Some(s)
    (None, None, None) => None
  }
}

///|
fn json_obj_str(obj : Map[String, Json], key : String) -> String? {
  match obj.get(key) {
    Some(String(s)) => {
      let t = s.trim().to_owned()
      if t.is_empty() { None } else { Some(t) }
    }
    _ => None
  }
}

///|
fn json_obj_num(obj : Map[String, Json], key : String) -> Double? {
  match obj.get(key) {
    Some(Number(n, ..)) => finite_double_opt(Some(n))
    _ => None
  }
}

///|
fn json_obj_str_array(obj : Map[String, Json], key : String) -> Array[String] {
  let out : Array[String] = []
  match obj.get(key) {
    Some(Array(items)) =>
      for item in items {
        if item is String(s) {
          let t = s.trim().to_owned()
          if !t.is_empty() && !out.contains(t) {
            out.push(t)
          }
        }
      }
    _ => ()
  }
  out
}

///|
/// Parse a structured JSON enrichment payload emitted by any LLM provider.
pub fn parse_llm_enrichment_json(
  raw_text : String,
  extra_sources~ : Array[String] = [],
) -> Result[ParsedEnrichment, String] {
  let json_slice = match extract_json_object(raw_text) {
    Some(s) => s
    None => return Err("LLM response did not contain a valid JSON object")
  }
  let parsed = @json.parse(json_slice) catch {
    e => return Err("Failed to parse LLM JSON: \{repr(e)}")
  }
  let obj = match parsed {
    Object(m) => m
    _ => return Err("Expected top-level JSON object from LLM")
  }
  let website = match json_obj_str(obj, "website") {
    Some(w) => safe_http_url(w)
    None => None
  }
  let (lat, lng) = match (json_obj_num(obj, "lat"), json_obj_num(obj, "lng")) {
    (Some(la), Some(lo)) if is_valid_coords(la, lo) => (Some(la), Some(lo))
    _ => (None, None)
  }
  let sources : Array[String] = []
  for u in extra_sources {
    if safe_http_url(u) is Some(clean) && !sources.contains(clean) {
      sources.push(clean)
    }
  }
  for u in json_obj_str_array(obj, "sources") {
    if safe_http_url(u) is Some(clean) && !sources.contains(clean) {
      sources.push(clean)
    }
  }
  let summary = json_obj_str(obj, "summary").unwrap_or(
    "AI enrichment proposal generated",
  )
  let business_status = match json_obj_str(obj, "business_status") {
    Some(bs) => normalize_business_status(bs)
    None => None
  }
  Ok({
    name: json_obj_str(obj, "name"),
    category: json_obj_str(obj, "category"),
    city: json_obj_str(obj, "city"),
    country: json_obj_str(obj, "country"),
    address: json_obj_str(obj, "address"),
    website,
    business_status,
    notes: json_obj_str(obj, "notes"),
    lat,
    lng,
    summary,
    sources,
  })
}

///|
fn non_empty_trimmed_opt(opt : String?) -> String? {
  match opt {
    Some(s) => {
      let t = s.trim().to_owned()
      if t.is_empty() { None } else { Some(t) }
    }
    None => None
  }
}

///|
/// Extract assistant text (skipping Gemini 2.5 `thought: true` parts) and sanitized
/// grounding citations from an OpenAPI-decoded `@geminiModel.GenerateContentResponse`.
pub fn extract_gemini_response(
  resp : @geminiModel.GenerateContentResponse,
) -> Result[(String, Array[String]), String] {
  if resp.error is Some(err_obj) {
    return Err(non_empty_trimmed_opt(err_obj.message).unwrap_or("Gemini API error"))
  }
  let candidates = resp.candidates.unwrap_or([])
  if candidates.is_empty() {
    return Err("Gemini response contained no candidates")
  }
  let first = candidates[0]
  let parts_text : Array[String] = []
  if first.content is Some(content) {
    for part in content.parts.unwrap_or([]) {
      // Skip Gemini 2.5 thinking/reasoning parts
      if part.thought == Some(true) {
        continue
      }
      if non_empty_trimmed_opt(part.text) is Some(t) {
        parts_text.push(t)
      }
    }
  }
  let citations : Array[String] = []
  if first.grounding_metadata is Some(gm) {
    for chunk in gm.grounding_chunks.unwrap_or([]) {
      if chunk.web is Some(web) && non_empty_trimmed_opt(web.uri) is Some(uri) {
        if safe_http_url(uri) is Some(clean) && !citations.contains(clean) {
          citations.push(clean)
        }
      }
    }
  }
  let text = parts_text.join("\n").trim().to_owned()
  if text.is_empty() {
    return Err("Gemini candidate contained empty text")
  }
  Ok((text, citations))
}

///|
/// Extract assistant text (filtering to `message` / `output_text` items) and sanitized
/// citation annotations from an OpenAPI-decoded `@openaiModel.ResponseObject`.
pub fn extract_openai_response(
  resp : @openaiModel.ResponseObject,
) -> Result[(String, Array[String]), String] {
  if resp.error is Some(err_obj) {
    return Err(non_empty_trimmed_opt(err_obj.message).unwrap_or("OpenAI API error"))
  }
  let citations : Array[String] = []
  let text_parts : Array[String] = []
  for out_item in resp.output.unwrap_or([]) {
    match out_item.type_ {
      Some(ty) if ty != "message" => continue
      _ => ()
    }
    for part in out_item.content.unwrap_or([]) {
      match part.type_ {
        Some(pty) if pty != "output_text" => continue
        _ => ()
      }
      if non_empty_trimmed_opt(part.text) is Some(t) {
        text_parts.push(t)
      }
      for ann in part.annotations.unwrap_or([]) {
        if non_empty_trimmed_opt(ann.url) is Some(u) {
          if safe_http_url(u) is Some(clean) && !citations.contains(clean) {
            citations.push(clean)
          }
        }
      }
    }
  }
  let mut text = text_parts.join("\n").trim().to_owned()
  if text.is_empty() {
    if non_empty_trimmed_opt(resp.output_text) is Some(ot) {
      text = ot
    }
  }
  if text.is_empty() {
    return Err("OpenAI response contained no assistant text")
  }
  Ok((text, citations))
}

///|
/// Extract assistant text and sanitized web citations from an OpenAPI-decoded
/// `@anthropicModel.MessageResponse`, safely ignoring non-array `web_search_tool_result`
/// error objects (`{"type": "web_search_tool_result_error", ...}`).
pub fn extract_anthropic_response(
  resp : @anthropicModel.MessageResponse,
) -> Result[(String, Array[String]), String] {
  if resp.error is Some(err_obj) {
    return Err(
      non_empty_trimmed_opt(err_obj.message).unwrap_or("Anthropic API error"),
    )
  }
  let text_parts : Array[String] = []
  let citations : Array[String] = []
  for block in resp.content.unwrap_or([]) {
    match block.type_ {
      Some("text") => {
        if non_empty_trimmed_opt(block.text) is Some(t) {
          text_parts.push(t)
        }
        for cit in block.citations.unwrap_or([]) {
          if non_empty_trimmed_opt(cit.url) is Some(u) {
            if safe_http_url(u) is Some(clean) && !citations.contains(clean) {
              citations.push(clean)
            }
          }
        }
      }
      Some("web_search_tool_result") =>
        // `content` is an array of search result objects on success, or an error object on tool error
        if block.content is Some(Array(results)) {
          for r in results {
            if r is Object(rm) && json_obj_str(rm, "url") is Some(u) {
              if safe_http_url(u) is Some(clean) && !citations.contains(clean) {
                citations.push(clean)
              }
            }
          }
        }
      _ => ()
    }
  }
  let text = text_parts.join("\n").trim().to_owned()
  if text.is_empty() {
    return Err("Anthropic response contained no text blocks")
  }
  Ok((text, citations))
}

///|
/// Convert an OpenAPI-decoded `@gpModel.Place` into our normalized `GooglePlaceCandidate`,
/// validating `google_place_id` (`is_safe_google_place_id`), normalizing `types`
/// (`normalize_google_types`), sanitizing URLs/business_status, and resolving `city`
/// by explicit component priority (`locality` > `postal_town` > `sublocality_level_1`
/// > `administrative_area_level_2`) independent of array order.
pub fn google_place_model_to_candidate(
  p : @gpModel.Place,
) -> GooglePlaceCandidate {
  let name = match p.display_name {
    Some(dn) => non_empty_trimmed_opt(dn.text)
    None => None
  }
  let (lat, lng) = match p.location {
    Some(loc) =>
      match (loc.latitude, loc.longitude) {
        (Some(la), Some(lo)) if is_valid_coords(la, lo) => (Some(la), Some(lo))
        _ => (None, None)
      }
    None => (None, None)
  }
  let mut locality : String? = None
  let mut postal_town : String? = None
  let mut sublocality : String? = None
  let mut admin2 : String? = None
  let mut country : String? = None
  for comp in p.address_components.unwrap_or([]) {
    let ctypes = comp.types.unwrap_or([])
    let long_text = non_empty_trimmed_opt(comp.long_text)
    if locality is None && ctypes.contains("locality") {
      locality = long_text
    }
    if postal_town is None && ctypes.contains("postal_town") {
      postal_town = long_text
    }
    if sublocality is None && ctypes.contains("sublocality_level_1") {
      sublocality = long_text
    }
    if admin2 is None && ctypes.contains("administrative_area_level_2") {
      admin2 = long_text
    }
    if country is None && ctypes.contains("country") {
      country = long_text
    }
  }
  let city = match (locality, postal_town, sublocality, admin2) {
    (Some(c), _, _, _) => Some(c)
    (None, Some(c), _, _) => Some(c)
    (None, None, Some(c), _) => Some(c)
    (None, None, None, Some(c)) => Some(c)
    (None, None, None, None) => None
  }
  let website = match non_empty_trimmed_opt(p.website_uri) {
    Some(w) => safe_http_url(w)
    None => None
  }
  let google_maps_uri = match non_empty_trimmed_opt(p.google_maps_uri) {
    Some(u) => safe_http_url(u)
    None => None
  }
  let business_status = match non_empty_trimmed_opt(p.business_status) {
    Some(bs) => normalize_business_status(bs)
    None => None
  }
  let clean_gp_id = match non_empty_trimmed_opt(p.id) {
    Some(gid) if is_safe_google_place_id(gid) => Some(gid)
    _ => None
  }
  {
    google_place_id: clean_gp_id,
    name,
    city,
    country,
    address: non_empty_trimmed_opt(p.formatted_address),
    location_lat: lat,
    location_lng: lng,
    website,
    google_maps_uri,
    primary_type: non_empty_trimmed_opt(p.primary_type),
    types: normalize_google_types(p.types.unwrap_or([])),
    business_status,
  }
}
