// ---------- Phase 2: AI Enrichment & Quick-Add Endpoints (Editor-Only) ----------

///|
/// Run AI + Google Places enrichment for an existing venue, storing a reviewable
/// `EnrichmentProposal` diff inside `PubAgent` without mutating the venue until approved.
#derive.prompt_hint("Research an existing venue via Google Places and web-grounded LLM to propose enriched notes, website, address, and status (requires allowlisted editor)")
#derive.endpoint(post="/places/{id}/enrich")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::enrich_place(
  self : Self,
  id : String,
  principal : @common.Principal,
) -> Result[EnrichmentProposal, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let current = match self.places.get(id) {
    Some(p) if p.status != Deleted => p
    _ => return Err(NotFound("Venue '\{id}' not found"))
  }
  let proposal = match
    EnricherAgentClient::scoped_new_phantom(async fn(enricher) {
      enricher.enrich_existing(current).value
    }) {
    Ok(pr) => pr
    Err(e) => return Err(e)
  }
  match self.ensure_pub_hydrated(id, actor) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if !proposal.has_changes {
    // Clear any stale older pending proposal so GET/apply never expose outdated diffs
    let _ = PubAgentClient::scoped(id, async fn(pub_agent) {
      pub_agent.discard_pending_enrichment(actor)
    })
    return Ok(proposal)
  }
  PubAgentClient::scoped(id, async fn(pub_agent) {
    pub_agent.set_pending_enrichment(proposal, actor)
  })
}

///|
/// Retrieve any pending reviewable AI enrichment proposal for a venue (editor-only).
#derive.endpoint(get="/places/{id}/enrichment")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::get_pending_enrichment(
  self : Self,
  id : String,
  principal : @common.Principal,
) -> Result[EnrichmentProposal?, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  if !self.places.contains(id) {
    return Err(NotFound("Venue '\{id}' not found"))
  }
  match self.ensure_pub_hydrated(id, actor) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  PubAgentClient::scoped(id, async fn(pub_agent) {
    pub_agent.get_pending_enrichment()
  })
}

///|
/// Check whether `google_place_id` is already claimed by another active or tombstoned venue.
fn CatalogAgent::check_google_place_id_collision(
  self : Self,
  gid : String,
  exclude_pub_id~ : String? = None,
) -> Result[Unit, ApiError] {
  let clean_gid = gid.trim().to_owned()
  if clean_gid.is_empty() {
    return Ok(())
  }
  let canonical_id = "google:\{clean_gid}"
  if exclude_pub_id != Some(canonical_id) && self.places.contains(canonical_id) {
    return Err(
      Conflict("A venue with Google Place ID '\{clean_gid}' already exists ('\{canonical_id}')"),
    )
  }
  for pid, existing in self.places {
    if exclude_pub_id == Some(pid) {
      continue
    }
    if existing.google_place_id == Some(clean_gid) {
      return Err(
        Conflict("A venue with Google Place ID '\{clean_gid}' already exists ('\{pid}')"),
      )
    }
  }
  if exclude_pub_id != Some(canonical_id) &&
    self.tombstones.contains(canonical_id) {
    return Err(
      Conflict(
        "Venue '\{canonical_id}' was previously deleted; restore it from Tombstones to preserve its history",
      ),
    )
  }
  match self.tombstones.find_by_key(canonical_id) {
    Some(ts_id) if exclude_pub_id != Some(ts_id) =>
      return Err(
        Conflict(
          "A venue with Google Place ID '\{clean_gid}' was previously deleted ('\{ts_id}'); restore it from Tombstones instead",
        ),
      )
    _ => ()
  }
  Ok(())
}

///|
/// Approve and apply the pending AI enrichment proposal for a venue (all proposed
/// fields when `request.selected_fields` is omitted, or only the selected fields).
#derive.endpoint(post="/places/{id}/enrichment/apply")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::apply_enrichment(
  self : Self,
  id : String,
  request : ApplyEnrichmentRequest,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let selected_fields = match
    @domain.normalize_selected_enrichment_fields(request.selected_fields) {
    Ok(v) => v
    Err(msg) => return Err(Validation(msg))
  }
  let prev = match self.places.get(id) {
    Some(p) if p.status != Deleted => p
    _ => return Err(NotFound("Venue '\{id}' not found"))
  }
  match self.ensure_pub_hydrated(id, actor) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  // Pre-check any proposed google_place_id for collisions before mutating PubAgent,
  // only when google_place_id is selected and allowed to change on this venue.
  let pending = match
    PubAgentClient::scoped(id, async fn(pub_agent) {
      pub_agent.get_pending_enrichment()
    }) {
    Ok(Some(pr)) => pr
    Ok(None) =>
      return Err(
        NotFound("No pending enrichment proposal exists for venue '\{id}'"),
      )
    Err(e) => return Err(e)
  }
  if !id.has_prefix("google:") &&
    @domain.enrichment_field_selected(selected_fields, "google_place_id") &&
    pending.google_place_id is Some(gid) {
    match self.check_google_place_id_collision(gid, exclude_pub_id=Some(id)) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  let updated = match
    PubAgentClient::scoped(id, async fn(pub_agent) {
      pub_agent.apply_pending_enrichment(selected_fields, actor)
    }) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  self.places[updated.id] = updated
  match sync_hierarchy_for_upsert(Some(prev), updated) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(updated)
}

///|
/// Discard any pending AI enrichment proposal for a venue without applying it.
#derive.endpoint(post="/places/{id}/enrichment/discard")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::discard_enrichment(
  self : Self,
  id : String,
  principal : @common.Principal,
) -> Result[Unit, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  if !self.places.contains(id) {
    return Err(NotFound("Venue '\{id}' not found"))
  }
  match self.ensure_pub_hydrated(id, actor) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  PubAgentClient::scoped(id, async fn(pub_agent) {
    pub_agent.discard_pending_enrichment(actor)
  })
}

///|
/// Resolve a venue by name (with optional city/country hint) via Google Places + web-grounded LLM
/// and return a pre-filled `QuickAddDraft` for editor review before saving.
#derive.prompt_hint("Resolve a venue by name into a pre-filled craft beer/rock club draft using Google Places and web search (requires allowlisted editor)")
#derive.endpoint(post="/places/quick-add/preview")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::quick_add_preview(
  self : Self,
  request : QuickAddRequest,
  principal : @common.Principal,
) -> Result[QuickAddDraft, ApiError] {
  match require_editor(principal, self.allowed_editor_emails) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  EnricherAgentClient::scoped_new_phantom(async fn(enricher) {
    enricher.quick_add_draft(request).value
  })
}

///|
/// Shared validated commit path for a reviewed `QuickAddDraft` (used by both
/// `POST /api/places/quick-add/commit` and one-click `POST /api/places/quick-add`).
async fn CatalogAgent::commit_quick_add_draft(
  self : Self,
  draft : QuickAddDraft,
  actor : String,
) -> Result[Place, ApiError] {
  let inp = draft.input
  let name = inp.name.trim().to_owned()
  if name.is_empty() {
    return Err(Validation("Venue name cannot be empty"))
  }
  let clean_website = match inp.website {
    Some(w) if !w.trim().is_empty() =>
      match safe_http_url(w) {
        Some(u) => Some(u)
        None => return Err(Validation("Website must be a valid http(s) URL"))
      }
    _ => None
  }
  let clean_location = match inp.location {
    Some(loc) =>
      if is_valid_coords(loc.lat, loc.lng) {
        Some(loc)
      } else {
        return Err(Validation("Invalid WGS84 coordinates"))
      }
    None => None
  }
  let clean_gp_id = match draft.google_place_id {
    Some(gid) if !gid.trim().is_empty() => {
      let trimmed = gid.trim().to_owned()
      if !@domain.is_safe_google_place_id(trimmed) {
        return Err(Validation("Invalid google_place_id format"))
      }
      match self.check_google_place_id_collision(trimmed) {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      Some(trimmed)
    }
    _ => None
  }
  let mut used_manual_seq : Int? = None
  let id = match clean_gp_id {
    Some(gid) => "google:\{gid}"
    None => {
      let base_slug = slug_key(name)
      let prefix = if base_slug.is_empty() { "venue" } else { base_slug }
      let mut seq = self.next_manual_seq
      let mut candidate = "manual:\{prefix}-\{seq}"
      while self.places.contains(candidate) ||
        self.tombstones.contains(candidate) {
        seq += 1
        candidate = "manual:\{prefix}-\{seq}"
      }
      used_manual_seq = Some(seq)
      candidate
    }
  }
  let now = now_utc_iso()
  let clean_opt = fn(v : String?) -> String? {
    match v {
      Some(s) => {
        let t = s.trim().to_owned()
        if t.is_empty() { None } else { Some(t) }
      }
      None => None
    }
  }
  let clean_bs = match clean_opt(draft.business_status) {
    Some(bs) => @llm.normalize_business_status(bs).unwrap_or("OPERATIONAL")
    None => "OPERATIONAL"
  }
  let place : Place = {
    id,
    name,
    category: inp.category,
    status: Included,
    sources: [Manual, Agent],
    city: clean_opt(inp.city),
    country: clean_opt(inp.country),
    address: clean_opt(inp.address),
    location: clean_location,
    google_place_id: clean_gp_id,
    google_primary_type: clean_opt(draft.google_primary_type),
    google_types: @domain.normalize_google_types(draft.google_types),
    website: clean_website,
    google_maps_uri: draft.google_maps_uri.bind(safe_http_url),
    business_status: Some(clean_bs),
    photos: [],
    visit_count: 0,
    first_seen: Some(now),
    last_seen: Some(now),
    total_duration_minutes: 0.0,
    untappd_checkin_count: 0,
    untappd_unique_beers: 0,
    untappd_avg_rating: None,
    untappd_beers: [],
    exposure_mentions: [],
    relevance_score: 65,
    flags: [],
    notes: clean_opt(inp.notes),
    manually_edited: true,
  }
  match self.ensure_pub_hydrated(id, actor) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let created = match
    PubAgentClient::scoped(id, async fn(pub_agent) {
      pub_agent.create_manual(place, actor)
    }) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  if used_manual_seq is Some(seq) {
    self.next_manual_seq = seq + 1
  }
  self.places[created.id] = created
  self.clear_colliding_name_tombstones(created)
  match sync_hierarchy_for_upsert(None, created) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(created)
}

///|
/// Commit an editor-reviewed (and optionally edited) `QuickAddDraft` from
/// `POST /api/places/quick-add/preview` without re-calling external APIs,
/// preserving Google Places metadata and duplicate/tombstone safety.
#derive.endpoint(post="/places/quick-add/commit")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::quick_add_commit(
  self : Self,
  draft : QuickAddDraft,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  self.commit_quick_add_draft(draft, actor)
}

///|
/// One-click Quick-Add: resolve a venue by name via Google Places + web-grounded LLM
/// and immediately create and index it across `PubAgent`, `TownAgent`, `CountryAgent`, and `CatalogAgent`.
#derive.prompt_hint("Automatically research a venue by name and add it to the catalog (requires allowlisted editor)")
#derive.endpoint(post="/places/quick-add")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::quick_add_create(
  self : Self,
  request : QuickAddRequest,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let draft = match
    EnricherAgentClient::scoped_new_phantom(async fn(enricher) {
      enricher.quick_add_draft(request).value
    }) {
    Ok(d) => d
    Err(e) => return Err(e)
  }
  self.commit_quick_add_draft(draft, actor)
}
