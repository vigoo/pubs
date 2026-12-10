///|
/// Abstract repository boundary for loading (and later mutating/enriching) places.
/// Swap `EmbeddedCatalogRepository` for a `GolemHttpRepository` when introducing
/// the Golem 1.6.4 backend without changing domain, state, or UI packages.
pub(open) trait CatalogRepository {
  fn capabilities(Self) -> @domain.RepoCapabilities
  fn load_catalog(
    Self,
    (Result[@domain.CatalogSnapshot, @domain.RepoError]) -> Unit,
  ) -> Unit
}

///|
/// Target-agnostic in-memory repository useful for native unit tests and Storybook-style previews.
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
pub impl CatalogRepository for InMemoryCatalogRepository with fn load_catalog(
  self : InMemoryCatalogRepository,
  on_done : (Result[@domain.CatalogSnapshot, @domain.RepoError]) -> Unit,
) -> Unit {
  on_done(Ok(@domain.CatalogSnapshot::from_places(self.places)))
}
