///|
/// Shared editable venue form fields used by both Edit Venue and Quick-Add.
fn view_place_form_fields(
  form : @state.EditForm,
  wrap : (@state.FormField) -> @state.Msg,
  id_prefix~ : String,
  show_status~ : Bool,
  show_business_status~ : Bool,
  emit~ : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let name_id = "\{id_prefix}-name"
  let cat_id = "\{id_prefix}-category"
  let status_id = "\{id_prefix}-status"
  let bstatus_id = "\{id_prefix}-business-status"
  let city_id = "\{id_prefix}-city"
  let country_id = "\{id_prefix}-country"
  let addr_id = "\{id_prefix}-address"
  let lat_id = "\{id_prefix}-lat"
  let lng_id = "\{id_prefix}-lng"
  let web_id = "\{id_prefix}-website"
  let notes_id = "\{id_prefix}-notes"
  let cat_select = @html.div(class="form-group", [
    @html.label(for_=cat_id, class="form-label", "Category"),
    @html.select(
      id=cat_id,
      class="form-select",
      on_change=emit.map(v => wrap(Category(@domain.PlaceCategory::from_wire(v)))),
      [
        @html.option(
          value="craft_beer",
          selected=form.category == CraftBeer,
          "Craft Beer",
        ),
        @html.option(
          value="rock_club",
          selected=form.category == RockClub,
          "Rock Club",
        ),
        @html.option(
          value="pub_bar",
          selected=form.category == PubBar,
          "Pub & Bar",
        ),
        @html.option(
          value="other",
          selected=form.category is Other(_),
          "Other",
        ),
      ],
    ),
  ])
  let bstatus_select = @html.div(class="form-group", [
    @html.label(for_=bstatus_id, class="form-label", "Business Status"),
    @html.select(
      id=bstatus_id,
      class="form-select",
      on_change=emit.map(v => wrap(BusinessStatus(v))),
      [
        @html.option(
          value="",
          selected=form.business_status.is_empty(),
          "Unknown",
        ),
        @html.option(
          value="OPERATIONAL",
          selected=form.business_status == "OPERATIONAL",
          "Operational",
        ),
        @html.option(
          value="CLOSED_TEMPORARILY",
          selected=form.business_status == "CLOSED_TEMPORARILY",
          "Temporarily Closed",
        ),
        @html.option(
          value="CLOSED_PERMANENTLY",
          selected=form.business_status == "CLOSED_PERMANENTLY",
          "Permanently Closed",
        ),
      ],
    ),
  ])
  let cat_row : @html.Html = if show_status {
    @html.div(class="form-row-2", [
      cat_select,
      @html.div(class="form-group", [
        @html.label(for_=status_id, class="form-label", "Status"),
        @html.select(
          id=status_id,
          class="form-select",
          on_change=emit.map(v => wrap(Status(@domain.PlaceStatus::from_wire(v)))),
          [
            @html.option(
              value="included",
              selected=form.status == Included,
              "Curated",
            ),
            @html.option(
              value="inbox",
              selected=form.status == Inbox,
              "Inbox",
            ),
            @html.option(
              value="ignored",
              selected=form.status == Ignored,
              "Ignored",
            ),
          ],
        ),
      ]),
    ])
  } else if show_business_status {
    @html.div(class="form-row-2", [cat_select, bstatus_select])
  } else {
    cat_select
  }
  let fields : Array[@html.Html] = [
    @html.div(class="form-group", [
      @html.label(for_=name_id, class="form-label", "Venue Name *"),
      @html.input(
        id=name_id,
        input_type=Text,
        class="form-input",
        value=form.name,
        placeholder="e.g., Piano B",
        on_input=emit.map(v => wrap(Name(v))),
      ),
    ]),
    cat_row,
    @html.div(class="form-row-2", [
      @html.div(class="form-group", [
        @html.label(for_=city_id, class="form-label", "City / Town"),
        @html.input(
          id=city_id,
          input_type=Text,
          class="form-input",
          value=form.city,
          placeholder="e.g., Livorno",
          on_input=emit.map(v => wrap(City(v))),
        ),
      ]),
      @html.div(class="form-group", [
        @html.label(for_=country_id, class="form-label", "Country"),
        @html.input(
          id=country_id,
          input_type=Text,
          class="form-input",
          value=form.country,
          placeholder="e.g., Italy",
          on_input=emit.map(v => wrap(Country(v))),
        ),
      ]),
    ]),
    @html.div(class="form-group", [
      @html.label(for_=addr_id, class="form-label", "Street Address"),
      @html.input(
        id=addr_id,
        input_type=Text,
        class="form-input",
        value=form.address,
        placeholder="Street & number",
        on_input=emit.map(v => wrap(Address(v))),
      ),
    ]),
    @html.div(class="form-group", [
      @html.div(class="form-label-row", [
        @html.label(for_=lat_id, class="form-label", "Coordinates (Lat / Lng)"),
        @html.div(class="coord-actions", [
          @html.button(
            type_="button",
            class="mini-btn primary",
            disabled=form.saving,
            on_click=emit(StartPickCoord),
            "Pick on Map",
          ),
          if !form.lat_str.is_empty() || !form.lng_str.is_empty() {
            @html.button(
              type_="button",
              class="mini-btn",
              disabled=form.saving,
              on_click=emit(wrap(ClearCoords)),
              "Clear",
            )
          } else {
            @html.nothing
          },
        ]),
      ]),
      @html.div(class="form-row-2", [
        @html.input(
          id=lat_id,
          input_type=Text,
          class="form-input",
          value=form.lat_str,
          placeholder="Latitude",
          inputmode="decimal",
          attrs=@html.Attrs::build().aria_label("Latitude"),
          on_input=emit.map(v => wrap(Lat(v))),
        ),
        @html.input(
          id=lng_id,
          input_type=Text,
          class="form-input",
          value=form.lng_str,
          placeholder="Longitude",
          inputmode="decimal",
          attrs=@html.Attrs::build().aria_label("Longitude"),
          on_input=emit.map(v => wrap(Lng(v))),
        ),
      ]),
    ]),
    @html.div(class="form-group", [
      @html.label(for_=web_id, class="form-label", "Website URL"),
      @html.input(
        id=web_id,
        input_type=Url,
        class="form-input",
        value=form.website,
        placeholder="https://...",
        on_input=emit.map(v => wrap(Website(v))),
      ),
    ]),
  ]
  if show_status && show_business_status {
    fields.push(bstatus_select)
  }
  fields.push(
    @html.div(class="form-group", [
      @html.label(for_=notes_id, class="form-label", "Personal Notes"),
      @html.textarea(
        id=notes_id,
        class="form-textarea",
        rows=3,
        value=form.notes,
        placeholder="Tap list highlights, vibe, favorite beer, music...",
        on_input=emit.map(v => wrap(Notes(v))),
        "",
      ),
    ]),
  )
  @html.div(class="form-stack", fields)
}

///|
fn modal_shell(
  title : String,
  subtitle : String,
  busy : Bool,
  body : Array[@html.Html],
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  @html.div(class="modal-backdrop", [
    @html.div(
      id="active-modal-dialog",
      class="modal-card",
      attrs=@html.Attrs::build()
        .role("dialog")
        .aria_modal("true")
        .aria_label(title)
        .tabindex(-1),
      [
        @html.div(class="modal-header", [
          @html.div([
            @html.h2(class="modal-title", title),
            @html.p(class="modal-sub", subtitle),
          ]),
          @html.button(
            type_="button",
            class="close-btn",
            disabled=busy,
            attrs=@html.Attrs::build().aria_label("Close dialog"),
            on_click=emit(CloseModal),
            "×",
          ),
        ]),
        @html.div(class="modal-body", body),
      ],
    ),
  ])
}

///|
fn view_quick_add_modal(
  qa : @state.QuickAddState,
  busy : Bool,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let body : Array[@html.Html] = []
  match qa.step {
    SearchInput => {
      body.push(
        @html.div(class="form-stack", [
          @html.div(class="form-group", [
            @html.label(for_="qa-query", class="form-label", "Venue Name *"),
            @html.input(
              id="qa-query",
              input_type=Text,
              class="form-input",
              value=qa.query,
              placeholder="e.g., Mikkeller Bar, Black Isle Bar, BrewDog...",
              on_input=emit.map(v => QuickAddSetQuery(v)),
            ),
          ]),
          @html.div(class="form-row-2", [
            @html.div(class="form-group", [
              @html.label(for_="qa-city", class="form-label", "City Hint (optional)"),
              @html.input(
                id="qa-city",
                input_type=Text,
                class="form-input",
                value=qa.city_hint,
                placeholder="e.g., Copenhagen",
                on_input=emit.map(v => QuickAddSetCityHint(v)),
              ),
            ]),
            @html.div(class="form-group", [
              @html.label(for_="qa-country", class="form-label", "Country Hint (optional)"),
              @html.input(
                id="qa-country",
                input_type=Text,
                class="form-input",
                value=qa.country_hint,
                placeholder="e.g., Denmark",
                on_input=emit.map(v => QuickAddSetCountryHint(v)),
              ),
            ]),
          ]),
        ]),
      )
      if qa.error is Some(err) {
        body.push(
          @html.div(
            class="form-error",
            attrs=@html.Attrs::build().role("alert"),
            err,
          ),
        )
      }
      body.push(
        @html.div(class="form-footer", [
          @html.button(
            type_="button",
            class="action-btn primary",
            on_click=emit(QuickAddRunAI),
            "Research with AI",
          ),
          @html.button(
            type_="button",
            class="action-btn",
            on_click=emit(QuickAddSwitchManual),
            "Fill Manually",
          ),
        ]),
      )
    }
    Researching =>
      body.push(
        @html.div(
          class="enrich-card loading",
          "Searching Google Places & web sources for \"\{qa.query}\"...",
        ),
      )
    ReviewDraft(draft, form) => {
      body.push(
        @html.div(class="enrich-card", [
          @html.div(class="enrich-header", [
            @html.span(class="enrich-title", "AI Research Draft"),
            @html.span(class="badge badge-included", "Confidence: \{draft.confidence}"),
          ]),
          @html.p(class="enrich-summary", draft.summary),
          if !draft.warnings.is_empty() {
            let ws : Array[@html.Html] = []
            for w in draft.warnings {
              ws.push(@html.li(w))
            }
            @html.ul(class="warn-list", ws)
          } else {
            @html.nothing
          },
          if !draft.sources_consulted.is_empty() {
            let links : Array[@html.Html] = []
            for idx, u in draft.sources_consulted {
              links.push(
                safe_external_link(
                  u,
                  class="source-chip",
                  label="Source \{idx + 1} ↗",
                ),
              )
            }
            @html.div(class="source-chips", links)
          } else {
            @html.nothing
          },
        ]),
      )
      body.push(
        view_place_form_fields(
          form,
          f => QuickAddFormChanged(f),
          id_prefix="qa-draft",
          show_status=false,
          show_business_status=true,
          emit~,
        ),
      )
      if form.validation_error is Some(err) {
        body.push(
          @html.div(
            class="form-error",
            attrs=@html.Attrs::build().role("alert"),
            err,
          ),
        )
      }
      body.push(
        @html.div(class="form-footer", [
          @html.button(
            type_="button",
            class="action-btn primary",
            disabled=form.saving,
            on_click=emit(QuickAddSubmit),
            if form.saving { "Adding..." } else { "Add to Catalog" },
          ),
          @html.button(
            type_="button",
            class="action-btn",
            disabled=form.saving,
            on_click=emit(QuickAddBackToSearch),
            "Back",
          ),
        ]),
      )
    }
    ManualEntry(form) => {
      body.push(
        view_place_form_fields(
          form,
          f => QuickAddFormChanged(f),
          id_prefix="qa-manual",
          show_status=false,
          show_business_status=false,
          emit~,
        ),
      )
      if form.validation_error is Some(err) {
        body.push(
          @html.div(
            class="form-error",
            attrs=@html.Attrs::build().role("alert"),
            err,
          ),
        )
      }
      body.push(
        @html.div(class="form-footer", [
          @html.button(
            type_="button",
            class="action-btn primary",
            disabled=form.saving,
            on_click=emit(QuickAddSubmit),
            if form.saving { "Creating..." } else { "Create Venue" },
          ),
          @html.button(
            type_="button",
            class="action-btn",
            disabled=form.saving,
            on_click=emit(QuickAddBackToSearch),
            "Back",
          ),
        ]),
      )
    }
  }
  modal_shell(
    "Add New Venue",
    "Research a place automatically by name or enter details manually.",
    busy,
    body,
    emit,
  )
}

///|
fn view_sync_modal(
  sm : @state.SyncModalState,
  busy : Bool,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let body : Array[@html.Html] = []
  if sm.last_message is Some(msg) {
    body.push(@html.div(class="form-success", msg))
  }
  if sm.error is Some(err) {
    body.push(
      @html.div(
        class="form-error",
        attrs=@html.Attrs::build().role("alert"),
        err,
      ),
    )
  }
  match sm.status {
    Some(st) => {
      let last_time = match st.last_sync_at {
        Some(ts) => @domain.short_date(ts)
        None => "Never"
      }
      let rss_info = match st.rss_url_masked {
        Some(m) => m
        None => "Not configured"
      }
      body.push(
        @html.div(class="sync-status-box", [
          @html.div(class="sync-stat-row", [
            @html.span(class="sync-stat-lbl", "Last sync"),
            @html.span("\{last_time} (\{st.last_sync_status})"),
          ]),
          @html.div(class="sync-stat-row", [
            @html.span(class="sync-stat-lbl", "Saved RSS feed"),
            @html.span(class="sync-mono", rss_info),
          ]),
          @html.div(class="sync-stat-row", [
            @html.span(class="sync-stat-lbl", "Recurring schedule"),
            @html.span(
              if st.enabled {
                "Active (every \{st.interval_secs / 60} min)"
              } else {
                "Paused"
              },
            ),
          ]),
        ]),
      )
    }
    None =>
      if sm.loading {
        body.push(@html.div(class="meta-note", "Loading sync status..."))
      }
  }
  // Section 1: Untappd CSV upload
  body.push(
    @html.div(class="sync-section", [
      @html.h3(class="section-title", "1. Upload Untappd CSV Export"),
      @html.p(
        class="meta-note",
        "Imports new check-ins and venues directly in Wasm while preserving manual edits and skipping deleted places.",
      ),
      @html.div(class="file-upload-row", [
        @html.input(
          id="sync-csv-input",
          input_type=File,
          accept=".csv,text/csv",
          class="file-input",
          attrs=@html.Attrs::build()
            .aria_label("Choose Untappd CSV export file")
            .disabled(sm.csv_uploading),
          on_change=emit.map(_ => SyncCsvFileSelected),
        ),
        match sm.csv_payload {
          Some(payload) =>
            @html.span(class="meta-note", "Selected: \{payload.filename}")
          None => @html.nothing
        },
      ]),
      @html.div(class="form-footer", [
        @html.button(
          type_="button",
          class="action-btn primary",
          disabled=sm.csv_uploading || sm.csv_payload is None,
          on_click=emit(SubmitSyncCsv),
          if sm.csv_uploading { "Syncing CSV..." } else { "Upload & Sync CSV" },
        ),
      ]),
    ]),
  )
  // Section 2: Untappd RSS & Recurring Schedule
  let rss_placeholder = match sm.status {
    Some(st) if st.rss_configured =>
      "Leave blank to keep saved RSS feed, or paste new URL"
    _ => "https://untappd.com/rss/user/yourname?key=..."
  }
  let presets : Array[(String, String)] = [
    ("15", "Every 15 minutes"),
    ("30", "Every 30 minutes"),
    ("60", "Every 1 hour"),
    ("360", "Every 6 hours"),
    ("720", "Every 12 hours"),
    ("1440", "Every 24 hours"),
  ]
  let interval_opts : Array[@html.Html] = []
  let mut matched_preset = false
  for p in presets {
    let is_sel = sm.schedule_interval_mins == p.0
    if is_sel {
      matched_preset = true
    }
    interval_opts.push(@html.option(value=p.0, selected=is_sel, p.1))
  }
  if !matched_preset && !sm.schedule_interval_mins.is_empty() {
    interval_opts.push(
      @html.option(
        value=sm.schedule_interval_mins,
        selected=true,
        "Every \{sm.schedule_interval_mins} minutes",
      ),
    )
  }
  body.push(
    @html.div(class="sync-section", [
      @html.h3(class="section-title", "2. Untappd Personal RSS Feed"),
      @html.div(class="form-group", [
        @html.label(for_="sync-rss-url", class="form-label", "Untappd RSS URL"),
        @html.input(
          id="sync-rss-url",
          input_type=Password,
          class="form-input",
          value=sm.rss_url_input,
          placeholder=rss_placeholder,
          auto_complete="new-password",
          on_input=emit.map(v => SyncRssUrlChanged(v)),
        ),
      ]),
      @html.div(class="form-row-2", [
        @html.div(class="form-group", [
          @html.label(class="checkbox-label", [
            @html.input(
              input_type=Checkbox,
              checked=sm.schedule_enabled,
              on_change=emit.map(_ => SyncScheduleEnabledChanged(!sm.schedule_enabled)),
            ),
            @html.span("Enable recurring auto-sync"),
          ]),
        ]),
        @html.div(class="form-group", [
          @html.label(for_="sync-interval", class="form-label", "Interval"),
          @html.select(
            id="sync-interval",
            class="form-select",
            on_change=emit.map(v => SyncScheduleIntervalChanged(v)),
            interval_opts,
          ),
        ]),
      ]),
      @html.div(class="form-footer", [
        @html.button(
          type_="button",
          class="action-btn primary",
          disabled=sm.rss_syncing,
          on_click=emit(SubmitSyncRss),
          if sm.rss_syncing { "Syncing RSS..." } else { "Sync RSS Now" },
        ),
        @html.button(
          type_="button",
          class="action-btn",
          disabled=sm.schedule_saving,
          on_click=emit(SubmitSyncSchedule),
          if sm.schedule_saving { "Saving..." } else { "Save Schedule" },
        ),
      ]),
    ]),
  )
  modal_shell(
    "Sync Check-ins",
    "Refresh your catalog from Untappd CSV exports or a scheduled personal RSS feed.",
    busy,
    body,
    emit,
  )
}

///|
fn view_tombstones_modal(
  tm : @state.TombstonesModalState,
  busy : Bool,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let body : Array[@html.Html] = []
  if tm.error is Some(err) {
    body.push(
      @html.div(
        class="form-error",
        attrs=@html.Attrs::build().role("alert"),
        err,
      ),
    )
  }
  if tm.loading {
    body.push(@html.div(class="empty-state", "Loading deleted places..."))
  } else if tm.entries.is_empty() {
    body.push(
      @html.div(
        class="empty-state",
        "Trash is empty. Deleted venues are remembered here so future syncs never re-import them.",
      ),
    )
  } else {
    let rows : Array[@html.Html] = []
    for entry in tm.entries {
      let loc = match (entry.city, entry.country) {
        (Some(ci), Some(co)) => "\{ci}, \{co}"
        (None, Some(co)) => co
        (Some(ci), None) => ci
        (None, None) => "Location unknown"
      }
      let restoring = tm.restoring_id == Some(entry.pub_id)
      rows.push(
        @html.div(class="tombstone-row", [
          @html.div(class="tombstone-info", [
            @html.div(class="tombstone-name", entry.name),
            @html.div(
              class="tombstone-meta",
              "\{loc} · Deleted \{@domain.short_date(entry.deleted_at)}",
            ),
          ]),
          @html.button(
            type_="button",
            class="action-btn primary",
            disabled=tm.restoring_id is Some(_),
            on_click=emit(RestoreTombstone(entry.pub_id)),
            if restoring { "Restoring..." } else { "Restore" },
          ),
        ]),
      )
    }
    body.push(@html.div(class="tombstone-list", rows))
  }
  modal_shell(
    "Deleted Places (Tombstones)",
    "Removed places stay blocked from automated syncs until restored.",
    busy,
    body,
    emit,
  )
}

///|
fn backup_mode_button(
  current : @domain.RestoreMode,
  target : @domain.RestoreMode,
  label : String,
  disabled : Bool,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let is_active = current == target
  let cls = if is_active {
    if target == ReplaceAll {
      "backup-mode-btn active danger"
    } else {
      "backup-mode-btn active"
    }
  } else {
    "backup-mode-btn"
  }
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
    disabled~,
    attrs~,
    on_click=emit(SetRestoreMode(target)),
    label,
  )
}

///|
fn view_backup_modal(
  bm : @state.BackupModalState,
  busy : Bool,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let body : Array[@html.Html] = []
  if bm.error is Some(err) {
    body.push(
      @html.div(
        class="form-error",
        attrs=@html.Attrs::build().role("alert"),
        err,
      ),
    )
  }
  if bm.last_export_summary is Some(msg) {
    body.push(@html.div(class="form-success", msg))
  }
  if bm.last_report is Some(rep) {
    let rep_lines : Array[@html.Html] = [
      @html.div(
        class="backup-report-headline",
        if rep.places_removed > 0 {
          "Restored \{rep.places_restored} places (\{rep.places_removed} removed) and \{rep.tombstones_restored} tombstones."
        } else {
          "Restored \{rep.places_restored} places and \{rep.tombstones_restored} tombstones."
        },
      ),
    ]
    if rep.background_hydration_queued {
      rep_lines.push(
        @html.div(
          class="meta-note",
          "Catalog is live immediately; per-venue actor hydration is finishing in the background.",
        ),
      )
    }
    if rep.sync_schedule_updated {
      rep_lines.push(
        @html.div(class="meta-note", "Sync schedule settings were updated."),
      )
    }
    if !rep.warnings.is_empty() {
      let warn_items : Array[@html.Html] = []
      for w in rep.warnings {
        warn_items.push(@html.li(w))
      }
      rep_lines.push(@html.ul(class="backup-warning-list", warn_items))
    }
    body.push(@html.div(class="form-success", rep_lines))
  }
  // Section 1: Export JSON Backup
  body.push(
    @html.div(class="sync-section", [
      @html.h3(class="section-title", "1. Export Full Backup"),
      @html.p(
        class="meta-note",
        "Downloads a single JSON file containing all active and ignored places, deleted tombstones (with recoverable records), and non-secret sync settings. Untappd RSS keys are never included.",
      ),
      @html.div(class="form-footer", [
        @html.button(
          type_="button",
          class="action-btn primary",
          disabled=bm.exporting || bm.restoring,
          on_click=emit(ExportBackupClicked),
          if bm.exporting { "Exporting JSON..." } else { "Download Full JSON Backup" },
        ),
      ]),
    ]),
  )
  // Section 2: Restore from JSON Backup
  let restore_children : Array[@html.Html] = [
    @html.h3(class="section-title", "2. Restore from Backup JSON"),
    @html.p(
      class="meta-note",
      "Upload a previously exported Pubs backup file to merge venues into the catalog or perform a full restore.",
    ),
    @html.div(class="file-upload-row", [
      @html.input(
        id="backup-json-input",
        input_type=File,
        accept=".json,application/json",
        class="file-input",
        attrs=@html.Attrs::build()
          .aria_label("Choose Pubs backup JSON file")
          .disabled(bm.restoring || bm.exporting),
        on_change=emit.map(_ => BackupFileSelected),
      ),
    ]),
  ]
  match bm.file_payload {
    Some(payload) => {
      let snap = payload.snapshot
      let kb = (payload.byte_len + 1023) / 1024
      let preview_rows : Array[@html.Html] = [
        @html.div(class="sync-stat-row", [
          @html.span(class="sync-stat-lbl", "File"),
          @html.span(class="sync-mono", "\{payload.filename} (\{kb} KiB)"),
        ]),
        @html.div(class="sync-stat-row", [
          @html.span(class="sync-stat-lbl", "Exported"),
          @html.span("\{@domain.short_date(snap.exported_at)} by \{snap.exported_by}"),
        ]),
        @html.div(class="sync-stat-row", [
          @html.span(class="sync-stat-lbl", "Contents"),
          @html.span(
            "\{snap.places.length()} places · \{snap.tombstones.length()} tombstones",
          ),
        ]),
      ]
      if snap.sync_config is Some(sc) {
        preview_rows.push(
          @html.div(class="sync-stat-row", [
            @html.span(class="sync-stat-lbl", "Sync schedule"),
            @html.span(
              if sc.enabled {
                "Enabled (every \{sc.interval_secs / 60} min)"
              } else {
                "Paused"
              },
            ),
          ]),
        )
      }
      restore_children.push(@html.div(class="sync-status-box", preview_rows))
    }
    None => ()
  }
  restore_children.push(
    @html.div(class="form-group", [
      @html.span(class="form-label", "Restore Mode"),
      @html.div(class="backup-mode-row", [
        backup_mode_button(
          bm.restore_mode,
          Merge,
          "Merge (Keep existing)",
          bm.restoring || bm.exporting,
          emit,
        ),
        backup_mode_button(
          bm.restore_mode,
          ReplaceAll,
          "Replace All (Overwrite)",
          bm.restoring || bm.exporting,
          emit,
        ),
      ]),
      @html.p(
        class="meta-note",
        match bm.restore_mode {
          Merge =>
            "Upserts places and tombstones from the backup while preserving other venues currently in your catalog."
          ReplaceAll =>
            "Replaces the entire catalog, tombstones, and deleted archive with the exact contents of the backup file."
        },
      ),
    ]),
  )
  if bm.restore_mode == ReplaceAll {
    restore_children.push(
      @html.div(class="backup-danger-box", [
        @html.label(class="checkbox-label", [
          @html.input(
            id="backup-replace-confirm",
            input_type=Checkbox,
            checked=bm.replace_confirmed,
            attrs=@html.Attrs::build().disabled(bm.restoring || bm.exporting),
            on_change=emit.map(_ => SetReplaceConfirmed(!bm.replace_confirmed)),
          ),
          @html.span(
            "I understand Replace All will overwrite the current catalog with this backup.",
          ),
        ]),
      ]),
    )
  }
  let can_submit = bm.file_payload is Some(_) &&
    !bm.restoring &&
    !bm.exporting &&
    (bm.restore_mode == Merge || bm.replace_confirmed)
  let btn_cls = if bm.restore_mode == ReplaceAll {
    "action-btn danger"
  } else {
    "action-btn primary"
  }
  let btn_label = if bm.restoring {
    "Restoring Backup..."
  } else if bm.restore_mode == ReplaceAll {
    "Replace Entire Catalog"
  } else {
    "Merge Backup into Catalog"
  }
  restore_children.push(
    @html.div(class="form-footer", [
      @html.button(
        type_="button",
        class=btn_cls,
        disabled=!can_submit,
        on_click=emit(SubmitRestoreBackup),
        btn_label,
      ),
    ]),
  )
  body.push(@html.div(class="sync-section", restore_children))
  modal_shell(
    "Backup & Restore",
    "Export the full catalog to JSON or restore from a previous backup snapshot.",
    busy,
    body,
    emit,
  )
}

///|
fn view_users_modal(
  um : @state.UsersModalState,
  busy : Bool,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let body : Array[@html.Html] = []
  if um.error is Some(err) {
    body.push(
      @html.div(
        class="form-error",
        attrs=@html.Attrs::build().role("alert"),
        err,
      ),
    )
  }
  let any_busy = um.busy_email is Some(_)
  let form_disabled = um.loading || any_busy
  // Quick-ban form (supports pre-banning an email even before first sign-in)
  body.push(
    @html.form(
      class="sync-section user-ban-form",
      on_submit=emit(SubmitBanForm),
      [
        @html.h3(class="section-title", "Ban Email Address"),
        @html.div(class="form-row-2", [
          @html.div(class="form-group", [
            @html.label(for_="ban-email-input", class="form-label", "Email *"),
            @html.input(
              id="ban-email-input",
              input_type=Email,
              class="form-input",
              value=um.ban_email_input,
              placeholder="user@example.com",
              attrs=@html.Attrs::build().disabled(form_disabled),
              on_input=emit.map(v => UsersBanEmailChanged(v)),
            ),
          ]),
          @html.div(class="form-group", [
            @html.label(
              for_="ban-reason-input",
              class="form-label",
              "Reason (optional)",
            ),
            @html.input(
              id="ban-reason-input",
              input_type=Text,
              class="form-input",
              value=um.ban_reason_input,
              placeholder="Optional note",
              attrs=@html.Attrs::build().disabled(form_disabled),
              on_input=emit.map(v => UsersBanReasonChanged(v)),
            ),
          ]),
        ]),
        @html.div(class="form-footer", [
          @html.button(
            type_="submit",
            class="action-btn danger",
            disabled=form_disabled || um.ban_email_input.trim().is_empty(),
            "Ban Email",
          ),
        ]),
      ],
    ),
  )
  // Known users list
  if um.loading {
    body.push(@html.div(class="empty-state", "Loading known users..."))
  } else if um.users.is_empty() {
    body.push(
      @html.div(
        class="empty-state",
        "No users have signed in yet. Users are recorded automatically when they log in.",
      ),
    )
  } else {
    let rows : Array[@html.Html] = []
    for u in um.users {
      let is_busy = um.busy_email == Some(u.email)
      let display_name = match u.name {
        Some(n) if !n.trim().is_empty() => n
        _ => u.email
      }
      let badge_el : @html.Html = if u.is_admin {
        @html.span(class="badge badge-admin", "Admin")
      } else if u.banned {
        @html.span(class="badge badge-banned", "Banned")
      } else {
        @html.span(class="badge badge-reader", "Reader")
      }
      let login_lbl = if u.login_count == 1 {
        "1 login"
      } else {
        "\{u.login_count} logins"
      }
      let seen_str = if u.last_seen_at.is_empty() {
        "Never signed in"
      } else {
        "Last seen \{@domain.short_date(u.last_seen_at)}"
      }
      let meta_lines : Array[@html.Html] = [
        @html.div(class="user-row-top", [
          @html.span(class="tombstone-name", display_name),
          badge_el,
        ]),
        @html.div(class="user-email", u.email),
        @html.div(class="tombstone-meta", "\{login_lbl} · \{seen_str}"),
      ]
      if u.banned {
        match u.ban_reason {
          Some(r) if !r.trim().is_empty() =>
            meta_lines.push(
              @html.div(class="user-ban-note", "Reason: \{r}"),
            )
          _ => ()
        }
      }
      let action_el : @html.Html = if u.is_admin {
        @html.span(class="meta-note", "Protected")
      } else if u.banned {
        @html.button(
          type_="button",
          class="action-btn primary",
          disabled=any_busy,
          on_click=emit(SubmitUnbanUser(u.email)),
          if is_busy { "Unbanning..." } else { "Unban" },
        )
      } else {
        @html.button(
          type_="button",
          class="action-btn danger",
          disabled=any_busy,
          on_click=emit(SubmitBanUser(u.email)),
          if is_busy { "Banning..." } else { "Ban" },
        )
      }
      rows.push(
        @html.div(class="user-row", [
          @html.div(class="tombstone-info", meta_lines),
          @html.div(class="user-row-action", [action_el]),
        ]),
      )
    }
    body.push(
      @html.div(class="sync-section", [
        @html.h3(class="section-title", "Known Users (\{um.users.length()})"),
        @html.div(class="tombstone-list", rows),
      ]),
    )
  }
  modal_shell(
    "Users & Access Control",
    "All Google accounts that have signed in. Banned accounts are immediately denied access.",
    busy,
    body,
    emit,
  )
}

///|
/// Render whichever top-level editor modal is open (hidden temporarily during `PickCoord`).
pub fn view_active_modal(
  s : @state.AppState,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  if s.is_picking_coord() {
    return @html.nothing
  }
  let busy = s.is_modal_busy()
  match s.modal {
    NoModal => @html.nothing
    QuickAddModal(qa) => view_quick_add_modal(qa, busy, emit)
    SyncModal(sm) => view_sync_modal(sm, busy, emit)
    TombstonesModal(tm) => view_tombstones_modal(tm, busy, emit)
    BackupModal(bm) => view_backup_modal(bm, busy, emit)
    UsersModal(um) => view_users_modal(um, busy, emit)
  }
}
