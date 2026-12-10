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
