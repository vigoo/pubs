///|
/// Render a dismissible map error toast banner if WebGL or OpenFreeMap tiles fail.
pub fn view_map_banner(
  err : String?,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  match err {
    Some(msg) =>
      @html.div(class="map-banner", attrs=@html.Attrs::build().role("alert"), [
        @html.span(msg),
        @html.button(
          type_="button",
          class="map-banner-close",
          attrs=@html.Attrs::build().aria_label("Dismiss map error"),
          on_click=emit(ClearMapError),
          "×",
        ),
      ])
    None => @html.nothing
  }
}

///|
/// Render the floating top banner when `MapMode::PickCoord` is active.
pub fn view_pick_coord_banner(
  is_picking : Bool,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  if !is_picking {
    return @html.nothing
  }
  @html.div(
    class="pick-banner",
    attrs=@html.Attrs::build().role("status").aria_live("polite"),
    [
      @html.span(
        class="pick-banner-text",
        "Click or tap anywhere on the map to set venue coordinates",
      ),
      @html.button(
        type_="button",
        class="action-btn",
        on_click=emit(CancelPickCoord),
        "Cancel",
      ),
    ],
  )
}

///|
/// Render a dismissible global feedback toast for editor actions.
pub fn view_toast(
  toast : @state.Toast?,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  match toast {
    Some(t) => {
      let cls = match t.kind {
        Success => "toast toast-success"
        Error => "toast toast-error"
        Info => "toast toast-info"
      }
      let role = match t.kind {
        Error => "alert"
        _ => "status"
      }
      @html.div(class=cls, attrs=@html.Attrs::build().role(role), [
        @html.span(class="toast-msg", t.message),
        @html.button(
          type_="button",
          class="toast-close",
          attrs=@html.Attrs::build().aria_label("Dismiss notification"),
          on_click=emit(DismissToast),
          "×",
        ),
      ])
    }
    None => @html.nothing
  }
}
