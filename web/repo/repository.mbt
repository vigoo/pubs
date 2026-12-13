///|
/// Abstract repository boundary for loading, mutating, enriching, and syncing places.
pub(open) trait CatalogRepository {
  fn capabilities(Self) -> @domain.RepoCapabilities
  fn load_session(
    Self,
    (Result[@domain.SessionInfo, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn load_catalog(
    Self,
    (Result[@domain.CatalogSnapshot, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn create_place(
    Self,
    @domain.CreatePlaceInput,
    (Result[@domain.Place, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn update_place(
    Self,
    String,
    @domain.PlacePatch,
    (Result[@domain.Place, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn delete_place(
    Self,
    String,
    (Result[@domain.TombstoneEntry, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn restore_place(
    Self,
    String,
    (Result[@domain.Place, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn load_tombstones(
    Self,
    (Result[Array[@domain.TombstoneEntry], @domain.RepoError]) -> Unit,
  ) -> Unit
  fn enrich_place(
    Self,
    String,
    (Result[@domain.EnrichmentProposal, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn load_enrichment(
    Self,
    String,
    (Result[@domain.EnrichmentProposal?, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn apply_enrichment(
    Self,
    String,
    Array[String]?,
    (Result[@domain.Place, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn discard_enrichment(
    Self,
    String,
    (Result[Unit, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn quick_add_preview(
    Self,
    @domain.QuickAddRequest,
    (Result[@domain.QuickAddDraft, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn quick_add_commit(
    Self,
    @domain.QuickAddDraft,
    (Result[@domain.Place, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn load_sync_status(
    Self,
    (Result[@domain.SyncStatus, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn sync_untappd_csv(
    Self,
    String,
    (Result[@domain.ImportReport, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn sync_untappd_rss(
    Self,
    String?,
    (Result[@domain.ImportReport, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn configure_sync_schedule(
    Self,
    @domain.SyncScheduleRequest,
    (Result[@domain.SyncStatus, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn export_backup(
    Self,
    (Result[(@domain.BackupSnapshot, String), @domain.RepoError]) -> Unit,
  ) -> Unit
  fn restore_backup(
    Self,
    @domain.BackupSnapshot,
    @domain.RestoreMode,
    (Result[@domain.RestoreReport, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn list_users(
    Self,
    (Result[Array[@domain.UserListEntry], @domain.RepoError]) -> Unit,
  ) -> Unit
  fn ban_user(
    Self,
    String,
    String?,
    (Result[@domain.UserListEntry, @domain.RepoError]) -> Unit,
  ) -> Unit
  fn unban_user(
    Self,
    String,
    (Result[@domain.UserListEntry, @domain.RepoError]) -> Unit,
  ) -> Unit
}

///|
/// Target-agnostic in-memory repository useful for native unit tests.
pub struct InMemoryCatalogRepository {
  priv caps : @domain.RepoCapabilities
  priv places : Array[@domain.Place]
}

///|
pub fn InMemoryCatalogRepository::new(
  places : Array[@domain.Place],
  capabilities~ : @domain.RepoCapabilities = @domain.RepoCapabilities::read_only(),
) -> InMemoryCatalogRepository {
  { caps: capabilities, places, }
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn capabilities(
  self : InMemoryCatalogRepository,
) -> @domain.RepoCapabilities {
  self.caps
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn load_session(
  _self : InMemoryCatalogRepository,
  on_done : (Result[@domain.SessionInfo, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Ok(@domain.SessionInfo::anonymous()))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn load_catalog(
  self : InMemoryCatalogRepository,
  on_done : (Result[@domain.CatalogSnapshot, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Ok(@domain.CatalogSnapshot::from_places(self.places)))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn create_place(
  _self : InMemoryCatalogRepository,
  _input : @domain.CreatePlaceInput,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn update_place(
  _self : InMemoryCatalogRepository,
  _id : String,
  _patch : @domain.PlacePatch,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn delete_place(
  _self : InMemoryCatalogRepository,
  _id : String,
  on_done : (Result[@domain.TombstoneEntry, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn restore_place(
  _self : InMemoryCatalogRepository,
  _id : String,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn load_tombstones(
  _self : InMemoryCatalogRepository,
  on_done : (Result[Array[@domain.TombstoneEntry], @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn enrich_place(
  _self : InMemoryCatalogRepository,
  _id : String,
  on_done : (Result[@domain.EnrichmentProposal, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn load_enrichment(
  _self : InMemoryCatalogRepository,
  _id : String,
  on_done : (Result[@domain.EnrichmentProposal?, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Ok(None))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn apply_enrichment(
  _self : InMemoryCatalogRepository,
  _id : String,
  _selected_fields : Array[String]?,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn discard_enrichment(
  _self : InMemoryCatalogRepository,
  _id : String,
  on_done : (Result[Unit, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn quick_add_preview(
  _self : InMemoryCatalogRepository,
  _req : @domain.QuickAddRequest,
  on_done : (Result[@domain.QuickAddDraft, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn quick_add_commit(
  _self : InMemoryCatalogRepository,
  _draft : @domain.QuickAddDraft,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn load_sync_status(
  _self : InMemoryCatalogRepository,
  on_done : (Result[@domain.SyncStatus, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn sync_untappd_csv(
  _self : InMemoryCatalogRepository,
  _csv : String,
  on_done : (Result[@domain.ImportReport, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn sync_untappd_rss(
  _self : InMemoryCatalogRepository,
  _rss_url : String?,
  on_done : (Result[@domain.ImportReport, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn configure_sync_schedule(
  _self : InMemoryCatalogRepository,
  _req : @domain.SyncScheduleRequest,
  on_done : (Result[@domain.SyncStatus, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn export_backup(
  _self : InMemoryCatalogRepository,
  on_done : (Result[(@domain.BackupSnapshot, String), @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn restore_backup(
  _self : InMemoryCatalogRepository,
  _backup : @domain.BackupSnapshot,
  _mode : @domain.RestoreMode,
  on_done : (Result[@domain.RestoreReport, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn list_users(
  _self : InMemoryCatalogRepository,
  on_done : (Result[Array[@domain.UserListEntry], @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn ban_user(
  _self : InMemoryCatalogRepository,
  _email : String,
  _reason : String?,
  on_done : (Result[@domain.UserListEntry, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}

///|
pub impl CatalogRepository for InMemoryCatalogRepository with fn unban_user(
  _self : InMemoryCatalogRepository,
  _email : String,
  on_done : (Result[@domain.UserListEntry, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Err(Unauthorized))
}
