///|
extern "js" fn ffi_map_init(
  initial_style : String,
  on_select : (String) -> Unit,
  on_error : (String) -> Unit,
  on_pick_coord : (Double, Double) -> Unit,
) -> Unit =
  #|(initialStyle, onSelect, onError, onPickCoord) => {
  #|  if (window.__pubsMap) {
  #|    window.__pubsMap.init({ initialStyle, onSelect, onError, onPickCoord });
  #|  } else {
  #|    onError("Map engine failed to load.");
  #|  }
  #|}

///|
extern "js" fn ffi_map_update_places(
  geojson : String,
  selected_id : String,
) -> Unit =
  #|(geojson, selectedId) => {
  #|  if (window.__pubsMap) window.__pubsMap.updatePlaces(geojson, selectedId);
  #|}

///|
extern "js" fn ffi_map_set_selected(selected_id : String) -> Unit =
  #|(selectedId) => {
  #|  if (window.__pubsMap) window.__pubsMap.setSelected(selectedId);
  #|}

///|
extern "js" fn ffi_map_fly_to(
  lng : Double,
  lat : Double,
  zoom : Double,
  has_detail : Bool,
) -> Unit =
  #|(lng, lat, zoom, hasDetail) => {
  #|  if (window.__pubsMap) window.__pubsMap.flyTo(lng, lat, zoom, hasDetail);
  #|}

///|
extern "js" fn ffi_map_fit_bounds(
  min_lng : Double,
  min_lat : Double,
  max_lng : Double,
  max_lat : Double,
  has_detail : Bool,
) -> Unit =
  #|(minLng, minLat, maxLng, maxLat, hasDetail) => {
  #|  if (window.__pubsMap) window.__pubsMap.fitBounds(minLng, minLat, maxLng, maxLat, hasDetail);
  #|}

///|
extern "js" fn ffi_map_reset_view(has_detail : Bool) -> Unit =
  #|(hasDetail) => {
  #|  if (window.__pubsMap) window.__pubsMap.resetView(hasDetail);
  #|}

///|
extern "js" fn ffi_map_set_style(style_key : String) -> Unit =
  #|(styleKey) => {
  #|  if (window.__pubsMap) window.__pubsMap.setStyle(styleKey);
  #|}

///|
extern "js" fn ffi_map_set_mode(mode : String) -> Unit =
  #|(mode) => {
  #|  if (window.__pubsMap && window.__pubsMap.setMode) window.__pubsMap.setMode(mode);
  #|}

///|
extern "js" fn ffi_map_set_picked_coord(lng : Double, lat : Double) -> Unit =
  #|(lng, lat) => {
  #|  if (window.__pubsMap && window.__pubsMap.setPickedCoord) {
  #|    window.__pubsMap.setPickedCoord(lng, lat);
  #|  }
  #|}

///|
extern "js" fn ffi_map_clear_picked_coord() -> Unit =
  #|() => {
  #|  if (window.__pubsMap && window.__pubsMap.clearPickedCoord) {
  #|    window.__pubsMap.clearPickedCoord();
  #|  }
  #|}

///|
extern "js" fn ffi_map_destroy() -> Unit =
  #|() => {
  #|  if (window.__pubsMap && window.__pubsMap.destroy) window.__pubsMap.destroy();
  #|}

///|
/// Initialize the MapLibre GL JS engine with initial style and callbacks.
pub fn init_map(
  initial_style~ : @domain.MapStyle,
  on_select~ : (String) -> Unit,
  on_error~ : (String) -> Unit,
  on_pick_coord~ : (Double, Double) -> Unit,
) -> Unit {
  ffi_map_init(initial_style.to_wire(), on_select, on_error, on_pick_coord)
}

///|
pub fn update_places(geojson : String, selected_id : String) -> Unit {
  ffi_map_update_places(geojson, selected_id)
}

///|
pub fn set_selected(selected_id : String) -> Unit {
  ffi_map_set_selected(selected_id)
}

///|
pub fn fly_to(
  lng : Double,
  lat : Double,
  zoom : Double,
  has_detail : Bool,
) -> Unit {
  ffi_map_fly_to(lng, lat, zoom, has_detail)
}

///|
pub fn fit_bounds(
  min_lng : Double,
  min_lat : Double,
  max_lng : Double,
  max_lat : Double,
  has_detail : Bool,
) -> Unit {
  ffi_map_fit_bounds(min_lng, min_lat, max_lng, max_lat, has_detail)
}

///|
pub fn reset_view(has_detail : Bool) -> Unit {
  ffi_map_reset_view(has_detail)
}

///|
pub fn set_style(style : @domain.MapStyle) -> Unit {
  ffi_map_set_style(style.to_wire())
}

///|
pub fn set_mode(mode : @domain.MapMode) -> Unit {
  ffi_map_set_mode(mode.to_wire())
}

///|
pub fn set_picked_coord(lng : Double, lat : Double) -> Unit {
  ffi_map_set_picked_coord(lng, lat)
}

///|
pub fn clear_picked_coord() -> Unit {
  ffi_map_clear_picked_coord()
}

///|
pub fn destroy_map() -> Unit {
  ffi_map_destroy()
}
