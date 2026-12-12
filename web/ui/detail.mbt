///|
/// Render an external anchor only if the URL passes `safe_http_url`.
fn safe_external_link(
  raw_url : String,
  class~ : String,
  label~ : String,
) -> @html.Html {
  match @domain.safe_http_url(raw_url) {
    Some(href) =>
      @html.a(
        class~,
        href~,
        target=Blank,
        rel="noopener noreferrer",
        escape=true,
        label,
      )
    None => @html.nothing
  }
}

///|
fn render_diff_row(
  label : String,
  current_val : String,
  proposed_val : String,
) -> @html.Html {
  @html.div(class="diff-row", [
    @html.div(class="diff-label", label),
    @html.div(class="diff-values", [
      @html.span(class="diff-old", current_val),
      @html.span(class="diff-arrow", "→"),
      @html.span(class="diff-new", proposed_val),
    ]),
  ])
}

///|
fn string_patch_diff_row(
  label : String,
  current : String?,
  patch : @domain.PatchField[String],
) -> @html.Html? {
  let cur_str = match current {
    Some(s) if !s.trim().is_empty() => s
    _ => "—"
  }
  match patch {
    Keep => None
    Clear => Some(render_diff_row(label, cur_str, "(clear)"))
    Set(v) => Some(render_diff_row(label, cur_str, v))
  }
}

///|
fn view_enrichment_card(
  p : @domain.Place,
  enrichment : @state.EnrichmentUiState,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  match enrichment {
    NoEnrichment => @html.nothing
    LoadingEnrichment(eid) if eid == p.id =>
      @html.div(class="enrich-card loading", "Checking pending AI enrichment...")
    RunningEnrichment(eid) if eid == p.id =>
      @html.div(
        class="enrich-card loading",
        "Researching venue via Google Places & web search...",
      )
    EnrichmentError(eid, msg) if eid == p.id =>
      @html.div(class="enrich-card error", [
        @html.div(class="enrich-header", [
          @html.span(class="enrich-title", "AI Enrichment"),
        ]),
        @html.p(class="enrich-msg", msg),
        @html.div(class="enrich-actions", [
          @html.button(
            type_="button",
            class="action-btn primary",
            on_click=emit(StartEnrichPlace(p.id)),
            "Retry",
          ),
          @html.button(
            type_="button",
            class="action-btn",
            on_click=emit(DismissEnrichmentError),
            "Dismiss",
          ),
        ]),
      ])
    ProposalReady(eid, prop)
    | ApplyingEnrichment(eid, prop)
    | DiscardingEnrichment(eid, prop) if eid == p.id => {
      let applying = enrichment is ApplyingEnrichment(_, _)
      let discarding = enrichment is DiscardingEnrichment(_, _)
      let busy = applying || discarding
      let rows : Array[@html.Html] = []
      if prop.patch.name is Some(n) {
        rows.push(render_diff_row("Name", p.name, n))
      }
      if prop.patch.category is Some(c) {
        rows.push(render_diff_row("Category", p.category.label(), c.label()))
      }
      if prop.patch.status is Some(st) {
        rows.push(render_diff_row("Status", p.status.label(), st.label()))
      }
      if string_patch_diff_row("City", p.city, prop.patch.city) is Some(r) {
        rows.push(r)
      }
      if string_patch_diff_row("Country", p.country, prop.patch.country)
        is Some(r) {
        rows.push(r)
      }
      if string_patch_diff_row("Address", p.address, prop.patch.address)
        is Some(r) {
        rows.push(r)
      }
      match prop.patch.location {
        Keep => ()
        Clear => rows.push(render_diff_row("Coordinates", "Set", "(clear)"))
        Set(loc) => {
          let old_loc = match p.location {
            Some(o) =>
              "\{@domain.format_coord(o.lat)}, \{@domain.format_coord(o.lng)}"
            None => "—"
          }
          rows.push(
            render_diff_row(
              "Coordinates",
              old_loc,
              "\{@domain.format_coord(loc.lat)}, \{@domain.format_coord(loc.lng)}",
            ),
          )
        }
      }
      if string_patch_diff_row("Website", p.website, prop.patch.website)
        is Some(r) {
        rows.push(r)
      }
      if string_patch_diff_row(
          "Business Status",
          p.business_status,
          prop.patch.business_status,
        )
        is Some(r) {
        rows.push(r)
      }
      if prop.patch.flags is Some(new_flags) {
        let old_f = if p.flags.is_empty() { "—" } else { p.flags.join(", ") }
        let new_f = if new_flags.is_empty() {
          "(none)"
        } else {
          new_flags.join(", ")
        }
        rows.push(render_diff_row("Flags", old_f, new_f))
      }
      if string_patch_diff_row("Notes", p.notes, prop.patch.notes) is Some(r) {
        rows.push(r)
      }
      // Google Places metadata updates
      if prop.google_place_id is Some(gpid) && p.google_place_id != Some(gpid) {
        rows.push(
          render_diff_row(
            "Google Place ID",
            p.google_place_id.unwrap_or("—"),
            gpid,
          ),
        )
      }
      if prop.google_maps_uri is Some(gm) && p.google_maps_uri != Some(gm) {
        rows.push(
          render_diff_row(
            "Google Maps Link",
            p.google_maps_uri.unwrap_or("—"),
            gm,
          ),
        )
      }
      if prop.google_primary_type is Some(gpt) &&
        p.google_primary_type != Some(gpt) {
        rows.push(
          render_diff_row(
            "Google Type",
            p.google_primary_type.unwrap_or("—"),
            gpt,
          ),
        )
      }
      if !prop.google_types.is_empty() && prop.google_types != p.google_types {
        let old_gt = if p.google_types.is_empty() {
          "—"
        } else {
          p.google_types.join(", ")
        }
        rows.push(
          render_diff_row(
            "Google Types",
            old_gt,
            prop.google_types.join(", "),
          ),
        )
      }
      let children : Array[@html.Html] = [
        @html.div(class="enrich-header", [
          @html.span(class="enrich-title", "AI Enrichment Proposal"),
          @html.span(
            class="enrich-date",
            @domain.short_date(prop.generated_at),
          ),
        ]),
        @html.p(class="enrich-summary", prop.summary),
      ]
      if rows.is_empty() {
        children.push(
          @html.p(
            class="meta-note",
            "No field changes proposed — metadata looks up to date.",
          ),
        )
      } else {
        children.push(@html.div(class="diff-list", rows))
      }
      if !prop.warnings.is_empty() {
        let warn_items : Array[@html.Html] = []
        for w in prop.warnings {
          warn_items.push(@html.li(w))
        }
        children.push(@html.ul(class="warn-list", warn_items))
      }
      if !prop.sources_consulted.is_empty() {
        let src_links : Array[@html.Html] = []
        for idx, u in prop.sources_consulted {
          let el = safe_external_link(
            u,
            class="source-chip",
            label="Source \{idx + 1} ↗",
          )
          src_links.push(el)
        }
        children.push(@html.div(class="source-chips", src_links))
      }
      children.push(
        @html.div(class="enrich-actions", [
          @html.button(
            type_="button",
            class="action-btn primary",
            disabled=busy || !prop.has_changes,
            on_click=emit(ApplyEnrichment(p.id)),
            if applying { "Applying..." } else { "Apply Changes" },
          ),
          @html.button(
            type_="button",
            class="action-btn",
            disabled=busy,
            on_click=emit(DiscardEnrichment(p.id)),
            if discarding { "Discarding..." } else { "Discard" },
          ),
        ]),
      )
      @html.div(class="enrich-card", children)
    }
    _ => @html.nothing
  }
}

///|
fn view_edit_detail_panel(
  p : @domain.Place,
  form : @state.EditForm,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  @html.aside(
    id="detail-panel",
    class="detail-panel",
    attrs=@html.Attrs::build()
      .tabindex(-1)
      .aria_label("Edit details for \{p.name}"),
    [
      @html.div(class="detail-header", [
        @html.div(class="detail-top-row", [
          @html.span(class="badge badge-included", "Editing Venue"),
          @html.button(
            type_="button",
            class="close-btn",
            disabled=form.saving,
            title="Cancel editing (Esc)",
            attrs=@html.Attrs::build().aria_label("Cancel editing"),
            on_click=emit(CancelEditPlace),
            "×",
          ),
        ]),
        @html.h2(class="detail-title", p.name),
      ]),
      @html.div(class="detail-scroll", [
        view_place_form_fields(
          form,
          f => EditFormChanged(f),
          id_prefix="edit",
          show_status=true,
          show_business_status=true,
          emit~,
        ),
        match form.validation_error {
          Some(err) =>
            @html.div(
              class="form-error",
              attrs=@html.Attrs::build().role("alert"),
              err,
            )
          None => @html.nothing
        },
        @html.div(class="form-footer", [
          @html.button(
            type_="button",
            class="action-btn primary",
            disabled=form.saving,
            on_click=emit(SubmitEditPlace),
            if form.saving { "Saving..." } else { "Save Changes" },
          ),
          @html.button(
            type_="button",
            class="action-btn",
            disabled=form.saving,
            on_click=emit(CancelEditPlace),
            "Cancel",
          ),
        ]),
      ]),
    ],
  )
}

///|
/// Render the right-hand slide-over detail panel (Viewing or Editing).
pub fn view_detail_panel(
  s : @state.AppState,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  if s.is_picking_coord() {
    return @html.nothing
  }
  match s.detail {
    Closed => @html.nothing
    Editing(id, _, form) =>
      match s.catalog.get(id) {
        Some(p) => view_edit_detail_panel(p, form, emit)
        None => @html.nothing
      }
    Viewing(id) =>
      match s.catalog.get(id) {
        Some(p) => view_viewing_detail_panel(s, p, emit)
        None => @html.nothing
      }
  }
}

///|
fn view_viewing_detail_panel(
  s : @state.AppState,
  p : @domain.Place,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let cat_key = p.category.css_key()
  let badges : Array[@html.Html] = [
    @html.span(class="badge badge-\{cat_key}", [
      @html.span(
        class="dot dot-\{cat_key}",
        attrs=@html.Attrs::build().aria_hidden("true"),
        "",
      ),
      @html.span(p.category.label()),
    ]),
  ]
  if @domain.is_closed(p) {
    badges.push(@html.span(class="badge badge-closed", "Permanently Closed"))
  }
  if p.status == Included {
    badges.push(@html.span(class="badge badge-included", "Curated"))
  }
  for src in p.sources {
    badges.push(@html.span(class="badge badge-source", src.label()))
  }
  let loc_str = @domain.place_location_label(p)
  let actions : Array[@html.Html] = []
  if p.location is Some(loc) && @domain.is_valid_coords(loc.lat, loc.lng) {
    actions.push(
      @html.button(
        type_="button",
        class="action-btn primary",
        on_click=emit(FocusSelectedPlace),
        "Focus on Map",
      ),
    )
  }
  if p.google_maps_uri is Some(uri) {
    actions.push(
      safe_external_link(uri, class="action-btn", label="Google Maps ↗"),
    )
  }
  if p.website is Some(uri) {
    actions.push(
      safe_external_link(uri, class="action-btn", label="Website ↗"),
    )
  }
  let editor_actions : Array[@html.Html] = []
  if s.capabilities.can_edit {
    let edit_blocked = s.deleting_id == Some(p.id) ||
      (match s.enrichment {
        ApplyingEnrichment(eid, _) | DiscardingEnrichment(eid, _) => eid == p.id
        _ => false
      })
    editor_actions.push(
      @html.button(
        type_="button",
        class="action-btn",
        disabled=edit_blocked,
        on_click=emit(StartEditPlace(p.id)),
        "Edit",
      ),
    )
  }
  if s.capabilities.can_enrich {
    let busy = match s.enrichment {
      LoadingEnrichment(_)
      | RunningEnrichment(_)
      | ApplyingEnrichment(_, _)
      | DiscardingEnrichment(_, _) => true
      _ => false
    }
    editor_actions.push(
      @html.button(
        type_="button",
        class="action-btn enrich-btn",
        disabled=busy,
        on_click=emit(StartEnrichPlace(p.id)),
        if s.enrichment is RunningEnrichment(_) {
          "Enriching..."
        } else {
          "AI Enrich"
        },
      ),
    )
  }
  if s.capabilities.can_delete {
    if s.deleting_id == Some(p.id) {
      editor_actions.push(
        @html.button(
          type_="button",
          class="action-btn danger",
          disabled=true,
          "Deleting...",
        ),
      )
    } else if s.confirm_delete_id == Some(p.id) {
      editor_actions.push(
        @html.button(
          type_="button",
          class="action-btn danger",
          on_click=emit(ConfirmDeletePlace(p.id)),
          "Confirm Delete",
        ),
      )
      editor_actions.push(
        @html.button(
          type_="button",
          class="action-btn",
          on_click=emit(CancelDeletePlace),
          "Cancel",
        ),
      )
    } else {
      editor_actions.push(
        @html.button(
          type_="button",
          class="action-btn danger-outline",
          disabled=s.deleting_id is Some(_),
          on_click=emit(RequestDeletePlace(p.id)),
          "Delete",
        ),
      )
    }
  }
  let header_children : Array[@html.Html] = [
    @html.div(class="detail-top-row", [
      @html.div(class="detail-badges", badges),
      @html.button(
        type_="button",
        class="close-btn",
        title="Close details (Esc)",
        attrs=@html.Attrs::build().aria_label("Close place details"),
        on_click=emit(CloseDetail),
        "×",
      ),
    ]),
    @html.h2(class="detail-title", p.name),
    @html.p(class="detail-location", loc_str),
    match p.address {
      Some(addr) if !addr.trim().is_empty() =>
        @html.p(class="detail-address", addr)
      _ => @html.nothing
    },
    @html.div(class="detail-actions", actions),
  ]
  if !editor_actions.is_empty() {
    header_children.push(@html.div(class="detail-editor-actions", editor_actions))
  }
  let header = @html.div(class="detail-header", header_children)
  let sections : Array[@html.Html] = []
  // 0. Pending AI Enrichment card (when editor)
  if s.capabilities.can_enrich {
    let ec = view_enrichment_card(p, s.enrichment, emit)
    sections.push(ec)
  }
  // 1. Stats strip
  let hours = p.total_duration_minutes / 60.0
  let visit_stat = if p.visit_count > 0 { "\{p.visit_count}" } else { "—" }
  let beer_stat = if p.untappd_checkin_count > 0 {
    "\{p.untappd_checkin_count} (\{p.untappd_unique_beers})"
  } else {
    "—"
  }
  let third_val = match p.untappd_avg_rating {
    Some(r) => "★ \{@domain.format_one_decimal(r)}"
    None =>
      if hours >= 0.5 {
        "\{@domain.format_one_decimal(hours)}h"
      } else {
        "—"
      }
  }
  let third_lbl = match p.untappd_avg_rating {
    Some(_) => "Avg Rating"
    None => "Time Spent"
  }
  sections.push(
    @html.div(class="stats-grid", [
      @html.div(class="stat-box", [
        @html.div(class="stat-value", visit_stat),
        @html.div(class="stat-label", "Visits"),
      ]),
      @html.div(class="stat-box", [
        @html.div(class="stat-value", beer_stat),
        @html.div(class="stat-label", "Check-ins (Beers)"),
      ]),
      @html.div(class="stat-box", [
        @html.div(class="stat-value", third_val),
        @html.div(class="stat-label", third_lbl),
      ]),
    ]),
  )
  // First / Last seen date range
  let first_opt : String? = match p.first_seen {
    Some(fs) if !fs.trim().is_empty() => Some(@domain.short_date(fs))
    _ => None
  }
  let last_opt : String? = match p.last_seen {
    Some(ls) if !ls.trim().is_empty() => Some(@domain.short_date(ls))
    _ => None
  }
  let date_note : String? = match (first_opt, last_opt) {
    (Some(d1), Some(d2)) =>
      if d1 == d2 {
        Some("Visited on \{d1}")
      } else {
        Some("First seen \{d1} · Last seen \{d2}")
      }
    (Some(d1), None) => Some("Visited on \{d1}")
    (None, Some(d2)) => Some("Visited on \{d2}")
    (None, None) => None
  }
  if date_note is Some(dn) {
    sections.push(@html.div(class="meta-note", dn))
  }
  // Personal notes
  if p.notes is Some(note_text) && !note_text.trim().is_empty() {
    sections.push(
      @html.div([
        @html.h3(class="section-title", "Personal Notes"),
        @html.p(class="notes-card", note_text),
      ]),
    )
  }
  // 2. Exposure Travelogue Mentions
  if !p.exposure_mentions.is_empty() {
    let cards : Array[@html.Html] = []
    for m in p.exposure_mentions {
      cards.push(
        @html.div(class="story-card", [
          @html.div(class="story-header", [
            @html.span(class="story-title", m.story_title),
            @html.span(class="story-date", m.published),
          ]),
          @html.p(class="story-excerpt", "\"\{m.excerpt}\""),
          safe_external_link(
            m.story_url,
            class="story-link",
            label="Read full story on Exposure ↗",
          ),
        ]),
      )
    }
    let blog_heading = if p.exposure_mentions.length() == 1 {
      "Travel Blog Mention"
    } else {
      "Travel Blog Mentions (\{p.exposure_mentions.length()})"
    }
    sections.push(
      @html.div([
        @html.h3(class="section-title", blog_heading),
        @html.div(class="beer-list", cards),
      ]),
    )
  }
  // 3. Photos
  let valid_photos : Array[String] = []
  for ph in p.photos {
    if @domain.safe_http_url(ph) is Some(safe_u) {
      valid_photos.push(safe_u)
    }
  }
  if !valid_photos.is_empty() {
    let imgs : Array[@html.Html] = []
    for idx, ph in valid_photos {
      let img_attrs = @html.Attrs::build()
        .loading("lazy")
        .referrerpolicy("no-referrer")
      imgs.push(
        @html.a(
          href=ph,
          target=Blank,
          rel="noopener noreferrer",
          escape=true,
          @html.img(
            src=ph,
            alt="\{p.name} — photo \{idx + 1}",
            class="photo-thumb",
            attrs=img_attrs,
          ),
        ),
      )
    }
    sections.push(
      @html.div([
        @html.h3(class="section-title", "Photos (\{valid_photos.length()})"),
        @html.div(class="photo-grid", imgs),
      ]),
    )
  }
  // 4. Untappd Beer Log
  if !p.untappd_beers.is_empty() {
    let items : Array[@html.Html] = []
    for b in p.untappd_beers {
      let rating_el : @html.Html = match b.rating {
        Some(r) =>
          @html.span(
            class="beer-rating",
            "★ \{@domain.format_one_decimal(r)}",
          )
        None => @html.nothing
      }
      let abv_str = match b.abv {
        Some(a) if a > 0.0 => " · \{@domain.format_one_decimal(a)}%"
        _ => ""
      }
      let serve_str = match b.serving_type {
        Some(st) if !st.is_empty() => " · \{st}"
        _ => ""
      }
      let link_el : @html.Html = match b.checkin_url {
        Some(u) => safe_external_link(u, class="", label="Untappd ↗")
        None => @html.nothing
      }
      items.push(
        @html.div(class="beer-item", [
          @html.div(class="beer-top", [
            @html.span(class="beer-name", b.beer_name),
            rating_el,
          ]),
          @html.div(
            class="beer-sub",
            "\{b.brewery_name} — \{b.beer_type}\{abv_str}\{serve_str}",
          ),
          @html.div(class="beer-footer", [
            @html.span(@domain.short_date(b.created_at)),
            link_el,
          ]),
        ]),
      )
    }
    sections.push(
      @html.div([
        @html.h3(
          class="section-title",
          "Untappd Check-ins (\{p.untappd_beers.length()})",
        ),
        @html.div(class="beer-list", items),
      ]),
    )
  }
  // 5. Google type metadata
  if p.google_primary_type is Some(pt) && !pt.trim().is_empty() {
    sections.push(@html.div(class="meta-note", "Google Places category: \{pt}"))
  }
  @html.aside(
    id="detail-panel",
    class="detail-panel",
    attrs=@html.Attrs::build()
      .tabindex(-1)
      .aria_label("Place details for \{p.name}"),
    [header, @html.div(class="detail-scroll", sections)],
  )
}
