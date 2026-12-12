///|
/// Mutually exclusive lifecycle state for a single `PubAgent`.
/// Makes illegal combinations (such as a tombstoned pub with a pending enrichment
/// or an active pub with a tombstone) unrepresentable at compile time.
#derive(ToJson, FromJson)
priv enum PubState {
  Empty
  Active(place~ : Place, pending_enrichment~ : EnrichmentProposal?)
  Tombstoned(tombstone~ : TombstoneEntry, archived_place~ : Place?)
}

///|
/// Closed set of auditable mutations recorded in `PubAgent.edit_log`.
priv enum AuditAction {
  Create
  Patch
  Delete
  Restore
  Import
  ImportMerge
  EnrichPropose
  EnrichApply
  EnrichDiscard
  BackupRestore
  BackupClear
}

///|
fn AuditAction::to_wire(self : AuditAction) -> String {
  match self {
    Create => "create"
    Patch => "patch"
    Delete => "delete"
    Restore => "restore"
    Import => "import"
    ImportMerge => "import_merge"
    EnrichPropose => "enrich_propose"
    EnrichApply => "enrich_apply"
    EnrichDiscard => "enrich_discard"
    BackupRestore => "backup_restore"
    BackupClear => "backup_clear"
  }
}

///|
/// Legacy flat v1 snapshot layout retained for backward-compatible decoding.
#derive(FromJson)
priv struct PubSnapshotV1 {
  id : String
  place : Place?
  tombstone : TombstoneEntry?
  pending_enrichment : EnrichmentProposal?
  edit_log : Array[EditAuditEntry]
}

///|
/// Versioned v2 snapshot layout storing the algebraic `PubState`.
#derive(ToJson, FromJson)
priv struct PubSnapshotV2 {
  version : Int
  id : String
  state : PubState
  edit_log : Array[EditAuditEntry]
}

///|
/// Durable entity agent representing a single craft beer pub, rock club, or bar.
/// Holds the authoritative `PubState` lifecycle ADT and a bounded edit audit log.
#derive.agent(snapshotting="every_n(10)")
pub struct PubAgent {
  priv id : String
  priv mut state : PubState
  priv edit_log : Array[EditAuditEntry]
}

///|
fn PubAgent::new(id : String) -> PubAgent {
  { id, state: Empty, edit_log: [] }
}

///|
pub impl @agents.Snapshottable for PubAgent with save_snapshot(self) {
  let snap : PubSnapshotV2 = {
    version: 2,
    id: self.id,
    state: self.state,
    edit_log: self.edit_log,
  }
  @utf8.encode(ToJson::to_json(snap).stringify())
}

///|
pub fn PubAgent::load_snapshot(
  bytes : Bytes,
  context : @agents.SnapshotRestoreContext,
) -> Result[PubAgent, String] {
  let expected_id : String = context.identity(0) catch {
    e =>
      return Err(
        "Failed to read PubAgent identity from restore context: \{repr(e)}",
      )
  }
  let text = @utf8.decode(bytes) catch {
    e => return Err("Invalid UTF-8 in PubAgent snapshot: \{repr(e)}")
  }
  let json = @json.parse(text) catch {
    e => return Err("Invalid JSON in PubAgent snapshot: \{repr(e)}")
  }
  let version_opt = match json {
    Object(obj) =>
      match obj.get("version") {
        Some(Number(n, ..)) => Some(n.to_int())
        _ => None
      }
    _ => return Err("PubAgent snapshot root must be a JSON object")
  }
  match version_opt {
    Some(2) => {
      let snap : PubSnapshotV2 = @json.from_json(json) catch {
        e => return Err("Incompatible PubAgent v2 snapshot schema: \{repr(e)}")
      }
      if snap.id != expected_id {
        return Err(
          "PubAgent snapshot id '\{snap.id}' does not match agent identity '\{expected_id}'",
        )
      }
      Ok({ id: snap.id, state: snap.state, edit_log: snap.edit_log })
    }
    None => {
      let snap : PubSnapshotV1 = @json.from_json(json) catch {
        e => return Err("Incompatible PubAgent v1 snapshot schema: \{repr(e)}")
      }
      if snap.id != expected_id {
        return Err(
          "PubAgent v1 snapshot id '\{snap.id}' does not match agent identity '\{expected_id}'",
        )
      }
      let state : PubState = match (snap.tombstone, snap.place) {
        (Some(ts), archived) =>
          Tombstoned(
            tombstone=ts,
            archived_place=archived.map(fn(p) { { ..p, status: Deleted } }),
          )
        (None, Some(p)) if p.status != Deleted =>
          Active(place=p, pending_enrichment=snap.pending_enrichment)
        _ => Empty
      }
      Ok({ id: snap.id, state, edit_log: snap.edit_log })
    }
    Some(other) => Err("Unsupported PubAgent snapshot version: \{other}")
  }
}

///|
const MAX_EDIT_LOG_ENTRIES : Int = 200

///|
fn PubAgent::append_audit(
  self : Self,
  actor : String,
  action : AuditAction,
  summary : String,
) -> Unit {
  if self.edit_log.length() >= MAX_EDIT_LOG_ENTRIES {
    let _ = self.edit_log.remove(0)
  }
  self.edit_log.push({
    timestamp: now_utc_iso(),
    actor,
    action: action.to_wire(),
    summary,
  })
}

///|
/// Return the authoritative `Place` record (None if never created, ignored, or deleted).
#derive.read_only
pub fn PubAgent::get_place(self : Self) -> Place? {
  match self.state {
    Active(place~, ..) if is_active_place(place) => Some(place)
    _ => None
  }
}

///|
/// Return the tombstone record if this pub has been deleted (internal/admin only).
pub fn PubAgent::get_tombstone(
  self : Self,
  principal : @common.Principal,
) -> Result[TombstoneEntry?, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => Err(e)
    Ok(_) =>
      match self.state {
        Tombstoned(tombstone~, ..) => Ok(Some(tombstone))
        Empty | Active(..) => Ok(None)
      }
  }
}

///|
/// Return the soft-deleted `Place` record if this pub is currently tombstoned (internal/admin only).
/// Used by full catalog backup export so Trash recovery works even after restoring onto a fresh server.
pub fn PubAgent::get_deleted_place(
  self : Self,
  principal : @common.Principal,
) -> Result[Place?, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => Err(e)
    Ok(_) =>
      match self.state {
        Tombstoned(archived_place~, ..) => Ok(archived_place)
        Empty | Active(..) => Ok(None)
      }
  }
}

///|
/// Authoritatively replace this pub's state from a validated backup restore (internal/admin only).
/// Passing `(None, None)` clears a venue removed by a full `ReplaceAll` restore.
pub fn PubAgent::restore_from_backup(
  self : Self,
  place_opt : Place?,
  tombstone_opt : TombstoneEntry?,
  actor : String,
  principal : @common.Principal,
) -> Result[Unit, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match (place_opt, tombstone_opt) {
    (Some(p_raw), None) => {
      let sanitized = match sanitize_place(p_raw) {
        Ok(p) => p
        Err(e) => return Err(e)
      }
      if sanitized.status == Deleted {
        return Err(
          Validation(
            "Active backup place '\{self.id}' cannot have status Deleted",
          ),
        )
      }
      let stored : Place = { ..sanitized, id: self.id }
      self.state = Active(place=stored, pending_enrichment=None)
      self.append_audit(
        actor,
        BackupRestore,
        "Restored venue '\{stored.name}' from backup",
      )
      Ok(())
    }
    (deleted_place_opt, Some(ts)) => {
      let stored_deleted : Place? = match deleted_place_opt {
        Some(p_raw) =>
          match sanitize_place(p_raw) {
            Ok(p) => Some({ ..p, id: self.id, status: Deleted })
            Err(_) => None
          }
        None => None
      }
      self.state = Tombstoned(
        tombstone={ ..ts, pub_id: self.id },
        archived_place=stored_deleted,
      )
      self.append_audit(
        actor,
        BackupRestore,
        "Restored tombstone for '\{ts.name}' from backup",
      )
      Ok(())
    }
    (None, None) => {
      let had_state = !(self.state is Empty)
      self.state = Empty
      if had_state {
        self.append_audit(
          actor,
          BackupClear,
          "Cleared venue during ReplaceAll backup restore",
        )
      }
      Ok(())
    }
  }
}

///|
/// Return the bounded edit audit history for this pub (internal/admin only).
pub fn PubAgent::get_edit_history(
  self : Self,
  principal : @common.Principal,
) -> Result[Array[EditAuditEntry], ApiError] {
  match require_internal_caller(principal) {
    Err(e) => Err(e)
    Ok(_) => Ok(self.edit_log)
  }
}

///|
/// Return any pending reviewable AI enrichment proposal (internal/admin only).
pub fn PubAgent::get_pending_enrichment(
  self : Self,
  principal : @common.Principal,
) -> Result[EnrichmentProposal?, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => Err(e)
    Ok(_) =>
      match self.state {
        Active(pending_enrichment~, ..) => Ok(pending_enrichment)
        Empty | Tombstoned(..) => Ok(None)
      }
  }
}

///|
/// Pure merge of an incoming imported/synced `Place` onto an existing stored `Place`.
/// Always merges additive provenance (check-ins, sources, exposure mentions, photos,
/// visit stats) while protecting manually-edited fields and preserving `Ignored` / `Included`.
fn merge_imported_place(
  pub_id : String,
  existing : Place,
  incoming : Place,
) -> (Place, Int) {
  let bm = merge_beer_checkins(
    existing.untappd_beers,
    incoming.untappd_beers,
    existing.untappd_unique_beers,
    incoming.untappd_unique_beers,
    existing.untappd_avg_rating,
    incoming.untappd_avg_rating,
  )
  let merged_sources = existing.sources.copy()
  for src in incoming.sources {
    if !merged_sources.contains(src) {
      merged_sources.push(src)
    }
  }
  let merged_mentions = existing.exposure_mentions.copy()
  let seen_mentions : Map[String, Bool] = Map([])
  for m in merged_mentions {
    seen_mentions[m.id] = true
  }
  for m in incoming.exposure_mentions {
    if !m.id.is_empty() && !seen_mentions.contains(m.id) {
      seen_mentions[m.id] = true
      merged_mentions.push(m)
    }
  }
  let merged_photos = existing.photos.copy()
  for ph in incoming.photos {
    if !merged_photos.contains(ph) {
      merged_photos.push(ph)
    }
  }
  let next_checkins = if incoming.untappd_checkin_count >
    existing.untappd_checkin_count + bm.added {
    incoming.untappd_checkin_count
  } else {
    existing.untappd_checkin_count + bm.added
  }
  let next_visits = if incoming.visit_count > existing.visit_count {
    incoming.visit_count
  } else {
    existing.visit_count
  }
  let next_duration = if incoming.total_duration_minutes >
    existing.total_duration_minutes {
    incoming.total_duration_minutes
  } else {
    existing.total_duration_minutes
  }
  let base = if existing.manually_edited {
    existing
  } else {
    let preserved_status = match (existing.status, incoming.status) {
      (Ignored, _) => Ignored
      (Included, Inbox) => Included
      (_, inc) => inc
    }
    {
      ..incoming,
      id: pub_id,
      status: preserved_status,
      city: first_some(incoming.city, existing.city),
      country: first_some(incoming.country, existing.country),
      address: first_some(incoming.address, existing.address),
      location: first_some(incoming.location, existing.location),
      google_place_id: first_some(
        incoming.google_place_id,
        existing.google_place_id,
      ),
      google_maps_uri: first_some(
        incoming.google_maps_uri,
        existing.google_maps_uri,
      ),
      google_primary_type: first_some(
        incoming.google_primary_type,
        existing.google_primary_type,
      ),
      google_types: if incoming.google_types.is_empty() {
        existing.google_types
      } else {
        incoming.google_types
      },
      business_status: first_some(
        incoming.business_status,
        existing.business_status,
      ),
      website: first_some(incoming.website, existing.website),
      notes: first_some(incoming.notes, existing.notes),
      manually_edited: false,
    }
  }
  let merged : Place = {
    ..base,
    sources: merged_sources,
    untappd_beers: bm.beers,
    untappd_checkin_count: next_checkins,
    untappd_unique_beers: bm.unique_beers,
    untappd_avg_rating: bm.avg_rating,
    exposure_mentions: merged_mentions,
    photos: merged_photos,
    visit_count: next_visits,
    total_duration_minutes: next_duration,
    first_seen: min_opt_str(existing.first_seen, incoming.first_seen),
    last_seen: max_opt_str(existing.last_seen, incoming.last_seen),
  }
  (merged, bm.added)
}

///|
/// Upsert a place from ingestion/sync. Respects tombstones and merges additive
/// provenance safely when `manually_edited == true`. Returns `Result[Place, ApiError]`.
pub fn PubAgent::upsert_from_import(
  self : Self,
  incoming_raw : Place,
  actor : String,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if self.state is Tombstoned(..) {
    return Err(
      Conflict("Venue '\{self.id}' is tombstoned and cannot be re-imported"),
    )
  }
  let incoming = match sanitize_place(incoming_raw) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  if incoming.status == Deleted {
    return Err(Validation("Cannot import a venue with status Deleted"))
  }
  match self.state {
    Active(place=existing, ..) => {
      let (merged, added_beers) = merge_imported_place(
        self.id,
        existing,
        incoming,
      )
      if merged != existing {
        self.state = Active(place=merged, pending_enrichment=None)
        let action : AuditAction = if existing.manually_edited {
          ImportMerge
        } else {
          Import
        }
        self.append_audit(
          actor,
          action,
          "Merged/updated venue '\{merged.name}' (\{added_beers} new check-in(s))",
        )
      }
      Ok(merged)
    }
    Empty => {
      let stored : Place = { ..incoming, id: self.id }
      self.state = Active(place=stored, pending_enrichment=None)
      self.append_audit(actor, Import, "Imported venue '\{stored.name}'")
      Ok(stored)
    }
    Tombstoned(..) =>
      Err(
        Conflict("Venue '\{self.id}' is tombstoned and cannot be re-imported"),
      )
  }
}

///|
/// Initialize a newly created manual venue.
pub fn PubAgent::create_manual(
  self : Self,
  place_raw : Place,
  actor : String,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if self.state is Active(..) {
    return Err(Conflict("Venue '\{self.id}' already exists"))
  }
  let sanitized = match sanitize_place(place_raw) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  if sanitized.status == Deleted {
    return Err(Validation("Cannot create a venue with status Deleted"))
  }
  let stored : Place = { ..sanitized, id: self.id, manually_edited: true }
  self.state = Active(place=stored, pending_enrichment=None)
  self.append_audit(actor, Create, "Created venue '\{stored.name}'")
  Ok(stored)
}

///|
/// Apply a partial editor patch to this venue.
pub fn PubAgent::apply_patch(
  self : Self,
  patch : PlacePatch,
  actor : String,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let current = match self.state {
    Active(place~, ..) => place
    Empty | Tombstoned(..) =>
      return Err(NotFound("Venue '\{self.id}' not found"))
  }
  match apply_place_patch(current, patch, mark_manual=true) {
    Ok(updated) => {
      // Invalidate any stale enrichment proposal after a manual edit
      self.state = Active(place=updated, pending_enrichment=None)
      self.append_audit(actor, Patch, "Updated venue '\{updated.name}'")
      Ok(updated)
    }
    Err(e) => Err(e)
  }
}

///|
/// Soft-delete this venue and record a durable tombstone with all identity keys.
pub fn PubAgent::soft_delete(
  self : Self,
  actor : String,
  principal : @common.Principal,
) -> Result[TombstoneEntry, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let current = match self.state {
    Active(place~, ..) => place
    Empty | Tombstoned(..) =>
      return Err(NotFound("Venue '\{self.id}' not found"))
  }
  let entry : TombstoneEntry = {
    pub_id: current.id,
    name: current.name,
    city: current.city,
    country: current.country,
    deleted_at: now_utc_iso(),
    deleted_by: actor,
    previous_status: current.status,
    identity_keys: identity_keys_for_place(current),
  }
  self.state = Tombstoned(
    tombstone=entry,
    archived_place=Some({ ..current, status: Deleted }),
  )
  self.append_audit(actor, Delete, "Soft-deleted venue '\{current.name}'")
  Ok(entry)
}

///|
/// Restore a tombstoned venue back to its previous active status.
pub fn PubAgent::restore(
  self : Self,
  actor : String,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let (ts, archived) = match self.state {
    Tombstoned(tombstone~, archived_place=Some(p)) => (tombstone, p)
    Tombstoned(archived_place=None, ..) =>
      return Err(NotFound("Venue '\{self.id}' has no recoverable record"))
    Empty | Active(..) =>
      return Err(NotFound("No tombstone exists for venue '\{self.id}'"))
  }
  let restored_status = match ts.previous_status {
    Deleted => Included
    other => other
  }
  let restored : Place = { ..archived, status: restored_status }
  self.state = Active(place=restored, pending_enrichment=None)
  self.append_audit(actor, Restore, "Restored venue '\{restored.name}'")
  Ok(restored)
}

///|
/// Store a reviewable AI enrichment proposal on this pub (internal/admin only).
pub fn PubAgent::set_pending_enrichment(
  self : Self,
  proposal : EnrichmentProposal,
  actor : String,
  principal : @common.Principal,
) -> Result[EnrichmentProposal, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let current = match self.state {
    Active(place~, ..) => place
    Empty | Tombstoned(..) =>
      return Err(NotFound("Venue '\{self.id}' not found"))
  }
  self.state = Active(place=current, pending_enrichment=Some(proposal))
  self.append_audit(
    actor,
    EnrichPropose,
    "Generated AI enrichment proposal: \{proposal.summary}",
  )
  Ok(proposal)
}

///|
/// Apply the stored pending AI enrichment proposal to this pub, marking `Agent`
/// provenance and clearing the pending proposal (internal/admin only).
pub fn PubAgent::apply_pending_enrichment(
  self : Self,
  actor : String,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let (current, proposal) = match self.state {
    Active(place~, pending_enrichment=Some(pr)) => (place, pr)
    Active(pending_enrichment=None, ..) =>
      return Err(
        NotFound("No pending enrichment proposal exists for venue '\{self.id}'"),
      )
    Empty | Tombstoned(..) =>
      return Err(NotFound("Venue '\{self.id}' not found"))
  }
  if !proposal.has_changes {
    self.state = Active(place=current, pending_enrichment=None)
    return Err(
      Validation("Pending enrichment proposal contains no field changes to apply"),
    )
  }
  let patched = match
    apply_place_patch(current, proposal.patch, mark_manual=true) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let next_sources = patched.sources.copy()
  if !next_sources.contains(Agent) {
    next_sources.push(Agent)
  }
  let next_gp_id = if self.id.has_prefix("google:") {
    patched.google_place_id
  } else {
    match proposal.google_place_id {
      Some(gid) => {
        let t = gid.trim().to_owned()
        if @domain.is_safe_google_place_id(t) {
          Some(t)
        } else {
          patched.google_place_id
        }
      }
      None => patched.google_place_id
    }
  }
  let next_gp_maps = match proposal.google_maps_uri {
    Some(u) =>
      match safe_http_url(u) {
        Some(clean) => Some(clean)
        None => patched.google_maps_uri
      }
    None => patched.google_maps_uri
  }
  let next_gp_pt = match proposal.google_primary_type {
    Some(pt) if !pt.trim().is_empty() => Some(pt.trim().to_owned())
    _ => patched.google_primary_type
  }
  let clean_types = @domain.normalize_google_types(proposal.google_types)
  let next_gp_types = if !clean_types.is_empty() {
    clean_types
  } else {
    patched.google_types
  }
  let updated : Place = {
    ..patched,
    sources: next_sources,
    google_place_id: next_gp_id,
    google_maps_uri: next_gp_maps,
    google_primary_type: next_gp_pt,
    google_types: next_gp_types,
  }
  self.state = Active(place=updated, pending_enrichment=None)
  self.append_audit(
    actor,
    EnrichApply,
    "Applied AI enrichment proposal '\{proposal.job_id}'",
  )
  Ok(updated)
}

///|
/// Discard any pending AI enrichment proposal on this pub (internal/admin only).
pub fn PubAgent::discard_pending_enrichment(
  self : Self,
  actor : String,
  principal : @common.Principal,
) -> Result[Unit, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if self.state is Active(place~, pending_enrichment=Some(pr)) {
    self.state = Active(place~, pending_enrichment=None)
    self.append_audit(
      actor,
      EnrichDiscard,
      "Discarded AI enrichment proposal '\{pr.job_id}'",
    )
  }
  Ok(())
}
