///|
/// Cohesive encapsulated state sub-structs for `CatalogAgent` (`TombstoneIndex`,
/// `HydrationQueue`) and type-safe `CountryKey` / `TownKey` agent RPC helpers.

///|
/// Encapsulates authoritative deletion tombstones together with their derived
/// `by_key` reverse index so the two maps can never fall out of sync.
priv struct TombstoneIndex {
  entries : Map[String, TombstoneEntry]
  by_key : Map[String, String]
}

///|
fn TombstoneIndex::new() -> TombstoneIndex {
  { entries: Map([]), by_key: Map([]) }
}

///|
fn TombstoneIndex::from_map(
  entries : Map[String, TombstoneEntry],
) -> TombstoneIndex {
  let idx : TombstoneIndex = { entries, by_key: Map([]) }
  idx.rebuild_index()
  idx
}

///|
fn entry_has_name_blocking(entry : TombstoneEntry) -> Bool {
  entry.identity_keys.iter().any(fn(k) { k.has_prefix("name:") })
}

///|
fn TombstoneIndex::index_entry(
  self : Self,
  pub_id : String,
  entry : TombstoneEntry,
) -> Unit {
  self.by_key[pub_id] = pub_id
  for k in entry.identity_keys {
    if !k.is_empty() {
      self.by_key[k] = pub_id
    }
  }
  // Only synthesize the normalized-country fallback key when name-blocking has NOT
  // been explicitly cleared via `clear_colliding_name_keys`.
  if entry_has_name_blocking(entry) {
    let ns = slug_key(entry.name)
    let cs = slug_key(entry.city.unwrap_or(""))
    let cos = slug_key(@domain.normalize_country(entry.country.unwrap_or("")))
    if !ns.is_empty() && (!cs.is_empty() || !cos.is_empty()) {
      self.by_key["name:\{ns}|\{cs}|\{cos}"] = pub_id
    }
  }
}

///|
fn TombstoneIndex::rebuild_index(self : Self) -> Unit {
  self.by_key.clear()
  for pub_id, entry in self.entries {
    self.index_entry(pub_id, entry)
  }
}

///|
fn TombstoneIndex::entries_map(self : Self) -> Map[String, TombstoneEntry] {
  self.entries
}

///|
fn TombstoneIndex::contains(self : Self, pub_id : String) -> Bool {
  self.entries.contains(pub_id)
}

///|
fn TombstoneIndex::get(self : Self, pub_id : String) -> TombstoneEntry? {
  self.entries.get(pub_id)
}

///|
fn TombstoneIndex::find_by_key(self : Self, key : String) -> String? {
  self.by_key.get(key)
}

///|
fn TombstoneIndex::values(self : Self) -> Array[TombstoneEntry] {
  let out : Array[TombstoneEntry] = []
  for _, entry in self.entries {
    out.push(entry)
  }
  out
}

///|
fn TombstoneIndex::register(self : Self, entry : TombstoneEntry) -> Unit {
  let replacing = self.entries.contains(entry.pub_id)
  self.entries[entry.pub_id] = entry
  if replacing {
    // Full rebuild ensures any removed keys from the previous entry are evicted cleanly
    self.rebuild_index()
  } else {
    self.index_entry(entry.pub_id, entry)
  }
}

///|
fn TombstoneIndex::unregister(self : Self, pub_id : String) -> Unit {
  self.entries.remove(pub_id)
  // Rebuild from authoritative map so shared identity keys of other tombstones are preserved
  self.rebuild_index()
}

///|
fn TombstoneIndex::replace_all(
  self : Self,
  next : Map[String, TombstoneEntry],
) -> Unit {
  self.entries.clear()
  for id, ts in next {
    self.entries[id] = ts
  }
  self.rebuild_index()
}

///|
fn TombstoneIndex::is_place_blocked(
  self : Self,
  p : Place,
  is_already_live : Bool,
) -> Bool {
  if self.entries.contains(p.id) {
    return true
  }
  // Never let another tombstone's name key block updates to an already-live venue ID
  if is_already_live {
    return false
  }
  for k in identity_keys_for_place(p) {
    if self.by_key.contains(k) {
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
    for _, ts in self.entries {
      if slug_key(ts.name) == ns {
        let ts_locationless = slug_key(ts.city.unwrap_or("")).is_empty() &&
          slug_key(@domain.normalize_country(ts.country.unwrap_or(""))).is_empty()
        if ts_locationless ||
          (incoming_locationless && entry_has_name_blocking(ts)) {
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
fn TombstoneIndex::clear_colliding_name_keys(self : Self, p : Place) -> Unit {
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
  for pub_id, entry in self.entries {
    // Match both stored `name:` keys AND synthesized normalized-country keys
    // (so legacy/localized-country tombstones like `Italia` also clear cleanly).
    let mut collides = false
    for ek in entry.identity_keys {
      if name_keys.contains(ek) {
        collides = true
        break
      }
    }
    if !collides && entry_has_name_blocking(entry) {
      let ns = slug_key(entry.name)
      let cs = slug_key(entry.city.unwrap_or(""))
      let cos = slug_key(@domain.normalize_country(entry.country.unwrap_or("")))
      if !ns.is_empty() && (!cs.is_empty() || !cos.is_empty()) {
        if name_keys.contains("name:\{ns}|\{cs}|\{cos}") {
          collides = true
        }
      }
    }
    if collides {
      let filtered : Array[String] = []
      for ek in entry.identity_keys {
        if !ek.has_prefix("name:") {
          filtered.push(ek)
        }
      }
      changed = true
      updates.push((pub_id, { ..entry, identity_keys: filtered }))
    }
  }
  if changed {
    for pair in updates {
      let (pid, updated_entry) = pair
      self.entries[pid] = updated_entry
    }
    self.rebuild_index()
  }
}

///|
/// Encapsulates durable background backup-hydration queues, generation fencing,
/// and exponential retry backoff for `CatalogAgent`.
priv struct HydrationQueue {
  pending_pubs : Map[String, Bool]
  pending_countries : Map[String, String]
  mut generation : Int
  mut fail_streak : Int
}

///|
fn HydrationQueue::new() -> HydrationQueue {
  {
    pending_pubs: Map([]),
    pending_countries: Map([]),
    generation: 0,
    fail_streak: 0,
  }
}

///|
fn HydrationQueue::from_snapshot(
  pending_pubs : Map[String, Bool],
  pending_countries : Map[String, String],
  generation : Int,
) -> HydrationQueue {
  { pending_pubs, pending_countries, generation, fail_streak: 0 }
}

///|
fn HydrationQueue::pending_pubs_map(self : Self) -> Map[String, Bool] {
  self.pending_pubs
}

///|
fn HydrationQueue::pending_countries_map(self : Self) -> Map[String, String] {
  self.pending_countries
}

///|
fn HydrationQueue::generation(self : Self) -> Int {
  self.generation
}

///|
fn HydrationQueue::is_current(self : Self, expected_gen : Int) -> Bool {
  expected_gen == self.generation
}

///|
fn HydrationQueue::is_empty(self : Self) -> Bool {
  self.pending_pubs.is_empty() && self.pending_countries.is_empty()
}

///|
fn HydrationQueue::pub_count(self : Self) -> Int {
  self.pending_pubs.length()
}

///|
fn HydrationQueue::country_count(self : Self) -> Int {
  self.pending_countries.length()
}

///|
fn HydrationQueue::has_pending_pub(self : Self, id : String) -> Bool {
  self.pending_pubs.contains(id)
}

///|
fn HydrationQueue::enqueue(
  self : Self,
  dirty_pubs : Map[String, Bool],
  dirty_countries : Map[String, String],
) -> Int {
  for id, _ in dirty_pubs {
    self.pending_pubs[id] = true
  }
  for ck, cn in dirty_countries {
    self.pending_countries[ck] = cn
  }
  self.generation += 1
  self.fail_streak = 0
  self.generation
}

///|
fn HydrationQueue::mark_pub_done(self : Self, id : String) -> Unit {
  self.pending_pubs.remove(id)
}

///|
fn HydrationQueue::rotate_failed_pub(self : Self, id : String) -> Unit {
  if self.pending_pubs.contains(id) {
    self.pending_pubs.remove(id)
    self.pending_pubs[id] = true
  }
}

///|
fn HydrationQueue::mark_country_done(self : Self, ck : String) -> Unit {
  self.pending_countries.remove(ck)
}

///|
fn HydrationQueue::rotate_failed_country(self : Self, ck : String) -> Unit {
  if self.pending_countries.get(ck) is Some(cn) {
    self.pending_countries.remove(ck)
    self.pending_countries[ck] = cn
  }
}

///|
fn HydrationQueue::take_pub_batch(self : Self, limit : Int) -> Array[String] {
  let batch : Array[String] = []
  for id, _ in self.pending_pubs {
    batch.push(id)
    if limit > 0 && batch.length() >= limit {
      break
    }
  }
  batch
}

///|
fn HydrationQueue::take_country_batch(
  self : Self,
  limit : Int,
) -> Array[(String, String)] {
  let batch : Array[(String, String)] = []
  for ck, cn in self.pending_countries {
    batch.push((ck, cn))
    if limit > 0 && batch.length() >= limit {
      break
    }
  }
  batch
}

///|
/// Update failure streak after a background hydration batch and return `Some(delay_secs)`
/// when another retry batch should be scheduled (or `None` when queue is empty or
/// capped at 6 consecutive zero-progress batches).
fn HydrationQueue::next_retry_delay(self : Self, did_work : Bool) -> Int64? {
  if self.is_empty() {
    return None
  }
  if did_work {
    self.fail_streak = 0
    return Some(1L)
  }
  self.fail_streak += 1
  if self.fail_streak > 6 {
    return None
  }
  let mut backoff = 5L
  let mut step = 1
  while step < self.fail_streak {
    backoff = backoff * 2L
    step += 1
  }
  Some(backoff)
}

///|
/// Strongly typed RPC wrapper for `TownAgentClient` preventing `(country_key, town_key)` transposition.
async fn[T] with_town_agent(
  ck : @domain.CountryKey,
  tk : @domain.TownKey,
  f : async (TownAgentClient) -> T,
) -> T {
  TownAgentClient::scoped(ck.as_str(), tk.as_str(), f)
}

///|
/// Strongly typed RPC wrapper for `CountryAgentClient` using `@domain.CountryKey`.
async fn[T] with_country_agent(
  ck : @domain.CountryKey,
  f : async (CountryAgentClient) -> T,
) -> T {
  CountryAgentClient::scoped(ck.as_str(), f)
}

///|
/// Strongly typed RPC wrapper for `PubAgentClient` using `@domain.PlaceId`.
async fn[T] with_pub_agent(
  id : @domain.PlaceId,
  f : async (PubAgentClient) -> T,
) -> T {
  PubAgentClient::scoped(id.as_str(), f)
}
