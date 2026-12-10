///|
extern "js" fn ffi_take_embedded_catalog_json() -> String =
  #|() => {
  #|  const data = window.__PUBS_CATALOG__;
  #|  if (!data) return "[]";
  #|  const str = typeof data === "string" ? data : JSON.stringify(data);
  #|  // Release global reference so the 1MB+ raw payload is not retained twice in memory.
  #|  try { delete window.__PUBS_CATALOG__; } catch (_) { window.__PUBS_CATALOG__ = undefined; }
  #|  return str;
  #|}

///|
/// Static JS repository reading the embedded `window.__PUBS_CATALOG__` payload once
/// and caching the decoded snapshot so `RetryLoadCatalog` remains idempotent.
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
