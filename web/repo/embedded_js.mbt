///|
extern "js" fn ffi_take_embedded_catalog_json() -> String =
  #|() => {
  #|  const data = window.__PUBS_CATALOG__;
  #|  if (!data) return "[]";
  #|  const str = typeof data === "string" ? data : JSON.stringify(data);
  #|  try { delete window.__PUBS_CATALOG__; } catch (_) { window.__PUBS_CATALOG__ = undefined; }
  #|  return str;
  #|}

///|
/// Static JS repository reading the embedded `window.__PUBS_CATALOG__` payload once.
pub struct EmbeddedCatalogRepository {
  priv mut cached : @domain.CatalogSnapshot?
}

///|
pub fn EmbeddedCatalogRepository::new() -> EmbeddedCatalogRepository {
  { cached: None, }
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn capabilities(
  _self : EmbeddedCatalogRepository,
) -> @domain.RepoCapabilities {
  @domain.RepoCapabilities::read_only()
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn load_session(
  _self : EmbeddedCatalogRepository,
  on_done : (Result[@domain.SessionInfo, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Ok(@domain.SessionInfo::anonymous()))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn load_catalog(
  self : EmbeddedCatalogRepository,
  on_done : (Result[@domain.CatalogSnapshot, @domain.RepoError]) -> Unit,
) -> Unit {
  match self.cached {
    Some(snap) => on_done(Ok(snap))
    None => {
      let raw = ffi_take_embedded_catalog_json()
      let res = @domain.decode_catalog_json(raw)
      if res is Ok(snap) {
        self.cached = Some(snap)
      }
      on_done(res)
    }
  }
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn create_place(
  _self : EmbeddedCatalogRepository,
  _input : @domain.CreatePlaceInput,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn update_place(
  _self : EmbeddedCatalogRepository,
  _id : String,
  _patch : @domain.PlacePatch,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn delete_place(
  _self : EmbeddedCatalogRepository,
  _id : String,
  on_done : (Result[@domain.TombstoneEntry, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn restore_place(
  _self : EmbeddedCatalogRepository,
  _id : String,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn load_tombstones(
  _self : EmbeddedCatalogRepository,
  on_done : (Result[Array[@domain.TombstoneEntry], @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn enrich_place(
  _self : EmbeddedCatalogRepository,
  _id : String,
  on_done : (Result[@domain.EnrichmentProposal, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn load_enrichment(
  _self : EmbeddedCatalogRepository,
  _id : String,
  on_done : (Result[@domain.EnrichmentProposal?, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Ok(None))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn apply_enrichment(
  _self : EmbeddedCatalogRepository,
  _id : String,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn discard_enrichment(
  _self : EmbeddedCatalogRepository,
  _id : String,
  on_done : (Result[Unit, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn quick_add_preview(
  _self : EmbeddedCatalogRepository,
  _req : @domain.QuickAddRequest,
  on_done : (Result[@domain.QuickAddDraft, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn quick_add_commit(
  _self : EmbeddedCatalogRepository,
  _draft : @domain.QuickAddDraft,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn load_sync_status(
  _self : EmbeddedCatalogRepository,
  on_done : (Result[@domain.SyncStatus, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn sync_untappd_csv(
  _self : EmbeddedCatalogRepository,
  _csv : String,
  on_done : (Result[@domain.ImportReport, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn sync_untappd_rss(
  _self : EmbeddedCatalogRepository,
  _rss_url : String?,
  on_done : (Result[@domain.ImportReport, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn configure_sync_schedule(
  _self : EmbeddedCatalogRepository,
  _req : @domain.SyncScheduleRequest,
  on_done : (Result[@domain.SyncStatus, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn export_backup(
  _self : EmbeddedCatalogRepository,
  on_done : (Result[(@domain.BackupSnapshot, String), @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for EmbeddedCatalogRepository with fn restore_backup(
  _self : EmbeddedCatalogRepository,
  _backup : @domain.BackupSnapshot,
  _mode : @domain.RestoreMode,
  on_done : (Result[@domain.RestoreReport, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}
