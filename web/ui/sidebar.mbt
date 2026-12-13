///|
fn style_button(
  current : @domain.MapStyle,
  target : @domain.MapStyle,
  label : String,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let is_active = current == target
  let cls = if is_active { "style-btn active" } else { "style-btn" }
  let attrs = @html.Attrs::build().aria_pressed(
    if is_active {
      "true"
    } else {
      "false"
    },
  )
  @html.button(
    type_="button",
    class=cls,
    attrs~,
    on_click=emit(SetMapStyle(target)),
    label,
  )
}

///|
fn category_pill(
  active : @domain.CategoryFilter,
  target : @domain.CategoryFilter,
  dot_class : String?,
  label : String,
  count : Int32,
  active_class : String,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let is_active = active == target
  let cls = if is_active { "pill \{active_class}" } else { "pill" }
  let attrs = @html.Attrs::build().aria_pressed(
    if is_active {
      "true"
    } else {
      "false"
    },
  )
  let children : Array[@html.Html] = []
  if dot_class is Some(dc) {
    children.push(
      @html.span(
        class="dot \{dc}",
        attrs=@html.Attrs::build().aria_hidden("true"),
        "",
      ),
    )
  }
  children.push(@html.span(label))
  children.push(@html.span(class="pill-count", count.to_string()))
  @html.button(
    type_="button",
    class=cls,
    attrs~,
    on_click=emit(SetCategory(target)),
    children,
  )
}

///|
fn toggle_pill(
  active : Bool,
  label : String,
  msg : @state.Msg,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let cls = if active { "pill active-accent" } else { "pill" }
  let attrs = @html.Attrs::build().aria_pressed(
    if active {
      "true"
    } else {
      "false"
    },
  )
  @html.button(type_="button", class=cls, attrs~, on_click=emit(msg), label)
}

///|
fn view_auth_editor_bar(
  s : @state.AppState,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  if s.session.authenticated && s.capabilities.can_edit {
    let who = match s.session.name {
      Some(n) if !n.trim().is_empty() => n
      _ => s.session.email.unwrap_or("Editor")
    }
    let btns : Array[@html.Html] = [
      @html.button(
        type_="button",
        class="editor-btn primary",
        on_click=emit(OpenQuickAddModal),
        "+ Add",
      ),
      @html.button(
        type_="button",
        class="editor-btn",
        on_click=emit(OpenSyncModal),
        "Sync",
      ),
      @html.button(
        type_="button",
        class="editor-btn",
        on_click=emit(OpenTombstonesModal),
        "Trash",
      ),
      @html.button(
        type_="button",
        class="editor-btn",
        on_click=emit(OpenBackupModal),
        "Backup",
      ),
    ]
    if s.is_localhost {
      btns.push(
        @html.button(
          type_="button",
          class="editor-btn subtle",
          title="Sign out of local session",
          on_click=emit(DevSignOutLocal),
          "Sign out",
        ),
      )
    }
    @html.div(class="editor-bar", [
      @html.div(class="editor-identity", [
        @html.span(class="editor-dot", attrs=@html.Attrs::build().aria_hidden("true"), ""),
        @html.span(class="editor-name", who),
      ]),
      @html.div(class="editor-toolbar", btns),
    ])
  } else if s.session.authenticated {
    let who = s.session.email.unwrap_or("Signed in")
    let ro_children : Array[@html.Html] = [
      @html.span(class="editor-readonly", "\{who} · Read-only"),
    ]
    if s.is_localhost {
      ro_children.push(
        @html.button(
          type_="button",
          class="editor-btn subtle",
          title="Sign out of local session",
          on_click=emit(DevSignOutLocal),
          "Sign out",
        ),
      )
    }
    @html.div(class="editor-bar", ro_children)
  } else {
    let sign_in_title = if s.is_localhost {
      "Sign in (automatically uses local Golem X-Test-Auth or configured OIDC)"
    } else {
      "Sign in with Google"
    }
    let auth_btns : Array[@html.Html] = [
      @html.button(
        type_="button",
        class="editor-btn primary",
        title=sign_in_title,
        on_click=emit(StartLogin),
        "Sign in",
      ),
    ]
    @html.div(class="editor-bar", [
      @html.span(class="editor-readonly", "Public Atlas"),
      @html.div(class="editor-toolbar", auth_btns),
    ])
  }
}

///|
fn view_place_row(
  p : @domain.Place,
  selected_id : String?,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let is_sel = selected_id == Some(p.id)
  let cls = if is_sel { "place-card selected" } else { "place-card" }
  let cat_key = p.category.css_key()
  let meta : Array[@html.Html] = []
  if p.untappd_checkin_count > 0 {
    let u_lbl = if p.untappd_checkin_count == 1 {
      "1 Untappd check-in"
    } else {
      "\{p.untappd_checkin_count} Untappd check-ins"
    }
    meta.push(
      @html.span(
        class="mini-tag",
        attrs=@html.Attrs::build().aria_label(u_lbl),
        "🍺 \{p.untappd_checkin_count}",
      ),
    )
  }
  if p.visit_count > 0 {
    let v_lbl = if p.visit_count == 1 {
      "1 Google Timeline visit"
    } else {
      "\{p.visit_count} Google Timeline visits"
    }
    meta.push(
      @html.span(
        class="mini-tag",
        attrs=@html.Attrs::build().aria_label(v_lbl),
        "📍 \{p.visit_count}×",
      ),
    )
  }
  if !p.exposure_mentions.is_empty() {
    meta.push(@html.span(class="mini-tag blog", "Blog"))
  }
  if @domain.is_closed(p) {
    meta.push(@html.span(class="mini-tag closed", "Closed"))
  }
  let attrs = @html.Attrs::build()
    .data_set("place-id", p.id)
    .aria_current(if is_sel { "true" } else { "false" })
  @html.button(
    type_="button",
    class=cls,
    attrs~,
    on_click=emit(SelectPlace(p.id)),
    [
      @html.div(class="place-card-top", [
        @html.span(
          class="dot dot-\{cat_key}",
          attrs=@html.Attrs::build().aria_hidden("true"),
          "",
        ),
        @html.span(class="place-card-name", p.name),
      ]),
      @html.div(class="place-card-meta", meta),
    ],
  )
}

///|
fn view_country_group(
  s : @state.AppState,
  cg : @domain.CountryGroup,
  auto_expand : Bool,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let is_selected = s.filters.selected_country == Some(cg.name) &&
    s.filters.selected_town is None
  let is_expanded = auto_expand || s.expanded_country == Some(cg.name)
  let row_cls = if is_selected { "country-row selected" } else { "country-row" }
  let chev = if is_expanded { "▾" } else { "▸" }
  let c_attrs = @html.Attrs::build().aria_expanded(
    if is_expanded {
      "true"
    } else {
      "false"
    },
  )
  let body : Array[@html.Html] = [
    @html.button(
      type_="button",
      class=row_cls,
      attrs=c_attrs,
      on_click=emit(SelectCountry(cg.name)),
      [
        @html.span(class="row-left", [
          @html.span(
            class="chevron",
            attrs=@html.Attrs::build().aria_hidden("true"),
            chev,
          ),
          @html.span(class="row-name", cg.name),
        ]),
        @html.span(class="count-badge", cg.total.to_string()),
      ],
    ),
  ]
  if is_expanded {
    let town_nodes : Array[@html.Html] = []
    for tg in cg.towns {
      let town_selected = s.filters.selected_country == Some(cg.name) &&
        s.filters.selected_town == Some(tg.name)
      let town_expanded = auto_expand ||
        (
          s.expanded_country == Some(cg.name) &&
          s.expanded_town == Some(tg.name)
        ) ||
        (
          cg.towns.length() == 1 &&
          s.expanded_country == Some(cg.name) &&
          s.filters.selected_town is None
        )
      let t_cls = if town_selected { "town-row selected" } else { "town-row" }
      let t_chev = if town_expanded { "▾" } else { "▸" }
      let t_attrs = @html.Attrs::build().aria_expanded(
        if town_expanded {
          "true"
        } else {
          "false"
        },
      )
      let t_children : Array[@html.Html] = [
        @html.button(
          type_="button",
          class=t_cls,
          attrs=t_attrs,
          on_click=emit(SelectTown(cg.name, tg.name)),
          [
            @html.span(class="row-left", [
              @html.span(
                class="chevron",
                attrs=@html.Attrs::build().aria_hidden("true"),
                t_chev,
              ),
              @html.span(class="row-name", tg.name),
            ]),
            @html.span(class="count-badge", tg.places.length().to_string()),
          ],
        ),
      ]
      if town_expanded {
        let place_nodes : Array[@html.Html] = []
        let sel_id = s.selected_place_id()
        for p in tg.places {
          place_nodes.push(view_place_row(p, sel_id, emit))
        }
        t_children.push(@html.div(class="place-list", place_nodes))
      }
      town_nodes.push(@html.div(t_children))
    }
    body.push(@html.div(class="town-list", town_nodes))
  }
  @html.div(class="country-group", body)
}

///|
fn pluralize(count : Int32, singular : String, plural : String) -> String {
  if count == 1 {
    "1 \{singular}"
  } else {
    "\{count} \{plural}"
  }
}

///|
/// Render the left sidebar reading precomputed `s.derived` (zero filtering on render).
pub fn view_sidebar(
  s : @state.AppState,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let d = s.derived
  let counts = d.counts
  let groups = d.country_tree
  let f = s.filters
  let trimmed_q = f.query.trim()
  let auto_expand = trimmed_q.length() >= 2 &&
    d.tree_places.length() <= 80 &&
    s.expanded_country is None
  let subtitle = if f.selected_country is Some(_) {
    let shown = pluralize(d.map_places.length(), "place", "places")
    let total_m = pluralize(d.tree_places.length(), "match", "matches")
    let c_lbl = pluralize(groups.length(), "country", "countries")
    "\{shown} shown · \{total_m} across \{c_lbl}"
  } else {
    let shown = pluralize(d.map_places.length(), "place", "places")
    let c_lbl = pluralize(d.visible_country_count, "country", "countries")
    "\{shown} shown · \{c_lbl}"
  }
  let toggle_pills : Array[@html.Html] = [
    toggle_pill(f.only_untappd, "Untappd", ToggleUntappd, emit),
    toggle_pill(f.only_blog, "Blog Story", ToggleBlog, emit),
    toggle_pill(f.hide_closed, "Hide Closed", ToggleHideClosed, emit),
    toggle_pill(
      f.hide_generic_towns,
      "Hide Towns",
      ToggleHideGenericTowns,
      emit,
    ),
  ]
  if s.capabilities.can_triage {
    let next_mode : @domain.WorkspaceMode = match s.mode {
      Browse => TriageInbox
      TriageInbox => Browse
    }
    toggle_pills.push(
      toggle_pill(
        s.mode == TriageInbox,
        "Inbox Only",
        SetWorkspaceMode(next_mode),
        emit,
      ),
    )
  }
  let header_children : Array[@html.Html] = [
    @html.div(class="brand-row", [
      @html.h1(class="brand-title", "Pubs"),
      @html.div(class="brand-controls", [
        @html.div(
          class="style-switcher",
          attrs=@html.Attrs::build().role("group").aria_label("Map style"),
          [
            style_button(s.map_style, Dark, "Dark", emit),
            style_button(s.map_style, Fiord, "Fiord", emit),
            style_button(s.map_style, Liberty, "Light", emit),
          ],
        ),
        @html.button(
          type_="button",
          class="mobile-toggle-btn",
          attrs=@html.Attrs::build()
            .aria_expanded(if s.mobile_sidebar_open { "true" } else { "false" })
            .aria_label("Toggle places list"),
          on_click=emit(ToggleMobileSidebar),
          if s.mobile_sidebar_open {
            "Hide"
          } else {
            "Places"
          },
        ),
      ]),
    ]),
    view_auth_editor_bar(s, emit),
    @html.p(
      class="brand-sub",
      attrs=@html.Attrs::build().aria_live("polite"),
      subtitle,
    ),
    @html.div(class="search-wrap", [
      @html.input(
        input_type=Search,
        class="search-input",
        value=f.query,
        placeholder="Search places, towns, beers, stories...",
        attrs=@html.Attrs::build().aria_label(
          "Search places, towns, beers, or travel stories",
        ),
        on_input=emit.map(q => SetQuery(q)),
      ),
      if f.query.is_empty() {
        @html.nothing
      } else {
        @html.button(
          type_="button",
          class="search-clear",
          title="Clear search",
          attrs=@html.Attrs::build().aria_label("Clear search"),
          on_click=emit(SetQuery("")),
          "×",
        )
      },
    ]),
    @html.div(class="filter-row", [
      category_pill(f.category, All, None, "All", counts.all, "active", emit),
      category_pill(
        f.category,
        CraftBeer,
        Some("dot-craft_beer"),
        "Craft Beer",
        counts.craft_beer,
        "active-craft_beer",
        emit,
      ),
      category_pill(
        f.category,
        RockClub,
        Some("dot-rock_club"),
        "Rock Clubs",
        counts.rock_club,
        "active-rock_club",
        emit,
      ),
      category_pill(
        f.category,
        PubBar,
        Some("dot-pub_bar"),
        "Pubs",
        counts.pub_bar,
        "active-pub_bar",
        emit,
      ),
    ]),
    @html.div(class="filter-row", toggle_pills),
  ]
  let loc_bar : @html.Html = match (f.selected_country, f.selected_town) {
    (Some(cn), Some(tn)) =>
      @html.div(class="location-bar", [
        @html.span(class="location-crumb", "\{cn} › \{tn}"),
        @html.button(
          type_="button",
          class="link-btn",
          on_click=emit(ClearLocation),
          "World view",
        ),
      ])
    (Some(cn), None) =>
      @html.div(class="location-bar", [
        @html.span(class="location-crumb", "\{cn}"),
        @html.button(
          type_="button",
          class="link-btn",
          on_click=emit(ClearLocation),
          "World view",
        ),
      ])
    _ => @html.nothing
  }
  let list_body : Array[@html.Html] = []
  match s.load_state {
    Loading =>
      list_body.push(@html.div(class="empty-state", "Loading catalog..."))
    Failed(err) =>
      list_body.push(
        @html.div(class="empty-state error", [
          @html.p(err.message()),
          @html.button(
            type_="button",
            class="action-btn primary",
            on_click=emit(RetryLoadCatalog),
            "Retry loading",
          ),
        ]),
      )
    Ready =>
      if groups.is_empty() {
        list_body.push(
          @html.div(class="empty-state", "No places match the current filters."),
        )
      } else {
        for cg in groups {
          list_body.push(view_country_group(s, cg, auto_expand, emit))
        }
      }
  }
  let is_picking = s.is_picking_coord()
  let sidebar_cls = if is_picking {
    "sidebar mobile-collapsed picking-dimmed"
  } else if s.mobile_sidebar_open {
    "sidebar"
  } else {
    "sidebar mobile-collapsed"
  }
  let mut aside_attrs = @html.Attrs::build().aria_label(
    "Places explorer and filters",
  )
  if is_picking {
    aside_attrs = aside_attrs.aria_hidden("true").inert(true)
  }
  @html.aside(class=sidebar_cls, attrs=aside_attrs, [
    @html.div(class="sidebar-header", header_children),
    loc_bar,
    @html.div(class="tree-scroll", list_body),
  ])
}
