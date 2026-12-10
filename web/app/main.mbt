///|
priv suberror SubTagger {
  EscapeTagger(@cmd.Emit[@state.Msg])
  MapLifecycleTagger
}

///|
/// Subscription firing `EscapePressed` ONLY when Escape is pressed outside
/// text inputs and IME composition (zero overhead on normal keystrokes).
fn escape_key_sub(emit : @cmd.Emit[@state.Msg]) -> @sub.Sub {
  @sub.custom_sub(
    "pubs_escape_key",
    @sub.Scope::Global,
    EscapeTagger(emit),
    @sub.SubLoader((tagger, sched) => {
      let current_emit : Ref[@cmd.Emit[@state.Msg]?] = {
        val: match tagger {
          EscapeTagger(e) => Some(e)
          _ => None
        },
      }
      let unbind = @dom_port.on_escape_key(() => {
        if current_emit.val is Some(e) {
          sched.add(e(EscapePressed))
        }
      })
      Some({
        unload: _ => unbind(),
        update_tagger: next => {
          match next {
            EscapeTagger(e) => current_emit.val = Some(e)
            _ => ()
          }
        },
      })
    }),
  )
}

///|
/// Subscription tying `map_port::destroy_map()` to the Rabbita app lifecycle.
fn map_cleanup_sub() -> @sub.Sub {
  @sub.custom_sub(
    "pubs_map_lifecycle",
    @sub.Scope::Global,
    MapLifecycleTagger,
    @sub.SubLoader((_, _) => {
      Some({ unload: _ => @map_port.destroy_map(), update_tagger: _ => (), })
    }),
  )
}

///|
/// Interpret declarative `@state.Effect`s against `CatalogRepository`, `map_port`, and `dom_port`.
fn run_effects(
  repository : &@repo.CatalogRepository,
  effects : Array[@state.Effect],
  emit : @cmd.Emit[@state.Msg],
) -> @cmd.Cmd {
  if effects.is_empty() {
    return @rabbita.none
  }
  let cmds : Array[@cmd.Cmd] = []
  for eff in effects {
    match eff {
      LoadCatalog(req_id) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.load_catalog(res => {
                match res {
                  Ok(snap) => sched.add(emit(CatalogLoaded(req_id, snap)))
                  Err(err) => sched.add(emit(CatalogLoadFailed(req_id, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      InitMap(style) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              @map_port.init_map(
                initial_style=style,
                on_select=id => sched.add(emit(SelectPlace(id))),
                on_error=msg => sched.add(emit(MapError(msg))),
                on_pick_coord=(lng, lat) => {
                  sched.add(emit(MapCoordPicked(lng, lat)))
                },
              )
            },
            kind=@cmd.after_render,
          ),
        )
      SyncMap(geojson, sel_id) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @map_port.update_places(geojson, sel_id),
            kind=@cmd.after_render,
          ),
        )
      SetMapSelected(sel_id) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @map_port.set_selected(sel_id),
            kind=@cmd.after_render,
          ),
        )
      SetMapMode(mode) =>
        cmds.push(
          @cmd.custom_cmd(_ => @map_port.set_mode(mode), kind=@cmd.after_render),
        )
      FlyTo(lng, lat, zoom, has_detail) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @map_port.fly_to(lng, lat, zoom, has_detail),
            kind=@cmd.after_render,
          ),
        )
      FitBounds(min_lng, min_lat, max_lng, max_lat, has_detail) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => {
              @map_port.fit_bounds(
                min_lng, min_lat, max_lng, max_lat, has_detail,
              )
            },
            kind=@cmd.after_render,
          ),
        )
      ResetMapView(has_detail) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @map_port.reset_view(has_detail),
            kind=@cmd.after_render,
          ),
        )
      SetMapStyle(style) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @map_port.set_style(style),
            kind=@cmd.after_render,
          ),
        )
      ScrollSidebarToPlace(place_id) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @dom_port.scroll_sidebar_to_place(place_id),
            kind=@cmd.after_render,
          ),
        )
      FocusDetailPanel =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @dom_port.focus_detail_panel(),
            kind=@cmd.after_render,
          ),
        )
      RestorePlaceFocus(place_id) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @dom_port.focus_place_card(place_id),
            kind=@cmd.after_render,
          ),
        )
      SetBodyDetailOpen(open) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @dom_port.set_body_detail_open(open),
            kind=@cmd.after_render,
          ),
        )
    }
  }
  @cmd.batch(cmds)
}

///|
fn app() -> @rabbita.Val[@html.Html] {
  let repository : &@repo.CatalogRepository = @repo.EmbeddedCatalogRepository::new()
  let caps = repository.capabilities()
  let (state_val, emit) = @rabbita.create_state_with_init(
    init=emit => {
      let (st, effs) = @state.init_state(capabilities=caps)
      (st, run_effects(repository, effs, emit))
    },
    update=(st, msg, emit) => {
      let (next, effs) = @state.update(st, msg)
      (next, run_effects(repository, effs, emit))
    },
    subscriptions=(st, emit) => {
      if st.detail != Closed {
        @sub.batch([map_cleanup_sub(), escape_key_sub(emit)])
      } else {
        map_cleanup_sub()
      }
    },
  )
  state_val.view(st => {
    let (shell_cls, detail) : (String, @html.Html) = match st.selected_place() {
      Some(p) => ("shell detail-open", @ui.view_detail_panel(p, emit))
      None => ("shell", @html.nothing)
    }
    @html.div(class=shell_cls, [
      @ui.view_sidebar(st, emit),
      @ui.view_map_banner(st.map_error, emit),
      detail,
    ])
  })
}

///|
fn main {
  @rabbita.new(app).mount("app")
}
