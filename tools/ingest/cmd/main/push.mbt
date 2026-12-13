///|
fn map_category_input(raw : String) -> @pubs_model.InputPlaceCategory {
  match raw.trim().to_owned().to_lower() {
    "craft_beer" | "craft-beer" | "craftbeer" => CraftBeer
    "rock_club" | "rock-club" | "rockclub" => RockClub
    "pub_bar" | "pub-bar" | "pubbar" => PubBar
    _ => Other
  }
}

///|
fn map_status_input(raw : String) -> @pubs_model.InputPlaceStatus {
  match raw.trim().to_owned().to_lower() {
    "included" => Included
    "ignored" => Ignored
    "deleted" => Deleted
    _ => Inbox
  }
}

///|
fn map_source_input(raw : String) -> @pubs_model.InputPlaceSource {
  match raw.trim().to_owned().to_lower() {
    "timeline" => Timeline
    "untappd" => Untappd
    "exposure" => Exposure
    "agent" => Agent
    _ => Manual
  }
}

///|
fn finite_double_opt(v : Double?) -> Double? {
  match v {
    Some(d) if !d.is_nan() && !d.is_inf() => Some(d)
    _ => None
  }
}

///|
fn safe_nonneg_double(v : Double) -> Double {
  if v.is_nan() || v.is_inf() || v < 0.0 { 0.0 } else { v }
}

///|
fn is_valid_geo(pt : @model.GeoPoint) -> Bool {
  !pt.lat.is_nan() &&
  !pt.lat.is_inf() &&
  !pt.lng.is_nan() &&
  !pt.lng.is_inf() &&
  pt.lat >= -90.0 &&
  pt.lat <= 90.0 &&
  pt.lng >= -180.0 &&
  pt.lng <= 180.0
}

///|
fn normalize_push_ts(raw : String) -> String {
  let t = raw.trim().to_owned()
  let c = t.to_array()
  if c.length() == 19 &&
    c[4] == '-' &&
    c[7] == '-' &&
    c[10] == ' ' &&
    c[13] == ':' &&
    c[16] == ':' {
    let sb = StringBuilder()
    for i = 0; i < 19; i = i + 1 {
      sb.write_char(if i == 10 { 'T' } else { c[i] })
    }
    sb.write_char('Z')
    sb.to_string()
  } else {
    t
  }
}

///|
/// Convert a `PlaceCandidate` from `database.json` into the generated OpenAPI `@pubs_model.InputPlace`.
fn candidate_to_input_place(c : @model.PlaceCandidate) -> @pubs_model.InputPlace {
  let sources : Array[@pubs_model.InputPlaceSource] = c.sources.map(
    map_source_input,
  )
  let location : @pubs_model.InputGeoPoint? = match c.location {
    Some(pt) if is_valid_geo(pt) => Some({ lat: pt.lat, lng: pt.lng })
    _ => None
  }
  let untappd_beers : Array[@pubs_model.InputBeerCheckin] = []
  for b in c.untappd_beers {
    untappd_beers.push({
      checkin_id: b.checkin_id,
      beer_name: b.beer_name,
      brewery_name: b.brewery_name,
      beer_type: b.beer_type,
      abv: finite_double_opt(b.abv),
      rating: finite_double_opt(b.rating),
      serving_type: b.serving_type,
      created_at: normalize_push_ts(b.created_at),
      checkin_url: b.checkin_url,
      photo_url: b.photo_url,
    })
  }
  let exposure_mentions : Array[@pubs_model.InputExposureMention] = []
  for m in c.exposure_mentions {
    exposure_mentions.push({
      id: m.id,
      name: m.name,
      named: m.named,
      category: map_category_input(m.category),
      city: m.city,
      country: m.country,
      story_slug: m.story_slug,
      story_title: m.story_title,
      story_url: m.story_url,
      published: m.published,
      website: m.website,
      excerpt: m.excerpt,
    })
  }
  {
    id: c.id,
    status: map_status_input(c.status),
    name: c.name,
    category: map_category_input(c.category),
    relevance_score: c.relevance_score,
    sources,
    city: c.city,
    country: c.country,
    address: c.address,
    location,
    google_place_id: c.google_place_id,
    google_maps_uri: c.google_maps_uri,
    google_primary_type: c.google_primary_type,
    google_types: c.google_types,
    business_status: c.business_status,
    website: c.website,
    visit_count: c.visit_count,
    first_seen: c.first_seen.map(normalize_push_ts),
    last_seen: c.last_seen.map(normalize_push_ts),
    total_duration_minutes: safe_nonneg_double(c.total_duration_minutes),
    untappd_checkin_count: c.untappd_checkin_count,
    untappd_unique_beers: c.untappd_unique_beers,
    untappd_avg_rating: finite_double_opt(c.untappd_avg_rating),
    untappd_beers,
    exposure_mentions,
    photos: c.photos,
    flags: c.flags,
    notes: c.notes,
    manually_edited: false,
  }
}

///|
fn strip_trailing_slashes(s : String) -> String {
  let mut cur = s.trim().to_owned()
  while cur.has_suffix("/") {
    cur = cur.strip_suffix("/").unwrap().to_owned()
  }
  cur
}

///|
fn is_printable_ascii_header(s : String) -> Bool {
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c < 0x20 || c > 0x7E {
      return false
    }
  }
  true
}

///|
fn is_localhost_url(url : String) -> Bool {
  match @runtime.split_absolute_url(url.trim().to_owned()) {
    Some((scheme, authority, _, _)) if scheme == "http" || scheme == "https" => {
      let auth_lower = authority.to_lower()
      let host = if auth_lower.has_prefix("[") {
        match auth_lower.find("]") {
          Some(end_idx) => auth_lower[0:end_idx + 1].to_owned()
          None => return false
        }
      } else {
        match auth_lower.find(":") {
          Some(colon_idx) => auth_lower[0:colon_idx].to_owned()
          None => auth_lower
        }
      }
      host == "localhost" ||
      host == "127.0.0.1" ||
      host == "[::1]" ||
      (host.has_suffix(".localhost") && host.length() > ".localhost".length())
    }
    _ => false
  }
}

///|
fn truncate_snippet(s : String, max_len : Int) -> String {
  let chars = s.to_array()
  if chars.length() <= max_len {
    return s
  }
  let sb = StringBuilder()
  for i = 0; i < max_len; i = i + 1 {
    sb.write_char(chars[i])
  }
  sb.write_string("...")
  sb.to_string()
}

///|
async fn run_push(m : @argparse.Matches) -> Unit {
  let db_path = get_opt(m, "db", "../../data/database.json")
  let base_url = strip_trailing_slashes(
    get_opt(m, "url", "http://pubs.localhost:9006"),
  )
  let batch_size_raw = parse_non_neg_int_opt(m, "batch-size", 50)
  let batch_size = if batch_size_raw < 1 {
    1
  } else if batch_size_raw > 200 {
    200
  } else {
    batch_size_raw
  }
  let include_other = get_flag(m, "include-other")
  let dry_run = get_flag(m, "dry-run")
  let test_auth_email = get_opt(m, "test-auth-email", "").trim().to_owned()
  let cookie = get_opt(m, "cookie", "").trim().to_owned()

  if !test_auth_email.is_empty() {
    if !is_localhost_url(base_url) {
      println(
        "Error: Refusing to send --test-auth-email (X-Test-Auth) to non-localhost URL '\{base_url}'.",
      )
      @env.exit(2)
    }
    if !is_printable_ascii_header(test_auth_email) {
      println(
        "Error: --test-auth-email must contain only printable ASCII characters.",
      )
      @env.exit(2)
    }
  }
  if !cookie.is_empty() {
    if !cookie.contains("=") || !is_printable_ascii_header(cookie) {
      println(
        "Error: --cookie must be a valid printable ASCII 'name=value' Cookie header.",
      )
      @env.exit(2)
    }
    if base_url.to_lower().has_prefix("http://") &&
      !is_localhost_url(base_url) {
      println(
        "Error: Refusing to send session --cookie over plaintext HTTP to non-localhost URL '\{base_url}'. Use https://.",
      )
      @env.exit(2)
    }
  }

  let raw = @fs.read_text(db_path)
  let j = @json.parse(raw)
  let db : @model.Database = @json.from_json(j)

  let to_push : Array[@pubs_model.InputPlace] = []
  for c in db.candidates {
    let st_norm = c.status.trim().to_owned().to_lower()
    if !include_other && map_category_input(c.category) == Other {
      continue
    }
    if st_norm == "ignored" || st_norm == "deleted" {
      continue
    }
    to_push.push(candidate_to_input_place(c))
  }

  let total = to_push.length()
  let total_batches = if total == 0 {
    0
  } else {
    (total + batch_size - 1) / batch_size
  }
  println(
    "Prepared \{total} places from \{db_path} in \{total_batches} batch(es) of up to \{batch_size} -> \{base_url}/api/import/catalog",
  )
  if dry_run || total == 0 {
    println("Dry run / empty payload — no requests sent.")
    return
  }

  let hdrs = @runtime.Headers::new()
  hdrs.set("Accept", "application/json")
  if !test_auth_email.is_empty() {
    let auth_json : Json = {
      "subject": "cli-push",
      "email": ToJson::to_json(test_auth_email),
      "email_verified": ToJson::to_json(true),
      "name": "CLI Push",
    }
    hdrs.set("X-Test-Auth", auth_json.stringify())
  }
  if !cookie.is_empty() {
    hdrs.set("Cookie", cookie)
  }

  let transport = @core_async.CoreAsyncTransport::new(timeout_ms=60_000)
  defer transport.close()
  let client = @pubs_api.PubsApiClient::new(
    transport,
    base_url~,
    default_headers=hdrs,
  )

  let mut tot_imported = 0
  let mut tot_updated = 0
  let mut tot_merged = 0
  let mut tot_tombstoned = 0
  let mut tot_invalid = 0

  let mut offset = 0
  let mut batch_num = 0
  while offset < total {
    batch_num += 1
    let end = if offset + batch_size < total {
      offset + batch_size
    } else {
      total
    }
    let chunk : Array[@pubs_model.InputPlace] = []
    for i = offset; i < end; i = i + 1 {
      chunk.push(to_push[i])
    }
    let report = client.catalog_agent_import_catalog_batch(
      body={ places: chunk },
    ) catch {
      @pubs_api.ApiError::Api(status~, body~, ..) => {
        println(
          "Batch \{batch_num}/\{total_batches} failed (HTTP \{status}): \{truncate_snippet(body, 300)} (prior progress: imported=\{tot_imported}, updated=\{tot_updated})",
        )
        @env.exit(1)
      }
      @pubs_api.ApiError::Transport(err) => {
        println(
          "Batch \{batch_num}/\{total_batches} transport error: \{repr(err)} (prior progress: imported=\{tot_imported}, updated=\{tot_updated}, merged=\{tot_merged})",
        )
        @env.exit(1)
      }
      @pubs_api.ApiError::Decode(status~, message~, body~) => {
        println(
          "Batch \{batch_num}/\{total_batches} decode error (HTTP \{status}): \{message}; body=\{truncate_snippet(body, 200)}",
        )
        @env.exit(1)
      }
      @pubs_api.ApiError::InvalidParam(name~, message~) => {
        println(
          "Batch \{batch_num}/\{total_batches} invalid parameter \{name}: \{message}",
        )
        @env.exit(1)
      }
    }
    tot_imported += report.imported
    tot_updated += report.updated
    tot_merged += report.merged_manually_edited
    tot_tombstoned += report.skipped_tombstoned
    tot_invalid += report.skipped_invalid
    println(
      "  Batch \{batch_num}/\{total_batches} (\{chunk.length()}): imported=\{report.imported}, updated=\{report.updated}, merged_manual=\{report.merged_manually_edited}, tombstoned=\{report.skipped_tombstoned}, invalid=\{report.skipped_invalid}",
    )
    offset = end
  }
  println(
    "Push complete: imported=\{tot_imported}, updated=\{tot_updated}, merged_manual=\{tot_merged}, skipped_tombstoned=\{tot_tombstoned}, skipped_invalid=\{tot_invalid}",
  )
}
