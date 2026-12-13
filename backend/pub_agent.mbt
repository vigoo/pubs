///|
/// Mutually exclusive lifecycle state for a single `PubAgent`.
/// All state reads and mutations route exclusively through `PubAgent::state` and
/// `PubAgent::set_state` so illegal combinations (such as a tombstoned pub with a
/// pending enrichment or an active pub with a tombstone) cannot be constructed,
/// while preserving `#derive(ToJson, FromJson)` (`SnapshotFormat::Json`) wire
/// compatibility for live Golem agent upgrades.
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
/// Durable entity agent representing a single craft beer pub, rock club, or bar.
/// Retains V1-compatible `#derive(ToJson, FromJson)` private storage fields for
/// seamless live Golem JSON-snapshot upgrades while enforcing `PubState` ADT
/// invariants on every read and transition.
#derive.agent(snapshotting="every_n(10)")
#derive(ToJson, FromJson)
pub struct PubAgent {
  priv id : String
  priv mut place : Place?
  priv mut tombstone : TombstoneEntry?
  priv mut pending_enrichment : EnrichmentProposal?
  priv edit_log : Array[EditAuditEntry]
}

///|
fn PubAgent::new(id : String) -> PubAgent {
  { id, place: None, tombstone: None, pending_enrichment: None, edit_log: [] }
}

///|
/// Decode persisted fields into the algebraic `PubState` ADT.
fn PubAgent::state(self : Self) -> PubState {
  match (self.tombstone, self.place) {
    (Some(ts), archived) =>
      Tombstoned(
        tombstone=ts,
        archived_place=archived.map(fn(p) { { ..p, status: Deleted } }),
      )
    (None, Some(p)) if p.status != Deleted =>
      Active(place=p, pending_enrichment=self.pending_enrichment)
    _ => Empty
  }
}

///|
/// Atomically write an algebraic `PubState` into the persisted snapshot fields,
/// guaranteeing `place`, `tombstone`, and `pending_enrichment` never desync.
fn PubAgent::set_state(self : Self, next : PubState) -> Unit {
  match next {
    Empty => {
      self.place = None
      self.tombstone = None
      self.pending_enrichment = None
    }
    Active(place~, pending_enrichment~) => {
      self.place = Some(place)
      self.tombstone = None
      self.pending_enrichment = pending_enrichment
    }
    Tombstoned(tombstone~, archived_place~) => {
      self.place = archived_place.map(fn(p) { { ..p, status: Deleted } })
      self.tombstone = Some(tombstone)
      self.pending_enrichment = None
    }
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
  match self.state() {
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
      match self.state() {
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
      match self.state() {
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
      self.set_state(Active(place=stored, pending_enrichment=None))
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
      self.set_state(
        Tombstoned(
          tombstone={ ..ts, pub_id: self.id },
          archived_place=stored_deleted,
        ),
      )
      self.append_audit(
        actor,
        BackupRestore,
        "Restored tombstone for '\{ts.name}' from backup",
      )
      Ok(())
    }
    (None, None) => {
      let had_state = !(self.state() is Empty)
      self.set_state(Empty)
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
      match self.state() {
        Active(pending_enrichment~, ..) => Ok(pending_enrichment)
        Empty | Tombstoned(..) => Ok(None)
      }
  }
}

///|
const MAX_MERGED_BEERS : Int = 2000

///|
const MAX_MERGED_MENTIONS : Int = 100

///|
const MAX_MERGED_PHOTOS : Int = 32

///|
/// Pure merge of an incoming imported/synced `Place` onto an existing stored `Place`.
/// Always merges additive provenance (check-ins, sources, exposure mentions, photos,
/// visit stats) while enforcing sanitize caps, protecting manually-edited fields,
/// and preserving `Ignored` / `Included`.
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
    max_beers=MAX_MERGED_BEERS,
  )
  let merged_sources = existing.sources.copy()
  for src in incoming.sources {
    if merged_sources.length() >= 8 {
      break
    }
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
    if merged_mentions.length() >= MAX_MERGED_MENTIONS {
      break
    }
    if !m.id.is_empty() && !seen_mentions.contains(m.id) {
      seen_mentions[m.id] = true
      merged_mentions.push(m)
    }
  }
  let merged_photos = existing.photos.copy()
  for ph in incoming.photos {
    if merged_photos.length() >= MAX_MERGED_PHOTOS {
      break
    }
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
  let cur_state = self.state()
  if cur_state is Tombstoned(..) {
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
  match cur_state {
    Active(place=existing, ..) => {
      let (merged, added_beers) = merge_imported_place(
        self.id,
        existing,
        incoming,
      )
      if merged != existing {
        self.set_state(Active(place=merged, pending_enrichment=None))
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
      self.set_state(Active(place=stored, pending_enrichment=None))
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
  match self.state() {
    Active(..) => return Err(Conflict("Venue '\{self.id}' already exists"))
    Tombstoned(..) =>
      return Err(
        Conflict("Venue '\{self.id}' is tombstoned; restore it instead"),
      )
    Empty => ()
  }
  let sanitized = match sanitize_place(place_raw) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  if sanitized.status == Deleted {
    return Err(Validation("Cannot create a venue with status Deleted"))
  }
  let stored : Place = { ..sanitized, id: self.id, manually_edited: true }
  self.set_state(Active(place=stored, pending_enrichment=None))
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
  let current = match self.state() {
    Active(place~, ..) => place
    Empty | Tombstoned(..) =>
      return Err(NotFound("Venue '\{self.id}' not found"))
  }
  match apply_place_patch(current, patch, mark_manual=true) {
    Ok(updated) => {
      // Invalidate any stale enrichment proposal after a manual edit
      self.set_state(Active(place=updated, pending_enrichment=None))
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
  let current = match self.state() {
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
  self.set_state(
    Tombstoned(
      tombstone=entry,
      archived_place=Some({ ..current, status: Deleted }),
    ),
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
  let (ts, archived) = match self.state() {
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
  self.set_state(Active(place=restored, pending_enrichment=None))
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
  let current = match self.state() {
    Active(place~, ..) => place
    Empty | Tombstoned(..) =>
      return Err(NotFound("Venue '\{self.id}' not found"))
  }
  self.set_state(Active(place=current, pending_enrichment=Some(proposal)))
  self.append_audit(
    actor,
    EnrichPropose,
    "Generated AI enrichment proposal: \{proposal.summary}",
  )
  Ok(proposal)
}

///|
/// Filter an `EnrichmentProposal` down to only the selected field keys (`None` = all).
/// Returns `(filtered_patch, next_gp_id, next_gp_maps, next_gp_pt, next_gp_types, applied_keys)`.
fn filter_enrichment_proposal(
  pub_id : String,
  current : Place,
  proposal : EnrichmentProposal,
  selected_fields : Array[String]?,
) -> Result[
  (PlacePatch, String?, String?, String?, Array[String], Array[String]),
  ApiError,
] {
  let normalized = match
    @domain.normalize_selected_enrichment_fields(selected_fields) {
    Ok(v) => v
    Err(msg) => return Err(Validation(msg))
  }
  let sel = fn(key : String) -> Bool {
    @domain.enrichment_field_selected(normalized, key)
  }
  let applied : Array[String] = []
  let p = proposal.patch
  let name : String? = if sel("name") && p.name is Some(n) {
    applied.push("name")
    Some(n)
  } else {
    None
  }
  let category : PlaceCategory? = if sel("category") && p.category is Some(c) {
    applied.push("category")
    Some(c)
  } else {
    None
  }
  let status : PlaceStatus? = if sel("status") && p.status is Some(st) {
    applied.push("status")
    Some(st)
  } else {
    None
  }
  let city : StringPatch = if sel("city") && p.city != Keep {
    applied.push("city")
    p.city
  } else {
    Keep
  }
  let country : StringPatch = if sel("country") && p.country != Keep {
    applied.push("country")
    p.country
  } else {
    Keep
  }
  let address : StringPatch = if sel("address") && p.address != Keep {
    applied.push("address")
    p.address
  } else {
    Keep
  }
  let location : GeoPointPatch = if sel("location") && p.location != Keep {
    applied.push("location")
    p.location
  } else {
    Keep
  }
  let website : StringPatch = if sel("website") && p.website != Keep {
    applied.push("website")
    p.website
  } else {
    Keep
  }
  let business_status : StringPatch = if sel("business_status") &&
    p.business_status != Keep {
    applied.push("business_status")
    p.business_status
  } else {
    Keep
  }
  let flags : Array[String]? = if sel("flags") && p.flags is Some(fl) {
    applied.push("flags")
    Some(fl)
  } else {
    None
  }
  let notes : StringPatch = if sel("notes") && p.notes != Keep {
    applied.push("notes")
    p.notes
  } else {
    Keep
  }
  let next_gp_id = if !sel("google_place_id") || pub_id.has_prefix("google:") {
    current.google_place_id
  } else {
    match proposal.google_place_id {
      Some(gid) => {
        let t = gid.trim().to_owned()
        if @domain.is_safe_google_place_id(t) && current.google_place_id != Some(t) {
          applied.push("google_place_id")
          Some(t)
        } else {
          current.google_place_id
        }
      }
      None => current.google_place_id
    }
  }
  let next_gp_maps = if !sel("google_maps_uri") {
    current.google_maps_uri
  } else {
    match proposal.google_maps_uri {
      Some(u) =>
        match safe_http_url(u) {
          Some(clean) if current.google_maps_uri != Some(clean) => {
            applied.push("google_maps_uri")
            Some(clean)
          }
          _ => current.google_maps_uri
        }
      None => current.google_maps_uri
    }
  }
  let next_gp_pt = if !sel("google_primary_type") {
    current.google_primary_type
  } else {
    match proposal.google_primary_type {
      Some(pt) if !pt.trim().is_empty() => {
        let clean = pt.trim().to_owned()
        if current.google_primary_type != Some(clean) {
          applied.push("google_primary_type")
          Some(clean)
        } else {
          current.google_primary_type
        }
      }
      _ => current.google_primary_type
    }
  }
  let clean_types = @domain.normalize_google_types(proposal.google_types)
  let next_gp_types = if sel("google_types") &&
    !clean_types.is_empty() &&
    clean_types != current.google_types {
    applied.push("google_types")
    clean_types
  } else {
    current.google_types
  }
  if applied.is_empty() {
    return Err(Validation("None of the selected fields have proposed changes"))
  }
  let filtered_patch : PlacePatch = {
    name,
    category,
    status,
    city,
    country,
    address,
    location,
    website,
    business_status,
    flags,
    notes,
  }
  Ok(
    (
      filtered_patch,
      next_gp_id,
      next_gp_maps,
      next_gp_pt,
      next_gp_types,
      applied,
    ),
  )
}

///|
/// Apply the stored pending AI enrichment proposal (or a selected subset of its
/// fields) to this pub, marking `Agent` provenance and clearing the pending proposal
/// (internal/admin only).
pub fn PubAgent::apply_pending_enrichment(
  self : Self,
  selected_fields : Array[String]?,
  actor : String,
  principal : @common.Principal,
) -> Result[Place, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let (current, proposal) = match self.state() {
    Active(place~, pending_enrichment=Some(pr)) => (place, pr)
    Active(pending_enrichment=None, ..) =>
      return Err(
        NotFound("No pending enrichment proposal exists for venue '\{self.id}'"),
      )
    Empty | Tombstoned(..) =>
      return Err(NotFound("Venue '\{self.id}' not found"))
  }
  if !proposal.has_changes {
    self.set_state(Active(place=current, pending_enrichment=None))
    return Err(
      Validation("Pending enrichment proposal contains no field changes to apply"),
    )
  }
  let (
    filtered_patch,
    next_gp_id,
    next_gp_maps,
    next_gp_pt,
    next_gp_types,
    applied_keys,
  ) = match
    filter_enrichment_proposal(self.id, current, proposal, selected_fields) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let patched = match
    apply_place_patch(current, filtered_patch, mark_manual=true) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let next_sources = patched.sources.copy()
  if !next_sources.contains(Agent) {
    next_sources.push(Agent)
  }
  let updated : Place = {
    ..patched,
    sources: next_sources,
    google_place_id: next_gp_id,
    google_maps_uri: next_gp_maps,
    google_primary_type: next_gp_pt,
    google_types: next_gp_types,
  }
  self.set_state(Active(place=updated, pending_enrichment=None))
  let applied_summary = applied_keys.join(", ")
  self.append_audit(
    actor,
    EnrichApply,
    "Applied AI enrichment proposal '\{proposal.job_id}' (\{applied_summary})",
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
  if self.state() is Active(place~, pending_enrichment=Some(pr)) {
    self.set_state(Active(place~, pending_enrichment=None))
    self.append_audit(
      actor,
      EnrichDiscard,
      "Discarded AI enrichment proposal '\{pr.job_id}'",
    )
  }
  Ok(())
}
