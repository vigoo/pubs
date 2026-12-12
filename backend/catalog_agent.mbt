///|
/// Versioned snapshot payload v1 for `CatalogAgent` (kept for backward-compatible live upgrades).
#derive(FromJson)
priv struct CatalogSnapshotV1 {
  version : Int
  places : Map[String, Place]
  tombstones : Map[String, TombstoneEntry]
  next_manual_seq : Int
}

///|
/// Versioned snapshot payload v2 for `CatalogAgent` adding soft-deleted place backup cache
/// and durable background hydration state for large backup restores.
/// Intentionally omits `allowed_editor_emails` (reloaded fresh from `CatalogConfig`
/// on every snapshot restore so editor revocations take effect immediately) and
/// omits the derived `tombstone_by_key` index (rebuilt deterministically on load).
#derive(ToJson, FromJson)
priv struct CatalogSnapshotV2 {
  version : Int
  places : Map[String, Place]
  tombstones : Map[String, TombstoneEntry]
  deleted_places : Map[String, Place]
  pending_pub_hydrations : Map[String, Bool]
  pending_country_rebuilds : Map[String, String]
  hydration_generation : Int
  next_manual_seq : Int
}

///|
/// Singleton HTTP + MCP Facade agent for the Pubs catalog.
///
/// Maintains a materialized read-model of all active venues so public `GET` endpoints
/// use `#derive.read_only` (bypassing invocation queues, preventing DoS agent creation,
/// and emitting HTTP `Cache-Control`/`ETag`), while all writes follow a strict acyclic
/// top-down RPC flow:
///   `CatalogAgent` -> `PubAgent` -> `TownAgent` -> `CountryAgent` -> read-model projection.
#derive.agent(snapshotting="every_n(25)")
#derive.mount("/api")
#derive.mount_auth(false)
pub struct CatalogAgent {
  allowed_editor_emails : Array[String]
  places : Map[String, Place]
  tombstones : Map[String, TombstoneEntry]
  deleted_places : Map[String, Place]
  tombstone_by_key : Map[String, String]
  pending_pub_hydrations : Map[String, Bool]
  pending_country_rebuilds : Map[String, String]
  mut hydration_generation : Int
  mut hydration_fail_streak : Int
  mut next_manual_seq : Int
}

///|
fn CatalogAgent::new(config : @config.Config[CatalogConfig]) -> CatalogAgent {
  {
    allowed_editor_emails: config.value.allowed_editor_emails,
    places: Map([]),
    tombstones: Map([]),
    deleted_places: Map([]),
    tombstone_by_key: Map([]),
    pending_pub_hydrations: Map([]),
    pending_country_rebuilds: Map([]),
    hydration_generation: 0,
    hydration_fail_streak: 0,
    next_manual_seq: 1,
  }
}

///|
pub impl @agents.Snapshottable for CatalogAgent with save_snapshot(self) {
  let snap : CatalogSnapshotV2 = {
    version: 2,
    places: self.places,
    tombstones: self.tombstones,
    deleted_places: self.deleted_places,
    pending_pub_hydrations: self.pending_pub_hydrations,
    pending_country_rebuilds: self.pending_country_rebuilds,
    hydration_generation: self.hydration_generation,
    next_manual_seq: self.next_manual_seq,
  }
  @utf8.encode(ToJson::to_json(snap).stringify())
}

///|
pub fn CatalogAgent::load_snapshot(
  bytes : Bytes,
  context : @agents.SnapshotRestoreContext,
) -> Result[CatalogAgent, String] {
  let text = @utf8.decode(bytes) catch {
    e => return Err("Invalid UTF-8 in CatalogAgent snapshot: \{repr(e)}")
  }
  let json = @json.parse(text) catch {
    e => return Err("Invalid JSON in CatalogAgent snapshot: \{repr(e)}")
  }
  let version = match json {
    Object(obj) =>
      match obj.get("version") {
        Some(Number(n, ..)) => n.to_int()
        _ => return Err("Missing version in CatalogAgent snapshot")
      }
    _ => return Err("CatalogAgent snapshot root must be a JSON object")
  }
  let cfg : @config.Config[CatalogConfig] = @config.load_snapshot_config(
    context,
    (@schema.TypeTag::{ } : @schema.TypeTag[CatalogConfig]),
  ) catch {
    e =>
      return Err(
        "Failed to reload CatalogConfig during snapshot restore: \{repr(e)}",
      )
  }
  let agent : CatalogAgent = match version {
    1 => {
      let snap : CatalogSnapshotV1 = @json.from_json(json) catch {
        e => return Err("Incompatible CatalogAgent v1 snapshot schema: \{repr(e)}")
      }
      if snap.version != 1 {
        return Err("Unexpected CatalogAgent v1 snapshot version: \{snap.version}")
      }
      {
        allowed_editor_emails: cfg.value.allowed_editor_emails,
        places: snap.places,
        tombstones: snap.tombstones,
        deleted_places: Map([]),
        tombstone_by_key: Map([]),
        pending_pub_hydrations: Map([]),
        pending_country_rebuilds: Map([]),
        hydration_generation: 0,
        hydration_fail_streak: 0,
        next_manual_seq: snap.next_manual_seq,
      }
    }
    2 => {
      let snap : CatalogSnapshotV2 = @json.from_json(json) catch {
        e => return Err("Incompatible CatalogAgent v2 snapshot schema: \{repr(e)}")
      }
      if snap.version != 2 {
        return Err("Unexpected CatalogAgent v2 snapshot version: \{snap.version}")
      }
      {
        allowed_editor_emails: cfg.value.allowed_editor_emails,
        places: snap.places,
        tombstones: snap.tombstones,
        deleted_places: snap.deleted_places,
        tombstone_by_key: Map([]),
        pending_pub_hydrations: snap.pending_pub_hydrations,
        pending_country_rebuilds: snap.pending_country_rebuilds,
        hydration_generation: snap.hydration_generation,
        hydration_fail_streak: 0,
        next_manual_seq: snap.next_manual_seq,
      }
    }
    other => return Err("Unsupported CatalogAgent snapshot version: \{other}")
  }
  agent.rebuild_tombstone_index()
  Ok(agent)
}

///|
fn CatalogAgent::rebuild_tombstone_index(self : Self) -> Unit {
  self.tombstone_by_key.clear()
  for pub_id, entry in self.tombstones {
    self.tombstone_by_key[pub_id] = pub_id
    for k in entry.identity_keys {
      if !k.is_empty() {
        self.tombstone_by_key[k] = pub_id
      }
    }
    // Also index normalized country name key so legacy/localized tombstones match canonical countries
    let ns = slug_key(entry.name)
    let cs = slug_key(entry.city.unwrap_or(""))
    let cos = slug_key(@core.normalize_country(entry.country.unwrap_or("")))
    if !ns.is_empty() && (!cs.is_empty() || !cos.is_empty()) {
      self.tombstone_by_key["name:\{ns}|\{cs}|\{cos}"] = pub_id
    }
  }
}

///|
fn CatalogAgent::register_tombstone(
  self : Self,
  entry : TombstoneEntry,
) -> Unit {
  self.tombstones[entry.pub_id] = entry
  self.tombstone_by_key[entry.pub_id] = entry.pub_id
  for k in entry.identity_keys {
    if !k.is_empty() {
      self.tombstone_by_key[k] = entry.pub_id
    }
  }
}

///|
fn CatalogAgent::unregister_tombstone(self : Self, pub_id : String) -> Unit {
  self.tombstones.remove(pub_id)
  // Rebuild from authoritative map so shared identity keys of other tombstones are preserved
  self.rebuild_tombstone_index()
}

///|
fn CatalogAgent::is_place_tombstoned(self : Self, p : Place) -> Bool {
  if self.tombstones.contains(p.id) {
    return true
  }
  // Never let another tombstone's name key block updates to an already-live venue ID
  if self.places.contains(p.id) {
    return false
  }
  for k in identity_keys_for_place(p) {
    if self.tombstone_by_key.contains(k) {
      return true
    }
  }
  // Symmetric locationless tombstone check:
  // 1. If incoming venue has empty city & country slugs (e.g. RSS), block if ANY tombstone shares its name slug.
  // 2. If any tombstone has empty city & country slugs (deleted RSS venue), block incoming venue with the same name slug.
  let ns = slug_key(p.name)
  if !ns.is_empty() {
    let incoming_locationless = slug_key(p.city.unwrap_or("")).is_empty() &&
      slug_key(@core.normalize_country(p.country.unwrap_or(""))).is_empty()
    for _, ts in self.tombstones {
      if slug_key(ts.name) == ns {
        if incoming_locationless {
          return true
        }
        let ts_locationless = slug_key(ts.city.unwrap_or("")).is_empty() &&
          slug_key(@core.normalize_country(ts.country.unwrap_or(""))).is_empty()
        if ts_locationless {
          return true
        }
      }
    }
  }
  false
}

///|
/// Strip colliding `name:...` identity keys from existing tombstones when an editor
/// intentionally creates a new venue with the same name/city/country, while preserving
/// the deleted venue's `pub_id`/`google:`/`exposure:` keys.
fn CatalogAgent::clear_colliding_name_tombstones(
  self : Self,
  p : Place,
) -> Unit {
  let name_keys : Array[String] = []
  for k in identity_keys_for_place(p) {
    if k.has_prefix("name:") {
      name_keys.push(k)
    }
  }
  if name_keys.is_empty() {
    return
  }
  let mut changed = false
  let updates : Array[(String, TombstoneEntry)] = []
  for pub_id, entry in self.tombstones {
    let filtered : Array[String] = []
    let mut entry_changed = false
    for ek in entry.identity_keys {
      if name_keys.contains(ek) {
        entry_changed = true
      } else {
        filtered.push(ek)
      }
    }
    if entry_changed {
      changed = true
      updates.push((pub_id, { ..entry, identity_keys: filtered }))
    }
  }
  if changed {
    for pair in updates {
      let (pid, updated_entry) = pair
      self.tombstones[pid] = updated_entry
    }
    self.rebuild_tombstone_index()
  }
}

///|
/// Propagate a single place change into `TownAgent` and `CountryAgent` (handling
/// country/town reparenting and removal when status transitions to `Ignored`/`Deleted`).
async fn sync_hierarchy_for_upsert(
  prev : Place?,
  next : Place,
) -> Result[Unit, ApiError] {
  let prev_active = match prev {
    Some(old) => is_active_place(old)
    None => false
  }
  let next_active = is_active_place(next)
  let next_ck = place_country_key(next)
  let next_tk = place_town_key(next)
  let next_cn = place_country_name(next)
  let next_tn = place_town_name(next)

  if prev is Some(old) && prev_active {
    let old_ck = place_country_key(old)
    let old_tk = place_town_key(old)
    if !next_active || old_ck != next_ck || old_tk != next_tk {
      let old_cn = place_country_name(old)
      let old_town_res = TownAgentClient::scoped(old_ck, old_tk, async fn(t) {
        t.remove_pub(old.id)
      })
      let old_town_summary = match old_town_res {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      match
        CountryAgentClient::scoped(old_ck, async fn(c) {
          c.upsert_town(old_cn, old_town_summary)
        }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
  }

  if next_active {
    let summary = place_to_summary(next)
    let town_res = TownAgentClient::scoped(next_ck, next_tk, async fn(t) {
      t.upsert_pub(next_cn, next_tn, summary)
    })
    let town_summary = match town_res {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    match
      CountryAgentClient::scoped(next_ck, async fn(c) {
        c.upsert_town(next_cn, town_summary)
      }) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(())
}

///|
/// Remove a deleted place from its parent `TownAgent` and `CountryAgent`.
async fn sync_hierarchy_for_delete(old : Place) -> Result[Unit, ApiError] {
  if !is_active_place(old) {
    return Ok(())
  }
  let ck = place_country_key(old)
  let tk = place_town_key(old)
  let cn = place_country_name(old)
  let town_res = TownAgentClient::scoped(ck, tk, async fn(t) {
    t.remove_pub(old.id)
  })
  let town_summary = match town_res {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  match
    CountryAgentClient::scoped(ck, async fn(c) {
      c.upsert_town(cn, town_summary)
    }) {
    Ok(_) => Ok(())
    Err(e) => Err(e)
  }
}

// ---------- Public Read-Only Endpoints (cached + HTTP Cache-Control/ETag + MCP Resources) ----------

///|
/// Return the full list of active craft beer places, rock clubs, and pubs.
#derive.read_only
#derive.prompt_hint("Fetch the complete catalog of active craft beer pubs, rock clubs, and bars")
#derive.endpoint(get="/catalog")
pub fn CatalogAgent::get_catalog(self : Self) -> Array[Place] {
  let out : Array[Place] = []
  for _, p in self.places {
    if is_active_place(p) {
      out.push(p)
    }
  }
  out.sort_by((a, b) => {
    if b.relevance_score != a.relevance_score {
      b.relevance_score.compare(a.relevance_score)
    } else {
      a.name.compare(b.name)
    }
  })
  out
}

///|
/// List all countries represented in the catalog with active pub and town counts.
#derive.read_only
#derive.prompt_hint("List countries in the Pubs catalog with pub and town counts")
#derive.endpoint(get="/countries")
pub fn CatalogAgent::list_countries(self : Self) -> Array[CountrySummary] {
  let names : Map[String, String] = Map([])
  let pub_counts : Map[String, Int] = Map([])
  let town_sets : Map[String, Map[String, Bool]] = Map([])
  for _, p in self.places {
    if !is_active_place(p) {
      continue
    }
    let ck = place_country_key(p)
    let cn = place_country_name(p)
    let tk = place_town_key(p)
    if !names.contains(ck) {
      names[ck] = cn
    }
    pub_counts[ck] = pub_counts.get(ck).unwrap_or(0) + 1
    let tset = match town_sets.get(ck) {
      Some(m) => m
      None => {
        let m : Map[String, Bool] = Map([])
        town_sets[ck] = m
        m
      }
    }
    tset[tk] = true
  }
  let out : Array[CountrySummary] = []
  for ck, count in pub_counts {
    let tcount = match town_sets.get(ck) {
      Some(m) => m.length()
      None => 0
    }
    out.push({
      country_key: ck,
      name: names.get(ck).unwrap_or(ck),
      pub_count: count,
      town_count: tcount,
    })
  }
  out.sort_by((a, b) => {
    if b.pub_count != a.pub_count {
      b.pub_count.compare(a.pub_count)
    } else {
      a.name.compare(b.name)
    }
  })
  out
}

///|
/// List towns inside a country from the materialized read-model (zero RPC, cached, DoS-safe).
#derive.read_only
#derive.prompt_hint("List towns and venue counts inside a specific country key (e.g. italy)")
#derive.endpoint(get="/countries/{country_key}/towns")
pub fn CatalogAgent::get_country_towns(
  self : Self,
  country_key : String,
) -> Array[TownSummary] {
  let target_ck = slug_key(country_key)
  let names : Map[String, String] = Map([])
  let total : Map[String, Int] = Map([])
  let craft : Map[String, Int] = Map([])
  let rock : Map[String, Int] = Map([])
  let pubbar : Map[String, Int] = Map([])
  for _, p in self.places {
    if !is_active_place(p) || place_country_key(p) != target_ck {
      continue
    }
    let tk = place_town_key(p)
    if !names.contains(tk) {
      names[tk] = place_town_name(p)
    }
    total[tk] = total.get(tk).unwrap_or(0) + 1
    match p.category {
      CraftBeer => craft[tk] = craft.get(tk).unwrap_or(0) + 1
      RockClub => rock[tk] = rock.get(tk).unwrap_or(0) + 1
      PubBar => pubbar[tk] = pubbar.get(tk).unwrap_or(0) + 1
      Other => ()
    }
  }
  let out : Array[TownSummary] = []
  for tk, count in total {
    out.push({
      town_key: tk,
      name: names.get(tk).unwrap_or(tk),
      pub_count: count,
      craft_beer_count: craft.get(tk).unwrap_or(0),
      rock_club_count: rock.get(tk).unwrap_or(0),
      pub_bar_count: pubbar.get(tk).unwrap_or(0),
    })
  }
  out.sort_by((a, b) => {
    if b.pub_count != a.pub_count {
      b.pub_count.compare(a.pub_count)
    } else {
      a.name.compare(b.name)
    }
  })
  out
}

///|
/// List pub summaries inside a specific `(country_key, town_key)` from the materialized read-model.
#derive.read_only
#derive.prompt_hint("List craft beer pubs and rock clubs in a specific country and town")
#derive.endpoint(get="/countries/{country_key}/towns/{town_key}/pubs")
pub fn CatalogAgent::get_town_pubs(
  self : Self,
  country_key : String,
  town_key : String,
) -> Array[PubSummary] {
  let target_ck = slug_key(country_key)
  let target_tk = slug_key(town_key)
  let out : Array[PubSummary] = []
  for _, p in self.places {
    if !is_active_place(p) {
      continue
    }
    if place_country_key(p) == target_ck && place_town_key(p) == target_tk {
      out.push(place_to_summary(p))
    }
  }
  out.sort_by((a, b) => {
    if b.relevance_score != a.relevance_score {
      b.relevance_score.compare(a.relevance_score)
    } else {
      a.name.compare(b.name)
    }
  })
  out
}

///|
/// Search venues by free-text query, optional category (`craft_beer`, `rock_club`, `pub_bar`, `other`), and optional country.
#derive.read_only
#derive.prompt_hint("Search craft beer pubs and rock clubs by name, city, country, beer, or notes")
#derive.endpoint(get="/search?q={query}&category={category}&country={country}")
pub fn CatalogAgent::search_places(
  self : Self,
  query : String?,
  category : String?,
  country : String?,
) -> Array[Place] {
  let q_lower = match query {
    Some(q) => q.trim().to_owned().to_lower()
    None => ""
  }
  let cat_filter : PlaceCategory? = match category {
    Some(c) => {
      let t = c.trim().to_owned().to_lower()
      if t.is_empty() || t == "all" {
        None
      } else {
        match PlaceCategory::from_wire(t) {
          Some(parsed) => Some(parsed)
          // Unrecognized non-empty category yields empty result rather than returning entire catalog
          None => return []
        }
      }
    }
    None => None
  }
  let country_filter = match country {
    Some(c) => {
      let t = c.trim().to_owned().to_lower()
      if t.is_empty() { None } else { Some((t, slug_key(t))) }
    }
    None => None
  }
  let out : Array[Place] = []
  for _, p in self.places {
    if !is_active_place(p) {
      continue
    }
    if cat_filter is Some(cf) && p.category != cf {
      continue
    }
    if country_filter is Some((cn, cn_slug)) {
      if place_country_name(p).to_lower() != cn &&
        place_country_key(p) != cn &&
        place_country_key(p) != cn_slug {
        continue
      }
    }
    if !q_lower.is_empty() {
      let mut matched = p.name.to_lower().contains(q_lower) ||
        place_town_name(p).to_lower().contains(q_lower) ||
        place_country_name(p).to_lower().contains(q_lower) ||
        p.notes.unwrap_or("").to_lower().contains(q_lower)
      if !matched {
        for b in p.untappd_beers {
          if b.beer_name.to_lower().contains(q_lower) ||
            b.brewery_name.to_lower().contains(q_lower) {
            matched = true
            break
          }
        }
      }
      if !matched {
        continue
      }
    }
    out.push(p)
  }
  out.sort_by((a, b) => {
    if b.relevance_score != a.relevance_score {
      b.relevance_score.compare(a.relevance_score)
    } else {
      a.name.compare(b.name)
    }
  })
  out
}

///|
/// Get full details for a single active venue by ID.
#derive.read_only
#derive.prompt_hint("Get full details, beers, blog mentions, and metadata for a venue by ID")
#derive.endpoint(get="/places/{id}")
pub fn CatalogAgent::get_place(self : Self, id : String) -> Place? {
  match self.places.get(id) {
    Some(p) if is_active_place(p) => Some(p)
    _ => None
  }
}

// ---------- Auth Endpoints ----------

///|
/// Return current authenticated session identity and whether the user is an allowlisted editor.
/// Note: Returns HTTP 401 when unauthenticated (`endpoint_auth(true)`).
#derive.read_only(cache="no_cache")
#derive.endpoint(get="/auth/me")
#derive.endpoint_auth(true)
pub fn CatalogAgent::auth_me(
  self : Self,
  principal : @common.Principal,
) -> SessionInfo {
  session_from_principal(principal, self.allowed_editor_emails)
}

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

///|
const MAX_IMPORT_BATCH_SIZE : Int = 200

///|
/// Shared internal import implementation honoring tombstones, sanitization,
/// manual-edit merging, and batched `CountryAgent` sync.
async fn CatalogAgent::import_places_internal(
  self : Self,
  places : Array[Place],
  actor : String,
) -> Result[ImportReport, ApiError] {
  let mut imported = 0
  let mut updated = 0
  let mut merged_manually_edited = 0
  let mut skipped_tombstoned = 0
  let mut skipped_invalid = 0
  // Track touched `(country_key, town_key)` -> `(country_name, town_summary)` to batch CountryAgent RPCs
  let touched_towns : Map[String, (String, String, TownSummary)] = Map([])

  let flush_touched_towns = async fn() -> Result[Unit, ApiError] {
    for _, item in touched_towns {
      let (ck, cn, ts) = item
      match
        CountryAgentClient::scoped(ck, async fn(c) { c.upsert_town(cn, ts) }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
    Ok(())
  }

  for raw in places {
    let sanitized = match sanitize_place(raw) {
      Ok(p) => p
      Err(_) => {
        skipped_invalid += 1
        continue
      }
    }
    if sanitized.status == Deleted {
      skipped_invalid += 1
      continue
    }
    if self.is_place_tombstoned(sanitized) {
      skipped_tombstoned += 1
      continue
    }
    let prev = self.places.get(sanitized.id)
    if prev is Some(old) && old == sanitized {
      // Exact idempotent no-op
      continue
    }
    let was_existing = prev is Some(_)
    let was_manual = match prev {
      Some(p) => p.manually_edited
      None => false
    }
    match self.ensure_pub_hydrated(sanitized.id, actor) {
      Ok(_) => ()
      Err(e) => {
        let _ = flush_touched_towns()
        return Err(e)
      }
    }
    let stored = match
      PubAgentClient::scoped(sanitized.id, async fn(pub_agent) {
        pub_agent.upsert_from_import(sanitized, actor)
      }) {
      Ok(p) => p
      Err(Conflict(_)) => {
        skipped_tombstoned += 1
        continue
      }
      Err(Validation(_)) => {
        skipped_invalid += 1
        continue
      }
      Err(e) => {
        let _ = flush_touched_towns()
        return Err(e)
      }
    }
    // Skip redundant TownAgent/CountryAgent RPCs and counter inflation if merge made zero changes
    if prev is Some(old) && stored == old {
      continue
    }
    // Update CatalogAgent projection immediately after PubAgent succeeds
    self.places[stored.id] = stored

    // Sync TownAgent immediately, defer CountryAgent update to batch end
    let prev_active = match prev {
      Some(old) => is_active_place(old)
      None => false
    }
    let next_active = is_active_place(stored)
    let next_ck = place_country_key(stored)
    let next_tk = place_town_key(stored)
    let next_cn = place_country_name(stored)
    let next_tn = place_town_name(stored)

    if prev is Some(old) && prev_active {
      let old_ck = place_country_key(old)
      let old_tk = place_town_key(old)
      if !next_active || old_ck != next_ck || old_tk != next_tk {
        let old_cn = place_country_name(old)
        match
          TownAgentClient::scoped(old_ck, old_tk, async fn(t) {
            t.remove_pub(old.id)
          }) {
          Ok(ts) => touched_towns["\{old_ck}|\{old_tk}"] = (old_ck, old_cn, ts)
          Err(e) => {
            let _ = flush_touched_towns()
            return Err(e)
          }
        }
      }
    }
    if next_active {
      let summary = place_to_summary(stored)
      match
        TownAgentClient::scoped(next_ck, next_tk, async fn(t) {
          t.upsert_pub(next_cn, next_tn, summary)
        }) {
        Ok(ts) => touched_towns["\{next_ck}|\{next_tk}"] = (next_ck, next_cn, ts)
        Err(e) => {
          let _ = flush_touched_towns()
          return Err(e)
        }
      }
    }

    if was_manual {
      merged_manually_edited += 1
    } else if was_existing {
      updated += 1
    } else {
      imported += 1
    }
  }

  // Flush deduplicated CountryAgent updates once per touched town
  match flush_touched_towns() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }

  Ok({
    imported,
    updated,
    merged_manually_edited,
    skipped_tombstoned,
    skipped_invalid,
  })
}

///|
/// Batch-import venues (used by `pubs-ingest push` and incremental sync),
/// strictly honoring deletion tombstones, sanitizing all URLs/coords, preserving
/// manual edits, and deduplicating `CountryAgent` updates per touched town.
#derive.endpoint(post="/import/catalog")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::import_catalog_batch(
  self : Self,
  places : Array[Place],
  principal : @common.Principal,
) -> Result[ImportReport, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  if places.length() > MAX_IMPORT_BATCH_SIZE {
    return Err(
      Validation(
        "Import batch exceeds maximum size of \{MAX_IMPORT_BATCH_SIZE} venues; chunk the upload",
      ),
    )
  }
  self.import_places_internal(places, actor)
}

///|
/// Editor-only maintenance endpoint to authoritatively resynchronize `TownAgent` and
/// `CountryAgent` from `CatalogAgent`'s materialized places map, pruning any orphaned
/// pubs or ghost towns left behind by partial failures.
#derive.endpoint(post="/admin/rebuild-hierarchy")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::rebuild_hierarchy(
  self : Self,
  principal : @common.Principal,
) -> Result[Int32, ApiError] {
  match require_editor(principal, self.allowed_editor_emails) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  // Collect all known countries (active, ignored, and tombstoned) so ghost towns can be pruned
  let country_names : Map[String, String] = Map([])
  // country_key -> (town_key -> (town_name, Array[PubSummary]))
  let by_country : Map[String, Map[String, (String, Array[PubSummary])]] = Map([])
  let mut active_count = 0

  for _, p in self.places {
    let ck = place_country_key(p)
    let cn = place_country_name(p)
    if !country_names.contains(ck) {
      country_names[ck] = cn
    }
    if !is_active_place(p) {
      continue
    }
    let tk = place_town_key(p)
    let tn = place_town_name(p)
    let towns_map = match by_country.get(ck) {
      Some(m) => m
      None => {
        let m : Map[String, (String, Array[PubSummary])] = Map([])
        by_country[ck] = m
        m
      }
    }
    match towns_map.get(tk) {
      Some((existing_name, arr)) => {
        arr.push(place_to_summary(p))
        towns_map[tk] = (existing_name, arr)
      }
      None => towns_map[tk] = (tn, [place_to_summary(p)])
    }
    active_count += 1
  }
  for _, ts in self.tombstones {
    if ts.country is Some(c) && !c.trim().is_empty() {
      let ck = slug_key(c)
      if !ck.is_empty() && !country_names.contains(ck) {
        country_names[ck] = c.trim().to_owned()
      }
    }
  }

  for ck, cn in country_names {
    let desired_towns = by_country.get(ck).unwrap_or(Map([]))
    // Query currently indexed towns in CountryAgent so orphaned towns are explicitly cleared
    let existing_towns = CountryAgentClient::scoped(ck, async fn(c) {
      c.list_towns()
    })
    for old_t in existing_towns {
      if !desired_towns.contains(old_t.town_key) {
        match
          TownAgentClient::scoped(ck, old_t.town_key, async fn(t) {
            t.replace_all_pubs(cn, old_t.name, [])
          }) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
    }
    let town_summaries : Array[TownSummary] = []
    for tk, entry in desired_towns {
      let (tn, pubs) = entry
      match
        TownAgentClient::scoped(ck, tk, async fn(t) {
          t.replace_all_pubs(cn, tn, pubs)
        }) {
        Ok(ts) => town_summaries.push(ts)
        Err(e) => return Err(e)
      }
    }
    match
      CountryAgentClient::scoped(ck, async fn(c) {
        c.replace_all_towns(cn, town_summaries)
      }) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(active_count)
}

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
  match self.tombstone_by_key.get(canonical_id) {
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
/// Approve and apply the pending AI enrichment proposal for a venue.
#derive.endpoint(post="/places/{id}/enrichment/apply")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::apply_enrichment(
  self : Self,
  id : String,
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
  // Pre-check any proposed google_place_id for collisions before mutating PubAgent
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
  if pending.google_place_id is Some(gid) {
    match self.check_google_place_id_collision(gid, exclude_pub_id=Some(id)) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  let updated = match
    PubAgentClient::scoped(id, async fn(pub_agent) {
      pub_agent.apply_pending_enrichment(actor)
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
      if !@core.is_safe_google_place_id(trimmed) {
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
    Some(bs) => @core.normalize_business_status(bs).unwrap_or("OPERATIONAL")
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
    google_types: @core.normalize_google_types(draft.google_types),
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

// ---------- Phase 3: Incremental Untappd CSV/RSS Sync Endpoints (Editor-Only) ----------

///|
async fn try_record_sync_result(
  status_msg : String,
  report : ImportReport?,
  reset_rss_backoff : Bool,
) -> Unit {
  try {
    let _ = SyncAgentClient::scoped(async fn(sync) {
      sync.record_sync_result(status_msg, report, reset_rss_backoff)
    })
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    _ => ()
  }
}

///|
/// Shared pre-filter + bounded import for Untappd CSV/RSS sync paths:
/// skips unchanged active/ignored venues and already-tombstoned venues BEFORE
/// enforcing `MAX_IMPORT_BATCH_SIZE`, then rolls pre-filtered tombstones into `ImportReport`.
async fn CatalogAgent::import_synced_untappd_places(
  self : Self,
  all_places : Array[Place],
  actor : String,
  source_label : String,
) -> Result[ImportReport, ApiError] {
  let pending : Array[Place] = []
  let mut pre_skipped_tombstoned = 0
  for p in all_places {
    if self.is_place_tombstoned(p) {
      pre_skipped_tombstoned += 1
      continue
    }
    match self.places.get(p.id) {
      Some(old) if old == p => continue
      _ => pending.push(p)
    }
  }
  if pending.length() > MAX_IMPORT_BATCH_SIZE {
    return Err(
      Validation(
        "\{source_label} contains \{pending.length()} new/changed venues (max \{MAX_IMPORT_BATCH_SIZE} per sync). Use `pubs-ingest build` + `pubs-ingest push` for bulk historical imports, or upload a smaller slice.",
      ),
    )
  }
  let report = match self.import_places_internal(pending, actor) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  Ok({
    ..report,
    skipped_tombstoned: report.skipped_tombstoned + pre_skipped_tombstoned,
  })
}

///|
/// Import new check-ins and venues directly from an uploaded Untappd CSV export,
/// matching existing active/ignored venues by name+city+country and strictly respecting tombstones.
#derive.endpoint(post="/sync/untappd-csv")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::sync_untappd_csv(
  self : Self,
  request : UntappdCsvRequest,
  principal : @common.Principal,
) -> Result[ImportReport, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let parsed = match @core.parse_untappd_csv(request.csv_text) {
    Ok(v) => v
    Err(e) => return Err(Validation(e))
  }
  let all_places = untappd_venues_to_places(parsed, self.places)
  let report = match
    self.import_synced_untappd_places(all_places, actor, "Untappd CSV") {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  try_record_sync_result("ok_manual_csv", Some(report), false)
  Ok(report)
}

///|
/// Trigger an immediate Untappd personal RSS feed sync (using an explicit `rss_url`
/// or the saved URL in `SyncAgent`), strictly honoring deletion tombstones.
#derive.endpoint(post="/sync/untappd-rss")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::sync_untappd_rss(
  self : Self,
  request : UntappdRssRequest,
  principal : @common.Principal,
) -> Result[ImportReport, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let url = match request.rss_url {
    Some(u) if !u.trim().is_empty() => u.trim().to_owned()
    _ =>
      match SyncAgentClient::scoped(async fn(sync) { sync.get_rss_url() }) {
        Ok(Some(saved)) => saved
        Ok(None) =>
          return Err(
            Validation(
              "No Untappd RSS URL provided or saved. Pass `rss_url` or configure a schedule first.",
            ),
          )
        Err(e) => return Err(e)
      }
  }
  let parsed = match fetch_and_parse_untappd_rss(url) {
    Ok(v) => v
    Err(e) => {
      try_record_sync_result("error_manual_rss:\{repr(e)}", None, false)
      return Err(e)
    }
  }
  let places = untappd_venues_to_places(parsed, self.places)
  let report = match
    self.import_synced_untappd_places(places, actor, "Untappd RSS") {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  try_record_sync_result("ok_manual_rss", Some(report), true)
  Ok(report)
}

///|
/// Return current `SyncAgent` schedule and last sync report (editor-only; RSS key is masked).
#derive.endpoint(get="/sync/status")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::get_sync_status(
  self : Self,
  principal : @common.Principal,
) -> Result[SyncStatus, ApiError] {
  match require_editor(principal, self.allowed_editor_emails) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  SyncAgentClient::scoped(async fn(sync) { sync.get_status() })
}

///|
/// Configure or disable the durable self-scheduled Untappd RSS sync (`SyncAgent`).
#derive.endpoint(post="/sync/schedule")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::configure_sync_schedule(
  self : Self,
  request : SyncScheduleRequest,
  principal : @common.Principal,
) -> Result[SyncStatus, ApiError] {
  match require_editor(principal, self.allowed_editor_emails) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  SyncAgentClient::scoped(async fn(sync) { sync.configure_schedule(request) })
}

///|
/// Internal RPC entry point invoked exclusively by scheduled `SyncAgent::tick`
/// (not exposed via HTTP, restricted to same-component `SyncAgent` or Golem admin).
/// Converts incoming RSS stubs once and resolves/merges against `self.places` in O(P + V).
pub async fn CatalogAgent::import_scheduled_untappd_places(
  self : Self,
  places : Array[Place],
  principal : @common.Principal,
) -> Result[ImportReport, ApiError] {
  let actor = match require_sync_agent(principal) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let parsed_venues : Array[@core.ParsedUntappdVenue] = []
  for incoming in places {
    parsed_venues.push({
      id: incoming.id,
      name: incoming.name,
      city: incoming.city,
      country: incoming.country,
      lat: incoming.location.map(fn(l) { l.lat }),
      lng: incoming.location.map(fn(l) { l.lng }),
      checkins: incoming.untappd_beers.map(fn(b) {
        {
          checkin_id: b.checkin_id,
          beer_name: b.beer_name,
          brewery_name: b.brewery_name,
          beer_type: b.beer_type,
          abv: b.abv,
          rating: b.rating,
          serving_type: b.serving_type,
          created_at: b.created_at,
          checkin_url: b.checkin_url,
          photo_url: b.photo_url,
        }
      }),
      unique_beers: incoming.untappd_unique_beers,
      avg_rating: incoming.untappd_avg_rating,
      first_seen: incoming.first_seen,
      last_seen: incoming.last_seen,
      photos: incoming.photos,
    })
  }
  let resolved = untappd_venues_to_places(parsed_venues, self.places)
  self.import_synced_untappd_places(resolved, actor, "Scheduled Untappd RSS")
}

// ---------- Full JSON Backup & Restore (Editor-Only) ----------

///|
const BACKUP_FORMAT_TAG : String = "pubs-backup"

///|
const LEGACY_BACKUP_FORMAT_TAG : String = "hops-and-amps-backup"

///|
const BACKUP_SCHEMA_VERSION : Int32 = 1

///|
const MAX_BACKUP_PLACES : Int = 10_000

///|
const MAX_BACKUP_TOMBSTONES : Int = 10_000

///|
const SYNC_HYDRATE_PUB_THRESHOLD : Int = 60

///|
const SYNC_HYDRATE_COUNTRY_THRESHOLD : Int = 15

///|
const BG_HYDRATE_PUB_BATCH : Int = 40

///|
const BG_HYDRATE_COUNTRY_BATCH : Int = 12

///|
fn synthesize_deleted_place_from_tombstone(ts : TombstoneEntry) -> Place {
  {
    id: ts.pub_id,
    status: Deleted,
    name: ts.name,
    category: Other,
    relevance_score: 0,
    sources: [Manual],
    city: ts.city,
    country: ts.country,
    address: None,
    location: None,
    google_place_id: None,
    google_maps_uri: None,
    google_primary_type: None,
    google_types: [],
    business_status: None,
    website: None,
    visit_count: 0,
    first_seen: None,
    last_seen: None,
    total_duration_minutes: 0.0,
    untappd_checkin_count: 0,
    untappd_unique_beers: 0,
    untappd_avg_rating: None,
    untappd_beers: [],
    exposure_mentions: [],
    photos: [],
    flags: [],
    notes: None,
    manually_edited: true,
  }
}

///|
async fn CatalogAgent::hydrate_single_pub(
  self : Self,
  id : String,
  actor : String,
) -> Result[Unit, ApiError] {
  let (place_opt, tombstone_opt) : (Place?, TombstoneEntry?) = match
    self.places.get(id) {
    Some(p) => (Some(p), None)
    None =>
      match self.tombstones.get(id) {
        Some(ts) => {
          let del_place = match self.deleted_places.get(id) {
            Some(dp) => Some(dp)
            None => Some(synthesize_deleted_place_from_tombstone(ts))
          }
          (del_place, Some(ts))
        }
        None => (None, None)
      }
  }
  let rpc_res : Result[Unit, ApiError] = try {
    PubAgentClient::scoped(id, async fn(pub_agent) {
      pub_agent.restore_from_backup(place_opt, tombstone_opt, actor)
    })
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    err => Err(Upstream("PubAgent '\{id}' restore RPC failed: \{repr(err)}"))
  }
  match rpc_res {
    Ok(_) => {
      self.pending_pub_hydrations.remove(id)
      Ok(())
    }
    Err(e) => Err(e)
  }
}

///|
/// On-demand hydration barrier: if a `PubAgent` has pending backup restore state,
/// synchronize it immediately before any per-pub read/mutation executes.
async fn CatalogAgent::ensure_pub_hydrated(
  self : Self,
  id : String,
  actor : String,
) -> Result[Unit, ApiError] {
  if !self.pending_pub_hydrations.contains(id) {
    return Ok(())
  }
  self.hydrate_single_pub(id, actor)
}

///|
async fn CatalogAgent::rebuild_single_country_hierarchy(
  self : Self,
  ck : String,
  cn : String,
) -> Result[Unit, ApiError] {
  let desired_towns : Map[String, (String, Array[PubSummary])] = Map([])
  for _, p in self.places {
    if !is_active_place(p) || place_country_key(p) != ck {
      continue
    }
    let tk = place_town_key(p)
    let tn = place_town_name(p)
    match desired_towns.get(tk) {
      Some((existing_name, arr)) => {
        arr.push(place_to_summary(p))
        desired_towns[tk] = (existing_name, arr)
      }
      None => desired_towns[tk] = (tn, [place_to_summary(p)])
    }
  }
  let existing_towns : Array[TownSummary] = try {
    CountryAgentClient::scoped(ck, async fn(c) { c.list_towns() })
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    err =>
      return Err(
        Upstream("CountryAgent '\{ck}' list_towns RPC failed: \{repr(err)}"),
      )
  }
  for old_t in existing_towns {
    if !desired_towns.contains(old_t.town_key) {
      let clear_res : Result[TownSummary, ApiError] = try {
        TownAgentClient::scoped(ck, old_t.town_key, async fn(t) {
          t.replace_all_pubs(cn, old_t.name, [])
        })
      } catch {
        err if @asyncCore.is_being_cancelled() => raise err
        err =>
          Err(
            Upstream(
              "TownAgent '\{ck}/\{old_t.town_key}' clear RPC failed: \{repr(err)}",
            ),
          )
      }
      match clear_res {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
  }
  let town_summaries : Array[TownSummary] = []
  for tk, entry in desired_towns {
    let (tn, pubs) = entry
    let town_res : Result[TownSummary, ApiError] = try {
      TownAgentClient::scoped(ck, tk, async fn(t) {
        t.replace_all_pubs(cn, tn, pubs)
      })
    } catch {
      err if @asyncCore.is_being_cancelled() => raise err
      err =>
        Err(
          Upstream("TownAgent '\{ck}/\{tk}' replace RPC failed: \{repr(err)}"),
        )
    }
    match town_res {
      Ok(ts) => town_summaries.push(ts)
      Err(e) => return Err(e)
    }
  }
  let country_res : Result[CountrySummary, ApiError] = try {
    CountryAgentClient::scoped(ck, async fn(c) {
      c.replace_all_towns(cn, town_summaries)
    })
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    err =>
      Err(
        Upstream("CountryAgent '\{ck}' replace_all_towns RPC failed: \{repr(err)}"),
      )
  }
  match country_res {
    Ok(_) => {
      self.pending_country_rebuilds.remove(ck)
      Ok(())
    }
    Err(e) => Err(e)
  }
}

///|
fn sanitize_tombstone_for_backup(
  raw : TombstoneEntry,
) -> Result[TombstoneEntry, ApiError] {
  let pid = raw.pub_id.trim().to_owned()
  if !@core.is_safe_place_id(pid) {
    return Err(Validation("Invalid tombstone pub_id '\{raw.pub_id}'"))
  }
  let name = raw.name.trim().to_owned()
  if name.is_empty() {
    return Err(Validation("Tombstone '\{pid}' has an empty name"))
  }
  let keys : Array[String] = []
  for k in raw.identity_keys {
    let t = k.trim().to_owned()
    if !t.is_empty() && !keys.contains(t) && keys.length() < 32 {
      keys.push(t)
    }
  }
  let deleted_at = raw.deleted_at.trim().to_owned()
  let deleted_by = raw.deleted_by.trim().to_owned()
  let trim_opt = fn(opt : String?) -> String? {
    match opt {
      Some(s) => {
        let t = s.trim().to_owned()
        if t.is_empty() { None } else { Some(t) }
      }
      None => None
    }
  }
  Ok({
    pub_id: pid,
    name,
    city: trim_opt(raw.city),
    country: trim_opt(raw.country),
    deleted_at: if deleted_at.is_empty() { now_utc_iso() } else { deleted_at },
    deleted_by: if deleted_by.is_empty() { "backup" } else { deleted_by },
    previous_status: match raw.previous_status {
      Deleted => Included
      other => other
    },
    identity_keys: keys,
  })
}

///|
/// Export the complete catalog state (all active & ignored places, deletion tombstones,
/// recoverable soft-deleted places, manual sequence counter, and non-secret sync schedule)
/// as a versioned JSON `BackupSnapshot` (editor-only).
#derive.endpoint(get="/admin/backup")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::export_backup(
  self : Self,
  principal : @common.Principal,
) -> Result[BackupSnapshot, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let places : Array[Place] = []
  for _, p in self.places {
    places.push(p)
  }
  places.sort_by((a, b) => a.id.compare(b.id))

  let tombstones : Array[TombstoneEntry] = []
  let deleted_places : Array[Place] = []
  for pub_id, ts in self.tombstones {
    tombstones.push(ts)
    match self.deleted_places.get(pub_id) {
      Some(dp) => deleted_places.push({ ..dp, status: Deleted })
      None =>
        // Never query an unhydrated PubAgent whose stale pre-restore data hasn't been wiped yet
        if !self.pending_pub_hydrations.contains(pub_id) {
          // Best-effort fetch from PubAgent for tombstones created before v2 snapshot caching
          let fetched : Place? = try {
            match
              PubAgentClient::scoped(pub_id, async fn(pa) {
                pa.get_deleted_place()
              }) {
              Ok(Some(dp)) => Some({ ..dp, status: Deleted })
              _ => None
            }
          } catch {
            err if @asyncCore.is_being_cancelled() => raise err
            _ => None
          }
          if fetched is Some(dp) {
            self.deleted_places[pub_id] = dp
            deleted_places.push(dp)
          }
        }
    }
  }
  tombstones.sort_by((a, b) => a.pub_id.compare(b.pub_id))
  deleted_places.sort_by((a, b) => a.id.compare(b.id))

  let sync_config : BackupSyncConfig? = try {
    match SyncAgentClient::scoped(async fn(sync) { sync.get_status() }) {
      Ok(st) =>
        Some({
          enabled: st.enabled,
          interval_secs: st.interval_secs,
          rss_url_masked: st.rss_url_masked,
        })
      Err(_) => None
    }
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    _ => None
  }

  Ok({
    format: BACKUP_FORMAT_TAG,
    schema_version: BACKUP_SCHEMA_VERSION,
    exported_at: now_utc_iso(),
    exported_by: actor,
    next_manual_seq: self.next_manual_seq,
    places,
    tombstones,
    deleted_places,
    sync_config,
  })
}

///|
/// Restore the catalog from an exported JSON `BackupSnapshot` (editor-only).
/// Validates the entire backup up front before mutating any state, supports both
/// `ReplaceAll` (full snapshot restore) and `Merge` (non-destructive merge),
/// and synchronizes child `PubAgent`/`TownAgent`/`CountryAgent`/`SyncAgent` actors
/// cleanly (synchronously for small deltas, or via durable background chunks +
/// on-demand hydration barriers for large restores so HTTP requests never time out).
#derive.endpoint(post="/admin/backup/restore")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::restore_backup(
  self : Self,
  request : RestoreBackupRequest,
  principal : @common.Principal,
) -> Result[RestoreReport, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let backup = request.backup
  let fmt = backup.format.trim().to_owned()
  if fmt != BACKUP_FORMAT_TAG && fmt != LEGACY_BACKUP_FORMAT_TAG {
    return Err(
      Validation(
        "Unrecognized backup format '\{backup.format}'. Expected '\{BACKUP_FORMAT_TAG}'.",
      ),
    )
  }
  if backup.schema_version != BACKUP_SCHEMA_VERSION {
    return Err(
      Validation(
        "Unsupported backup schema_version \{backup.schema_version} (supported: \{BACKUP_SCHEMA_VERSION}).",
      ),
    )
  }
  if backup.places.length() > MAX_BACKUP_PLACES {
    return Err(
      Validation(
        "Backup contains \{backup.places.length()} places (max \{MAX_BACKUP_PLACES}).",
      ),
    )
  }
  if backup.tombstones.length() > MAX_BACKUP_TOMBSTONES {
    return Err(
      Validation(
        "Backup contains \{backup.tombstones.length()} tombstones (max \{MAX_BACKUP_TOMBSTONES}).",
      ),
    )
  }
  if backup.deleted_places.length() > MAX_BACKUP_TOMBSTONES {
    return Err(
      Validation(
        "Backup contains \{backup.deleted_places.length()} deleted_places (max \{MAX_BACKUP_TOMBSTONES}).",
      ),
    )
  }
  if backup.next_manual_seq < 1 || backup.next_manual_seq > 1_000_000_000 {
    return Err(
      Validation("Backup next_manual_seq must be between 1 and 1000000000."),
    )
  }

  // Phase 1: Validate & sanitize every entry before mutating ANY live state
  let clean_places : Map[String, Place] = Map([])
  for raw_p in backup.places {
    let p = match sanitize_place(raw_p) {
      Ok(ok_p) => ok_p
      Err(e) => return Err(e)
    }
    if p.status == Deleted {
      return Err(
        Validation(
          "Backup place '\{p.id}' has status Deleted; deleted venues belong in tombstones/deleted_places.",
        ),
      )
    }
    if clean_places.contains(p.id) {
      return Err(Validation("Backup contains duplicate place id '\{p.id}'."))
    }
    clean_places[p.id] = p
  }
  let clean_tombstones : Map[String, TombstoneEntry] = Map([])
  for raw_t in backup.tombstones {
    let ts = match sanitize_tombstone_for_backup(raw_t) {
      Ok(ok_t) => ok_t
      Err(e) => return Err(e)
    }
    if clean_tombstones.contains(ts.pub_id) {
      return Err(
        Validation("Backup contains duplicate tombstone pub_id '\{ts.pub_id}'."),
      )
    }
    if clean_places.contains(ts.pub_id) {
      return Err(
        Validation(
          "Backup contains venue '\{ts.pub_id}' in both places and tombstones.",
        ),
      )
    }
    clean_tombstones[ts.pub_id] = ts
  }
  let clean_deleted : Map[String, Place] = Map([])
  for raw_dp in backup.deleted_places {
    let dp = match sanitize_place(raw_dp) {
      Ok(ok_dp) => { ..ok_dp, status: Deleted }
      Err(e) => return Err(e)
    }
    if clean_deleted.contains(dp.id) {
      return Err(
        Validation("Backup contains duplicate deleted_places id '\{dp.id}'."),
      )
    }
    if clean_tombstones.contains(dp.id) {
      clean_deleted[dp.id] = dp
    }
  }

  // Phase 2: Compute exact target maps & deltas against current state
  let next_places : Map[String, Place] = Map([])
  let next_tombstones : Map[String, TombstoneEntry] = Map([])
  let next_deleted : Map[String, Place] = Map([])
  match request.mode {
    ReplaceAll => {
      for id, p in clean_places {
        next_places[id] = p
      }
      for id, ts in clean_tombstones {
        next_tombstones[id] = ts
      }
      for id, dp in clean_deleted {
        next_deleted[id] = dp
      }
    }
    Merge => {
      for id, p in self.places {
        next_places[id] = p
      }
      for id, ts in self.tombstones {
        next_tombstones[id] = ts
      }
      for id, dp in self.deleted_places {
        next_deleted[id] = dp
      }
      // Apply tombstones from backup (superseding any matching active place while preserving its record for Trash restore)
      for id, ts in clean_tombstones {
        let prev_active = next_places.get(id)
        next_places.remove(id)
        next_tombstones[id] = ts
        match clean_deleted.get(id) {
          Some(dp) => next_deleted[id] = dp
          None =>
            if prev_active is Some(old_p) {
              next_deleted[id] = { ..old_p, status: Deleted }
            }
        }
      }
      // Apply places from backup (restoring any previously tombstoned IDs that are active in backup)
      for id, p in clean_places {
        next_tombstones.remove(id)
        next_deleted.remove(id)
        next_places[id] = p
      }
    }
  }

  let dirty_pubs : Map[String, Bool] = Map([])
  let dirty_countries : Map[String, String] = Map([])
  let mut places_removed = 0

  let mark_country = fn(p : Place) {
    let ck = place_country_key(p)
    let cn = place_country_name(p)
    if !dirty_countries.contains(ck) {
      dirty_countries[ck] = cn
    }
  }

  // Detect removed or changed active/ignored places
  for id, old_p in self.places {
    match next_places.get(id) {
      None => {
        places_removed += 1
        dirty_pubs[id] = true
        if is_active_place(old_p) {
          mark_country(old_p)
        }
      }
      Some(new_p) if new_p != old_p => {
        dirty_pubs[id] = true
        if is_active_place(old_p) {
          mark_country(old_p)
        }
        if is_active_place(new_p) {
          mark_country(new_p)
        }
      }
      _ => ()
    }
  }
  // Detect newly added places
  for id, new_p in next_places {
    if !self.places.contains(id) {
      dirty_pubs[id] = true
      if is_active_place(new_p) {
        mark_country(new_p)
      }
    }
  }
  // Detect added/changed/removed tombstones or deleted_places
  for id, old_ts in self.tombstones {
    match next_tombstones.get(id) {
      None => dirty_pubs[id] = true
      Some(new_ts) if new_ts != old_ts ||
        self.deleted_places.get(id) != next_deleted.get(id) =>
        dirty_pubs[id] = true
      _ => ()
    }
  }
  for id, _ in next_tombstones {
    if !self.tombstones.contains(id) {
      dirty_pubs[id] = true
    }
  }

  // Phase 3: Commit authoritative CatalogAgent state atomically
  self.places.clear()
  for id, p in next_places {
    self.places[id] = p
  }
  self.tombstones.clear()
  for id, ts in next_tombstones {
    self.tombstones[id] = ts
  }
  self.deleted_places.clear()
  for id, dp in next_deleted {
    self.deleted_places[id] = dp
  }
  match request.mode {
    ReplaceAll => self.next_manual_seq = backup.next_manual_seq
    Merge =>
      if backup.next_manual_seq > self.next_manual_seq {
        self.next_manual_seq = backup.next_manual_seq
      }
  }
  self.rebuild_tombstone_index()

  // Merge new dirty targets into pending hydration sets and bump generation
  for id, _ in dirty_pubs {
    self.pending_pub_hydrations[id] = true
  }
  for ck, cn in dirty_countries {
    self.pending_country_rebuilds[ck] = cn
  }
  self.hydration_generation += 1
  self.hydration_fail_streak = 0
  let cur_gen = self.hydration_generation

  // Phase 4: Reconcile SyncAgent schedule on ReplaceAll only (Merge must not pause/overwrite live sync schedules)
  let warnings : Array[String] = []
  let mut sync_schedule_updated = false
  if request.mode == ReplaceAll && backup.sync_config is Some(sc) {
    let cur_sync_res : Result[SyncStatus, ApiError] = try {
      SyncAgentClient::scoped(async fn(sync) { sync.get_status() })
    } catch {
      err if @asyncCore.is_being_cancelled() => raise err
      err => Err(Upstream("SyncAgent RPC failed: \{repr(err)}"))
    }
    match cur_sync_res {
      Ok(cur_st) => {
        let want_enabled = if sc.enabled && !cur_st.rss_configured {
          warnings.push(
            "Scheduled Untappd RSS sync was kept paused because RSS feed credentials are omitted from backups. Re-enter your RSS URL in Sync to re-enable it.",
          )
          false
        } else {
          sc.enabled
        }
        let sched_req : SyncScheduleRequest = {
          rss_url: None,
          enabled: want_enabled,
          interval_secs: sc.interval_secs,
        }
        let upd_res : Result[SyncStatus, ApiError] = try {
          SyncAgentClient::scoped(async fn(sync) {
            sync.configure_schedule(sched_req)
          })
        } catch {
          err if @asyncCore.is_being_cancelled() => raise err
          err => Err(Upstream("SyncAgent schedule update failed: \{repr(err)}"))
        }
        match upd_res {
          Ok(_) => sync_schedule_updated = true
          Err(e) =>
            warnings.push("Could not restore sync schedule: \{repr(e)}")
        }
      }
      Err(e) =>
        warnings.push("Could not inspect current sync status: \{repr(e)}")
    }
  }

  // Phase 5: Hydrate child PubAgent/TownAgent/CountryAgent actors
  let mut background_hydration_queued = false
  let pending_pubs_count = self.pending_pub_hydrations.length()
  let pending_countries_count = self.pending_country_rebuilds.length()
  if pending_pubs_count <= SYNC_HYDRATE_PUB_THRESHOLD &&
    pending_countries_count <= SYNC_HYDRATE_COUNTRY_THRESHOLD {
    let pub_ids : Array[String] = []
    for id, _ in self.pending_pub_hydrations {
      pub_ids.push(id)
    }
    for id in pub_ids {
      match self.hydrate_single_pub(id, actor) {
        Ok(_) => ()
        Err(e) => warnings.push("PubAgent '\{id}' hydration deferred: \{repr(e)}")
      }
    }
    let country_pairs : Array[(String, String)] = []
    for ck, cn in self.pending_country_rebuilds {
      country_pairs.push((ck, cn))
    }
    for pair in country_pairs {
      let (ck, cn) = pair
      match self.rebuild_single_country_hierarchy(ck, cn) {
        Ok(_) => ()
        Err(e) =>
          warnings.push("CountryAgent '\{ck}' rebuild deferred: \{repr(e)}")
      }
    }
    if !self.pending_pub_hydrations.is_empty() ||
      !self.pending_country_rebuilds.is_empty() {
      background_hydration_queued = true
      try {
        CatalogAgentClient::scoped(client => {
          let now = @systemClock.now()
          client.schedule_hydrate_backup_batch(
            @systemClock.Instant::{ seconds: now.seconds + 1L, nanoseconds: 0 },
            cur_gen,
            actor,
          )
        })
      } catch {
        err if @asyncCore.is_being_cancelled() => raise err
        err =>
          warnings.push(
            "Background hydration scheduling failed (will hydrate on demand): \{repr(err)}",
          )
      }
    }
  } else {
    background_hydration_queued = true
    try {
      CatalogAgentClient::scoped(client => {
        let now = @systemClock.now()
        client.schedule_hydrate_backup_batch(
          @systemClock.Instant::{ seconds: now.seconds + 1L, nanoseconds: 0 },
          cur_gen,
          actor,
        )
      })
    } catch {
      err if @asyncCore.is_being_cancelled() => raise err
      err =>
        warnings.push(
          "Background hydration scheduling failed (will hydrate on demand): \{repr(err)}",
        )
    }
  }

  Ok({
    places_restored: clean_places.length(),
    places_removed,
    tombstones_restored: clean_tombstones.length(),
    sync_schedule_updated,
    background_hydration_queued,
    warnings,
  })
}

///|
/// Internal durable background worker draining `pending_pub_hydrations` and
/// `pending_country_rebuilds` in bounded batches after a large backup restore.
/// Guarded by `require_internal_caller`, generation fencing (`hydration_generation`),
/// and bounded exponential backoff on zero-progress batches.
pub async fn CatalogAgent::hydrate_backup_batch(
  self : Self,
  expected_generation : Int,
  actor : String,
  principal : @common.Principal,
) -> Result[Unit, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if expected_generation != self.hydration_generation {
    return Ok(())
  }
  let mut did_work = false
  if !self.pending_pub_hydrations.is_empty() {
    let batch : Array[String] = []
    for id, _ in self.pending_pub_hydrations {
      batch.push(id)
      if batch.length() >= BG_HYDRATE_PUB_BATCH {
        break
      }
    }
    for id in batch {
      if expected_generation != self.hydration_generation {
        return Ok(())
      }
      if self.hydrate_single_pub(id, actor) is Ok(_) {
        did_work = true
      } else if self.pending_pub_hydrations.contains(id) {
        // Rotate failed ID to the back so permanently failing pubs cannot saturate the queue head.
        self.pending_pub_hydrations.remove(id)
        self.pending_pub_hydrations[id] = true
      }
    }
  }
  // Always drain countries too so a single stuck pub cannot starve hierarchy rebuilds.
  if !self.pending_country_rebuilds.is_empty() {
    let batch : Array[(String, String)] = []
    for ck, cn in self.pending_country_rebuilds {
      batch.push((ck, cn))
      if batch.length() >= BG_HYDRATE_COUNTRY_BATCH {
        break
      }
    }
    for pair in batch {
      if expected_generation != self.hydration_generation {
        return Ok(())
      }
      let (ck, cn) = pair
      if self.rebuild_single_country_hierarchy(ck, cn) is Ok(_) {
        did_work = true
      }
    }
  }
  if expected_generation != self.hydration_generation {
    return Ok(())
  }
  if !self.pending_pub_hydrations.is_empty() ||
    !self.pending_country_rebuilds.is_empty() {
    if did_work {
      self.hydration_fail_streak = 0
    } else {
      self.hydration_fail_streak += 1
    }
    // Cap consecutive zero-progress batches at 6 to prevent unbounded retry storms;
    // remaining pubs still hydrate on-demand via `ensure_pub_hydrated`.
    if self.hydration_fail_streak <= 6 {
      let delay : Int64 = if did_work {
        1L
      } else {
        let mut backoff = 5L
        let mut step = 1
        while step < self.hydration_fail_streak {
          backoff = backoff * 2L
          step += 1
        }
        backoff
      }
      try {
        CatalogAgentClient::scoped(client => {
          let now = @systemClock.now()
          client.schedule_hydrate_backup_batch(
            @systemClock.Instant::{ seconds: now.seconds + delay, nanoseconds: 0 },
            expected_generation,
            actor,
          )
        })
      } catch {
        err if @asyncCore.is_being_cancelled() => raise err
        _ => ()
      }
    }
  }
  Ok(())
}
