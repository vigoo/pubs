///|
/// Durable entity agent representing a single craft beer pub, rock club, or bar.
/// Holds the authoritative `Place` record, deletion tombstone (if deleted),
/// pending AI enrichment proposal (Phase 2), and a bounded edit audit log.
#derive.agent(snapshotting="every_n(10)")
#derive(ToJson, FromJson)
pub struct PubAgent {
  id : String
  mut place : Place?
  mut tombstone : TombstoneEntry?
  mut pending_enrichment : EnrichmentProposal?
  edit_log : Array[EditAuditEntry]
}

///|
fn PubAgent::new(id : String) -> PubAgent {
  { id, place: None, tombstone: None, pending_enrichment: None, edit_log: [] }
}

///|
const MAX_EDIT_LOG_ENTRIES : Int = 200

///|
fn PubAgent::append_audit(
  self : Self,
  actor : String,
  action : String,
  summary : String,
) -> Unit {
  if self.edit_log.length() >= MAX_EDIT_LOG_ENTRIES {
    let _ = self.edit_log.remove(0)
  }
  self.edit_log.push({
    timestamp: now_utc_iso(),
    actor,
    action,
    summary,
  })
}

///|
/// Return the authoritative `Place` record (None if never created, ignored, or deleted).
#derive.read_only
pub fn PubAgent::get_place(self : Self) -> Place? {
  match self.place {
    Some(p) if is_active_place(p) => Some(p)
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
    Ok(_) => Ok(self.tombstone)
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
      if self.tombstone is Some(_) {
        Ok(self.place)
      } else {
        Ok(None)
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
      self.place = Some(stored)
      self.tombstone = None
      self.pending_enrichment = None
      self.append_audit(
        actor,
        "backup_restore",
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
      self.place = stored_deleted
      self.tombstone = Some({ ..ts, pub_id: self.id })
      self.pending_enrichment = None
      self.append_audit(
        actor,
        "backup_restore",
        "Restored tombstone for '\{ts.name}' from backup",
      )
      Ok(())
    }
    (None, None) => {
      let had_state = self.place is Some(_) || self.tombstone is Some(_)
      self.place = None
      self.tombstone = None
      self.pending_enrichment = None
      if had_state {
        self.append_audit(
          actor,
          "backup_clear",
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
    Ok(_) => Ok(self.pending_enrichment)
  }
}

///|
fn checkin_dedup_key(b : BeerCheckin) -> String {
  if !b.checkin_id.is_empty() {
    b.checkin_id
  } else {
    "\{b.beer_name.to_lower()}|\{b.brewery_name.to_lower()}|\{b.created_at}"
  }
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
  if self.tombstone is Some(_) {
    return Err(Conflict("Venue '\{self.id}' is tombstoned and cannot be re-imported"))
  }
  let incoming = match sanitize_place(incoming_raw) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  if incoming.status == Deleted {
    return Err(Validation("Cannot import a venue with status Deleted"))
  }
  match self.place {
    Some(existing) => {
      // Merge additive beers, sources, mentions, photos, and stats for BOTH
      // manually edited venues AND automated imports (so re-pushing an older
      // database.json never wipes backend-synced Untappd check-ins).
      let merged_beers = existing.untappd_beers.copy()
      let seen_ids : Map[String, Bool] = Map([])
      for b in merged_beers {
        seen_ids[checkin_dedup_key(b)] = true
      }
      let mut added_beers = 0
      for b in incoming.untappd_beers {
        let dk = checkin_dedup_key(b)
        if !seen_ids.contains(dk) {
          seen_ids[dk] = true
          merged_beers.push(b)
          added_beers += 1
        }
      }
      let unique_beer_keys : Map[String, Bool] = Map([])
      let mut rating_sum = 0.0
      let mut rating_count = 0
      for b in merged_beers {
        if !b.beer_name.is_empty() {
          unique_beer_keys["\{b.beer_name.to_lower()}|\{b.brewery_name.to_lower()}"] = true
        }
        if b.rating is Some(r) && !r.is_nan() && !r.is_inf() && r > 0.0 && r <= 5.0 {
          rating_sum += r
          rating_count += 1
        }
      }
      let mut next_unique = unique_beer_keys.length()
      if existing.untappd_unique_beers > next_unique {
        next_unique = existing.untappd_unique_beers
      }
      if incoming.untappd_unique_beers > next_unique {
        next_unique = incoming.untappd_unique_beers
      }
      let next_avg_rating = if rating_count > 0 {
        Some(rating_sum / rating_count.to_double())
      } else {
        match (existing.untappd_avg_rating, incoming.untappd_avg_rating) {
          (Some(cur), _) => Some(cur)
          (None, Some(inc)) => Some(inc)
          (None, None) => None
        }
      }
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
        existing.untappd_checkin_count + added_beers {
        incoming.untappd_checkin_count
      } else {
        existing.untappd_checkin_count + added_beers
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
      let next_first_seen = match (existing.first_seen, incoming.first_seen) {
        (Some(cur), Some(inc)) => if inc < cur { Some(inc) } else { Some(cur) }
        (None, Some(inc)) => Some(inc)
        (cur, None) => cur
      }
      let next_last_seen = match (existing.last_seen, incoming.last_seen) {
        (Some(cur), Some(inc)) => if inc > cur { Some(inc) } else { Some(cur) }
        (None, Some(inc)) => Some(inc)
        (cur, None) => cur
      }
      let base = if existing.manually_edited {
        existing
      } else {
        // Preserve Ignored status and never downgrade Included -> Inbox;
        // coalesce sparse incoming optional fields against existing metadata.
        let preserved_status = match (existing.status, incoming.status) {
          (Ignored, _) => Ignored
          (Included, Inbox) => Included
          (_, inc) => inc
        }
        {
          ..incoming,
          id: self.id,
          status: preserved_status,
          city: match incoming.city {
            Some(v) => Some(v)
            None => existing.city
          },
          country: match incoming.country {
            Some(v) => Some(v)
            None => existing.country
          },
          address: match incoming.address {
            Some(v) => Some(v)
            None => existing.address
          },
          location: match incoming.location {
            Some(v) => Some(v)
            None => existing.location
          },
          google_place_id: match incoming.google_place_id {
            Some(v) => Some(v)
            None => existing.google_place_id
          },
          google_maps_uri: match incoming.google_maps_uri {
            Some(v) => Some(v)
            None => existing.google_maps_uri
          },
          google_primary_type: match incoming.google_primary_type {
            Some(v) => Some(v)
            None => existing.google_primary_type
          },
          google_types: if incoming.google_types.is_empty() {
            existing.google_types
          } else {
            incoming.google_types
          },
          business_status: match incoming.business_status {
            Some(v) => Some(v)
            None => existing.business_status
          },
          website: match incoming.website {
            Some(v) => Some(v)
            None => existing.website
          },
          notes: match incoming.notes {
            Some(v) => Some(v)
            None => existing.notes
          },
          manually_edited: false,
        }
      }
      let merged : Place = {
        ..base,
        sources: merged_sources,
        untappd_beers: merged_beers,
        untappd_checkin_count: next_checkins,
        untappd_unique_beers: next_unique,
        untappd_avg_rating: next_avg_rating,
        exposure_mentions: merged_mentions,
        photos: merged_photos,
        visit_count: next_visits,
        total_duration_minutes: next_duration,
        first_seen: next_first_seen,
        last_seen: next_last_seen,
      }
      if merged != existing {
        self.place = Some(merged)
        self.pending_enrichment = None
        let action = if existing.manually_edited {
          "import_merge"
        } else {
          "import"
        }
        self.append_audit(
          actor,
          action,
          "Merged/updated venue '\{merged.name}' (\{added_beers} new check-in(s))",
        )
      }
      Ok(merged)
    }
    None => {
      let stored : Place = { ..incoming, id: self.id }
      self.place = Some(stored)
      self.pending_enrichment = None
      self.append_audit(actor, "import", "Imported venue '\{stored.name}'")
      Ok(stored)
    }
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
  if self.place is Some(existing) && existing.status != Deleted {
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
  self.place = Some(stored)
  self.tombstone = None
  self.pending_enrichment = None
  self.append_audit(actor, "create", "Created venue '\{stored.name}'")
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
  let current = match self.place {
    Some(p) if p.status != Deleted => p
    _ => return Err(NotFound("Venue '\{self.id}' not found"))
  }
  match apply_place_patch(current, patch, mark_manual=true) {
    Ok(updated) => {
      self.place = Some(updated)
      // Invalidate any stale enrichment proposal after a manual edit
      self.pending_enrichment = None
      self.append_audit(actor, "patch", "Updated venue '\{updated.name}'")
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
  let current = match self.place {
    Some(p) if p.status != Deleted => p
    _ => return Err(NotFound("Venue '\{self.id}' not found"))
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
  self.place = Some({ ..current, status: Deleted })
  self.tombstone = Some(entry)
  self.pending_enrichment = None
  self.append_audit(actor, "delete", "Soft-deleted venue '\{current.name}'")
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
  let ts = match self.tombstone {
    Some(t) => t
    None => return Err(NotFound("No tombstone exists for venue '\{self.id}'"))
  }
  let current = match self.place {
    Some(p) => p
    None => return Err(NotFound("Venue '\{self.id}' has no recoverable record"))
  }
  let restored_status = match ts.previous_status {
    Deleted => Included
    other => other
  }
  let restored : Place = { ..current, status: restored_status }
  self.place = Some(restored)
  self.tombstone = None
  self.append_audit(actor, "restore", "Restored venue '\{restored.name}'")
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
  match self.place {
    Some(p) if p.status != Deleted => ()
    _ => return Err(NotFound("Venue '\{self.id}' not found"))
  }
  self.pending_enrichment = Some(proposal)
  self.append_audit(
    actor,
    "enrich_propose",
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
  let current = match self.place {
    Some(p) if p.status != Deleted => p
    _ => return Err(NotFound("Venue '\{self.id}' not found"))
  }
  let proposal = match self.pending_enrichment {
    Some(pr) => pr
    None =>
      return Err(
        NotFound("No pending enrichment proposal exists for venue '\{self.id}'"),
      )
  }
  if !proposal.has_changes {
    self.pending_enrichment = None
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
  self.place = Some(updated)
  self.pending_enrichment = None
  self.append_audit(
    actor,
    "enrich_apply",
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
  if self.pending_enrichment is Some(pr) {
    self.pending_enrichment = None
    self.append_audit(
      actor,
      "enrich_discard",
      "Discarded AI enrichment proposal '\{pr.job_id}'",
    )
  }
  Ok(())
}
