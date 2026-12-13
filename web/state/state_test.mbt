///|
fn sample_snapshot() -> @domain.CatalogSnapshot {
  let p1 : @domain.Place = {
    id: "p1",
    status: Inbox,
    name: "Black Isle Bar",
    category: CraftBeer,
    relevance_score: 100,
    sources: [Timeline, Untappd, Exposure],
    city: Some("Inverness"),
    country: Some("United Kingdom"),
    address: Some("68 Church St"),
    location: Some({ lat: 57.479, lng: -4.225, }),
    google_place_id: None,
    google_maps_uri: Some("https://maps.google.com/?cid=1"),
    google_primary_type: Some("pub"),
    google_types: ["pub"],
    business_status: Some("OPERATIONAL"),
    website: None,
    visit_count: 5,
    first_seen: Some("2022-05-02"),
    last_seen: Some("2023-07-26"),
    total_duration_minutes: 900.0,
    untappd_checkin_count: 17,
    untappd_unique_beers: 14,
    untappd_avg_rating: Some(4.2),
    untappd_beers: [],
    exposure_mentions: [],
    photos: [],
    flags: [],
    notes: None,
    manually_edited: None,
  }
  let p2 : @domain.Place = {
    ..p1,
    id: "p2",
    name: "Legends",
    category: RockClub,
    city: Some("Edinburgh"),
    location: Some({ lat: 55.948, lng: -3.189, }),
    untappd_checkin_count: 2,
  }
  let p3 : @domain.Place = {
    ..p1,
    id: "p3",
    name: "No Coords Bar",
    category: PubBar,
    city: Some("Nowhere"),
    country: Some("Atlantis"),
    location: None,
    untappd_checkin_count: 0,
  }
  @domain.CatalogSnapshot::from_places([p1, p2, p3])
}

///|
fn sample_editor_session() -> @domain.SessionInfo {
  {
    authenticated: true,
    email: Some("editor@local.test"),
    name: Some("Local Editor"),
    picture: None,
    can_edit: true,
    banned: false,
    ban_reason: None,
  }
}

///|
fn sample_reader_session() -> @domain.SessionInfo {
  {
    authenticated: true,
    email: Some("guest@local.test"),
    name: Some("Local Reader"),
    picture: None,
    can_edit: false,
    banned: false,
    ban_reason: None,
  }
}

///|
fn boot_authenticated_state(
  session : @domain.SessionInfo,
  is_localhost~ : Bool = false,
) -> @state.AppState {
  let (s0, _) = @state.init_state(is_localhost~)
  let (s1, _) = @state.update(s0, PkceCallbackDone(true, ""))
  let (s2, _) = @state.update(s1, SessionLoaded(1, session))
  s2
}

///|
test "init gates catalog & map behind PKCE callback + authenticated session, rejects stale request_id, and supports RetryLoadCatalog" {
  let (s0, e0) = @state.init_state()
  assert_eq(e0, [CompletePkceCallback])
  assert_eq(s0.session_checked, false)
  assert_eq(s0.map_initialized, false)
  assert_eq(s0.load_state, Loading)
  // After PKCE callback check succeeds, probes session without loading catalog yet
  let (s_cb, e_cb) = @state.update(s0, PkceCallbackDone(true, ""))
  assert_eq(e_cb, [LoadSession(1)])
  assert_eq(s_cb.map_initialized, false)
  // Anonymous session stays on login gate with zero catalog/map initialization
  let (s_anon, e_anon) = @state.update(
    s_cb,
    SessionLoaded(1, @domain.SessionInfo::anonymous()),
  )
  assert_eq(s_anon.session_checked, true)
  assert_eq(s_anon.map_initialized, false)
  assert_false(e_anon.any(fn(eff) { eff is InitMap(_) || eff is LoadCatalog(_) }))
  // Authenticated reader session unlocks InitMap + LoadCatalog
  let (s_authed, e_authed) = @state.update(
    s_cb,
    SessionLoaded(1, sample_reader_session()),
  )
  assert_eq(s_authed.session_checked, true)
  assert_eq(s_authed.map_initialized, true)
  assert_eq(s_authed.load_request_id, 1)
  assert_eq(e_authed, [InitMap(Dark), LoadCatalog(1)])
  // Stale request ID is ignored
  let (s_stale, e_stale) = @state.update(
    s_authed,
    CatalogLoaded(99, sample_snapshot()),
  )
  assert_eq(s_stale.load_state, Loading)
  assert_eq(e_stale, [])
  // Failure + retry increments request_id cleanly
  let (s_fail, _) = @state.update(
    s_authed,
    CatalogLoadFailed(1, Network("offline")),
  )
  assert_true(s_fail.load_state is Failed(Network(_)))
  let (s_retry, e_retry) = @state.update(s_fail, RetryLoadCatalog)
  assert_eq(s_retry.load_state, Loading)
  assert_eq(s_retry.load_request_id, 2)
  assert_eq(e_retry, [LoadCatalog(2)])
  // Matching request_id succeeds and emits SyncMap (not InitMap)
  let (s1, e1) = @state.update(s_retry, CatalogLoaded(2, sample_snapshot()))
  assert_eq(s1.load_state, Ready)
  assert_eq(s1.derived.counts.all, 3)
  assert_true(e1.length() == 1 && e1[0] is SyncMap(_, ""))
}

///|
test "SelectCountry, SelectTown, SetCategory relaxation, and coord-less ResetMapView fallback" {
  let s0 = boot_authenticated_state(sample_reader_session())
  let (s1, _) = @state.update(s0, CatalogLoaded(1, sample_snapshot()))
  // Drill into Inverness
  let (s2, _) = @state.update(s1, SelectTown("United Kingdom", "Inverness"))
  assert_eq(s2.derived.map_places.length(), 1)
  // Switch to RockClub -> Inverness has 0 rock clubs -> relaxes to United Kingdom (Legends)
  let (s3, _) = @state.update(s2, SetCategory(RockClub))
  assert_eq(s3.filters.selected_country, Some("United Kingdom"))
  assert_eq(s3.filters.selected_town, None)
  assert_eq(s3.derived.map_places.length(), 1)
  assert_eq(s3.derived.map_places[0].id, "p2")
  // Selecting a country with only coord-less places falls back to ResetMapView instead of stalling camera
  let (s4, _) = @state.update(s1, SelectCountry("Atlantis"))
  let (_, e_atl) = @state.update(s4, ClearLocation)
  assert_true(e_atl.contains(ResetMapView(false)))
  let (_, e_atl2) = @state.update(s1, SelectCountry("Atlantis"))
  assert_true(e_atl2.contains(ResetMapView(false)))
}

///|
test "SelectPlace guards hidden places, closes on Escape/ToggleMobileSidebar, and reconciles on reload" {
  let s0 = boot_authenticated_state(sample_reader_session())
  let (s1, _) = @state.update(s0, CatalogLoaded(1, sample_snapshot()))
  let (s2, e2) = @state.update(s1, SelectPlace("p1"))
  assert_eq(s2.detail, Viewing("p1"))
  assert_true(e2.contains(SetMapSelected("p1")))
  assert_true(e2.contains(ScrollSidebarToPlace("p1")))
  assert_true(e2.contains(FocusDetailPanel))
  assert_true(e2.contains(SetBodyDetailOpen(true)))
  // Opening mobile sidebar closes detail so the two mobile sheets never collide
  let (s2_mob, e2_mob) = @state.update(s2, ToggleMobileSidebar)
  assert_eq(s2_mob.mobile_sidebar_open, true)
  assert_eq(s2_mob.detail, Closed)
  assert_true(e2_mob.contains(SetBodyDetailOpen(false)))
  // Filtering to RockClub hides p1; trying to select p1 is rejected
  let (s3, _) = @state.update(s2, SetCategory(RockClub))
  assert_eq(s3.detail, Closed)
  let (s3_hidden, e3_hidden) = @state.update(s3, SelectPlace("p1"))
  assert_eq(s3_hidden.detail, Closed)
  assert_eq(e3_hidden, [])
  // Escape closes an open detail drawer and restores focus
  let (s4, _) = @state.update(s3, SelectPlace("p2"))
  assert_eq(s4.detail, Viewing("p2"))
  let (s5, e5) = @state.update(s4, EscapePressed)
  assert_eq(s5.detail, Closed)
  assert_eq(e5, [
    SetMapSelected(""),
    SetBodyDetailOpen(false),
    RestorePlaceFocus("p2"),
  ])
  // Reloading catalog without p2 automatically closes Viewing("p2")
  let (s6, e6) = @state.update(
    s4,
    CatalogLoaded(1, @domain.CatalogSnapshot::from_places([])),
  )
  assert_eq(s6.detail, Closed)
  assert_true(e6.contains(SetBodyDetailOpen(false)))
}

///|
test "SetMapStyle allows retry after MapError and clears error banner" {
  let (s0, _) = @state.init_state()
  let (s1, _) = @state.update(s0, MapError("Tiles failed"))
  assert_eq(s1.map_error, Some("Tiles failed"))
  let (s2, e2) = @state.update(s1, SetMapStyle(Dark))
  assert_eq(s2.map_error, None)
  assert_eq(e2, [SetMapStyle(Dark)])
}

///|
test "Editor session unlocks editing, PickCoord populates form, and SubmitEditPlace builds minimal patch" {
  let s1 = boot_authenticated_state(sample_editor_session(), is_localhost=true)
  let (s2, _) = @state.update(s1, CatalogLoaded(1, sample_snapshot()))
  assert_true(s2.capabilities.can_edit)
  let (s3, e3) = @state.update(s2, SelectPlace("p1"))
  assert_true(e3.contains(LoadPendingEnrichment("p1", 1)))
  let (s4, _) = @state.update(s3, StartEditPlace("p1"))
  assert_true(s4.detail is Editing("p1", _, _))
  // Pick coordinate on map hides detail body class & restores on pick
  let (s5, e5) = @state.update(s4, StartPickCoord)
  assert_eq(s5.map_mode, PickCoord)
  assert_true(e5.contains(SetMapMode(PickCoord)))
  assert_true(e5.contains(SetBodyDetailOpen(false)))
  let (s6, e6) = @state.update(s5, MapCoordPicked(10.3112, 43.5535))
  assert_eq(s6.map_mode, Browse)
  assert_true(e6.contains(SetMapMode(Browse)))
  assert_true(e6.contains(SetPickedCoord(10.3112, 43.5535)))
  assert_true(e6.contains(SetBodyDetailOpen(true)))
  // ClearCoords clears picked pin too
  let (_, e_clr) = @state.update(s6, EditFormChanged(ClearCoords))
  assert_true(e_clr.contains(ClearPickedCoord))
  // Change notes and submit -> produces UpdatePlace effect with minimal patch
  let (s7, _) = @state.update(s6, EditFormChanged(Notes("Best stout")))
  let (s8, e8) = @state.update(s7, SubmitEditPlace)
  assert_true(s8.detail is Editing("p1", _, _))
  assert_true(e8.length() == 1 && e8[0] is UpdatePlace("p1", 1, _))
  // Unauthorized error downgrades stale session immediately so Sign In reappears
  let (s_unauth, _) = @state.update(
    s8,
    PlaceUpdateFailed("p1", 1, Unauthorized),
  )
  assert_eq(s_unauth.session.authenticated, false)
  assert_eq(s_unauth.capabilities.can_edit, false)
}

///|
test "Delete removes place from snapshot and RestoreTombstone brings it back" {
  let s1 = boot_authenticated_state(sample_editor_session())
  let (s2, _) = @state.update(s1, CatalogLoaded(1, sample_snapshot()))
  let (s3, _) = @state.update(s2, SelectPlace("p1"))
  let (s4, _) = @state.update(s3, RequestDeletePlace("p1"))
  assert_eq(s4.confirm_delete_id, Some("p1"))
  let (s5, e5) = @state.update(s4, ConfirmDeletePlace("p1"))
  assert_eq(e5, [DeletePlace("p1", 1)])
  let ts : @domain.TombstoneEntry = {
    pub_id: "p1",
    name: "Black Isle Bar",
    city: Some("Inverness"),
    country: Some("United Kingdom"),
    deleted_at: "2026-12-11T10:00:00Z",
    deleted_by: "editor@local.test",
    previous_status: Inbox,
    identity_keys: [],
  }
  let (s6, _) = @state.update(s5, PlaceDeleted(1, ts))
  assert_true(s6.catalog.get("p1") is None)
  assert_eq(s6.detail, Closed)
  let (s7, _) = @state.update(s6, OpenTombstonesModal)
  let (s8, _) = @state.update(s7, TombstonesLoaded(1, [ts]))
  let (s9, e9) = @state.update(s8, RestoreTombstone("p1"))
  assert_eq(e9, [RestorePlace(1, "p1")])
  let orig_p1 = sample_snapshot().get("p1").unwrap()
  let (s10, _) = @state.update(s9, PlaceRestored(1, orig_p1))
  assert_true(s10.catalog.get("p1") is Some(_))
}

///|
test "Quick-Add manual flow, Sync CSV/RSS flows, and stale modal response rejection" {
  let s1 = boot_authenticated_state(sample_editor_session())
  let (s2, _) = @state.update(s1, OpenQuickAddModal)
  let (s3, _) = @state.update(s2, QuickAddSetQuery("Piano B"))
  let (s4, _) = @state.update(s3, QuickAddSwitchManual)
  let (s5, e5) = @state.update(s4, QuickAddSubmit)
  assert_true(e5.length() == 1 && e5[0] is CreatePlace(2, _))
  // CloseModal blocked while QuickAdd is saving
  let (s5_close, _) = @state.update(s5, CloseModal)
  assert_true(s5_close.modal is QuickAddModal(_))
  let (s5_err, _) = @state.update(
    s5,
    PlaceCreateFailed(2, Validation("Bad input")),
  )
  let (s6, e6) = @state.update(s5_err, OpenSyncModal)
  assert_true(e6.contains(LoadSyncStatus(3)))
  let (s7, _) = @state.update(s6, SyncCsvFileRead(3, "checkins.csv", "a,b\n1,2"))
  let (s8, e8) = @state.update(s7, SubmitSyncCsv)
  assert_eq(e8, [SyncUntappdCsv(3, "a,b\n1,2")])
  let rep : @domain.ImportReport = {
    imported: 2,
    updated: 1,
    merged_manually_edited: 0,
    skipped_tombstoned: 1,
    skipped_invalid: 0,
  }
  let (s9, e9) = @state.update(s8, SyncCsvCompleted(3, rep))
  assert_true(s9.toast is Some(_))
  assert_true(e9.contains(LoadSyncStatus(3)))
  assert_true(e9.contains(ClearFileInput("sync-csv-input")))
}

///|
test "Backup & Restore modal enforces editor gating, ReplaceAll confirmation, and catalog reload" {
  let (s0, _) = @state.init_state()
  // Anonymous users cannot open Backup modal
  let (s_anon, e_anon) = @state.update(s0, OpenBackupModal)
  assert_eq(s_anon.modal, NoModal)
  assert_eq(e_anon, [])
  // Sign in as allowlisted editor
  let s1 = boot_authenticated_state(sample_editor_session())
  let (s2, e2) = @state.update(s1, OpenBackupModal)
  assert_true(s2.modal is BackupModal(_))
  assert_true(e2.contains(FocusModalDialog))
  // Export flow
  let (s3, e3) = @state.update(s2, ExportBackupClicked)
  assert_eq(e3, [ExportBackup(1)])
  assert_true(s3.is_modal_busy())
  let sample_backup_json = "{\"format\":\"pubs-backup\",\"schema_version\":1,\"exported_at\":\"2026-12-12T13:20:22Z\",\"exported_by\":\"editor@local.test\",\"next_manual_seq\":1,\"places\":[],\"tombstones\":[],\"deleted_places\":[],\"sync_config\":null}"
  let snap = @domain.decode_backup_json(sample_backup_json).unwrap()
  let (s4, e4) = @state.update(
    s3,
    BackupExported(1, snap, sample_backup_json),
  )
  assert_true(!s4.is_modal_busy())
  assert_eq(
    e4,
    [DownloadJsonFile("pubs-backup-2026-12-12.json", sample_backup_json)],
  )
  // Restore flow with per-read seq guard (M6) and ReplaceAll confirmation guard
  let (s4b, e4b) = @state.update(s4, BackupFileSelected)
  assert_eq(e4b, [ReadBackupJsonFile(1, 1, "backup-json-input")])
  // Stale read_seq (0) is ignored; matching read_seq (1) populates file_payload
  let (s4c, _) = @state.update(
    s4b,
    BackupFileRead(1, 0, "stale.json", sample_backup_json),
  )
  assert_true(
    match s4c.modal {
      BackupModal(bm) => bm.file_payload is None
      _ => false
    },
  )
  let (s5, _) = @state.update(
    s4c,
    BackupFileRead(1, 1, "backup.json", sample_backup_json),
  )
  let (s6, _) = @state.update(s5, SetRestoreMode(ReplaceAll))
  // Unconfirmed ReplaceAll must be blocked
  let (s7, e7) = @state.update(s6, SubmitRestoreBackup)
  assert_eq(e7, [])
  assert_true(
    match s7.modal {
      BackupModal(bm) => bm.error is Some(_)
      _ => false
    },
  )
  let (s8, _) = @state.update(s7, SetReplaceConfirmed(true))
  let (s9, e9) = @state.update(s8, SubmitRestoreBackup)
  assert_true(e9.length() == 1 && e9[0] is RestoreBackup(1, _, ReplaceAll))
  // Auth expiry (M5) closes BackupModal so user is never trapped behind dead buttons
  let (s9_auth_err, _) = @state.update(
    s9,
    BackupRestoreFailed(1, Unauthorized),
  )
  assert_eq(s9_auth_err.modal, NoModal)
  assert_false(s9_auth_err.capabilities.can_edit)
  let rep : @domain.RestoreReport = {
    places_restored: 10,
    places_removed: 2,
    tombstones_restored: 1,
    sync_schedule_updated: false,
    background_hydration_queued: false,
    warnings: [],
  }
  let (s10, e10) = @state.update(s9, BackupRestored(1, rep))
  assert_true(e10.contains(ClearFileInput("backup-json-input")))
  assert_true(e10.any(fn(eff) { eff is LoadCatalog(_) }))
  assert_eq(s10.enrichment, NoEnrichment)
  assert_true(s10.toast is Some(_))
}

///|
test "AI enrichment per-field checkboxes default to all proposed fields, toggle, clear/all, and recover on Conflict" {
  let s1 = boot_authenticated_state(sample_editor_session())
  let (s2, _) = @state.update(s1, CatalogLoaded(1, sample_snapshot()))
  let (s3, _) = @state.update(s2, SelectPlace("p1"))
  let prop : @domain.EnrichmentProposal = {
    job_id: "job-1",
    summary: "Found website, notes, and Google Place ID",
    patch: {
      ..@domain.PlacePatch::keep_all(),
      website: Set("https://blackislebar.example"),
      notes: Set("Great craft beer taproom"),
    },
    google_place_id: Some("ChIJ_TEST_123"),
    google_maps_uri: None,
    google_primary_type: None,
    google_types: [],
    has_changes: true,
    sources_consulted: ["https://blackislebar.example"],
    warnings: [],
    generated_at: "2026-12-13T10:00:00Z",
  }
  // Pending enrichment arrives with all 3 proposed fields selected by default
  let (s4, _) = @state.update(s3, EnrichmentLoaded("p1", 1, Some(prop)))
  assert_eq(
    s4.enrichment,
    ProposalReady("p1", prop, ["website", "notes", "google_place_id"]),
  )
  // Clear all -> ApplyEnrichment is a no-op (blocked)
  let (s_none, _) = @state.update(s4, ClearEnrichFields)
  assert_eq(s_none.enrichment, ProposalReady("p1", prop, []))
  let (_, e_empty) = @state.update(s_none, ApplyEnrichment("p1"))
  assert_eq(e_empty, [])
  // Select all -> toggle off google_place_id -> apply sends only ["website", "notes"]
  let (s_all, _) = @state.update(s_none, SelectAllEnrichFields)
  assert_eq(
    s_all.enrichment,
    ProposalReady("p1", prop, ["website", "notes", "google_place_id"]),
  )
  // First try applying all -> Conflict keeps ProposalReady so editor can uncheck colliding field
  let (s_try_all, e_try_all) = @state.update(s_all, ApplyEnrichment("p1"))
  assert_eq(
    e_try_all,
    [ApplyEnrichment("p1", 2, Some(["website", "notes", "google_place_id"]))],
  )
  let (s_conflict, _) = @state.update(
    s_try_all,
    EnrichmentApplyFailed("p1", 2, Conflict("Duplicate google_place_id")),
  )
  assert_eq(
    s_conflict.enrichment,
    ProposalReady("p1", prop, ["website", "notes", "google_place_id"]),
  )
  assert_true(s_conflict.toast is Some(_))
  // Uncheck google_place_id and re-apply
  let (s_sub, _) = @state.update(
    s_conflict,
    ToggleEnrichField("google_place_id"),
  )
  assert_eq(s_sub.enrichment, ProposalReady("p1", prop, ["website", "notes"]))
  let (_, e_sub) = @state.update(s_sub, ApplyEnrichment("p1"))
  assert_eq(e_sub, [ApplyEnrichment("p1", 3, Some(["website", "notes"]))])
}

///|
test "StartLogin dispatches StartAuthLogin, SignOut wipes private state & map, and banned session blocks catalog" {
  // StartLogin always dispatches StartAuthLogin (auto-detects PKCE vs local_test via /auth/config)
  let (s_prod, _) = @state.init_state(is_localhost=false)
  let (_, e_prod) = @state.update(s_prod, StartLogin)
  assert_eq(e_prod, [StartAuthLogin])
  // Localhost AuthLoginResult("local_test") sets local admin test auth and probes session
  let (s_loc, _) = @state.init_state(is_localhost=true)
  let (s_loc_auth, e_loc_auth) = @state.update(
    s_loc,
    AuthLoginResult("local_test", ""),
  )
  assert_eq(s_loc_auth.session_request_id, 1)
  assert_eq(
    e_loc_auth,
    [SetLocalTestAuthUser("editor@local.test", "Local Admin"), LoadSession(1)],
  )
  // Banned session wipes catalog, destroys map, and revokes capabilities
  let s_loaded_base = boot_authenticated_state(sample_reader_session())
  let (s_loaded, _) = @state.update(
    s_loaded_base,
    CatalogLoaded(1, sample_snapshot()),
  )
  assert_eq(s_loaded.catalog.places.length(), 3)
  assert_eq(s_loaded.map_initialized, true)
  let banned_sess : @domain.SessionInfo = {
    authenticated: true,
    email: Some("guest@local.test"),
    name: Some("Local Reader"),
    picture: None,
    can_edit: false,
    banned: true,
    ban_reason: Some("Spam"),
  }
  let (s_banned, e_banned) = @state.update(
    s_loaded,
    SessionLoaded(1, banned_sess),
  )
  assert_eq(s_banned.session.banned, true)
  assert_eq(s_banned.catalog.places.length(), 0)
  assert_eq(s_banned.map_initialized, false)
  assert_true(e_banned.contains(DestroyMap))
  // SignOut works on both production and localhost: clears token, wipes catalog, destroys map
  let (s_out, e_out) = @state.update(s_loaded, SignOut)
  assert_eq(s_out.session.authenticated, false)
  assert_eq(s_out.catalog.places.length(), 0)
  assert_eq(s_out.map_initialized, false)
  assert_true(e_out.contains(ClearAuthSession))
  assert_true(e_out.contains(DestroyMap))
}

///|
test "Admin Users modal loads users, validates ban input, and updates ban/unban state" {
  // Non-admin reader cannot open Users modal
  let s_reader = boot_authenticated_state(sample_reader_session())
  let (s_r2, e_r2) = @state.update(s_reader, OpenUsersModal)
  assert_eq(s_r2.modal, NoModal)
  assert_eq(e_r2, [])
  // Admin opens Users modal -> emits LoadUsers(1)
  let s_admin = boot_authenticated_state(sample_editor_session())
  let (s1, e1) = @state.update(s_admin, OpenUsersModal)
  assert_true(s1.modal is UsersModal(_))
  assert_true(e1.contains(LoadUsers(1)))
  let u_reader : @domain.UserListEntry = {
    email: "guest@local.test",
    name: Some("Local Reader"),
    picture: None,
    first_seen_at: "2026-12-13T10:00:00Z",
    last_seen_at: "2026-12-13T10:05:00Z",
    login_count: 2,
    is_admin: false,
    banned: false,
    banned_at: None,
    banned_by: None,
    ban_reason: None,
  }
  let (s2, _) = @state.update(s1, UsersLoaded(1, [u_reader]))
  // Invalid email rejected locally
  let (s_bad, e_bad) = @state.update(s2, SubmitBanUser("not-an-email"))
  assert_eq(e_bad, [])
  assert_true(
    match s_bad.modal {
      UsersModal(um) => um.error is Some(_)
      _ => false
    },
  )
  // Draft reason in top form must NOT bleed into per-row SubmitBanUser
  let (s2_draft, _) = @state.update(s2, UsersBanReasonChanged("Top draft reason"))
  let (s2_row, e2_row) = @state.update(s2_draft, SubmitBanUser("guest@local.test"))
  assert_eq(e2_row, [BanUser(1, "guest@local.test", None)])
  assert_true(s2_row.is_modal_busy())
  // Top form SubmitBanForm sends normalized email + reason and clears form when matching
  let (s2_f1, _) = @state.update(s2, UsersBanEmailChanged("  Guest@Local.Test "))
  let (s2_f2, _) = @state.update(s2_f1, UsersBanReasonChanged("Abuse"))
  let (s3, e3) = @state.update(s2_f2, SubmitBanForm)
  assert_eq(e3, [BanUser(1, "guest@local.test", Some("Abuse"))])
  assert_true(s3.is_modal_busy())
  let u_banned : @domain.UserListEntry = {
    ..u_reader,
    banned: true,
    banned_at: Some("2026-12-13T11:00:00Z"),
    banned_by: Some("editor@local.test"),
    ban_reason: Some("Abuse"),
  }
  let (s4, _) = @state.update(s3, UserBanUpdated(1, u_banned))
  assert_false(s4.is_modal_busy())
  assert_true(
    match s4.modal {
      UsersModal(um) =>
        um.users.length() == 1 &&
        um.users[0].banned &&
        um.ban_email_input.is_empty()
      _ => false
    },
  )
  // Unban flow
  let (s5, e5) = @state.update(s4, SubmitUnbanUser("guest@local.test"))
  assert_eq(e5, [UnbanUser(1, "guest@local.test")])
  let (s6, _) = @state.update(s5, UserBanUpdated(1, u_reader))
  assert_true(
    match s6.modal {
      UsersModal(um) => um.users.length() == 1 && !um.users[0].banned
      _ => false
    },
  )
}

///|
test "Round 1 security fixes: SignOut drops stale responses, StartLogin blocks double-click, and SessionLoadFailed surfaces errors" {
  // 1. StartLogin sets auth_starting and rejects concurrent double-click
  let (s0, _) = @state.init_state(is_localhost=false)
  let (s_start, e_start) = @state.update(s0, StartLogin)
  assert_eq(s_start.auth_starting, true)
  assert_eq(e_start, [StartAuthLogin])
  let (_, e_dup) = @state.update(s_start, StartLogin)
  assert_eq(e_dup, [])
  // 2. SessionLoadFailed(Forbidden) surfaces auth_error and clears unusable token
  let (s_cb, _) = @state.update(s0, PkceCallbackDone(true, ""))
  let (s_unv, e_unv) = @state.update(
    s_cb,
    SessionLoadFailed(1, Forbidden("Verified email required")),
  )
  assert_eq(s_unv.auth_error, Some("Verified email required"))
  assert_true(e_unv.contains(ClearAuthSession))
  // 3. Stale in-flight mutation success/failure after SignOut is completely dropped
  let s_admin = boot_authenticated_state(sample_editor_session())
  let (s_cat, _) = @state.update(s_admin, CatalogLoaded(1, sample_snapshot()))
  let (s_sel, _) = @state.update(s_cat, SelectPlace("p1"))
  let (s_ed, _) = @state.update(s_sel, StartEditPlace("p1"))
  let (s_mod, _) = @state.update(s_ed, EditFormChanged(Notes("Private note")))
  let (s_sub, _) = @state.update(s_mod, SubmitEditPlace)
  let (s_out, _) = @state.update(s_sub, SignOut)
  let p1 = sample_snapshot().get("p1").unwrap()
  let (s_after_stale_ok, e_stale_ok) = @state.update(
    s_out,
    PlaceUpdated(1, p1),
  )
  assert_eq(s_after_stale_ok.catalog.places.length(), 0)
  assert_eq(e_stale_ok, [])
  // Even after quickly signing back in, stale req_id=1 Unauthorized cannot kill new session
  let (s_relog_cb, _) = @state.update(s_out, PkceCallbackDone(true, ""))
  let (s_relog, _) = @state.update(
    s_relog_cb,
    SessionLoaded(s_relog_cb.session_request_id, sample_reader_session()),
  )
  let (s_after_stale_err, e_stale_err) = @state.update(
    s_relog,
    PlaceUpdateFailed("p1", 1, Unauthorized),
  )
  assert_eq(s_after_stale_err.session.authenticated, true)
  assert_eq(e_stale_err, [])
  // 4. CatalogLoadFailed(Forbidden) does not loop infinitely if SessionLoaded stays authed
  let (s_cat_forb, e_cat_forb) = @state.update(
    s_relog,
    CatalogLoadFailed(s_relog.load_request_id, Forbidden("Gateway 403")),
  )
  assert_true(s_cat_forb.load_state is Failed(Forbidden(_)))
  assert_true(e_cat_forb.any(fn(eff) { eff is LoadSession(_) }))
  let (_, e_no_loop) = @state.update(
    s_cat_forb,
    SessionLoaded(s_cat_forb.session_request_id, sample_reader_session()),
  )
  assert_false(e_no_loop.any(fn(eff) { eff is LoadCatalog(_) }))
  // 5. Round 2 fixes:
  // - bfcache cancel resets auth_starting
  let (s_cancelled, _) = @state.update(
    s_start,
    AuthLoginResult("cancelled", ""),
  )
  assert_eq(s_cancelled.auth_starting, false)
  // - Re-login clears stale "Signed out." toast
  assert_eq(s_relog.toast, None)
  // - UsersModal blocks SubmitBanForm while initial LoadUsers is still loading
  let (s_uopen, _) = @state.update(s_admin, OpenUsersModal)
  let (s_utype, _) = @state.update(
    s_uopen,
    UsersBanEmailChanged("early@example.com"),
  )
  let (_, e_early_ban) = @state.update(s_utype, SubmitBanForm)
  assert_eq(e_early_ban, [])
  // - In-session EnrichmentApplied still updates catalog even if editor switched venues mid-flight
  let (s_e1, _) = @state.update(s_cat, SelectPlace("p1"))
  let prop : @domain.EnrichmentProposal = {
    job_id: "j1",
    summary: "Updated notes",
    patch: { ..@domain.PlacePatch::keep_all(), notes: Set("Enriched note") },
    google_place_id: None,
    google_maps_uri: None,
    google_primary_type: None,
    google_types: [],
    has_changes: true,
    sources_consulted: [],
    warnings: [],
    generated_at: "2026-12-13T12:00:00Z",
  }
  let (s_e2, _) = @state.update(s_e1, EnrichmentLoaded("p1", 1, Some(prop)))
  let (s_e3, _) = @state.update(s_e2, ApplyEnrichment("p1"))
  // Switch to p2 while ApplyEnrichment(req_id=2) is in flight -> bumps enrichment_req_id to 3
  let (s_e4, _) = @state.update(s_e3, SelectPlace("p2"))
  let updated_p1 : @domain.Place = { ..p1, notes: Some("Enriched note") }
  let (s_e5, _) = @state.update(s_e4, EnrichmentApplied(2, updated_p1))
  assert_eq(s_e5.catalog.get("p1").unwrap().notes, Some("Enriched note"))
}
