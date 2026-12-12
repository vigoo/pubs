// ---------- Editor-Only Mutation Endpoints (Google OIDC + Allowlist RBAC) ----------

///|
/// Create a new manual venue, persisting it in its own `PubAgent` and indexing it in `TownAgent` and `CountryAgent`.
#derive.prompt_hint("Create a new craft beer pub or rock club venue (requires allowlisted editor)")
#derive.endpoint(post="/places")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::create_place(
  self : Self,
  input : CreatePlaceInput,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let name = input.name.trim().to_owned()
  if name.is_empty() {
    return Err(Validation("Venue name cannot be empty"))
  }
  let clean_website = match input.website {
    Some(w) if !w.trim().is_empty() =>
      match safe_http_url(w) {
        Some(u) => Some(u)
        None => return Err(Validation("Website must be a valid http(s) URL"))
      }
    _ => None
  }
  let clean_location = match input.location {
    Some(loc) =>
      if is_valid_coords(loc.lat, loc.lng) {
        Some(loc)
      } else {
        return Err(Validation("Invalid WGS84 coordinates"))
      }
    None => None
  }
  let base_slug = slug_key(name)
  let prefix = if base_slug.is_empty() { "venue" } else { base_slug }
  let mut seq = self.next_manual_seq
  let mut id = "manual:\{prefix}-\{seq}"
  while self.places.contains(id) || self.tombstones.contains(id) {
    seq += 1
    id = "manual:\{prefix}-\{seq}"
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
  let place : Place = {
    id,
    name,
    category: input.category,
    status: Included,
    sources: [Manual],
    city: clean_opt(input.city),
    country: clean_opt(input.country),
    address: clean_opt(input.address),
    location: clean_location,
    google_place_id: None,
    google_primary_type: None,
    google_types: [],
    website: clean_website,
    google_maps_uri: None,
    business_status: Some("OPERATIONAL"),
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
    relevance_score: 60,
    flags: [],
    notes: clean_opt(input.notes),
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
  self.next_manual_seq = seq + 1
  // Persist authoritative projection immediately after PubAgent succeeds
  self.places[created.id] = created
  self.clear_colliding_name_tombstones(created)
  match sync_hierarchy_for_upsert(None, created) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(created)
}

///|
/// Edit an existing venue (name, notes, category, website, coordinates, city/country, flags).
#derive.prompt_hint("Update fields on an existing craft beer pub or rock club (requires allowlisted editor)")
#derive.endpoint(patch="/places/{id}")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::update_place(
  self : Self,
  id : String,
  patch : PlacePatch,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let prev = match self.places.get(id) {
    Some(p) if p.status != Deleted => p
    _ => return Err(NotFound("Venue '\{id}' not found"))
  }
  match self.ensure_pub_hydrated(id, actor) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let updated = match
    PubAgentClient::scoped(id, async fn(pub_agent) {
      pub_agent.apply_patch(patch, actor)
    }) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  // Persist authoritative projection immediately after PubAgent succeeds
  self.places[updated.id] = updated
  match sync_hierarchy_for_upsert(Some(prev), updated) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(updated)
}

///|
/// Soft-delete a venue and record a durable deletion tombstone so future syncs/imports never resurrect it.
#derive.prompt_hint("Soft-delete a venue and tombstone it against future re-imports (requires allowlisted editor)")
#derive.endpoint(delete="/places/{id}")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::delete_place(
  self : Self,
  id : String,
  principal : @common.Principal,
) -> Result[TombstoneEntry, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let prev = match self.places.get(id) {
    Some(p) if p.status != Deleted => p
    _ => return Err(NotFound("Venue '\{id}' not found"))
  }
  match self.ensure_pub_hydrated(id, actor) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let entry = match
    PubAgentClient::scoped(id, async fn(pub_agent) {
      pub_agent.soft_delete(actor)
    }) {
    Ok(t) => t
    Err(e) => return Err(e)
  }
  // Persist authoritative projection + tombstone + recoverable deleted place immediately after PubAgent succeeds
  self.places.remove(id)
  self.deleted_places[id] = { ..prev, status: Deleted }
  self.register_tombstone(entry)
  match sync_hierarchy_for_delete(prev) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(entry)
}

///|
/// List all deleted/tombstoned venues (editor-only).
#derive.read_only(cache="no_cache")
#derive.endpoint(get="/tombstones")
#derive.endpoint_auth(true)
pub fn CatalogAgent::list_tombstones(
  self : Self,
  principal : @common.Principal,
) -> Result[Array[TombstoneEntry], ApiError] {
  match require_editor(principal, self.allowed_editor_emails) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let out : Array[TombstoneEntry] = []
  for _, t in self.tombstones {
    out.push(t)
  }
  out.sort_by((a, b) => b.deleted_at.compare(a.deleted_at))
  Ok(out)
}

///|
/// List all venues currently marked `Ignored` (editor-only) so editors can inspect or un-ignore them.
#derive.read_only(cache="no_cache")
#derive.endpoint(get="/admin/ignored")
#derive.endpoint_auth(true)
pub fn CatalogAgent::list_ignored(
  self : Self,
  principal : @common.Principal,
) -> Result[Array[Place], ApiError] {
  match require_editor(principal, self.allowed_editor_emails) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let out : Array[Place] = []
  for _, p in self.places {
    if p.status == Ignored {
      out.push(p)
    }
  }
  out.sort_by((a, b) => a.name.compare(b.name))
  Ok(out)
}

///|
/// Restore a previously deleted venue from its tombstone back into the catalog and hierarchy.
#derive.endpoint(post="/places/{id}/restore")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::restore_place(
  self : Self,
  id : String,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  if !self.tombstones.contains(id) {
    return Err(NotFound("No deleted venue '\{id}' found"))
  }
  match self.ensure_pub_hydrated(id, actor) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let restored = match
    PubAgentClient::scoped(id, async fn(pub_agent) { pub_agent.restore(actor) }) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  // Persist both projection and tombstone removal atomically after PubAgent restore
  self.places[restored.id] = restored
  self.deleted_places.remove(id)
  self.unregister_tombstone(id)
  match sync_hierarchy_for_upsert(None, restored) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(restored)
}
