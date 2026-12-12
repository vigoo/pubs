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
    let cos = slug_key(@domain.normalize_country(entry.country.unwrap_or("")))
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
      slug_key(@domain.normalize_country(p.country.unwrap_or(""))).is_empty()
    for _, ts in self.tombstones {
      if slug_key(ts.name) == ns {
        if incoming_locationless {
          return true
        }
        let ts_locationless = slug_key(ts.city.unwrap_or("")).is_empty() &&
          slug_key(@domain.normalize_country(ts.country.unwrap_or(""))).is_empty()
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

