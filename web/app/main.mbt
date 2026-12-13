///|
priv suberror SubTagger {
  EscapeTagger(@cmd.Emit[@state.Msg])
  MapLifecycleTagger
}

///|
/// Subscription firing `EscapePressed` outside the sidebar search box and IME composition.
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
      LoadSession(req_id) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.load_session(res => {
                match res {
                  Ok(session) => sched.add(emit(SessionLoaded(req_id, session)))
                  Err(err) => sched.add(emit(SessionLoadFailed(req_id, err)))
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
      DestroyMap =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @map_port.destroy_map(),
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
      SetPickedCoord(lng, lat) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @map_port.set_picked_coord(lng, lat),
            kind=@cmd.after_render,
          ),
        )
      ClearPickedCoord =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @map_port.clear_picked_coord(),
            kind=@cmd.after_render,
          ),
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
      FocusModalDialog =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @dom_port.focus_modal_dialog(),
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
      NavigateSameOrigin(path) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @dom_port.navigate_same_origin(path),
            kind=@cmd.immediately,
          ),
        )
      CompletePkceCallback =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              @dom_port.complete_pkce_callback((ok, err_msg) => {
                sched.add(emit(PkceCallbackDone(ok, err_msg)))
              })
            },
            kind=@cmd.immediately,
          ),
        )
      StartAuthLogin =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              @dom_port.start_auth_login((mode, err_msg) => {
                sched.add(emit(AuthLoginResult(mode, err_msg)))
              })
            },
            kind=@cmd.immediately,
          ),
        )
      ClearAuthSession =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @dom_port.clear_auth_session(),
            kind=@cmd.immediately,
          ),
        )
      SetLocalTestAuthUser(email, name) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @dom_port.set_local_test_auth_user(email, name),
            kind=@cmd.immediately,
          ),
        )
      ReadCsvFile(seq, el_id) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              @dom_port.read_file_input(
                el_id,
                (name, text) =>
                  sched.add(emit(SyncCsvFileRead(seq, name, text))),
                err => sched.add(emit(SyncCsvFileError(seq, err))),
              )
            },
            kind=@cmd.after_render,
          ),
        )
      ReadBackupJsonFile(seq, read_seq, el_id) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              @dom_port.read_json_file_input(
                el_id,
                (name, text) =>
                  sched.add(emit(BackupFileRead(seq, read_seq, name, text))),
                err => sched.add(emit(BackupFileError(seq, read_seq, err))),
              )
            },
            kind=@cmd.after_render,
          ),
        )
      DownloadJsonFile(filename, content) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @dom_port.download_json_file(filename, content),
            kind=@cmd.immediately,
          ),
        )
      ClearFileInput(el_id) =>
        cmds.push(
          @cmd.custom_cmd(
            _ => @dom_port.clear_file_input(el_id),
            kind=@cmd.after_render,
          ),
        )
      CreatePlace(seq, input) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.create_place(input, res => {
                match res {
                  Ok(p) => sched.add(emit(PlaceCreated(seq, p)))
                  Err(err) => sched.add(emit(PlaceCreateFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      UpdatePlace(id, req_id, patch) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.update_place(id, patch, res => {
                match res {
                  Ok(p) => sched.add(emit(PlaceUpdated(req_id, p)))
                  Err(err) =>
                    sched.add(emit(PlaceUpdateFailed(id, req_id, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      DeletePlace(id, req_id) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.delete_place(id, res => {
                match res {
                  Ok(ts) => sched.add(emit(PlaceDeleted(req_id, ts)))
                  Err(err) =>
                    sched.add(emit(PlaceDeleteFailed(id, req_id, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      RestorePlace(seq, id) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.restore_place(id, res => {
                match res {
                  Ok(p) => sched.add(emit(PlaceRestored(seq, p)))
                  Err(err) => sched.add(emit(PlaceRestoreFailed(seq, id, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      LoadTombstones(seq) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.load_tombstones(res => {
                match res {
                  Ok(list) => sched.add(emit(TombstonesLoaded(seq, list)))
                  Err(err) => sched.add(emit(TombstonesLoadFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      LoadPendingEnrichment(id, req_id) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.load_enrichment(id, res => {
                match res {
                  Ok(prop_opt) =>
                    sched.add(emit(EnrichmentLoaded(id, req_id, prop_opt)))
                  Err(err) =>
                    sched.add(emit(EnrichmentLoadFailed(id, req_id, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      EnrichPlace(id, req_id) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.enrich_place(id, res => {
                match res {
                  Ok(prop) =>
                    sched.add(emit(EnrichmentGenerated(id, req_id, prop)))
                  Err(err) => sched.add(emit(EnrichmentFailed(id, req_id, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      ApplyEnrichment(id, req_id, selected_fields) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.apply_enrichment(id, selected_fields, res => {
                match res {
                  Ok(p) => sched.add(emit(EnrichmentApplied(req_id, p)))
                  Err(err) =>
                    sched.add(emit(EnrichmentApplyFailed(id, req_id, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      DiscardEnrichment(id, req_id) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.discard_enrichment(id, res => {
                match res {
                  Ok(_) => sched.add(emit(EnrichmentDiscarded(id, req_id)))
                  Err(err) =>
                    sched.add(emit(EnrichmentDiscardFailed(id, req_id, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      QuickAddPreview(seq, req) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.quick_add_preview(req, res => {
                match res {
                  Ok(draft) => sched.add(emit(QuickAddPreviewReady(seq, draft)))
                  Err(err) => sched.add(emit(QuickAddPreviewFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      QuickAddCommit(seq, draft) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.quick_add_commit(draft, res => {
                match res {
                  Ok(p) => sched.add(emit(PlaceCreated(seq, p)))
                  Err(err) => sched.add(emit(PlaceCreateFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      LoadSyncStatus(seq) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.load_sync_status(res => {
                match res {
                  Ok(st) => sched.add(emit(SyncStatusLoaded(seq, st)))
                  Err(err) => sched.add(emit(SyncStatusLoadFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      SyncUntappdCsv(seq, csv_text) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.sync_untappd_csv(csv_text, res => {
                match res {
                  Ok(rep) => sched.add(emit(SyncCsvCompleted(seq, rep)))
                  Err(err) => sched.add(emit(SyncCsvFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      SyncUntappdRss(seq, rss_url) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.sync_untappd_rss(rss_url, res => {
                match res {
                  Ok(rep) => sched.add(emit(SyncRssCompleted(seq, rep)))
                  Err(err) => sched.add(emit(SyncRssFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      ConfigureSyncSchedule(seq, req) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.configure_sync_schedule(req, res => {
                match res {
                  Ok(st) => sched.add(emit(SyncScheduleSaved(seq, st)))
                  Err(err) => sched.add(emit(SyncScheduleFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      ExportBackup(seq) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.export_backup(res => {
                match res {
                  Ok((snap, raw_json)) =>
                    sched.add(emit(BackupExported(seq, snap, raw_json)))
                  Err(err) => sched.add(emit(BackupExportFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      RestoreBackup(seq, backup, mode) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.restore_backup(backup, mode, res => {
                match res {
                  Ok(report) => sched.add(emit(BackupRestored(seq, report)))
                  Err(err) => sched.add(emit(BackupRestoreFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      LoadUsers(seq) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.list_users(res => {
                match res {
                  Ok(users) => sched.add(emit(UsersLoaded(seq, users)))
                  Err(err) => sched.add(emit(UsersLoadFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      BanUser(seq, email, reason) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.ban_user(email, reason, res => {
                match res {
                  Ok(entry) => sched.add(emit(UserBanUpdated(seq, entry)))
                  Err(err) => sched.add(emit(UserBanFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
      UnbanUser(seq, email) =>
        cmds.push(
          @cmd.custom_cmd(
            sched => {
              repository.unban_user(email, res => {
                match res {
                  Ok(entry) => sched.add(emit(UserBanUpdated(seq, entry)))
                  Err(err) => sched.add(emit(UserBanFailed(seq, err)))
                }
              })
            },
            kind=@cmd.immediately,
          ),
        )
    }
  }
  @cmd.batch(cmds)
}

///|
fn app() -> @rabbita.Val[@html.Html] {
  let repository : &@repo.CatalogRepository = @repo.GolemHttpRepository::new()
  let caps = repository.capabilities()
  let local_dev = @dom_port.is_localhost()
  let (state_val, emit) = @rabbita.create_state_with_init(
    init=emit => {
      let (st, effs) = @state.init_state(
        capabilities=caps,
        is_localhost=local_dev,
      )
      (st, run_effects(repository, effs, emit))
    },
    update=(st, msg, emit) => {
      let (next, effs) = @state.update(st, msg)
      (next, run_effects(repository, effs, emit))
    },
    subscriptions=(st, emit) => {
      let need_escape = st.detail != Closed ||
        st.modal != NoModal ||
        st.is_picking_coord()
      if need_escape {
        @sub.batch([map_cleanup_sub(), escape_key_sub(emit)])
      } else {
        map_cleanup_sub()
      }
    },
  )
  state_val.view(st => {
    if !st.session_checked || !st.session.authenticated || st.session.banned {
      @html.div(class="shell", [
        @ui.view_auth_gate(st, emit),
        @ui.view_toast(st.toast, emit),
      ])
    } else {
      @html.div(class="shell", [
        @ui.view_sidebar(st, emit),
        @ui.view_map_banner(st.map_error, emit),
        @ui.view_pick_coord_banner(st.is_picking_coord(), emit),
        if st.is_picking_coord() {
          @html.nothing
        } else {
          @ui.view_toast(st.toast, emit)
        },
        @ui.view_detail_panel(st, emit),
        @ui.view_active_modal(st, emit),
      ])
    }
  })
}

///|
fn main {
  @rabbita.new(app).mount("app")
}
