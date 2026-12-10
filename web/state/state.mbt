///|
/// Right-hand detail drawer mode (extensible for Editing and Agentic Enrichment review).
#derive(Debug, Eq)
pub(all) enum DetailMode {
  Closed
  Viewing(String)
}

///|
/// Pure declarative side-effect ADT returned by `update`.
/// Keeps state transitions 100% pure and unit-testable without a DOM or MapLibre runtime.
#derive(Debug, Eq)
pub(all) enum Effect {
  LoadCatalog(Int32)
  InitMap(@domain.MapStyle)
  SyncMap(String, String)
  SetMapSelected(String)
  SetMapMode(@domain.MapMode)
  FlyTo(Double, Double, Double, Bool)
  FitBounds(Double, Double, Double, Double, Bool)
  ResetMapView(Bool)
  SetMapStyle(@domain.MapStyle)
  ScrollSidebarToPlace(String)
  FocusDetailPanel
  RestorePlaceFocus(String)
  SetBodyDetailOpen(Bool)
}

///|
/// Application messages.
#derive(Debug, Eq)
pub(all) enum Msg {
  CatalogLoaded(Int32, @domain.CatalogSnapshot)
  CatalogLoadFailed(Int32, @domain.RepoError)
  RetryLoadCatalog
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
  ToggleMobileSidebar
  EscapePressed
}

///|
/// Complete UI + catalog state. All heavy collections (`catalog`, `derived`)
/// implement O(1) revision-based `Eq`, so Rabbita's diff checks are O(1) per event.
#derive(Eq)
pub(all) struct AppState {
  capabilities : @domain.RepoCapabilities
  catalog : @domain.CatalogSnapshot
  load_state : @domain.LoadState
  load_request_id : Int32
  filters : @domain.FilterState
  derived : @domain.CatalogView
  derived_seq : Int32
  expanded_country : String?
  expanded_town : String?
  detail : DetailMode
  mode : @domain.WorkspaceMode
  map_mode : @domain.MapMode
  map_style : @domain.MapStyle
  map_error : String?
  mobile_sidebar_open : Bool
}

///|
pub fn AppState::selected_place_id(self : AppState) -> String? {
  match self.detail {
    Viewing(id) => Some(id)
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
