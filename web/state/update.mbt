///|
/// Initial application state. Completes any pending OAuth PKCE callback first
/// before probing the session; never loads catalog or initializes the map until
/// an authenticated, non-banned session is confirmed.
pub fn init_state(
  capabilities~ : @domain.RepoCapabilities = @domain.RepoCapabilities::read_only(),
  is_localhost~ : Bool = false,
) -> (AppState, Array[Effect]) {
  let st : AppState = {
    capabilities,
    session: @domain.SessionInfo::anonymous(),
    session_checked: false,
    session_request_id: 0,
    auth_starting: false,
    auth_error: None,
    map_initialized: false,
    is_localhost,
    catalog: @domain.CatalogSnapshot::empty(),
    load_state: Loading,
    load_request_id: 0,
    edit_req_id: 0,
    session_edit_req_floor: 0,
    delete_req_id: 0,
    enrichment_req_id: 0,
    session_enrichment_req_floor: 0,
    modal_seq: 0,
    filters: @domain.FilterState::default(),
    derived: @domain.CatalogView::empty(),
    derived_seq: 0,
    expanded_country: None,
    expanded_town: None,
    detail: Closed,
    confirm_delete_id: None,
    deleting_id: None,
    enrichment: NoEnrichment,
    modal: NoModal,
    toast: None,
    mode: Browse,
    map_mode: Browse,
    map_style: Dark,
    map_error: None,
    mobile_sidebar_open: true,
  }
  (st, [CompletePkceCallback])
}

///|
/// Wipe all in-memory catalog, filter view, detail/modal state, and map state
/// when transitioning to an unauthenticated or banned gate.
fn clear_private_catalog_state(
  s : AppState,
  next_session : @domain.SessionInfo,
  auth_error~ : String? = None,
  toast~ : Toast? = None,
) -> (AppState, Array[Effect]) {
  let effs : Array[Effect] = [
    SetBodyDetailOpen(false),
    SetMapMode(Browse),
    ClearPickedCoord,
  ]
  if s.map_initialized {
    effs.push(DestroyMap)
  }
  let next_edit_id = s.edit_req_id + 1
  let next_enrich_id = s.enrichment_req_id + 1
  let next : AppState = {
    ..s,
    session: next_session,
    session_checked: true,
    auth_starting: false,
    auth_error,
    capabilities: @domain.RepoCapabilities::read_only(),
    map_initialized: false,
    catalog: @domain.CatalogSnapshot::empty(),
    load_state: Loading,
    load_request_id: s.load_request_id + 1,
    derived: @domain.CatalogView::empty(),
    derived_seq: s.derived_seq + 1,
    expanded_country: None,
    expanded_town: None,
    detail: Closed,
    confirm_delete_id: None,
    deleting_id: None,
    delete_req_id: s.delete_req_id + 1,
    edit_req_id: next_edit_id,
    session_edit_req_floor: next_edit_id,
    enrichment_req_id: next_enrich_id,
    session_enrichment_req_floor: next_enrich_id,
    enrichment: NoEnrichment,
    modal: NoModal,
    modal_seq: s.modal_seq + 1,
    mode: Browse,
    map_mode: Browse,
    map_error: None,
    toast,
  }
  (next, effs)
}

///|
/// Downgrade stale auth/capability state whenever an authenticated backend call
/// returns `Unauthorized` (expired/revoked session) or `Forbidden` (revoked admin
/// role or newly banned account).
fn reconcile_auth_error_with_effects(
  s : AppState,
  err : @domain.RepoError,
) -> (AppState, Array[Effect]) {
  match err {
    Unauthorized => {
      let (next, effs) = clear_private_catalog_state(
        { ..s, session_request_id: s.session_request_id + 1, auth_error: None },
        @domain.SessionInfo::anonymous(),
        toast=Some({ kind: Error, message: err.message() }),
      )
      effs.push(ClearAuthSession)
      (next, effs)
    }
    Forbidden(_) => {
      let was_triage = s.mode != Browse
      let had_modal = s.modal != NoModal
      let next_detail : DetailMode = match s.detail {
        Editing(id, _, _) => Viewing(id)
        other => other
      }
      let was_editing = s.detail is Editing(_, _, _)
      let next_sess_req = s.session_request_id + 1
      let base : AppState = {
        ..s,
        session: { ..s.session, can_edit: false },
        session_request_id: next_sess_req,
        enrichment_req_id: s.enrichment_req_id + 1,
        modal_seq: if had_modal { s.modal_seq + 1 } else { s.modal_seq },
        modal: NoModal,
        detail: next_detail,
        confirm_delete_id: None,
        map_mode: Browse,
        capabilities: @domain.RepoCapabilities::read_only(),
        enrichment: NoEnrichment,
        mode: Browse,
        toast: Some({ kind: Error, message: err.message() }),
      }
      let (final_st, effs) = if was_triage {
        apply_filters(base, base.filters, relax_empty=true, fit_on_change=false)
      } else {
        (base, [])
      }
      if had_modal || was_editing || s.map_mode != Browse {
        effs.push(SetMapMode(Browse))
        effs.push(ClearPickedCoord)
      }
      // Re-verify session so a newly banned user is moved to the Access Denied gate.
      effs.push(LoadSession(next_sess_req))
      (final_st, effs)
    }
    _ => (s, [])
  }
}

///|
fn upsert_user_entry(
  users : Array[@domain.UserListEntry],
  entry : @domain.UserListEntry,
) -> Array[@domain.UserListEntry] {
  let out : Array[@domain.UserListEntry] = []
  let mut replaced = false
  for u in users {
    if u.email == entry.email {
      out.push(entry)
      replaced = true
    } else {
      out.push(u)
    }
  }
  if !replaced {
    out.push(entry)
  }
  out
}

///|
fn is_place_in_array(places : Array[@domain.Place], id : String) -> Bool {
  for p in places {
    if p.id == id {
      return true
    }
  }
  false
}

///|
fn apply_form_field(form : EditForm, field : FormField) -> EditForm {
  match field {
    Name(v) => { ..form, name: v, validation_error: None }
    Category(c) => { ..form, category: c, validation_error: None }
    Status(st) => { ..form, status: st, validation_error: None }
    City(v) => { ..form, city: v, validation_error: None }
    Country(v) => { ..form, country: v, validation_error: None }
    Address(v) => { ..form, address: v, validation_error: None }
    Lat(v) => { ..form, lat_str: v, validation_error: None }
    Lng(v) => { ..form, lng_str: v, validation_error: None }
    ClearCoords => { ..form, lat_str: "", lng_str: "", validation_error: None }
    Website(v) => { ..form, website: v, validation_error: None }
    BusinessStatus(v) => { ..form, business_status: v, validation_error: None }
    Notes(v) => { ..form, notes: v, validation_error: None }
  }
}

///|
fn opt_trimmed(raw : String) -> String? {
  let t = raw.trim().to_owned()
  if t.is_empty() {
    None
  } else {
    Some(t)
  }
}

///|
fn parse_form_coords(
  lat_raw : String,
  lng_raw : String,
) -> Result[@domain.GeoPoint?, String] {
  let lat_t = lat_raw.trim().to_owned()
  let lng_t = lng_raw.trim().to_owned()
  if lat_t.is_empty() && lng_t.is_empty() {
    return Ok(None)
  }
  if lat_t.is_empty() || lng_t.is_empty() {
    return Err("Provide both latitude and longitude, or leave both blank.")
  }
  let lat = @string.parse_double(lat_t) catch {
    _ => return Err("Latitude must be a valid decimal number (-90 to 90).")
  }
  let lng = @string.parse_double(lng_t) catch {
    _ => return Err("Longitude must be a valid decimal number (-180 to 180).")
  }
  if !@domain.is_valid_coords(lat, lng) {
    return Err("Coordinates out of WGS84 range (lat -90..90, lng -180..180).")
  }
  Ok(Some({ lat, lng }))
}

///|
fn validate_optional_website(raw : String) -> Result[String?, String] {
  match opt_trimmed(raw) {
    None => Ok(None)
    Some(url) =>
      match @domain.safe_http_url(url) {
        Some(safe) => Ok(Some(safe))
        None =>
          Err("Website must start with http:// or https:// and include a host.")
      }
  }
}

///|
fn diff_string_field(
  orig : String?,
  next : String?,
) -> @domain.PatchField[String] {
  let o = match orig {
    Some(s) if !s.trim().is_empty() => Some(s.trim().to_owned())
    _ => None
  }
  if o == next {
    Keep
  } else {
    match next {
      Some(v) => Set(v)
      None => Clear
    }
  }
}

///|
fn diff_coord_field(
  orig : @domain.GeoPoint?,
  next : @domain.GeoPoint?,
) -> @domain.PatchField[@domain.GeoPoint] {
  match (orig, next) {
    (None, None) => Keep
    (Some(a), Some(b)) =>
      if (a.lat - b.lat).abs() < 1.0e-6 && (a.lng - b.lng).abs() < 1.0e-6 {
        Keep
      } else {
        Set(b)
      }
    (None, Some(b)) => Set(b)
    (Some(_), None) => Clear
  }
}

///|
/// Build a minimal validated `PlacePatch` comparing `orig` against `form`.
/// Returns `Ok(None)` if no fields changed.
pub fn build_place_patch(
  orig : @domain.Place,
  form : EditForm,
) -> Result[@domain.PlacePatch?, String] {
  let name = form.name.trim().to_owned()
  if name.is_empty() {
    return Err("Venue name is required.")
  }
  let coords = match parse_form_coords(form.lat_str, form.lng_str) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  let website = match validate_optional_website(form.website) {
    Ok(w) => w
    Err(e) => return Err(e)
  }
  let next_bstatus = opt_trimmed(form.business_status)
  let bstatus_patch = diff_string_field(orig.business_status, next_bstatus)
  let flags_patch : Array[String]? = if orig.flags.contains(
      "permanently_closed",
    ) &&
    bstatus_patch != Keep &&
    next_bstatus != Some("CLOSED_PERMANENTLY") {
    let cleaned : Array[String] = []
    for fl in orig.flags {
      if fl != "permanently_closed" {
        cleaned.push(fl)
      }
    }
    Some(cleaned)
  } else {
    None
  }
  let patch : @domain.PlacePatch = {
    name: if name != orig.name { Some(name) } else { None },
    category: if form.category != orig.category {
      Some(form.category)
    } else {
      None
    },
    status: if form.status != orig.status { Some(form.status) } else { None },
    city: diff_string_field(orig.city, opt_trimmed(form.city)),
    country: diff_string_field(orig.country, opt_trimmed(form.country)),
    address: diff_string_field(orig.address, opt_trimmed(form.address)),
    location: diff_coord_field(orig.location, coords),
    website: diff_string_field(orig.website, website),
    business_status: bstatus_patch,
    flags: flags_patch,
    notes: diff_string_field(orig.notes, opt_trimmed(form.notes)),
  }
  let unchanged = patch.name is None &&
    patch.category is None &&
    patch.status is None &&
    patch.city == Keep &&
    patch.country == Keep &&
    patch.address == Keep &&
    patch.location == Keep &&
    patch.website == Keep &&
    patch.business_status == Keep &&
    patch.flags is None &&
    patch.notes == Keep
  if unchanged {
    Ok(None)
  } else {
    Ok(Some(patch))
  }
}

///|
/// Validate `EditForm` into a `CreatePlaceInput` for manual creation or reviewed quick-add commit.
pub fn build_create_input(
  form : EditForm,
) -> Result[@domain.CreatePlaceInput, String] {
  let name = form.name.trim().to_owned()
  if name.is_empty() {
    return Err("Venue name is required.")
  }
  let coords = match parse_form_coords(form.lat_str, form.lng_str) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  let website = match validate_optional_website(form.website) {
    Ok(w) => w
    Err(e) => return Err(e)
  }
  Ok({
    name,
    category: form.category,
    city: opt_trimmed(form.city),
    country: opt_trimmed(form.country),
    address: opt_trimmed(form.address),
    location: coords,
    website,
    notes: opt_trimmed(form.notes),
  })
}

///|
pub fn format_import_report(r : @domain.ImportReport) -> String {
  let parts : Array[String] = []
  if r.imported > 0 {
    parts.push("\{r.imported} new")
  }
  if r.updated > 0 {
    parts.push("\{r.updated} updated")
  }
  if r.merged_manually_edited > 0 {
    parts.push("\{r.merged_manually_edited} merged")
  }
  if r.skipped_tombstoned > 0 {
    parts.push("\{r.skipped_tombstoned} skipped (deleted)")
  }
  if r.skipped_invalid > 0 {
    parts.push("\{r.skipped_invalid} invalid")
  }
  if parts.is_empty() {
    "Sync finished — everything is already up to date."
  } else {
    let joined = parts.join(", ")
    "Sync complete: \{joined}."
  }
}

///|
/// Recompute `derived` once for updated `catalog`, `mode`, or `filters`,
/// relaxing empty location filters and keeping detail drawer synchronized.
fn apply_filters(
  s : AppState,
  new_filters : @domain.FilterState,
  relax_empty~ : Bool,
  fit_on_change~ : Bool,
) -> (AppState, Array[Effect]) {
  let mut f = new_filters
  let mut exp_c = s.expanded_country
  let mut exp_t = s.expanded_town
  let mut seq = s.derived_seq + 1
  let mut view = @domain.compute_catalog_view(seq, s.catalog, f, mode=s.mode)
  let mut relaxed = false
  if relax_empty && f.selected_country is Some(_) && view.map_places.is_empty() {
    if f.selected_town is Some(_) {
      let try_c = { ..f, selected_town: None, }
      let v2 = @domain.compute_catalog_view(
        seq + 1,
        s.catalog,
        try_c,
        mode=s.mode,
      )
      if !v2.map_places.is_empty() {
        f = try_c
        exp_t = None
        seq += 1
        view = v2
        relaxed = true
      } else {
        f = { ..f, selected_country: None, selected_town: None, }
        exp_c = None
        exp_t = None
        seq += 1
        view = @domain.compute_catalog_view(seq, s.catalog, f, mode=s.mode)
        relaxed = true
      }
    } else {
      f = { ..f, selected_country: None, selected_town: None, }
      exp_c = None
      exp_t = None
      seq += 1
      view = @domain.compute_catalog_view(seq, s.catalog, f, mode=s.mode)
      relaxed = true
    }
  }
  let was_editing = s.detail is Editing(_, _, _)
  let next_detail : DetailMode = match s.detail {
    Viewing(sel_id) =>
      if is_place_in_array(view.map_places, sel_id) {
        Viewing(sel_id)
      } else {
        Closed
      }
    Editing(sel_id, orig, form) =>
      if s.catalog.get(sel_id) is Some(_) {
        Editing(sel_id, orig, form)
      } else {
        Closed
      }
    Closed => Closed
  }
  let detail_closed_now = s.detail != Closed && next_detail == Closed
  let exit_orphaned_pick = detail_closed_now &&
    was_editing &&
    s.map_mode == PickCoord &&
    s.modal == NoModal
  let next_enrichment : EnrichmentUiState = if detail_closed_now {
    NoEnrichment
  } else {
    s.enrichment
  }
  let next : AppState = {
    ..s,
    filters: f,
    derived: view,
    derived_seq: seq,
    expanded_country: exp_c,
    expanded_town: exp_t,
    detail: next_detail,
    map_mode: if exit_orphaned_pick { Browse } else { s.map_mode },
    enrichment: next_enrichment,
    confirm_delete_id: if detail_closed_now {
      None
    } else {
      s.confirm_delete_id
    },
  }
  let sel_str = next.selected_place_id().unwrap_or("")
  let has_detail = next.detail != Closed && !next.is_picking_coord()
  let effects : Array[Effect] = [
    SyncMap(@domain.places_to_geojson(view.map_places), sel_str),
  ]
  if detail_closed_now {
    effects.push(SetBodyDetailOpen(false))
    if was_editing {
      effects.push(ClearPickedCoord)
    }
    if exit_orphaned_pick {
      effects.push(SetMapMode(Browse))
    }
  }
  if fit_on_change || relaxed {
    if f.selected_country is None && f.selected_town is None {
      effects.push(ResetMapView(has_detail))
    } else {
      match @domain.compute_bounds(view.map_places) {
        Some((min_lng, min_lat, max_lng, max_lat)) =>
          effects.push(
            FitBounds(min_lng, min_lat, max_lng, max_lat, has_detail),
          )
        None => effects.push(ResetMapView(has_detail))
      }
    }
  }
  (next, effects)
}

///|
fn close_detail_with_effects(s : AppState) -> (AppState, Array[Effect]) {
  match s.detail {
    Closed => (s, [])
    Editing(_, _, form) if form.saving => (s, [])
    Viewing(prev_id) | Editing(prev_id, _, _) => {
      let was_editing = s.detail is Editing(_, _, _)
      let effects : Array[Effect] = [
        SetMapSelected(""),
        SetBodyDetailOpen(false),
        RestorePlaceFocus(prev_id),
      ]
      if s.map_mode == PickCoord {
        effects.push(SetMapMode(Browse))
      }
      if was_editing || s.map_mode == PickCoord {
        effects.push(ClearPickedCoord)
      }
      (
        {
          ..s,
          detail: Closed,
          map_mode: Browse,
          confirm_delete_id: None,
          enrichment_req_id: s.enrichment_req_id + 1,
          enrichment: NoEnrichment,
        },
        effects,
      )
    }
  }
}

///|
fn cancel_pick_coord(s : AppState) -> (AppState, Array[Effect]) {
  let next_detail : DetailMode = match s.detail {
    Editing(id, orig, form) => Editing(id, orig, { ..form, picking_coord: false })
    other => other
  }
  let next_modal : ActiveModal = match s.modal {
    QuickAddModal(qa) => {
      let next_step : QuickAddStep = match qa.step {
        ReviewDraft(draft, form) =>
          ReviewDraft(draft, { ..form, picking_coord: false })
        ManualEntry(form) => ManualEntry({ ..form, picking_coord: false })
        other => other
      }
      QuickAddModal({ ..qa, step: next_step })
    }
    other => other
  }
  let effects : Array[Effect] = [SetMapMode(Browse), ClearPickedCoord]
  if next_detail != Closed {
    effects.push(SetBodyDetailOpen(true))
  }
  (
    { ..s, detail: next_detail, modal: next_modal, map_mode: Browse },
    effects,
  )
}

///|
fn open_place_after_mutation(
  s : AppState,
  place : @domain.Place,
  toast_msg : String,
) -> (AppState, Array[Effect]) {
  let next_cat = s.catalog.upsert_place(place)
  let effective_toast = if place.status == Ignored {
    "Marked \{place.name} as Ignored (hidden from public catalog)."
  } else {
    toast_msg
  }
  // Check visibility under current filters first
  let seq = s.derived_seq + 1
  let mut f = s.filters
  let mut view = @domain.compute_catalog_view(seq, next_cat, f, mode=s.mode)
  if !is_place_in_array(view.map_places, place.id) &&
    is_place_in_array(view.tree_places, place.id) {
    f = { ..f, selected_country: None, selected_town: None }
    view = @domain.compute_catalog_view(seq + 1, next_cat, f, mode=s.mode)
  }
  let visible = is_place_in_array(view.map_places, place.id)
  if !visible {
    let base : AppState = {
      ..s,
      catalog: next_cat,
      modal: NoModal,
      modal_seq: s.modal_seq + 1,
      detail: Closed,
      map_mode: Browse,
      confirm_delete_id: None,
      deleting_id: None,
      enrichment_req_id: s.enrichment_req_id + 1,
      enrichment: NoEnrichment,
      toast: Some({ kind: Info, message: effective_toast }),
    }
    let (next, effs) = apply_filters(
      base,
      base.filters,
      relax_empty=true,
      fit_on_change=false,
    )
    effs.push(SetMapMode(Browse))
    effs.push(ClearPickedCoord)
    effs.push(SetBodyDetailOpen(false))
    return (next, effs)
  }
  let cn = @domain.place_country(place)
  let tn = @domain.place_town(place)
  let next : AppState = {
    ..s,
    catalog: next_cat,
    filters: f,
    derived: view,
    derived_seq: view.version,
    modal: NoModal,
    modal_seq: s.modal_seq + 1,
    detail: Viewing(place.id),
    map_mode: Browse,
    confirm_delete_id: None,
    deleting_id: None,
    enrichment_req_id: s.enrichment_req_id + 1,
    enrichment: NoEnrichment,
    toast: Some({ kind: Success, message: effective_toast }),
    expanded_country: Some(cn),
    expanded_town: Some(tn),
    mobile_sidebar_open: false,
  }
  let effects : Array[Effect] = [
    SetMapMode(Browse),
    ClearPickedCoord,
    SyncMap(@domain.places_to_geojson(view.map_places), place.id),
    SetBodyDetailOpen(true),
  ]
  if place.location is Some(loc) && @domain.is_valid_coords(loc.lat, loc.lng) {
    effects.push(FlyTo(loc.lng, loc.lat, 14.0, true))
  }
  effects.push(ScrollSidebarToPlace(place.id))
  (next, effects)
}

///|
/// Reject any in-flight catalog/mutation/modal response that arrived after sign-out,
/// after a ban, or with a stale monotonic request/modal sequence ID. This guarantees
/// zero post-sign-out data/toast leaks and prevents stale 401/403 failures from
/// killing a newly established session.
fn is_stale_or_signed_out_async_msg(s : AppState, msg : Msg) -> Bool {
  let active = s.session.authenticated && !s.session.banned
  match msg {
    CatalogLoaded(id, _) | CatalogLoadFailed(id, _) =>
      !active || id != s.load_request_id
    PlaceUpdated(id, _) | PlaceUpdateFailed(_, id, _) =>
      !active || id <= s.session_edit_req_floor
    PlaceDeleted(id, _) | PlaceDeleteFailed(_, id, _) =>
      !active || id != s.delete_req_id
    EnrichmentApplied(id, _) | EnrichmentApplyFailed(_, id, _) =>
      !active || id <= s.session_enrichment_req_floor
    EnrichmentLoaded(_, id, _)
    | EnrichmentLoadFailed(_, id, _)
    | EnrichmentGenerated(_, id, _)
    | EnrichmentFailed(_, id, _)
    | EnrichmentDiscarded(_, id)
    | EnrichmentDiscardFailed(_, id, _) =>
      !active || id != s.enrichment_req_id
    TombstonesLoaded(seq, _)
    | TombstonesLoadFailed(seq, _)
    | PlaceRestored(seq, _)
    | PlaceRestoreFailed(seq, _, _)
    | QuickAddPreviewReady(seq, _)
    | QuickAddPreviewFailed(seq, _)
    | PlaceCreated(seq, _)
    | PlaceCreateFailed(seq, _)
    | SyncStatusLoaded(seq, _)
    | SyncStatusLoadFailed(seq, _)
    | SyncCsvCompleted(seq, _)
    | SyncCsvFailed(seq, _)
    | SyncRssCompleted(seq, _)
    | SyncRssFailed(seq, _)
    | SyncScheduleSaved(seq, _)
    | SyncScheduleFailed(seq, _)
    | BackupExported(seq, _, _)
    | BackupExportFailed(seq, _)
    | BackupRestored(seq, _)
    | BackupRestoreFailed(seq, _)
    | UsersLoaded(seq, _)
    | UsersLoadFailed(seq, _)
    | UserBanUpdated(seq, _)
    | UserBanFailed(seq, _) => !active || seq != s.modal_seq
    _ => false
  }
}

///|
/// Pure TEA state transition function. Returns the next `AppState` and typed `Effect`s.
pub fn update(s : AppState, msg : Msg) -> (AppState, Array[Effect]) {
  if is_stale_or_signed_out_async_msg(s, msg) {
    return (s, [])
  }
  match msg {
    CatalogLoaded(req_id, snap) => {
      if req_id != s.load_request_id {
        return (s, [])
      }
      let base : AppState = { ..s, catalog: snap, load_state: Ready, }
      apply_filters(base, base.filters, relax_empty=true, fit_on_change=false)
    }
    CatalogLoadFailed(req_id, err) => {
      if req_id != s.load_request_id {
        return (s, [])
      }
      if err is Unauthorized {
        return reconcile_auth_error_with_effects(s, err)
      }
      if err is Forbidden(_) {
        // Record Failed(err) before re-checking session so if `/api/auth/me`
        // still succeeds, SessionLoaded will NOT spin into an infinite reload loop.
        let base_failed : AppState = if s.load_state == Ready {
          s
        } else {
          { ..s, load_state: Failed(err) }
        }
        return reconcile_auth_error_with_effects(base_failed, err)
      }
      if s.load_state == Ready {
        (
          {
            ..s,
            toast: Some({
              kind: Error,
              message: "Background catalog refresh failed: \{err.message()}",
            }),
          },
          [],
        )
      } else {
        ({ ..s, load_state: Failed(err), }, [])
      }
    }
    RetryLoadCatalog => {
      if !s.session.authenticated || s.session.banned {
        return (s, [])
      }
      let next_req = s.load_request_id + 1
      (
        { ..s, load_state: Loading, load_request_id: next_req, },
        [LoadCatalog(next_req)],
      )
    }
    PkceCallbackDone(ok, err_msg) =>
      if !ok {
        let msg = if err_msg.trim().is_empty() {
          "Sign-in failed. Please try again."
        } else {
          err_msg
        }
        (
          {
            ..s,
            session_checked: true,
            auth_starting: false,
            auth_error: Some(msg),
            session: @domain.SessionInfo::anonymous(),
            capabilities: @domain.RepoCapabilities::read_only(),
          },
          [],
        )
      } else {
        let next_req = s.session_request_id + 1
        (
          {
            ..s,
            session_request_id: next_req,
            auth_starting: false,
            auth_error: None,
          },
          [LoadSession(next_req)],
        )
      }
    SessionLoaded(req_id, session) => {
      if req_id != s.session_request_id {
        return (s, [])
      }
      if !session.authenticated {
        let (next, effs) = clear_private_catalog_state(
          s,
          session,
          auth_error=None,
          toast=s.toast,
        )
        effs.push(ClearAuthSession)
        return (next, effs)
      }
      if session.banned {
        return clear_private_catalog_state(
          s,
          session,
          auth_error=None,
          toast=s.toast,
        )
      }
      let was_authed = s.session.authenticated && !s.session.banned
      let caps = @domain.RepoCapabilities::from_session(session)
      let mut next : AppState = {
        ..s,
        session,
        session_checked: true,
        auth_starting: false,
        auth_error: None,
        capabilities: caps,
        toast: if !was_authed { None } else { s.toast },
        map_error: if !was_authed { None } else { s.map_error },
      }
      let effects : Array[Effect] = []
      if !next.map_initialized {
        next = { ..next, map_initialized: true }
        effects.push(InitMap(next.map_style))
      }
      if !was_authed || next.load_state == Loading {
        let next_load = next.load_request_id + 1
        next = { ..next, load_state: Loading, load_request_id: next_load }
        effects.push(LoadCatalog(next_load))
      }
      if caps.can_enrich && next.detail is Viewing(id) {
        let next_ereq = next.enrichment_req_id + 1
        next = {
          ..next,
          enrichment_req_id: next_ereq,
          enrichment: LoadingEnrichment(id),
        }
        effects.push(LoadPendingEnrichment(id, next_ereq))
      }
      (next, effects)
    }
    SessionLoadFailed(req_id, err) => {
      if req_id != s.session_request_id {
        return (s, [])
      }
      let (next, effs) = clear_private_catalog_state(
        s,
        @domain.SessionInfo::anonymous(),
        auth_error=Some(err.message()),
        toast=s.toast,
      )
      if err is Unauthorized || err is Forbidden(_) {
        effs.push(ClearAuthSession)
      }
      (next, effs)
    }
    StartLogin =>
      if s.auth_starting {
        (s, [])
      } else {
        ({ ..s, auth_starting: true, auth_error: None }, [StartAuthLogin])
      }
    AuthLoginResult(mode, err_msg) =>
      if mode == "local_test" && s.is_localhost {
        let next_req = s.session_request_id + 1
        (
          {
            ..s,
            session_request_id: next_req,
            auth_starting: false,
            auth_error: None,
          },
          [
            SetLocalTestAuthUser("editor@local.test", "Local Admin"),
            LoadSession(next_req),
          ],
        )
      } else if mode == "error" {
        let msg = if err_msg.trim().is_empty() {
          "Unable to start sign-in."
        } else {
          err_msg
        }
        ({ ..s, auth_starting: false, auth_error: Some(msg) }, [])
      } else {
        ({ ..s, auth_starting: false }, [])
      }
    DevSignInLocal =>
      if !s.is_localhost || s.auth_starting {
        (s, [])
      } else {
        let next_req = s.session_request_id + 1
        (
          {
            ..s,
            session_request_id: next_req,
            auth_starting: true,
            auth_error: None,
          },
          [
            SetLocalTestAuthUser("editor@local.test", "Local Admin"),
            LoadSession(next_req),
          ],
        )
      }
    DevSignInLocalReader =>
      if !s.is_localhost || s.auth_starting {
        (s, [])
      } else {
        let next_req = s.session_request_id + 1
        (
          {
            ..s,
            session_request_id: next_req,
            auth_starting: true,
            auth_error: None,
          },
          [
            SetLocalTestAuthUser("guest@local.test", "Local Reader"),
            LoadSession(next_req),
          ],
        )
      }
    SignOut => {
      let (next, effs) = clear_private_catalog_state(
        { ..s, session_request_id: s.session_request_id + 1 },
        @domain.SessionInfo::anonymous(),
        auth_error=None,
        toast=Some({ kind: Info, message: "Signed out." }),
      )
      effs.push(ClearAuthSession)
      (next, effs)
    }
    SetWorkspaceMode(next_mode) => {
      if s.mode == next_mode {
        return (s, [])
      }
      let base : AppState = { ..s, mode: next_mode }
      apply_filters(base, base.filters, relax_empty=true, fit_on_change=false)
    }
    SetQuery(q) =>
      apply_filters(
        s,
        { ..s.filters, query: q, },
        relax_empty=true,
        fit_on_change=false,
      )
    SetCategory(cat) =>
      apply_filters(
        s,
        { ..s.filters, category: cat, },
        relax_empty=true,
        fit_on_change=false,
      )
    ToggleUntappd =>
      apply_filters(
        s,
        { ..s.filters, only_untappd: !s.filters.only_untappd, },
        relax_empty=true,
        fit_on_change=false,
      )
    ToggleBlog =>
      apply_filters(
        s,
        { ..s.filters, only_blog: !s.filters.only_blog, },
        relax_empty=true,
        fit_on_change=false,
      )
    ToggleHideClosed =>
      apply_filters(
        s,
        { ..s.filters, hide_closed: !s.filters.hide_closed, },
        relax_empty=true,
        fit_on_change=false,
      )
    ToggleHideGenericTowns =>
      apply_filters(
        s,
        { ..s.filters, hide_generic_towns: !s.filters.hide_generic_towns, },
        relax_empty=true,
        fit_on_change=false,
      )
    SelectCountry(cn) => {
      let already = s.expanded_country == Some(cn) &&
        s.filters.selected_country == Some(cn) &&
        s.filters.selected_town is None
      if already {
        let base : AppState = {
          ..s,
          expanded_country: None,
          expanded_town: None,
        }
        apply_filters(
          base,
          { ..s.filters, selected_country: None, selected_town: None, },
          relax_empty=false,
          fit_on_change=true,
        )
      } else {
        let base : AppState = {
          ..s,
          expanded_country: Some(cn),
          expanded_town: None,
        }
        apply_filters(
          base,
          { ..s.filters, selected_country: Some(cn), selected_town: None, },
          relax_empty=false,
          fit_on_change=true,
        )
      }
    }
    SelectTown(cn, tn) => {
      let same = s.filters.selected_country == Some(cn) &&
        s.filters.selected_town == Some(tn)
      if same {
        let base : AppState = { ..s, expanded_town: None, }
        apply_filters(
          base,
          { ..s.filters, selected_town: None, },
          relax_empty=false,
          fit_on_change=true,
        )
      } else {
        let base : AppState = {
          ..s,
          expanded_country: Some(cn),
          expanded_town: Some(tn),
        }
        apply_filters(
          base,
          { ..s.filters, selected_country: Some(cn), selected_town: Some(tn), },
          relax_empty=false,
          fit_on_change=true,
        )
      }
    }
    ClearLocation => {
      let base : AppState = {
        ..s,
        expanded_country: None,
        expanded_town: None,
      }
      apply_filters(
        base,
        { ..s.filters, selected_country: None, selected_town: None, },
        relax_empty=false,
        fit_on_change=true,
      )
    }
    SelectPlace(id) =>
      match s.catalog.get(id) {
        Some(p) => {
          if !is_place_in_array(s.derived.tree_places, id) {
            return (s, [])
          }
          let cn = @domain.place_country(p)
          let tn = @domain.place_town(p)
          let outside_loc = (s.filters.selected_country is Some(sc) && sc != cn) ||
            (s.filters.selected_town is Some(st) && st != tn)
          let was_closed = s.detail == Closed
          let was_editing = s.detail is Editing(_, _, _)
          let changed_place = s.selected_place_id() != Some(id)
          let next_ereq = if changed_place && s.capabilities.can_enrich {
            s.enrichment_req_id + 1
          } else {
            s.enrichment_req_id
          }
          let mut next : AppState = {
            ..s,
            detail: Viewing(id),
            confirm_delete_id: None,
            enrichment_req_id: next_ereq,
            enrichment: if changed_place {
              if s.capabilities.can_enrich {
                LoadingEnrichment(id)
              } else {
                NoEnrichment
              }
            } else {
              s.enrichment
            },
            map_mode: Browse,
            expanded_country: Some(cn),
            expanded_town: Some(tn),
            mobile_sidebar_open: false,
          }
          let effects : Array[Effect] = []
          if s.map_mode == PickCoord {
            effects.push(SetMapMode(Browse))
          }
          if was_editing || s.map_mode == PickCoord {
            effects.push(ClearPickedCoord)
          }
          if outside_loc {
            let new_f = {
              ..s.filters,
              selected_country: None,
              selected_town: None,
            }
            let seq = s.derived_seq + 1
            let view = @domain.compute_catalog_view(
              seq,
              s.catalog,
              new_f,
              mode=s.mode,
            )
            next = { ..next, filters: new_f, derived: view, derived_seq: seq, }
            effects.push(
              SyncMap(@domain.places_to_geojson(view.map_places), id),
            )
          } else {
            effects.push(SetMapSelected(id))
          }
          if was_closed || s.map_mode == PickCoord {
            effects.push(SetBodyDetailOpen(true))
          }
          if p.location is Some(loc) &&
            @domain.is_valid_coords(loc.lat, loc.lng) {
            effects.push(FlyTo(loc.lng, loc.lat, 14.0, true))
          }
          if changed_place && s.capabilities.can_enrich {
            effects.push(LoadPendingEnrichment(id, next_ereq))
          }
          effects.push(ScrollSidebarToPlace(id))
          effects.push(FocusDetailPanel)
          (next, effects)
        }
        None => (s, [])
      }
    CloseDetail => close_detail_with_effects(s)
    FocusSelectedPlace =>
      match s.selected_place() {
        Some(p) =>
          match p.location {
            Some(loc) if @domain.is_valid_coords(loc.lat, loc.lng) =>
              (s, [FlyTo(loc.lng, loc.lat, 14.0, true)])
            _ => (s, [])
          }
        None => (s, [])
      }
    SetMapStyle(style) =>
      if s.map_style == style && s.map_error is None {
        (s, [])
      } else {
        ({ ..s, map_style: style, map_error: None, }, [SetMapStyle(style)])
      }
    MapCoordPicked(lng, lat) => {
      if s.map_mode != PickCoord || !@domain.is_valid_coords(lat, lng) {
        return (s, [])
      }
      let lat_s = @domain.format_coord(lat)
      let lng_s = @domain.format_coord(lng)
      // Check active modal BEFORE detail drawer so Quick-Add never writes into a hidden Edit form.
      match s.modal {
        QuickAddModal(qa) =>
          match qa.step {
            ReviewDraft(draft, form) if form.picking_coord => {
              let effs : Array[Effect] = [
                SetMapMode(Browse),
                SetPickedCoord(lng, lat),
                FocusModalDialog,
              ]
              if s.detail != Closed {
                effs.push(SetBodyDetailOpen(true))
              }
              return (
                {
                  ..s,
                  modal: QuickAddModal({
                    ..qa,
                    step: ReviewDraft(draft, {
                      ..form,
                      lat_str: lat_s,
                      lng_str: lng_s,
                      picking_coord: false,
                      validation_error: None,
                    }),
                  }),
                  map_mode: Browse,
                },
                effs,
              )
            }
            ManualEntry(form) if form.picking_coord => {
              let effs : Array[Effect] = [
                SetMapMode(Browse),
                SetPickedCoord(lng, lat),
                FocusModalDialog,
              ]
              if s.detail != Closed {
                effs.push(SetBodyDetailOpen(true))
              }
              return (
                {
                  ..s,
                  modal: QuickAddModal({
                    ..qa,
                    step: ManualEntry({
                      ..form,
                      lat_str: lat_s,
                      lng_str: lng_s,
                      picking_coord: false,
                      validation_error: None,
                    }),
                  }),
                  map_mode: Browse,
                },
                effs,
              )
            }
            _ => ()
          }
        _ => ()
      }
      match s.detail {
        Editing(id, orig, form) if form.picking_coord => {
          let updated : EditForm = {
            ..form,
            lat_str: lat_s,
            lng_str: lng_s,
            picking_coord: false,
            validation_error: None,
          }
          (
            { ..s, detail: Editing(id, orig, updated), map_mode: Browse },
            [
              SetMapMode(Browse),
              SetPickedCoord(lng, lat),
              SetBodyDetailOpen(true),
            ],
          )
        }
        _ => ({ ..s, map_mode: Browse }, [SetMapMode(Browse)])
      }
    }
    MapError(msg) => ({ ..s, map_error: Some(msg), }, [])
    ClearMapError => ({ ..s, map_error: None, }, [])
    DismissToast => ({ ..s, toast: None }, [])
    ToggleMobileSidebar => {
      let opening = !s.mobile_sidebar_open
      if opening && s.detail != Closed {
        let (closed_st, close_effs) = close_detail_with_effects(s)
        if closed_st.detail != Closed {
          // Editing form is currently saving; do not forcibly close detail drawer.
          (s, [])
        } else {
          ({ ..closed_st, mobile_sidebar_open: true, }, close_effs)
        }
      } else {
        ({ ..s, mobile_sidebar_open: opening, }, [])
      }
    }
    EscapePressed =>
      if s.map_mode == PickCoord {
        cancel_pick_coord(s)
      } else if s.modal != NoModal {
        if s.is_modal_busy() {
          (s, [])
        } else {
          (
            { ..s, modal: NoModal, modal_seq: s.modal_seq + 1 },
            [ClearPickedCoord],
          )
        }
      } else if s.confirm_delete_id is Some(_) {
        ({ ..s, confirm_delete_id: None }, [])
      } else if s.detail is Editing(id, _, form) {
        if form.saving {
          (s, [])
        } else {
          ({ ..s, detail: Viewing(id) }, [ClearPickedCoord])
        }
      } else {
        close_detail_with_effects(s)
      }
    // ---------- Edit Place Workflow ----------
    StartEditPlace(id) => {
      let busy_on_place = s.deleting_id == Some(id) ||
        (match s.enrichment {
          ApplyingEnrichment(eid, _, _) | DiscardingEnrichment(eid, _, _) => eid == id
          _ => false
        })
      if !s.capabilities.can_edit || busy_on_place {
        (s, [])
      } else {
        match s.catalog.get(id) {
          Some(p) => {
            let form = EditForm::from_place(p)
            let effs : Array[Effect] = []
            if p.location is Some(loc) && @domain.is_valid_coords(loc.lat, loc.lng) {
              effs.push(SetPickedCoord(loc.lng, loc.lat))
            } else {
              effs.push(ClearPickedCoord)
            }
            (
              {
                ..s,
                detail: Editing(id, p, form),
                confirm_delete_id: None,
                mobile_sidebar_open: false,
              },
              effs,
            )
          }
          None => (s, [])
        }
      }
    }
    CancelEditPlace =>
      match s.detail {
        Editing(id, _, form) if !form.saving =>
          (
            { ..s, detail: Viewing(id), map_mode: Browse },
            [SetMapMode(Browse), ClearPickedCoord],
          )
        _ => (s, [])
      }
    EditFormChanged(field) =>
      match s.detail {
        Editing(id, orig, form) if !form.saving => {
          let effs : Array[Effect] = if field is ClearCoords {
            [ClearPickedCoord]
          } else {
            []
          }
          (
            { ..s, detail: Editing(id, orig, apply_form_field(form, field)) },
            effs,
          )
        }
        _ => (s, [])
      }
    StartPickCoord => {
      // Check active QuickAddModal BEFORE s.detail so modal pick never mutates a hidden Edit form.
      match s.modal {
        QuickAddModal(qa) =>
          match qa.step {
            ReviewDraft(draft, form) if !form.saving => {
              let effs : Array[Effect] = [
                SetMapMode(PickCoord),
                SetBodyDetailOpen(false),
              ]
              match parse_form_coords(form.lat_str, form.lng_str) {
                Ok(Some(loc)) => effs.push(SetPickedCoord(loc.lng, loc.lat))
                _ => effs.push(ClearPickedCoord)
              }
              return (
                {
                  ..s,
                  modal: QuickAddModal({
                    ..qa,
                    step: ReviewDraft(draft, { ..form, picking_coord: true }),
                  }),
                  map_mode: PickCoord,
                  toast: None,
                  mobile_sidebar_open: false,
                },
                effs,
              )
            }
            ManualEntry(form) if !form.saving => {
              let effs : Array[Effect] = [
                SetMapMode(PickCoord),
                SetBodyDetailOpen(false),
              ]
              match parse_form_coords(form.lat_str, form.lng_str) {
                Ok(Some(loc)) => effs.push(SetPickedCoord(loc.lng, loc.lat))
                _ => effs.push(ClearPickedCoord)
              }
              return (
                {
                  ..s,
                  modal: QuickAddModal({
                    ..qa,
                    step: ManualEntry({ ..form, picking_coord: true }),
                  }),
                  map_mode: PickCoord,
                  toast: None,
                  mobile_sidebar_open: false,
                },
                effs,
              )
            }
            _ => ()
          }
        _ => ()
      }
      match s.detail {
        Editing(id, orig, form) if !form.saving => {
          let effs : Array[Effect] = [
            SetMapMode(PickCoord),
            SetBodyDetailOpen(false),
          ]
          match parse_form_coords(form.lat_str, form.lng_str) {
            Ok(Some(loc)) => effs.push(SetPickedCoord(loc.lng, loc.lat))
            _ => effs.push(ClearPickedCoord)
          }
          (
            {
              ..s,
              detail: Editing(id, orig, { ..form, picking_coord: true }),
              map_mode: PickCoord,
              toast: None,
              mobile_sidebar_open: false,
            },
            effs,
          )
        }
        _ => (s, [])
      }
    }
    CancelPickCoord => cancel_pick_coord(s)
    SubmitEditPlace =>
      match s.detail {
        Editing(id, orig, form) if !form.saving =>
          match build_place_patch(orig, form) {
            Err(msg) =>
              (
                {
                  ..s,
                  detail: Editing(id, orig, {
                    ..form,
                    validation_error: Some(msg),
                  }),
                },
                [],
              )
            Ok(None) =>
              (
                {
                  ..s,
                  detail: Viewing(id),
                  map_mode: Browse,
                  toast: Some({ kind: Info, message: "No changes to save." }),
                },
                [SetMapMode(Browse), ClearPickedCoord],
              )
            Ok(Some(patch)) => {
              let next_req = s.edit_req_id + 1
              (
                {
                  ..s,
                  edit_req_id: next_req,
                  detail: Editing(id, orig, {
                    ..form,
                    saving: true,
                    validation_error: None,
                  }),
                },
                [UpdatePlace(id, next_req, patch)],
              )
            }
          }
        _ => (s, [])
      }
    PlaceUpdated(req_id, place) =>
      if req_id == s.edit_req_id &&
        s.selected_place_id() == Some(place.id) &&
        s.modal == NoModal {
        open_place_after_mutation(s, place, "Saved changes to \{place.name}.")
      } else {
        // Modal is open or user navigated elsewhere: upsert cleanly and exit matching Editing
        // state without destroying an open modal or hijacking focus.
        let matching_edit = req_id == s.edit_req_id &&
          (match s.detail {
            Editing(eid, _, _) => eid == place.id
            _ => false
          })
        let next_detail : DetailMode = if matching_edit {
          Viewing(place.id)
        } else {
          s.detail
        }
        let base : AppState = {
          ..s,
          catalog: s.catalog.upsert_place(place),
          detail: next_detail,
          enrichment_req_id: if matching_edit {
            s.enrichment_req_id + 1
          } else {
            s.enrichment_req_id
          },
          enrichment: if matching_edit { NoEnrichment } else { s.enrichment },
          toast: Some({
            kind: Success,
            message: "Saved changes to \{place.name}.",
          }),
        }
        let (st2, effs) = apply_filters(
          base,
          base.filters,
          relax_empty=false,
          fit_on_change=false,
        )
        if matching_edit {
          effs.push(ClearPickedCoord)
        }
        (st2, effs)
      }
    PlaceUpdateFailed(id, req_id, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      match base.detail {
        Editing(eid, orig, form) if eid == id && req_id == base.edit_req_id =>
          (
            {
              ..base,
              detail: Editing(eid, orig, {
                ..form,
                saving: false,
                validation_error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ =>
          (
            { ..base, toast: Some({ kind: Error, message: err.message() }) },
            auth_effs,
          )
      }
    }
    // ---------- Delete & Tombstones Workflow ----------
    RequestDeletePlace(id) =>
      if s.capabilities.can_delete {
        ({ ..s, confirm_delete_id: Some(id) }, [])
      } else {
        (s, [])
      }
    CancelDeletePlace => ({ ..s, confirm_delete_id: None }, [])
    ConfirmDeletePlace(id) =>
      if s.capabilities.can_delete && s.deleting_id is None {
        let next_req = s.delete_req_id + 1
        (
          {
            ..s,
            confirm_delete_id: None,
            deleting_id: Some(id),
            delete_req_id: next_req,
          },
          [DeletePlace(id, next_req)],
        )
      } else {
        (s, [])
      }
    PlaceDeleted(req_id, ts) => {
      let next_cat = s.catalog.remove_place(ts.pub_id)
      let same_sel = s.selected_place_id() == Some(ts.pub_id)
      let base : AppState = {
        ..s,
        catalog: next_cat,
        deleting_id: if req_id == s.delete_req_id &&
          s.deleting_id == Some(ts.pub_id) {
          None
        } else {
          s.deleting_id
        },
        confirm_delete_id: if s.confirm_delete_id == Some(ts.pub_id) {
          None
        } else {
          s.confirm_delete_id
        },
        enrichment_req_id: if same_sel {
          s.enrichment_req_id + 1
        } else {
          s.enrichment_req_id
        },
        enrichment: if same_sel { NoEnrichment } else { s.enrichment },
        toast: Some({
          kind: Success,
          message: "Deleted \{ts.name}. You can restore it anytime from Trash.",
        }),
      }
      apply_filters(base, base.filters, relax_empty=true, fit_on_change=false)
    }
    PlaceDeleteFailed(id, req_id, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      let clear_del = req_id == base.delete_req_id &&
        base.deleting_id == Some(id)
      (
        {
          ..base,
          deleting_id: if clear_del { None } else { base.deleting_id },
          confirm_delete_id: if base.confirm_delete_id == Some(id) {
            None
          } else {
            base.confirm_delete_id
          },
          toast: Some({ kind: Error, message: err.message() }),
        },
        auth_effs,
      )
    }
    OpenTombstonesModal =>
      if !s.capabilities.can_edit || s.is_modal_busy() || s.is_picking_coord() {
        (s, [])
      } else {
        let next_seq = s.modal_seq + 1
        (
          {
            ..s,
            modal_seq: next_seq,
            modal: TombstonesModal({
              loading: true,
              entries: [],
              restoring_id: None,
              error: None,
            }),
            mobile_sidebar_open: false,
          },
          [LoadTombstones(next_seq), FocusModalDialog],
        )
      }
    TombstonesLoaded(seq, entries) =>
      if seq != s.modal_seq {
        (s, [])
      } else {
        match s.modal {
          TombstonesModal(tm) =>
            (
              {
                ..s,
                modal: TombstonesModal({
                  ..tm,
                  loading: false,
                  entries,
                  error: None,
                }),
              },
              [],
            )
          _ => (s, [])
        }
      }
    TombstonesLoadFailed(seq, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      if seq != base.modal_seq {
        return (base, auth_effs)
      }
      match base.modal {
        TombstonesModal(tm) =>
          (
            {
              ..base,
              modal: TombstonesModal({
                ..tm,
                loading: false,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ => (base, auth_effs)
      }
    }
    RestoreTombstone(id) =>
      match s.modal {
        TombstonesModal(tm) if tm.restoring_id is None =>
          (
            {
              ..s,
              modal: TombstonesModal({ ..tm, restoring_id: Some(id), error: None }),
            },
            [RestorePlace(s.modal_seq, id)],
          )
        _ => (s, [])
      }
    PlaceRestored(seq, place) => {
      let next_cat = s.catalog.upsert_place(place)
      let next_modal : ActiveModal = match s.modal {
        TombstonesModal(tm) if seq == s.modal_seq => {
          let remaining : Array[@domain.TombstoneEntry] = []
          for e in tm.entries {
            if e.pub_id != place.id {
              remaining.push(e)
            }
          }
          TombstonesModal({ ..tm, entries: remaining, restoring_id: None })
        }
        other => other
      }
      let msg = if place.status == Ignored {
        "Restored \{place.name} (status: Ignored)."
      } else {
        "Restored \{place.name}."
      }
      let base : AppState = {
        ..s,
        catalog: next_cat,
        modal: next_modal,
        toast: Some({ kind: Success, message: msg }),
      }
      apply_filters(base, base.filters, relax_empty=false, fit_on_change=false)
    }
    PlaceRestoreFailed(seq, _id, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      match base.modal {
        TombstonesModal(tm) if seq == base.modal_seq =>
          (
            {
              ..base,
              modal: TombstonesModal({
                ..tm,
                restoring_id: None,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ =>
          (
            { ..base, toast: Some({ kind: Error, message: err.message() }) },
            auth_effs,
          )
      }
    }
    // ---------- AI Enrichment Workflow ----------
    StartEnrichPlace(id) =>
      if !s.capabilities.can_enrich {
        (s, [])
      } else {
        let busy = match s.enrichment {
          LoadingEnrichment(_)
          | RunningEnrichment(_)
          | ApplyingEnrichment(_, _, _)
          | DiscardingEnrichment(_, _, _) => true
          _ => false
        }
        if busy {
          (s, [])
        } else {
          let next_req = s.enrichment_req_id + 1
          (
            {
              ..s,
              enrichment_req_id: next_req,
              enrichment: RunningEnrichment(id),
            },
            [EnrichPlace(id, next_req)],
          )
        }
      }
    EnrichmentLoaded(id, req_id, prop_opt) =>
      if req_id != s.enrichment_req_id ||
        s.selected_place_id() != Some(id) ||
        s.enrichment != LoadingEnrichment(id) {
        (s, [])
      } else {
        match prop_opt {
          Some(prop) => {
            let defaults = match s.catalog.get(id) {
              Some(p) => @domain.proposed_enrichment_keys(p, prop)
              None => []
            }
            ({ ..s, enrichment: ProposalReady(id, prop, defaults) }, [])
          }
          None => ({ ..s, enrichment: NoEnrichment }, [])
        }
      }
    EnrichmentLoadFailed(id, req_id, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      if req_id == s.enrichment_req_id &&
        base.selected_place_id() == Some(id) &&
        base.enrichment == LoadingEnrichment(id) {
        ({ ..base, enrichment: NoEnrichment }, auth_effs)
      } else {
        (base, auth_effs)
      }
    }
    EnrichmentGenerated(id, req_id, prop) =>
      if req_id != s.enrichment_req_id || s.selected_place_id() != Some(id) {
        (s, [])
      } else {
        let defaults = match s.catalog.get(id) {
          Some(p) => @domain.proposed_enrichment_keys(p, prop)
          None => []
        }
        (
          {
            ..s,
            enrichment: ProposalReady(id, prop, defaults),
            toast: Some({
              kind: Info,
              message: "AI enrichment ready — review changes before applying.",
            }),
          },
          [],
        )
      }
    EnrichmentFailed(id, req_id, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      if !base.capabilities.can_enrich {
        return (base, auth_effs)
      }
      if req_id != base.enrichment_req_id || base.selected_place_id() != Some(id) {
        (base, auth_effs)
      } else {
        ({ ..base, enrichment: EnrichmentError(id, err.message()) }, auth_effs)
      }
    }
    ToggleEnrichField(key) =>
      match s.enrichment {
        ProposalReady(eid, prop, selected) => {
          let next_selected : Array[String] = []
          if selected.contains(key) {
            for k in selected {
              if k != key {
                next_selected.push(k)
              }
            }
          } else {
            let all_keys = match s.catalog.get(eid) {
              Some(p) => @domain.proposed_enrichment_keys(p, prop)
              None => []
            }
            if all_keys.contains(key) {
              for k in all_keys {
                if k == key || selected.contains(k) {
                  next_selected.push(k)
                }
              }
            } else {
              for k in selected {
                next_selected.push(k)
              }
            }
          }
          ({ ..s, enrichment: ProposalReady(eid, prop, next_selected) }, [])
        }
        _ => (s, [])
      }
    SelectAllEnrichFields =>
      match s.enrichment {
        ProposalReady(eid, prop, _) => {
          let all_keys = match s.catalog.get(eid) {
            Some(p) => @domain.proposed_enrichment_keys(p, prop)
            None => []
          }
          ({ ..s, enrichment: ProposalReady(eid, prop, all_keys) }, [])
        }
        _ => (s, [])
      }
    ClearEnrichFields =>
      match s.enrichment {
        ProposalReady(eid, prop, _) =>
          ({ ..s, enrichment: ProposalReady(eid, prop, []) }, [])
        _ => (s, [])
      }
    ApplyEnrichment(id) =>
      match s.enrichment {
        ProposalReady(eid, prop, selected) if eid == id && !selected.is_empty() => {
          let next_req = s.enrichment_req_id + 1
          (
            {
              ..s,
              enrichment_req_id: next_req,
              enrichment: ApplyingEnrichment(id, prop, selected),
            },
            [ApplyEnrichment(id, next_req, Some(selected))],
          )
        }
        _ => (s, [])
      }
    EnrichmentApplied(req_id, place) => {
      let viewing_same = s.detail == Viewing(place.id)
      if req_id == s.enrichment_req_id && viewing_same && s.modal == NoModal {
        open_place_after_mutation(
          s,
          place,
          "Applied AI enrichment to \{place.name}.",
        )
      } else {
        // Modal is open, or user switched to Edit/another venue: upsert cleanly
        // and clear ApplyingEnrichment so buttons are never stuck disabled.
        let clear_enrich = match s.enrichment {
          ApplyingEnrichment(eid, _, _) => eid == place.id
          _ => req_id == s.enrichment_req_id && s.selected_place_id() == Some(place.id)
        }
        let base : AppState = {
          ..s,
          catalog: s.catalog.upsert_place(place),
          enrichment_req_id: if clear_enrich {
            s.enrichment_req_id + 1
          } else {
            s.enrichment_req_id
          },
          enrichment: if clear_enrich { NoEnrichment } else { s.enrichment },
          toast: Some({
            kind: Success,
            message: "Applied AI enrichment to \{place.name}.",
          }),
        }
        apply_filters(base, base.filters, relax_empty=false, fit_on_change=false)
      }
    }
    EnrichmentApplyFailed(id, req_id, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      if !base.capabilities.can_enrich {
        return (base, auth_effs)
      }
      match base.enrichment {
        ApplyingEnrichment(eid, prop, selected) if eid == id &&
          req_id == base.enrichment_req_id =>
          match err {
            Conflict(_) | Validation(_) =>
              (
                {
                  ..base,
                  enrichment: ProposalReady(eid, prop, selected),
                  toast: Some({ kind: Error, message: err.message() }),
                },
                auth_effs,
              )
            _ =>
              (
                { ..base, enrichment: EnrichmentError(id, err.message()) },
                auth_effs,
              )
          }
        _ =>
          (
            { ..base, toast: Some({ kind: Error, message: err.message() }) },
            auth_effs,
          )
      }
    }
    DiscardEnrichment(id) =>
      match s.enrichment {
        ProposalReady(eid, prop, selected) if eid == id => {
          let next_req = s.enrichment_req_id + 1
          (
            {
              ..s,
              enrichment_req_id: next_req,
              enrichment: DiscardingEnrichment(id, prop, selected),
            },
            [DiscardEnrichment(id, next_req)],
          )
        }
        _ => (s, [])
      }
    EnrichmentDiscarded(id, req_id) =>
      if req_id == s.enrichment_req_id && s.selected_place_id() == Some(id) {
        (
          {
            ..s,
            enrichment: NoEnrichment,
            toast: Some({ kind: Info, message: "Discarded enrichment proposal." }),
          },
          [],
        )
      } else {
        (s, [])
      }
    EnrichmentDiscardFailed(id, req_id, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      if !base.capabilities.can_enrich {
        return (base, auth_effs)
      }
      if req_id == base.enrichment_req_id &&
        base.selected_place_id() == Some(id) {
        ({ ..base, enrichment: EnrichmentError(id, err.message()) }, auth_effs)
      } else {
        (base, auth_effs)
      }
    }
    DismissEnrichmentError => ({ ..s, enrichment: NoEnrichment }, [])
    // ---------- Quick-Add Workflow ----------
    OpenQuickAddModal =>
      if !s.capabilities.can_create || s.is_modal_busy() || s.is_picking_coord() {
        (s, [])
      } else {
        let next_seq = s.modal_seq + 1
        let (next_detail, extra_effs) : (DetailMode, Array[Effect]) = match s.detail {
          Editing(id, _, form) if !form.saving =>
            (Viewing(id), [ClearPickedCoord])
          other => (other, [])
        }
        let effs : Array[Effect] = [FocusModalDialog]
        for e in extra_effs {
          effs.push(e)
        }
        (
          {
            ..s,
            detail: next_detail,
            modal_seq: next_seq,
            modal: QuickAddModal(QuickAddState::initial()),
            mobile_sidebar_open: false,
          },
          effs,
        )
      }
    QuickAddSetQuery(q) =>
      match s.modal {
        QuickAddModal(qa) =>
          ({ ..s, modal: QuickAddModal({ ..qa, query: q, error: None }) }, [])
        _ => (s, [])
      }
    QuickAddSetCityHint(c) =>
      match s.modal {
        QuickAddModal(qa) =>
          ({ ..s, modal: QuickAddModal({ ..qa, city_hint: c, error: None }) }, [])
        _ => (s, [])
      }
    QuickAddSetCountryHint(c) =>
      match s.modal {
        QuickAddModal(qa) =>
          (
            { ..s, modal: QuickAddModal({ ..qa, country_hint: c, error: None }) },
            [],
          )
        _ => (s, [])
      }
    QuickAddRunAI =>
      match s.modal {
        QuickAddModal(qa) if qa.step == SearchInput => {
          let q = qa.query.trim().to_owned()
          if q.is_empty() {
            (
              {
                ..s,
                modal: QuickAddModal({
                  ..qa,
                  error: Some("Enter a venue name to research."),
                }),
              },
              [],
            )
          } else {
            let next_seq = s.modal_seq + 1
            let req : @domain.QuickAddRequest = {
              query: q,
              city_hint: opt_trimmed(qa.city_hint),
              country_hint: opt_trimmed(qa.country_hint),
            }
            (
              {
                ..s,
                modal_seq: next_seq,
                modal: QuickAddModal({ ..qa, step: Researching, error: None }),
              },
              [QuickAddPreview(next_seq, req)],
            )
          }
        }
        _ => (s, [])
      }
    QuickAddSwitchManual =>
      match s.modal {
        QuickAddModal(qa) => {
          let form = EditForm::empty_with_hints(
            qa.query,
            qa.city_hint,
            qa.country_hint,
          )
          (
            {
              ..s,
              modal_seq: s.modal_seq + 1,
              modal: QuickAddModal({ ..qa, step: ManualEntry(form), error: None }),
            },
            [],
          )
        }
        _ => (s, [])
      }
    QuickAddBackToSearch =>
      match s.modal {
        QuickAddModal(qa) if !s.is_modal_busy() =>
          (
            {
              ..s,
              modal_seq: s.modal_seq + 1,
              modal: QuickAddModal({ ..qa, step: SearchInput, error: None }),
              map_mode: Browse,
            },
            [SetMapMode(Browse), ClearPickedCoord],
          )
        _ => (s, [])
      }
    QuickAddPreviewReady(seq, draft) =>
      if seq != s.modal_seq {
        (s, [])
      } else {
        match s.modal {
          QuickAddModal(qa) if qa.step == Researching => {
            let form = EditForm::from_create_input(
              draft.input,
              business_status=draft.business_status,
            )
            let effs : Array[Effect] = []
            if draft.input.location is Some(loc) &&
              @domain.is_valid_coords(loc.lat, loc.lng) {
              effs.push(SetPickedCoord(loc.lng, loc.lat))
            }
            (
              {
                ..s,
                modal: QuickAddModal({
                  ..qa,
                  step: ReviewDraft(draft, form),
                  error: None,
                }),
              },
              effs,
            )
          }
          _ => (s, [])
        }
      }
    QuickAddPreviewFailed(seq, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      if seq != base.modal_seq {
        return (base, auth_effs)
      }
      match base.modal {
        QuickAddModal(qa) if qa.step == Researching =>
          (
            {
              ..base,
              modal: QuickAddModal({
                ..qa,
                step: SearchInput,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ => (base, auth_effs)
      }
    }
    QuickAddFormChanged(field) =>
      match s.modal {
        QuickAddModal(qa) => {
          let is_saving = match qa.step {
            ReviewDraft(_, form) | ManualEntry(form) => form.saving
            _ => false
          }
          if is_saving {
            return (s, [])
          }
          let effs : Array[Effect] = if field is ClearCoords {
            [ClearPickedCoord]
          } else {
            []
          }
          let next_step : QuickAddStep = match qa.step {
            ReviewDraft(draft, form) =>
              ReviewDraft(draft, apply_form_field(form, field))
            ManualEntry(form) => ManualEntry(apply_form_field(form, field))
            other => other
          }
          ({ ..s, modal: QuickAddModal({ ..qa, step: next_step }) }, effs)
        }
        _ => (s, [])
      }
    QuickAddSubmit =>
      match s.modal {
        QuickAddModal(qa) =>
          match qa.step {
            ReviewDraft(draft, form) if !form.saving =>
              match build_create_input(form) {
                Err(msg) =>
                  (
                    {
                      ..s,
                      modal: QuickAddModal({
                        ..qa,
                        step: ReviewDraft(draft, {
                          ..form,
                          validation_error: Some(msg),
                        }),
                      }),
                    },
                    [],
                  )
                Ok(input) => {
                  let updated_draft : @domain.QuickAddDraft = {
                    ..draft,
                    input,
                    business_status: opt_trimmed(form.business_status),
                  }
                  (
                    {
                      ..s,
                      modal: QuickAddModal({
                        ..qa,
                        step: ReviewDraft(updated_draft, {
                          ..form,
                          saving: true,
                          validation_error: None,
                        }),
                      }),
                    },
                    [QuickAddCommit(s.modal_seq, updated_draft)],
                  )
                }
              }
            ManualEntry(form) if !form.saving =>
              match build_create_input(form) {
                Err(msg) =>
                  (
                    {
                      ..s,
                      modal: QuickAddModal({
                        ..qa,
                        step: ManualEntry({
                          ..form,
                          validation_error: Some(msg),
                        }),
                      }),
                    },
                    [],
                  )
                Ok(input) =>
                  (
                    {
                      ..s,
                      modal: QuickAddModal({
                        ..qa,
                        step: ManualEntry({
                          ..form,
                          saving: true,
                          validation_error: None,
                        }),
                      }),
                    },
                    [CreatePlace(s.modal_seq, input)],
                  )
              }
            _ => (s, [])
          }
        _ => (s, [])
      }
    PlaceCreated(seq, place) =>
      if seq == s.modal_seq {
        open_place_after_mutation(s, place, "Added \{place.name} to catalog.")
      } else {
        let base : AppState = {
          ..s,
          catalog: s.catalog.upsert_place(place),
          toast: Some({
            kind: Success,
            message: "Added \{place.name} to catalog.",
          }),
        }
        apply_filters(base, base.filters, relax_empty=false, fit_on_change=false)
      }
    PlaceCreateFailed(seq, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      match base.modal {
        QuickAddModal(qa) if seq == base.modal_seq => {
          let next_step : QuickAddStep = match qa.step {
            ReviewDraft(draft, form) =>
              ReviewDraft(draft, {
                ..form,
                saving: false,
                validation_error: Some(err.message()),
              })
            ManualEntry(form) =>
              ManualEntry({
                ..form,
                saving: false,
                validation_error: Some(err.message()),
              })
            other => other
          }
          (
            {
              ..base,
              modal: QuickAddModal({
                ..qa,
                step: next_step,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        }
        _ =>
          (
            { ..base, toast: Some({ kind: Error, message: err.message() }) },
            auth_effs,
          )
      }
    }
    // ---------- Sync Workflow ----------
    OpenSyncModal =>
      if !s.capabilities.can_sync || s.is_modal_busy() || s.is_picking_coord() {
        (s, [])
      } else {
        let next_seq = s.modal_seq + 1
        (
          {
            ..s,
            modal_seq: next_seq,
            modal: SyncModal(SyncModalState::initial()),
            mobile_sidebar_open: false,
          },
          [LoadSyncStatus(next_seq), FocusModalDialog],
        )
      }
    SyncStatusLoaded(seq, st) =>
      if seq != s.modal_seq {
        (s, [])
      } else {
        match s.modal {
          SyncModal(sm) => {
            let is_initial = sm.status is None
            let mins = if st.interval_secs >= 900 {
              st.interval_secs / 60
            } else {
              60
            }
            (
              {
                ..s,
                modal: SyncModal({
                  ..sm,
                  loading: false,
                  status: Some(st),
                  schedule_enabled: if is_initial {
                    st.enabled
                  } else {
                    sm.schedule_enabled
                  },
                  schedule_interval_mins: if is_initial {
                    mins.to_string()
                  } else {
                    sm.schedule_interval_mins
                  },
                  error: None,
                }),
              },
              [],
            )
          }
          _ => (s, [])
        }
      }
    SyncStatusLoadFailed(seq, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      if seq != base.modal_seq {
        return (base, auth_effs)
      }
      match base.modal {
        SyncModal(sm) =>
          (
            {
              ..base,
              modal: SyncModal({
                ..sm,
                loading: false,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ => (base, auth_effs)
      }
    }
    SyncCsvFileSelected =>
      match s.modal {
        SyncModal(sm) if !sm.csv_uploading =>
          (s, [ReadCsvFile(s.modal_seq, "sync-csv-input")])
        _ => (s, [])
      }
    SyncCsvFileRead(seq, filename, text) =>
      if seq != s.modal_seq {
        (s, [])
      } else {
        match s.modal {
          SyncModal(sm) if !sm.csv_uploading =>
            (
              {
                ..s,
                modal: SyncModal({
                  ..sm,
                  csv_payload: Some(CsvPayload::new(filename, text)),
                  error: None,
                }),
              },
              [],
            )
          _ => (s, [])
        }
      }
    SyncCsvFileError(seq, msg) =>
      if seq != s.modal_seq {
        (s, [])
      } else {
        match s.modal {
          SyncModal(sm) =>
            ({ ..s, modal: SyncModal({ ..sm, error: Some(msg) }) }, [])
          _ => (s, [])
        }
      }
    SubmitSyncCsv =>
      match s.modal {
        SyncModal(sm) if !sm.csv_uploading =>
          match sm.csv_payload {
            Some(payload) if !payload.text.trim().is_empty() =>
              (
                {
                  ..s,
                  modal: SyncModal({
                    ..sm,
                    csv_uploading: true,
                    error: None,
                    last_message: None,
                  }),
                },
                [SyncUntappdCsv(s.modal_seq, payload.text)],
              )
            _ =>
              (
                {
                  ..s,
                  modal: SyncModal({
                    ..sm,
                    error: Some("Select a non-empty Untappd CSV export file first."),
                  }),
                },
                [],
              )
          }
        _ => (s, [])
      }
    SyncCsvCompleted(seq, report) => {
      let summary = format_import_report(report)
      let next_req = s.load_request_id + 1
      let next_modal : ActiveModal = match s.modal {
        SyncModal(sm) if seq == s.modal_seq =>
          SyncModal({
            ..sm,
            csv_uploading: false,
            csv_payload: None,
            last_message: Some(summary),
            error: None,
          })
        other => other
      }
      let effs : Array[Effect] = [LoadCatalog(next_req)]
      if seq == s.modal_seq {
        effs.push(LoadSyncStatus(s.modal_seq))
        effs.push(ClearFileInput("sync-csv-input"))
      }
      (
        {
          ..s,
          load_request_id: next_req,
          modal: next_modal,
          toast: Some({ kind: Success, message: summary }),
        },
        effs,
      )
    }
    SyncCsvFailed(seq, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      match base.modal {
        SyncModal(sm) if seq == base.modal_seq =>
          (
            {
              ..base,
              modal: SyncModal({
                ..sm,
                csv_uploading: false,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ =>
          (
            { ..base, toast: Some({ kind: Error, message: err.message() }) },
            auth_effs,
          )
      }
    }
    SyncRssUrlChanged(v) =>
      match s.modal {
        SyncModal(sm) =>
          ({ ..s, modal: SyncModal({ ..sm, rss_url_input: v, error: None }) }, [])
        _ => (s, [])
      }
    SubmitSyncRss =>
      match s.modal {
        SyncModal(sm) if !sm.rss_syncing => {
          let rss_opt = opt_trimmed(sm.rss_url_input)
          let configured = match sm.status {
            Some(st) => st.rss_configured
            None => false
          }
          if rss_opt is None && !configured {
            (
              {
                ..s,
                modal: SyncModal({
                  ..sm,
                  error: Some(
                    "Paste your Untappd personal RSS URL (https://untappd.com/rss/user/...) first.",
                  ),
                }),
              },
              [],
            )
          } else {
            (
              {
                ..s,
                modal: SyncModal({
                  ..sm,
                  rss_syncing: true,
                  error: None,
                  last_message: None,
                }),
              },
              [SyncUntappdRss(s.modal_seq, rss_opt)],
            )
          }
        }
        _ => (s, [])
      }
    SyncRssCompleted(seq, report) => {
      let summary = format_import_report(report)
      let next_req = s.load_request_id + 1
      let next_modal : ActiveModal = match s.modal {
        SyncModal(sm) if seq == s.modal_seq =>
          SyncModal({
            ..sm,
            rss_syncing: false,
            rss_url_input: "",
            last_message: Some(summary),
            error: None,
          })
        other => other
      }
      let effs : Array[Effect] = [LoadCatalog(next_req)]
      if seq == s.modal_seq {
        effs.push(LoadSyncStatus(s.modal_seq))
      }
      (
        {
          ..s,
          load_request_id: next_req,
          modal: next_modal,
          toast: Some({ kind: Success, message: summary }),
        },
        effs,
      )
    }
    SyncRssFailed(seq, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      match base.modal {
        SyncModal(sm) if seq == base.modal_seq =>
          (
            {
              ..base,
              modal: SyncModal({
                ..sm,
                rss_syncing: false,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ =>
          (
            { ..base, toast: Some({ kind: Error, message: err.message() }) },
            auth_effs,
          )
      }
    }
    SyncScheduleEnabledChanged(enabled) =>
      match s.modal {
        SyncModal(sm) =>
          (
            {
              ..s,
              modal: SyncModal({ ..sm, schedule_enabled: enabled, error: None }),
            },
            [],
          )
        _ => (s, [])
      }
    SyncScheduleIntervalChanged(val) =>
      match s.modal {
        SyncModal(sm) =>
          (
            {
              ..s,
              modal: SyncModal({
                ..sm,
                schedule_interval_mins: val,
                error: None,
              }),
            },
            [],
          )
        _ => (s, [])
      }
    SubmitSyncSchedule =>
      match s.modal {
        SyncModal(sm) if !sm.schedule_saving => {
          let mins = @string.parse_int(sm.schedule_interval_mins.trim()) catch {
            _ => -1
          }
          if mins < 15 || mins > 10080 {
            (
              {
                ..s,
                modal: SyncModal({
                  ..sm,
                  error: Some(
                    "Schedule interval must be between 15 and 10080 minutes.",
                  ),
                }),
              },
              [],
            )
          } else {
            let req : @domain.SyncScheduleRequest = {
              rss_url: opt_trimmed(sm.rss_url_input),
              enabled: sm.schedule_enabled,
              interval_secs: mins * 60,
            }
            (
              {
                ..s,
                modal: SyncModal({ ..sm, schedule_saving: true, error: None }),
              },
              [ConfigureSyncSchedule(s.modal_seq, req)],
            )
          }
        }
        _ => (s, [])
      }
    SyncScheduleSaved(seq, st) => {
      let msg = if st.enabled {
        "Scheduled Untappd RSS sync enabled (every \{st.interval_secs / 60} min)."
      } else {
        "Scheduled Untappd RSS sync paused."
      }
      let clamped_mins = if st.interval_secs >= 900 {
        st.interval_secs / 60
      } else {
        15
      }
      let next_modal : ActiveModal = match s.modal {
        SyncModal(sm) if seq == s.modal_seq =>
          SyncModal({
            ..sm,
            schedule_saving: false,
            status: Some(st),
            rss_url_input: "",
            schedule_enabled: st.enabled,
            schedule_interval_mins: clamped_mins.to_string(),
            last_message: Some(msg),
            error: None,
          })
        other => other
      }
      (
        {
          ..s,
          modal: next_modal,
          toast: Some({ kind: Success, message: msg }),
        },
        [],
      )
    }
    SyncScheduleFailed(seq, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      match base.modal {
        SyncModal(sm) if seq == base.modal_seq =>
          (
            {
              ..base,
              modal: SyncModal({
                ..sm,
                schedule_saving: false,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ =>
          (
            { ..base, toast: Some({ kind: Error, message: err.message() }) },
            auth_effs,
          )
      }
    }
    // ---------- Backup & Restore Workflow (Editor-only) ----------
    OpenBackupModal =>
      if !s.capabilities.can_edit || s.is_modal_busy() || s.is_picking_coord() {
        (s, [])
      } else {
        let next_seq = s.modal_seq + 1
        (
          {
            ..s,
            modal_seq: next_seq,
            modal: BackupModal(BackupModalState::initial()),
            mobile_sidebar_open: false,
          },
          [FocusModalDialog],
        )
      }
    ExportBackupClicked =>
      if !s.capabilities.can_edit {
        (s, [])
      } else {
        match s.modal {
          BackupModal(bm) if !bm.exporting && !bm.restoring =>
            (
              {
                ..s,
                modal: BackupModal({
                  ..bm,
                  exporting: true,
                  error: None,
                  last_export_summary: None,
                }),
              },
              [ExportBackup(s.modal_seq)],
            )
          _ => (s, [])
        }
      }
    BackupExported(seq, snap, raw_json) =>
      if seq != s.modal_seq {
        (s, [])
      } else {
        let summary = "Exported \{snap.places.length()} places and \{snap.tombstones.length()} deleted tombstones."
        let filename = @domain.backup_download_filename(snap.exported_at)
        let next_modal : ActiveModal = match s.modal {
          BackupModal(bm) =>
            BackupModal({
              ..bm,
              exporting: false,
              last_export_summary: Some(summary),
              error: None,
            })
          other => other
        }
        (
          {
            ..s,
            modal: next_modal,
            toast: Some({ kind: Success, message: summary }),
          },
          [DownloadJsonFile(filename, raw_json)],
        )
      }
    BackupExportFailed(seq, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      match base.modal {
        BackupModal(bm) if seq == base.modal_seq =>
          (
            {
              ..base,
              modal: BackupModal({
                ..bm,
                exporting: false,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ =>
          (
            { ..base, toast: Some({ kind: Error, message: err.message() }) },
            auth_effs,
          )
      }
    }
    BackupFileSelected =>
      match s.modal {
        BackupModal(bm) if !bm.restoring && !bm.exporting => {
          let next_read_seq = bm.file_read_seq + 1
          (
            {
              ..s,
              modal: BackupModal({
                ..bm,
                file_read_seq: next_read_seq,
                file_payload: None,
                replace_confirmed: false,
                last_report: None,
                error: None,
              }),
            },
            [ReadBackupJsonFile(s.modal_seq, next_read_seq, "backup-json-input")],
          )
        }
        _ => (s, [])
      }
    BackupFileRead(seq, read_seq, filename, raw_text) =>
      if seq != s.modal_seq {
        (s, [])
      } else {
        match s.modal {
          BackupModal(bm) if !bm.restoring && read_seq == bm.file_read_seq =>
            match @domain.decode_backup_json(raw_text) {
              Ok(snap) => {
                let payload = BackupFilePayload::new(
                  filename,
                  raw_text.length(),
                  snap,
                )
                (
                  {
                    ..s,
                    modal: BackupModal({
                      ..bm,
                      file_payload: Some(payload),
                      replace_confirmed: false,
                      last_report: None,
                      error: None,
                    }),
                  },
                  [],
                )
              }
              Err(err) =>
                (
                  {
                    ..s,
                    modal: BackupModal({
                      ..bm,
                      file_payload: None,
                      replace_confirmed: false,
                      error: Some(err.message()),
                    }),
                  },
                  [ClearFileInput("backup-json-input")],
                )
            }
          _ => (s, [])
        }
      }
    BackupFileError(seq, read_seq, msg) =>
      if seq != s.modal_seq {
        (s, [])
      } else {
        match s.modal {
          BackupModal(bm) if read_seq == bm.file_read_seq =>
            (
              {
                ..s,
                modal: BackupModal({
                  ..bm,
                  file_payload: None,
                  replace_confirmed: false,
                  error: Some(msg),
                }),
              },
              [ClearFileInput("backup-json-input")],
            )
          _ => (s, [])
        }
      }
    SetRestoreMode(mode) =>
      match s.modal {
        BackupModal(bm) if !bm.restoring && !bm.exporting =>
          (
            {
              ..s,
              modal: BackupModal({
                ..bm,
                restore_mode: mode,
                replace_confirmed: false,
                error: None,
              }),
            },
            [],
          )
        _ => (s, [])
      }
    SetReplaceConfirmed(confirmed) =>
      match s.modal {
        BackupModal(bm) if !bm.restoring && !bm.exporting =>
          (
            {
              ..s,
              modal: BackupModal({
                ..bm,
                replace_confirmed: confirmed,
                error: None,
              }),
            },
            [],
          )
        _ => (s, [])
      }
    SubmitRestoreBackup =>
      if !s.capabilities.can_edit {
        (s, [])
      } else {
        match s.modal {
          BackupModal(bm) if !bm.restoring && !bm.exporting =>
            match bm.file_payload {
              None =>
                (
                  {
                    ..s,
                    modal: BackupModal({
                      ..bm,
                      error: Some("Select a valid backup JSON file first."),
                    }),
                  },
                  [],
                )
              Some(_) if bm.restore_mode == ReplaceAll && !bm.replace_confirmed =>
                (
                  {
                    ..s,
                    modal: BackupModal({
                      ..bm,
                      error: Some(
                        "Please confirm that you want to replace the entire current catalog.",
                      ),
                    }),
                  },
                  [],
                )
              Some(payload) =>
                (
                  {
                    ..s,
                    modal: BackupModal({
                      ..bm,
                      restoring: true,
                      error: None,
                      last_report: None,
                    }),
                  },
                  [RestoreBackup(s.modal_seq, payload.snapshot, bm.restore_mode)],
                )
            }
          _ => (s, [])
        }
      }
    BackupRestored(seq, report) => {
      let summary = if report.places_removed > 0 {
        "Restored \{report.places_restored} places (\{report.places_removed} removed), \{report.tombstones_restored} tombstones."
      } else {
        "Restored \{report.places_restored} places and \{report.tombstones_restored} tombstones."
      }
      let next_req = s.load_request_id + 1
      let next_modal : ActiveModal = match s.modal {
        BackupModal(bm) if seq == s.modal_seq =>
          BackupModal({
            ..bm,
            restoring: false,
            file_payload: None,
            replace_confirmed: false,
            last_report: Some(report),
            error: None,
          })
        other => other
      }
      let was_editing = s.detail is Editing(_, _, _)
      let next_detail : DetailMode = match s.detail {
        Editing(id, _, _) => Viewing(id)
        other => other
      }
      let effs : Array[Effect] = [LoadCatalog(next_req)]
      if was_editing {
        effs.push(ClearPickedCoord)
      }
      if seq == s.modal_seq {
        effs.push(ClearFileInput("backup-json-input"))
      }
      (
        {
          ..s,
          load_request_id: next_req,
          enrichment_req_id: s.enrichment_req_id + 1,
          enrichment: NoEnrichment,
          detail: next_detail,
          confirm_delete_id: None,
          modal: next_modal,
          toast: Some({ kind: Success, message: summary }),
        },
        effs,
      )
    }
    BackupRestoreFailed(seq, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      match base.modal {
        BackupModal(bm) if seq == base.modal_seq =>
          (
            {
              ..base,
              modal: BackupModal({
                ..bm,
                restoring: false,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ =>
          (
            { ..base, toast: Some({ kind: Error, message: err.message() }) },
            auth_effs,
          )
      }
    }
    // ---------- Admin Users & Bans Workflow ----------
    OpenUsersModal =>
      if !s.capabilities.can_edit || s.is_modal_busy() || s.is_picking_coord() {
        (s, [])
      } else {
        let next_seq = s.modal_seq + 1
        (
          {
            ..s,
            modal_seq: next_seq,
            modal: UsersModal(UsersModalState::initial()),
            map_mode: Browse,
            mobile_sidebar_open: false,
          },
          [
            SetMapMode(Browse),
            ClearPickedCoord,
            LoadUsers(next_seq),
            FocusModalDialog,
          ],
        )
      }
    UsersLoaded(seq, users) =>
      if seq != s.modal_seq {
        (s, [])
      } else {
        match s.modal {
          UsersModal(um) =>
            (
              {
                ..s,
                modal: UsersModal({ ..um, loading: false, users, error: None }),
              },
              [],
            )
          _ => (s, [])
        }
      }
    UsersLoadFailed(seq, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      match base.modal {
        UsersModal(um) if seq == base.modal_seq =>
          (
            {
              ..base,
              modal: UsersModal({
                ..um,
                loading: false,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ => (base, auth_effs)
      }
    }
    UsersBanEmailChanged(val) =>
      match s.modal {
        UsersModal(um) if um.busy_email is None =>
          (
            {
              ..s,
              modal: UsersModal({ ..um, ban_email_input: val, error: None }),
            },
            [],
          )
        _ => (s, [])
      }
    UsersBanReasonChanged(val) =>
      match s.modal {
        UsersModal(um) if um.busy_email is None =>
          (
            {
              ..s,
              modal: UsersModal({ ..um, ban_reason_input: val, error: None }),
            },
            [],
          )
        _ => (s, [])
      }
    SubmitBanForm =>
      if !s.capabilities.can_edit {
        (s, [])
      } else {
        match s.modal {
          UsersModal(um) if !um.loading && um.busy_email is None => {
            let trimmed = um.ban_email_input.trim().to_owned().to_lower()
            if trimmed.is_empty() || !trimmed.contains("@") {
              (
                {
                  ..s,
                  modal: UsersModal({
                    ..um,
                    error: Some("Enter a valid email address to ban."),
                  }),
                },
                [],
              )
            } else {
              let clean_reason = opt_trimmed(um.ban_reason_input)
              (
                {
                  ..s,
                  modal: UsersModal({
                    ..um,
                    busy_email: Some(trimmed),
                    error: None,
                  }),
                },
                [BanUser(s.modal_seq, trimmed, clean_reason)],
              )
            }
          }
          _ => (s, [])
        }
      }
    SubmitBanUser(raw_email) =>
      if !s.capabilities.can_edit {
        (s, [])
      } else {
        match s.modal {
          UsersModal(um) if um.busy_email is None => {
            let trimmed = raw_email.trim().to_owned().to_lower()
            if trimmed.is_empty() || !trimmed.contains("@") {
              (
                {
                  ..s,
                  modal: UsersModal({
                    ..um,
                    error: Some("Enter a valid email address to ban."),
                  }),
                },
                [],
              )
            } else {
              (
                {
                  ..s,
                  modal: UsersModal({
                    ..um,
                    busy_email: Some(trimmed),
                    error: None,
                  }),
                },
                [BanUser(s.modal_seq, trimmed, None)],
              )
            }
          }
          _ => (s, [])
        }
      }
    SubmitUnbanUser(email) =>
      if !s.capabilities.can_edit {
        (s, [])
      } else {
        match s.modal {
          UsersModal(um) if um.busy_email is None => {
            let trimmed = email.trim().to_owned().to_lower()
            if trimmed.is_empty() {
              (s, [])
            } else {
              (
                {
                  ..s,
                  modal: UsersModal({
                    ..um,
                    busy_email: Some(trimmed),
                    error: None,
                  }),
                },
                [UnbanUser(s.modal_seq, trimmed)],
              )
            }
          }
          _ => (s, [])
        }
      }
    UserBanUpdated(seq, entry) =>
      if seq != s.modal_seq {
        (s, [])
      } else {
        match s.modal {
          UsersModal(um) => {
            let next_users = upsert_user_entry(um.users, entry)
            let msg = if entry.banned {
              "Banned \{entry.email}."
            } else {
              "Unbanned \{entry.email}."
            }
            let matched_form = um.ban_email_input.trim().to_owned().to_lower() ==
              entry.email
            (
              {
                ..s,
                modal: UsersModal({
                  ..um,
                  users: next_users,
                  busy_email: None,
                  ban_email_input: if matched_form { "" } else { um.ban_email_input },
                  ban_reason_input: if matched_form { "" } else { um.ban_reason_input },
                  error: None,
                }),
                toast: Some({ kind: Success, message: msg }),
              },
              [],
            )
          }
          _ => (s, [])
        }
      }
    UserBanFailed(seq, err) => {
      let (base, auth_effs) = reconcile_auth_error_with_effects(s, err)
      match base.modal {
        UsersModal(um) if seq == base.modal_seq =>
          (
            {
              ..base,
              modal: UsersModal({
                ..um,
                busy_email: None,
                error: Some(err.message()),
              }),
            },
            auth_effs,
          )
        _ =>
          (
            { ..base, toast: Some({ kind: Error, message: err.message() }) },
            auth_effs,
          )
      }
    }
    CloseModal =>
      if s.is_modal_busy() {
        (s, [])
      } else {
        (
          { ..s, modal: NoModal, modal_seq: s.modal_seq + 1, map_mode: Browse },
          [SetMapMode(Browse), ClearPickedCoord],
        )
      }
  }
}
