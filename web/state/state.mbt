///|
/// Editable venue form fields shared by Edit Place and Quick-Add workflows.
#derive(Debug, Eq)
pub(all) struct EditForm {
  name : String
  category : @domain.PlaceCategory
  status : @domain.PlaceStatus
  city : String
  country : String
  address : String
  lat_str : String
  lng_str : String
  website : String
  business_status : String
  notes : String
  validation_error : String?
  saving : Bool
  picking_coord : Bool
}

///|
pub fn EditForm::from_place(p : @domain.Place) -> EditForm {
  let (lat_str, lng_str) = match p.location {
    Some(loc) if @domain.is_valid_coords(loc.lat, loc.lng) =>
      (@domain.format_coord(loc.lat), @domain.format_coord(loc.lng))
    _ => ("", "")
  }
  {
    name: p.name,
    category: p.category,
    status: p.status,
    city: p.city.unwrap_or(""),
    country: p.country.unwrap_or(""),
    address: p.address.unwrap_or(""),
    lat_str,
    lng_str,
    website: p.website.unwrap_or(""),
    business_status: p.business_status.unwrap_or(""),
    notes: p.notes.unwrap_or(""),
    validation_error: None,
    saving: false,
    picking_coord: false,
  }
}

///|
pub fn EditForm::from_create_input(
  input : @domain.CreatePlaceInput,
  business_status~ : String? = None,
) -> EditForm {
  let (lat_str, lng_str) = match input.location {
    Some(loc) if @domain.is_valid_coords(loc.lat, loc.lng) =>
      (@domain.format_coord(loc.lat), @domain.format_coord(loc.lng))
    _ => ("", "")
  }
  {
    name: input.name,
    category: input.category,
    status: Included,
    city: input.city.unwrap_or(""),
    country: input.country.unwrap_or(""),
    address: input.address.unwrap_or(""),
    lat_str,
    lng_str,
    website: input.website.unwrap_or(""),
    business_status: business_status.unwrap_or(""),
    notes: input.notes.unwrap_or(""),
    validation_error: None,
    saving: false,
    picking_coord: false,
  }
}

///|
pub fn EditForm::empty_with_hints(
  query : String,
  city_hint : String,
  country_hint : String,
) -> EditForm {
  {
    name: query.trim().to_owned(),
    category: CraftBeer,
    status: Included,
    city: city_hint.trim().to_owned(),
    country: country_hint.trim().to_owned(),
    address: "",
    lat_str: "",
    lng_str: "",
    website: "",
    business_status: "",
    notes: "",
    validation_error: None,
    saving: false,
    picking_coord: false,
  }
}

///|
/// Field selector for `EditForm` updates.
#derive(Debug, Eq)
pub(all) enum FormField {
  Name(String)
  Category(@domain.PlaceCategory)
  Status(@domain.PlaceStatus)
  City(String)
  Country(String)
  Address(String)
  Lat(String)
  Lng(String)
  ClearCoords
  Website(String)
  BusinessStatus(String)
  Notes(String)
}

///|
/// Right-hand detail drawer mode (Closed, Viewing, or Editing with baseline place snapshot).
#derive(Debug, Eq)
pub(all) enum DetailMode {
  Closed
  Viewing(String)
  Editing(String, @domain.Place, EditForm)
}

///|
/// AI Enrichment UI lifecycle scoped to the currently viewed place.
#derive(Debug, Eq)
pub(all) enum EnrichmentUiState {
  NoEnrichment
  LoadingEnrichment(String)
  RunningEnrichment(String)
  ProposalReady(String, @domain.EnrichmentProposal, Array[String])
  ApplyingEnrichment(String, @domain.EnrichmentProposal, Array[String])
  DiscardingEnrichment(String, @domain.EnrichmentProposal, Array[String])
  EnrichmentError(String, String)
}

///|
/// Quick-Add modal progression.
#derive(Debug, Eq)
pub(all) enum QuickAddStep {
  SearchInput
  Researching
  ReviewDraft(@domain.QuickAddDraft, EditForm)
  ManualEntry(EditForm)
}

///|
#derive(Debug, Eq)
pub(all) struct QuickAddState {
  query : String
  city_hint : String
  country_hint : String
  step : QuickAddStep
  error : String?
}

///|
pub fn QuickAddState::initial() -> QuickAddState {
  { query: "", city_hint: "", country_hint: "", step: SearchInput, error: None }
}

///|
/// Revision-stamped CSV upload payload with O(1) `Eq` so selecting a multi-MB CSV
/// never slows down Rabbita's state diff on subsequent UI keystrokes.
#derive(Debug)
pub struct CsvPayload {
  rev : Int32
  filename : String
  text : String
}

///|
pub impl Eq for CsvPayload with fn equal(
  self : CsvPayload,
  other : CsvPayload,
) -> Bool {
  self.rev == other.rev
}

///|
let csv_rev_counter : Ref[Int32] = { val: 0, }

///|
pub fn CsvPayload::new(filename : String, text : String) -> CsvPayload {
  csv_rev_counter.val += 1
  { rev: csv_rev_counter.val, filename, text }
}

///|
/// Untappd CSV & RSS sync modal state.
#derive(Debug, Eq)
pub(all) struct SyncModalState {
  loading : Bool
  status : @domain.SyncStatus?
  csv_payload : CsvPayload?
  csv_uploading : Bool
  rss_url_input : String
  rss_syncing : Bool
  schedule_enabled : Bool
  schedule_interval_mins : String
  schedule_saving : Bool
  last_message : String?
  error : String?
}

///|
pub fn SyncModalState::initial() -> SyncModalState {
  {
    loading: true,
    status: None,
    csv_payload: None,
    csv_uploading: false,
    rss_url_input: "",
    rss_syncing: false,
    schedule_enabled: false,
    schedule_interval_mins: "60",
    schedule_saving: false,
    last_message: None,
    error: None,
  }
}

///|
/// Revision-stamped parsed backup snapshot with O(1) `Eq` so selecting a multi-MB
/// backup JSON never slows down Rabbita's state diff on subsequent UI updates.
#derive(Debug)
pub struct BackupFilePayload {
  rev : Int32
  filename : String
  byte_len : Int32
  snapshot : @domain.BackupSnapshot
}

///|
pub impl Eq for BackupFilePayload with fn equal(
  self : BackupFilePayload,
  other : BackupFilePayload,
) -> Bool {
  self.rev == other.rev
}

///|
let backup_rev_counter : Ref[Int32] = { val: 0, }

///|
pub fn BackupFilePayload::new(
  filename : String,
  byte_len : Int32,
  snapshot : @domain.BackupSnapshot,
) -> BackupFilePayload {
  backup_rev_counter.val += 1
  { rev: backup_rev_counter.val, filename, byte_len, snapshot }
}

///|
/// Editor-only full JSON backup & restore modal state.
#derive(Debug, Eq)
pub(all) struct BackupModalState {
  exporting : Bool
  last_export_summary : String?
  file_read_seq : Int32
  file_payload : BackupFilePayload?
  restore_mode : @domain.RestoreMode
  replace_confirmed : Bool
  restoring : Bool
  last_report : @domain.RestoreReport?
  error : String?
}

///|
pub fn BackupModalState::initial() -> BackupModalState {
  {
    exporting: false,
    last_export_summary: None,
    file_read_seq: 0,
    file_payload: None,
    restore_mode: Merge,
    replace_confirmed: false,
    restoring: false,
    last_report: None,
    error: None,
  }
}

///|
/// Deleted places (tombstones) modal state.
#derive(Debug, Eq)
pub(all) struct TombstonesModalState {
  loading : Bool
  entries : Array[@domain.TombstoneEntry]
  restoring_id : String?
  error : String?
}

///|
/// Admin known users & ban management modal state.
#derive(Debug, Eq)
pub(all) struct UsersModalState {
  loading : Bool
  users : Array[@domain.UserListEntry]
  busy_email : String?
  ban_email_input : String
  ban_reason_input : String
  error : String?
}

///|
pub fn UsersModalState::initial() -> UsersModalState {
  {
    loading: true,
    users: [],
    busy_email: None,
    ban_email_input: "",
    ban_reason_input: "",
    error: None,
  }
}

///|
/// Currently active top-level editor modal.
#derive(Debug, Eq)
pub(all) enum ActiveModal {
  NoModal
  QuickAddModal(QuickAddState)
  SyncModal(SyncModalState)
  TombstonesModal(TombstonesModalState)
  BackupModal(BackupModalState)
  UsersModal(UsersModalState)
}

///|
#derive(Debug, Eq)
pub(all) enum ToastKind {
  Success
  Error
  Info
}

///|
#derive(Debug, Eq)
pub(all) struct Toast {
  kind : ToastKind
  message : String
}

///|
/// Pure declarative side-effect ADT returned by `update`.
/// Keeps state transitions 100% pure and unit-testable without a DOM or MapLibre runtime.
#derive(Debug, Eq)
pub(all) enum Effect {
  LoadCatalog(Int32)
  LoadSession(Int32)
  InitMap(@domain.MapStyle)
  DestroyMap
  SyncMap(String, String)
  SetMapSelected(String)
  SetMapMode(@domain.MapMode)
  SetPickedCoord(Double, Double)
  ClearPickedCoord
  FlyTo(Double, Double, Double, Bool)
  FitBounds(Double, Double, Double, Double, Bool)
  ResetMapView(Bool)
  SetMapStyle(@domain.MapStyle)
  ScrollSidebarToPlace(String)
  FocusDetailPanel
  FocusModalDialog
  RestorePlaceFocus(String)
  SetBodyDetailOpen(Bool)
  NavigateSameOrigin(String)
  CompletePkceCallback
  StartAuthLogin
  ClearAuthSession
  SetLocalTestAuthUser(String, String)
  ReadCsvFile(Int32, String)
  ReadBackupJsonFile(Int32, Int32, String)
  DownloadJsonFile(String, String)
  ClearFileInput(String)
  // Backend editor mutations (tagged with monotonic request/modal sequence IDs)
  CreatePlace(Int32, @domain.CreatePlaceInput)
  UpdatePlace(String, Int32, @domain.PlacePatch)
  DeletePlace(String, Int32)
  RestorePlace(Int32, String)
  LoadTombstones(Int32)
  LoadPendingEnrichment(String, Int32)
  EnrichPlace(String, Int32)
  ApplyEnrichment(String, Int32, Array[String]?)
  DiscardEnrichment(String, Int32)
  QuickAddPreview(Int32, @domain.QuickAddRequest)
  QuickAddCommit(Int32, @domain.QuickAddDraft)
  LoadSyncStatus(Int32)
  SyncUntappdCsv(Int32, String)
  SyncUntappdRss(Int32, String?)
  ConfigureSyncSchedule(Int32, @domain.SyncScheduleRequest)
  ExportBackup(Int32)
  RestoreBackup(Int32, @domain.BackupSnapshot, @domain.RestoreMode)
  LoadUsers(Int32)
  BanUser(Int32, String, String?)
  UnbanUser(Int32, String)
}

///|
/// Application messages.
#derive(Debug, Eq)
pub(all) enum Msg {
  CatalogLoaded(Int32, @domain.CatalogSnapshot)
  CatalogLoadFailed(Int32, @domain.RepoError)
  RetryLoadCatalog
  SessionLoaded(Int32, @domain.SessionInfo)
  SessionLoadFailed(Int32, @domain.RepoError)
  PkceCallbackDone(Bool, String)
  StartLogin
  AuthLoginResult(String, String)
  SignOut
  DevSignInLocal
  DevSignInLocalReader
  SetWorkspaceMode(@domain.WorkspaceMode)
  SetQuery(String)
  SetCategory(@domain.CategoryFilter)
  ToggleUntappd
  ToggleBlog
  ToggleHideClosed
  ToggleHideGenericTowns
  SelectCountry(String)
  SelectTown(String, String)
  ClearLocation
  SelectPlace(String)
  CloseDetail
  FocusSelectedPlace
  SetMapStyle(@domain.MapStyle)
  MapCoordPicked(Double, Double)
  MapError(String)
  ClearMapError
  DismissToast
  ToggleMobileSidebar
  EscapePressed
  // Edit place workflow
  StartEditPlace(String)
  CancelEditPlace
  EditFormChanged(FormField)
  StartPickCoord
  CancelPickCoord
  SubmitEditPlace
  PlaceUpdated(Int32, @domain.Place)
  PlaceUpdateFailed(String, Int32, @domain.RepoError)
  // Delete & Tombstones workflow
  RequestDeletePlace(String)
  CancelDeletePlace
  ConfirmDeletePlace(String)
  PlaceDeleted(Int32, @domain.TombstoneEntry)
  PlaceDeleteFailed(String, Int32, @domain.RepoError)
  OpenTombstonesModal
  TombstonesLoaded(Int32, Array[@domain.TombstoneEntry])
  TombstonesLoadFailed(Int32, @domain.RepoError)
  RestoreTombstone(String)
  PlaceRestored(Int32, @domain.Place)
  PlaceRestoreFailed(Int32, String, @domain.RepoError)
  // AI Enrichment workflow
  StartEnrichPlace(String)
  EnrichmentLoaded(String, Int32, @domain.EnrichmentProposal?)
  EnrichmentLoadFailed(String, Int32, @domain.RepoError)
  EnrichmentGenerated(String, Int32, @domain.EnrichmentProposal)
  EnrichmentFailed(String, Int32, @domain.RepoError)
  ToggleEnrichField(String)
  SelectAllEnrichFields
  ClearEnrichFields
  ApplyEnrichment(String)
  EnrichmentApplied(Int32, @domain.Place)
  EnrichmentApplyFailed(String, Int32, @domain.RepoError)
  DiscardEnrichment(String)
  EnrichmentDiscarded(String, Int32)
  EnrichmentDiscardFailed(String, Int32, @domain.RepoError)
  DismissEnrichmentError
  // Quick-Add workflow
  OpenQuickAddModal
  QuickAddSetQuery(String)
  QuickAddSetCityHint(String)
  QuickAddSetCountryHint(String)
  QuickAddRunAI
  QuickAddSwitchManual
  QuickAddBackToSearch
  QuickAddPreviewReady(Int32, @domain.QuickAddDraft)
  QuickAddPreviewFailed(Int32, @domain.RepoError)
  QuickAddFormChanged(FormField)
  QuickAddSubmit
  PlaceCreated(Int32, @domain.Place)
  PlaceCreateFailed(Int32, @domain.RepoError)
  // Sync workflow
  OpenSyncModal
  SyncStatusLoaded(Int32, @domain.SyncStatus)
  SyncStatusLoadFailed(Int32, @domain.RepoError)
  SyncCsvFileSelected
  SyncCsvFileRead(Int32, String, String)
  SyncCsvFileError(Int32, String)
  SubmitSyncCsv
  SyncCsvCompleted(Int32, @domain.ImportReport)
  SyncCsvFailed(Int32, @domain.RepoError)
  SyncRssUrlChanged(String)
  SubmitSyncRss
  SyncRssCompleted(Int32, @domain.ImportReport)
  SyncRssFailed(Int32, @domain.RepoError)
  SyncScheduleEnabledChanged(Bool)
  SyncScheduleIntervalChanged(String)
  SubmitSyncSchedule
  SyncScheduleSaved(Int32, @domain.SyncStatus)
  SyncScheduleFailed(Int32, @domain.RepoError)
  // Backup & Restore workflow (editor-only)
  OpenBackupModal
  ExportBackupClicked
  BackupExported(Int32, @domain.BackupSnapshot, String)
  BackupExportFailed(Int32, @domain.RepoError)
  BackupFileSelected
  BackupFileRead(Int32, Int32, String, String)
  BackupFileError(Int32, Int32, String)
  SetRestoreMode(@domain.RestoreMode)
  SetReplaceConfirmed(Bool)
  SubmitRestoreBackup
  BackupRestored(Int32, @domain.RestoreReport)
  BackupRestoreFailed(Int32, @domain.RepoError)
  // Admin Users & Bans workflow
  OpenUsersModal
  UsersLoaded(Int32, Array[@domain.UserListEntry])
  UsersLoadFailed(Int32, @domain.RepoError)
  UsersBanEmailChanged(String)
  UsersBanReasonChanged(String)
  SubmitBanForm
  SubmitBanUser(String)
  SubmitUnbanUser(String)
  UserBanUpdated(Int32, @domain.UserListEntry)
  UserBanFailed(Int32, @domain.RepoError)
  // Modal dismissal
  CloseModal
}

///|
/// Complete UI + catalog state. All heavy collections (`catalog`, `derived`, `csv_payload`)
/// implement O(1) revision-based `Eq`, so Rabbita's diff checks are O(1) per event.
#derive(Eq)
pub(all) struct AppState {
  capabilities : @domain.RepoCapabilities
  session : @domain.SessionInfo
  session_checked : Bool
  session_request_id : Int32
  auth_starting : Bool
  auth_error : String?
  map_initialized : Bool
  is_localhost : Bool
  catalog : @domain.CatalogSnapshot
  load_state : @domain.LoadState
  load_request_id : Int32
  edit_req_id : Int32
  session_edit_req_floor : Int32
  delete_req_id : Int32
  enrichment_req_id : Int32
  session_enrichment_req_floor : Int32
  modal_seq : Int32
  filters : @domain.FilterState
  derived : @domain.CatalogView
  derived_seq : Int32
  expanded_country : String?
  expanded_town : String?
  detail : DetailMode
  confirm_delete_id : String?
  deleting_id : String?
  enrichment : EnrichmentUiState
  modal : ActiveModal
  toast : Toast?
  mode : @domain.WorkspaceMode
  map_mode : @domain.MapMode
  map_style : @domain.MapStyle
  map_error : String?
  mobile_sidebar_open : Bool
}

///|
pub fn AppState::selected_place_id(self : AppState) -> String? {
  match self.detail {
    Viewing(id) | Editing(id, _, _) => Some(id)
    Closed => None
  }
}

///|
pub fn AppState::selected_place(self : AppState) -> @domain.Place? {
  match self.selected_place_id() {
    Some(id) => self.catalog.get(id)
    None => None
  }
}

///|
pub fn AppState::is_picking_coord(self : AppState) -> Bool {
  self.map_mode == PickCoord
}

///|
pub fn AppState::is_modal_busy(self : AppState) -> Bool {
  match self.modal {
    NoModal => false
    QuickAddModal(qa) =>
      match qa.step {
        ReviewDraft(_, form) | ManualEntry(form) => form.saving
        _ => false
      }
    SyncModal(sm) => sm.csv_uploading || sm.rss_syncing || sm.schedule_saving
    TombstonesModal(tm) => tm.restoring_id is Some(_)
    BackupModal(bm) => bm.exporting || bm.restoring
    UsersModal(um) => um.busy_email is Some(_)
  }
}
