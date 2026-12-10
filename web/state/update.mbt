///|
/// Initial application state. Initializes MapLibre immediately in parallel with
/// loading the catalog so async backends never block the map viewport.
pub fn init_state(
  capabilities~ : @domain.RepoCapabilities = @domain.RepoCapabilities::read_only(),
) -> (AppState, Array[Effect]) {
  let st : AppState = {
    capabilities,
    catalog: @domain.CatalogSnapshot::empty(),
    load_state: Loading,
    load_request_id: 1,
    filters: @domain.FilterState::default(),
    derived: @domain.CatalogView::empty(),
    derived_seq: 0,
    expanded_country: None,
    expanded_town: None,
    detail: Closed,
    mode: Browse,
    map_mode: Browse,
    map_style: Dark,
    map_error: None,
    mobile_sidebar_open: true,
  }
  (st, [InitMap(Dark), LoadCatalog(1)])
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
/// Recompute `derived` once for updated `catalog` or `filters`,
/// relaxing empty location filters and closing detail if the selected place is filtered out.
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
  // Keep detail panel synchronized: if active filter or refreshed catalog hid the selected place, close detail cleanly.
  let next_detail : DetailMode = match s.detail {
    Viewing(sel_id) =>
      if is_place_in_array(view.map_places, sel_id) {
        Viewing(sel_id)
      } else {
        Closed
      }
    Closed => Closed
  }
  let detail_closed_now = s.detail != Closed && next_detail == Closed
  let next : AppState = {
    ..s,
    filters: f,
    derived: view,
    derived_seq: seq,
    expanded_country: exp_c,
    expanded_town: exp_t,
    detail: next_detail,
  }
  let sel_str = next.selected_place_id().unwrap_or("")
  let has_detail = next.detail != Closed
  let effects : Array[Effect] = [
    SyncMap(@domain.places_to_geojson(view.map_places), sel_str),
  ]
  if detail_closed_now {
    effects.push(SetBodyDetailOpen(false))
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
        // Fall back to world view when region has no coords or spans >180°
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
    Viewing(prev_id) =>
      (
        { ..s, detail: Closed, },
        [
          SetMapSelected(""),
          SetBodyDetailOpen(false),
          RestorePlaceFocus(prev_id),
        ],
      )
  }
}

///|
/// Pure TEA state transition function. Returns the next `AppState` and typed `Effect`s.
pub fn update(s : AppState, msg : Msg) -> (AppState, Array[Effect]) {
  match msg {
    CatalogLoaded(req_id, snap) => {
      // Ignore stale out-of-order responses from earlier load attempts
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
      ({ ..s, load_state: Failed(err), }, [])
    }
    RetryLoadCatalog => {
      let next_req = s.load_request_id + 1
      (
        { ..s, load_state: Loading, load_request_id: next_req, },
        [LoadCatalog(next_req)],
      )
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
          // Guard against selecting a place currently hidden by active non-location filters
          if !is_place_in_array(s.derived.tree_places, id) {
            return (s, [])
          }
          let cn = @domain.place_country(p)
          let tn = @domain.place_town(p)
          // If the place lies outside the active location filter, clear location filter so its pin stays visible.
          let outside_loc = (s.filters.selected_country is Some(sc) && sc != cn) ||
            (s.filters.selected_town is Some(st) && st != tn)
          let was_closed = s.detail == Closed
          let mut next : AppState = {
            ..s,
            detail: Viewing(id),
            expanded_country: Some(cn),
            expanded_town: Some(tn),
            mobile_sidebar_open: false,
          }
          let effects : Array[Effect] = []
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
          if was_closed {
            effects.push(SetBodyDetailOpen(true))
          }
          if p.location is Some(loc) &&
            @domain.is_valid_coords(loc.lat, loc.lng) {
            effects.push(FlyTo(loc.lng, loc.lat, 14.0, true))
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
    MapCoordPicked(_lng, _lat) =>
      // Reserved hook for future Create/Edit coordinate picker workflows
      (s, [])
    MapError(msg) => ({ ..s, map_error: Some(msg), }, [])
    ClearMapError => ({ ..s, map_error: None, }, [])
    ToggleMobileSidebar => {
      let opening = !s.mobile_sidebar_open
      if opening && s.detail != Closed {
        // Keep mobile top sheet and bottom detail drawer mutually exclusive to avoid collision
        let (closed_st, close_effs) = close_detail_with_effects(s)
        ({ ..closed_st, mobile_sidebar_open: true, }, close_effs)
      } else {
        ({ ..s, mobile_sidebar_open: opening, }, [])
      }
    }
    EscapePressed => close_detail_with_effects(s)
  }
}
