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
#derive.mount_auth(true)
pub struct CatalogAgent {
  priv allowed_editor_emails : Array[String]
  priv places : Map[String, Place]
  priv tombstones : TombstoneIndex
  priv deleted_places : Map[String, Place]
  priv hydration : HydrationQueue
  priv mut next_manual_seq : Int
  priv mut users_synced : Bool
  priv known_users : Map[String, Bool]
  priv banned_emails : Map[String, String]
}

///|
fn CatalogAgent::new(config : @config.Config[CatalogConfig]) -> CatalogAgent {
  {
    allowed_editor_emails: config.value.allowed_editor_emails,
    places: Map([]),
    tombstones: TombstoneIndex::new(),
    deleted_places: Map([]),
    hydration: HydrationQueue::new(),
    next_manual_seq: 1,
    users_synced: false,
    known_users: Map([]),
    banned_emails: Map([]),
  }
}

///|
pub impl @agents.Snapshottable for CatalogAgent with save_snapshot(self) {
  let snap : CatalogSnapshotV2 = {
    version: 2,
    places: self.places,
    tombstones: self.tombstones.entries_map(),
    deleted_places: self.deleted_places,
    pending_pub_hydrations: self.hydration.pending_pubs_map(),
    pending_country_rebuilds: self.hydration.pending_countries_map(),
    hydration_generation: self.hydration.generation(),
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
        tombstones: TombstoneIndex::from_map(snap.tombstones),
        deleted_places: Map([]),
        hydration: HydrationQueue::new(),
        next_manual_seq: snap.next_manual_seq,
        users_synced: false,
        known_users: Map([]),
        banned_emails: Map([]),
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
        tombstones: TombstoneIndex::from_map(snap.tombstones),
        deleted_places: snap.deleted_places,
        hydration: HydrationQueue::from_snapshot(
          snap.pending_pub_hydrations,
          snap.pending_country_rebuilds,
          snap.hydration_generation,
        ),
        next_manual_seq: snap.next_manual_seq,
        users_synced: false,
        known_users: Map([]),
        banned_emails: Map([]),
      }
    }
    other => return Err("Unsupported CatalogAgent snapshot version: \{other}")
  }
  Ok(agent)
}

///|
fn CatalogAgent::register_tombstone(
  self : Self,
  entry : TombstoneEntry,
) -> Unit {
  self.tombstones.register(entry)
}

///|
fn CatalogAgent::unregister_tombstone(self : Self, pub_id : String) -> Unit {
  self.tombstones.unregister(pub_id)
}

///|
fn CatalogAgent::is_place_tombstoned(self : Self, p : Place) -> Bool {
  self.tombstones.is_place_blocked(p, self.places.contains(p.id))
}

///|
fn CatalogAgent::clear_colliding_name_tombstones(
  self : Self,
  p : Place,
) -> Unit {
  self.tombstones.clear_colliding_name_keys(p)
}

// ---------- Authenticated Read-Only Endpoints (Login Required + Ban Enforced) ----------

///|
/// Return the full list of active craft beer places, rock clubs, and pubs (requires login).
#derive.prompt_hint("Fetch the complete catalog of active craft beer pubs, rock clubs, and bars")
#derive.endpoint(get="/catalog")
pub async fn CatalogAgent::get_catalog(
  self : Self,
  principal : @common.Principal,
) -> Result[Array[Place], ApiError] {
  match self.require_reader(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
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
  Ok(out)
}

///|
/// List all countries represented in the catalog with active pub and town counts (requires login).
#derive.prompt_hint("List countries in the Pubs catalog with pub and town counts")
#derive.endpoint(get="/countries")
pub async fn CatalogAgent::list_countries(
  self : Self,
  principal : @common.Principal,
) -> Result[Array[CountrySummary], ApiError] {
  match self.require_reader(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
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
  Ok(out)
}

///|
/// List towns inside a country from the materialized read-model (requires login).
#derive.prompt_hint("List towns and venue counts inside a specific country key (e.g. italy)")
#derive.endpoint(get="/countries/{country_key}/towns")
pub async fn CatalogAgent::get_country_towns(
  self : Self,
  country_key : String,
  principal : @common.Principal,
) -> Result[Array[TownSummary], ApiError] {
  match self.require_reader(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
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
  Ok(out)
}

///|
/// List pub summaries inside a specific `(country_key, town_key)` (requires login).
#derive.prompt_hint("List craft beer pubs and rock clubs in a specific country and town")
#derive.endpoint(get="/countries/{country_key}/towns/{town_key}/pubs")
pub async fn CatalogAgent::get_town_pubs(
  self : Self,
  country_key : String,
  town_key : String,
  principal : @common.Principal,
) -> Result[Array[PubSummary], ApiError] {
  match self.require_reader(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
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
  Ok(out)
}

///|
/// Search venues by free-text query, optional category, and optional country (requires login).
#derive.prompt_hint("Search craft beer pubs and rock clubs by name, city, country, beer, or notes")
#derive.endpoint(get="/search?q={query}&category={category}&country={country}")
pub async fn CatalogAgent::search_places(
  self : Self,
  query : String?,
  category : String?,
  country : String?,
  principal : @common.Principal,
) -> Result[Array[Place], ApiError] {
  match self.require_reader(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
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
          None => return Ok([])
        }
      }
    }
    None => None
  }
  let country_filter = match country {
    Some(c) => {
      let t = c.trim().to_owned()
      if t.is_empty() { None } else { Some((t.to_lower(), slug_key(t))) }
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
  Ok(out)
}

///|
/// Get full details for a single active venue by ID (requires login).
#derive.prompt_hint("Get full details, beers, blog mentions, and metadata for a venue by ID")
#derive.endpoint(get="/places/{id}")
pub async fn CatalogAgent::get_place(
  self : Self,
  id : String,
  principal : @common.Principal,
) -> Result[Place?, ApiError] {
  match self.require_reader(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.places.get(id) {
    Some(p) if is_active_place(p) => Ok(Some(p))
    _ => Ok(None)
  }
}

// ---------- Auth Endpoints ----------

///|
/// Return current authenticated session identity, record the login in `UserDirectoryAgent`,
/// and report whether the user is an admin (`can_edit`) or banned (`banned`).
/// Returns HTTP 401 when unauthenticated (`mount_auth(true)`).
#derive.endpoint(get="/auth/me")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::auth_me(
  self : Self,
  principal : @common.Principal,
) -> Result[SessionInfo, ApiError] {
  self.authorize_reader(principal, count_login=true)
}

