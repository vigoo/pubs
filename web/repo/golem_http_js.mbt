///|
extern "js" fn ffi_bearer_auth_token(url : String) -> String =
  #|(url) => {
  #|  try {
  #|    const sameOriginPath = typeof url === "string" && url.startsWith("/") && !url.startsWith("//") && !url.startsWith("/\\");
  #|    if (sameOriginPath) {
  #|      const tok = window.sessionStorage && window.sessionStorage.getItem("pubs_auth_token");
  #|      if (tok) return tok;
  #|    }
  #|  } catch (_) {}
  #|  return "";
  #|}

///|
extern "js" fn ffi_local_test_auth_header(url : String) -> String =
  #|(url) => {
  #|  try {
  #|    const host = (window.location && window.location.hostname || "").toLowerCase();
  #|    const sameOriginPath = typeof url === "string" && url.startsWith("/") && !url.startsWith("//") && !url.startsWith("/\\");
  #|    if (sameOriginPath && (host === "localhost" || host.endsWith(".localhost"))) {
  #|      const rawAuth = window.sessionStorage && window.sessionStorage.getItem("pubs_local_test_auth");
  #|      if (rawAuth) {
  #|        return rawAuth;
  #|      }
  #|    }
  #|  } catch (_) {}
  #|  return "";
  #|}

///|
extern "js" fn ffi_attach_promise_catch(
  p : @js_async.Promise[Unit],
  on_reject : (String) -> Unit,
) -> Unit =
  #|(p, onReject) => {
  #|  Promise.resolve(p).catch((err) => {
  #|    const msg = (err && err.message) ? String(err.message) : String(err || "Unexpected async error");
  #|    onReject(msg);
  #|  });
  #|}

///|
/// Browser `Transport` adapter over `@js_fetch.JsFetchTransport` adding:
/// - `Accept: application/json`
/// - `X-Requested-With: XMLHttpRequest` on state-changing requests (CSRF defense-in-depth)
/// - localhost-only same-origin `X-Test-Auth` read dynamically from `sessionStorage`
/// - mapping `redirect: "manual"` opaque (`0`) and HTTP redirect (`301`/`302`/`303`/`307`/`308`) responses to HTTP `401`
priv struct PubsBrowserTransport {
  inner : @js_fetch.JsFetchTransport
}

///|
fn PubsBrowserTransport::new(timeout_ms~ : Int32) -> PubsBrowserTransport {
  {
    inner: @js_fetch.JsFetchTransport::new(
      credentials="same-origin",
      redirect="manual",
      timeout_ms~,
    ),
  }
}

///|
impl @runtime.Transport for PubsBrowserTransport with fn send(self, req) {
  let meth = req.http_method().to_upper()
  if !req.headers().contains("Accept") {
    req.headers().set("Accept", "application/json")
  }
  if meth != "GET" && meth != "HEAD" && !req.headers().contains("X-Requested-With") {
    req.headers().set("X-Requested-With", "XMLHttpRequest")
  }
  let bearer_tok = ffi_bearer_auth_token(req.url())
  if !bearer_tok.is_empty() && !req.headers().contains("Authorization") {
    req.headers().set("Authorization", "Bearer " + bearer_tok)
  }
  let local_auth = ffi_local_test_auth_header(req.url())
  if !local_auth.is_empty() && !req.headers().contains("X-Test-Auth") {
    req.headers().set("X-Test-Auth", local_auth)
  }
  let resp = self.inner.send(req)
  let status = resp.status()
  if status == 0 ||
    status == 301 ||
    status == 302 ||
    status == 303 ||
    status == 307 ||
    status == 308 {
    return @runtime.Response::new(
      status=401,
      headers=resp.headers().copy(),
      body=b"",
    )
  }
  resp
}

///|
fn map_transport_error(err : @runtime.TransportError) -> @domain.RepoError {
  match err {
    @runtime.TransportError::Network(msg) => Network(msg)
    @runtime.TransportError::Timeout => Network("Request timed out")
    @runtime.TransportError::Cancelled => Network("Request cancelled")
    @runtime.TransportError::InvalidUrl(msg) => Network("Invalid URL: \{msg}")
    @runtime.TransportError::Protocol(msg) => Network("Protocol error: \{msg}")
  }
}

///|
fn map_api_error(err : @pubs_api.ApiError) -> @domain.RepoError {
  match err {
    @pubs_api.ApiError::Transport(te) => map_transport_error(te)
    @pubs_api.ApiError::Decode(message~, ..) =>
      Decode("Unexpected response schema: \{message}")
    @pubs_api.ApiError::InvalidParam(name~, message~) =>
      Validation("Invalid parameter '\{name}': \{message}")
    @pubs_api.ApiError::Api(status~, body~, ..) =>
      @domain.parse_api_error_response(status, body)
  }
}

///|
fn[T] spawn_api_call(
  f : async () -> Result[T, @domain.RepoError],
  on_done : (Result[T, @domain.RepoError]) -> Unit,
) -> Unit {
  let settled : Ref[Bool] = { val: false }
  let finish = fn(res : Result[T, @domain.RepoError]) {
    if !settled.val {
      settled.val = true
      on_done(res)
    }
  }
  let promise = @js_async.Promise::from_async(async fn() {
    let res = f()
    finish(res)
  })
  ffi_attach_promise_catch(promise, msg => finish(Err(Network(msg))))
}

///|
fn to_input_category(cat : @domain.PlaceCategory) -> @pubs_model.InputPlaceCategory {
  match cat {
    CraftBeer => @pubs_model.InputPlaceCategory::CraftBeer
    RockClub => @pubs_model.InputPlaceCategory::RockClub
    PubBar => @pubs_model.InputPlaceCategory::PubBar
    Other(_) => @pubs_model.InputPlaceCategory::Other
  }
}

///|
fn from_output_category(cat : @pubs_model.OutputPlaceCategory) -> @domain.PlaceCategory {
  match cat {
    @pubs_model.OutputPlaceCategory::CraftBeer => CraftBeer
    @pubs_model.OutputPlaceCategory::RockClub => RockClub
    @pubs_model.OutputPlaceCategory::PubBar => PubBar
    @pubs_model.OutputPlaceCategory::Other => Other("other")
  }
}

///|
fn to_input_status(status : @domain.PlaceStatus) -> @pubs_model.InputPlaceStatus {
  match status {
    Inbox => @pubs_model.InputPlaceStatus::Inbox
    Included => @pubs_model.InputPlaceStatus::Included
    Ignored => @pubs_model.InputPlaceStatus::Ignored
    Deleted => @pubs_model.InputPlaceStatus::Deleted
    Other(_) => @pubs_model.InputPlaceStatus::Inbox
  }
}

///|
fn from_output_status(status : @pubs_model.OutputPlaceStatus) -> @domain.PlaceStatus {
  match status {
    @pubs_model.OutputPlaceStatus::Inbox => Inbox
    @pubs_model.OutputPlaceStatus::Included => Included
    @pubs_model.OutputPlaceStatus::Ignored => Ignored
    @pubs_model.OutputPlaceStatus::Deleted => Deleted
  }
}

///|
fn from_output_source(source : @pubs_model.OutputPlaceSource) -> @domain.PlaceSource {
  match source {
    @pubs_model.OutputPlaceSource::Timeline => Timeline
    @pubs_model.OutputPlaceSource::Untappd => Untappd
    @pubs_model.OutputPlaceSource::Exposure => Exposure
    @pubs_model.OutputPlaceSource::Manual => Manual
    @pubs_model.OutputPlaceSource::Agent => Agent
  }
}

///|
fn to_input_geo(pt : @domain.GeoPoint) -> @pubs_model.InputGeoPoint {
  { lat: pt.lat, lng: pt.lng }
}

///|
fn from_output_geo(pt : @pubs_model.OutputGeoPoint) -> @domain.GeoPoint {
  { lat: pt.lat, lng: pt.lng }
}

///|
fn from_output_beer(b : @pubs_model.OutputBeerCheckin) -> @domain.BeerCheckin {
  {
    checkin_id: b.checkin_id,
    beer_name: b.beer_name,
    brewery_name: b.brewery_name,
    beer_type: b.beer_type,
    abv: b.abv,
    rating: b.rating,
    serving_type: b.serving_type,
    created_at: b.created_at,
    checkin_url: b.checkin_url,
    photo_url: b.photo_url,
  }
}

///|
fn from_output_exposure(
  m : @pubs_model.OutputExposureMention,
) -> @domain.ExposureMention {
  {
    id: m.id,
    name: m.name,
    named: m.named,
    category: from_output_category(m.category),
    city: m.city,
    country: m.country,
    story_slug: m.story_slug,
    story_title: m.story_title,
    story_url: m.story_url,
    published: m.published,
    website: m.website,
    excerpt: m.excerpt,
  }
}

///|
fn from_output_place(p : @pubs_model.OutputPlace) -> @domain.Place {
  {
    id: p.id,
    status: from_output_status(p.status),
    name: p.name,
    category: from_output_category(p.category),
    relevance_score: p.relevance_score,
    sources: p.sources.map(from_output_source),
    city: p.city,
    country: p.country,
    address: p.address,
    location: p.location.map(from_output_geo),
    google_place_id: p.google_place_id,
    google_maps_uri: p.google_maps_uri,
    google_primary_type: p.google_primary_type,
    google_types: p.google_types,
    business_status: p.business_status,
    website: p.website,
    visit_count: p.visit_count,
    first_seen: p.first_seen,
    last_seen: p.last_seen,
    total_duration_minutes: p.total_duration_minutes,
    untappd_checkin_count: p.untappd_checkin_count,
    untappd_unique_beers: p.untappd_unique_beers,
    untappd_avg_rating: p.untappd_avg_rating,
    untappd_beers: p.untappd_beers.map(from_output_beer),
    exposure_mentions: p.exposure_mentions.map(from_output_exposure),
    photos: p.photos,
    flags: p.flags,
    notes: p.notes,
    manually_edited: Some(p.manually_edited),
  }
}

///|
fn to_input_create_place(
  input : @domain.CreatePlaceInput,
) -> @pubs_model.InputCreatePlaceInput {
  {
    address: input.address,
    category: to_input_category(input.category),
    city: input.city,
    country: input.country,
    location: input.location.map(to_input_geo),
    name: input.name,
    notes: input.notes,
    website: input.website,
  }
}

///|
fn from_output_create_place(
  input : @pubs_model.OutputCreatePlaceInput,
) -> @domain.CreatePlaceInput {
  {
    name: input.name,
    category: from_output_category(input.category),
    city: input.city,
    country: input.country,
    address: input.address,
    location: input.location.map(from_output_geo),
    website: input.website,
    notes: input.notes,
  }
}

///|
fn to_input_string_patch(
  p : @domain.PatchField[String],
) -> @pubs_model.InputStringPatch {
  match p {
    Keep => @pubs_model.InputStringPatch::Keep
    Set(v) => @pubs_model.InputStringPatch::Set(v)
    Clear => @pubs_model.InputStringPatch::Clear
  }
}

///|
fn to_input_geo_patch(
  p : @domain.PatchField[@domain.GeoPoint],
) -> @pubs_model.InputGeoPointPatch {
  match p {
    Keep => @pubs_model.InputGeoPointPatch::Keep
    Set(v) => @pubs_model.InputGeoPointPatch::Set(to_input_geo(v))
    Clear => @pubs_model.InputGeoPointPatch::Clear
  }
}

///|
fn to_input_patch(patch : @domain.PlacePatch) -> @pubs_model.InputPlacePatch {
  {
    address: to_input_string_patch(patch.address),
    business_status: to_input_string_patch(patch.business_status),
    category: patch.category.map(to_input_category),
    city: to_input_string_patch(patch.city),
    country: to_input_string_patch(patch.country),
    flags: patch.flags,
    location: to_input_geo_patch(patch.location),
    name: patch.name,
    notes: to_input_string_patch(patch.notes),
    status: patch.status.map(to_input_status),
    website: to_input_string_patch(patch.website),
  }
}

///|
fn from_output_string_patch(
  p : @pubs_model.OutputStringPatch,
) -> @domain.PatchField[String] {
  match p {
    @pubs_model.OutputStringPatch::Keep => Keep
    @pubs_model.OutputStringPatch::Set(v) => Set(v)
    @pubs_model.OutputStringPatch::Clear => Clear
  }
}

///|
fn from_output_geo_patch(
  p : @pubs_model.OutputGeoPointPatch,
) -> @domain.PatchField[@domain.GeoPoint] {
  match p {
    @pubs_model.OutputGeoPointPatch::Keep => Keep
    @pubs_model.OutputGeoPointPatch::Set(v) => Set(from_output_geo(v))
    @pubs_model.OutputGeoPointPatch::Clear => Clear
  }
}

///|
fn from_output_patch(patch : @pubs_model.OutputPlacePatch) -> @domain.PlacePatch {
  {
    name: patch.name,
    category: patch.category.map(from_output_category),
    status: patch.status.map(from_output_status),
    city: from_output_string_patch(patch.city),
    country: from_output_string_patch(patch.country),
    address: from_output_string_patch(patch.address),
    location: from_output_geo_patch(patch.location),
    website: from_output_string_patch(patch.website),
    business_status: from_output_string_patch(patch.business_status),
    flags: patch.flags,
    notes: from_output_string_patch(patch.notes),
  }
}

///|
fn from_output_enrichment_proposal(
  p : @pubs_model.OutputEnrichmentProposal,
) -> Result[@domain.EnrichmentProposal, @domain.RepoError] {
  Ok({
    job_id: p.job_id,
    summary: p.summary,
    patch: from_output_patch(p.patch),
    google_place_id: p.google_place_id,
    google_maps_uri: p.google_maps_uri,
    google_primary_type: p.google_primary_type,
    google_types: p.google_types,
    has_changes: p.has_changes,
    sources_consulted: p.sources_consulted,
    warnings: p.warnings,
    generated_at: p.generated_at,
  })
}

///|
fn from_output_quick_add_draft(
  d : @pubs_model.OutputQuickAddDraft,
) -> @domain.QuickAddDraft {
  {
    input: from_output_create_place(d.input),
    google_place_id: d.google_place_id,
    google_maps_uri: d.google_maps_uri,
    google_primary_type: d.google_primary_type,
    google_types: d.google_types,
    business_status: d.business_status,
    summary: d.summary,
    sources_consulted: d.sources_consulted,
    warnings: d.warnings,
    confidence: d.confidence,
  }
}

///|
fn to_input_quick_add_draft(
  d : @domain.QuickAddDraft,
) -> @pubs_model.InputQuickAddDraft {
  {
    business_status: d.business_status,
    confidence: d.confidence,
    google_maps_uri: d.google_maps_uri,
    google_place_id: d.google_place_id,
    google_primary_type: d.google_primary_type,
    google_types: d.google_types,
    input: to_input_create_place(d.input),
    sources_consulted: d.sources_consulted,
    summary: d.summary,
    warnings: d.warnings,
  }
}

///|
fn from_output_tombstone(
  t : @pubs_model.OutputTombstoneEntry,
) -> @domain.TombstoneEntry {
  {
    pub_id: t.pub_id,
    name: t.name,
    city: t.city,
    country: t.country,
    deleted_at: t.deleted_at,
    deleted_by: t.deleted_by,
    previous_status: from_output_status(t.previous_status),
    identity_keys: t.identity_keys,
  }
}

///|
fn from_output_session(
  s : @pubs_model.OutputSessionInfo,
) -> @domain.SessionInfo {
  {
    authenticated: s.authenticated,
    email: s.email,
    name: s.name,
    picture: s.picture,
    can_edit: s.can_edit,
    banned: s.banned,
    ban_reason: s.ban_reason,
  }
}

///|
fn from_output_user_entry(
  u : @pubs_model.OutputUserListEntry,
) -> @domain.UserListEntry {
  {
    email: u.email,
    name: u.name,
    picture: u.picture,
    first_seen_at: u.first_seen_at,
    last_seen_at: u.last_seen_at,
    login_count: u.login_count,
    is_admin: u.is_admin,
    banned: u.banned,
    banned_at: u.banned_at,
    banned_by: u.banned_by,
    ban_reason: u.ban_reason,
  }
}

///|
fn from_output_import_report(
  r : @pubs_model.OutputImportReport,
) -> @domain.ImportReport {
  {
    imported: r.imported,
    updated: r.updated,
    merged_manually_edited: r.merged_manually_edited,
    skipped_tombstoned: r.skipped_tombstoned,
    skipped_invalid: r.skipped_invalid,
  }
}

///|
fn from_output_sync_status(
  s : @pubs_model.OutputSyncStatus,
) -> @domain.SyncStatus {
  {
    rss_configured: s.rss_configured,
    rss_url_masked: s.rss_url_masked,
    enabled: s.enabled,
    interval_secs: s.interval_secs,
    generation: s.generation,
    consecutive_failures: s.consecutive_failures,
    last_sync_at: s.last_sync_at,
    last_sync_status: s.last_sync_status,
    last_report: s.last_report.map(from_output_import_report),
  }
}

///|
/// Live HTTP repository speaking to the same-origin Golem 1.6 `CatalogAgent` API (`/api/*`)
/// via the OpenAPI-generated `PubsApiClient` + `JsFetchTransport`.
pub struct GolemHttpRepository {
  priv client : @pubs_api.PubsApiClient[PubsBrowserTransport]
  priv long_client : @pubs_api.PubsApiClient[PubsBrowserTransport]
}

///|
pub fn GolemHttpRepository::new(base_url~ : String = "") -> GolemHttpRepository {
  {
    client: @pubs_api.PubsApiClient::new(
      PubsBrowserTransport::new(timeout_ms=30_000),
      base_url~,
    ),
    long_client: @pubs_api.PubsApiClient::new(
      PubsBrowserTransport::new(timeout_ms=120_000),
      base_url~,
    ),
  }
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn capabilities(
  _self : GolemHttpRepository,
) -> @domain.RepoCapabilities {
  // Starts read-only until `load_session` confirms allowlisted editor identity.
  @domain.RepoCapabilities::read_only()
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn load_session(
  self : GolemHttpRepository,
  on_done : (Result[@domain.SessionInfo, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  spawn_api_call(
    async fn() {
      let info = client.catalog_agent_auth_me() catch {
        @pubs_api.ApiError::Api(status~, ..) if status == 401 || status == 403 =>
          return Ok(@domain.SessionInfo::anonymous())
        err => return Err(map_api_error(err))
      }
      Ok(from_output_session(info))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn load_catalog(
  self : GolemHttpRepository,
  on_done : (Result[@domain.CatalogSnapshot, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  spawn_api_call(
    async fn() {
      let raw_places = client.catalog_agent_get_catalog() catch {
        err => return Err(map_api_error(err))
      }
      Ok(@domain.CatalogSnapshot::from_places(raw_places.map(from_output_place)))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn create_place(
  self : GolemHttpRepository,
  input : @domain.CreatePlaceInput,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  let body : @pubs_model.CatalogAgentCreatePlaceBody = {
    input: to_input_create_place(input),
  }
  spawn_api_call(
    async fn() {
      let created = client.catalog_agent_create_place(body~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_place(created))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn update_place(
  self : GolemHttpRepository,
  id : String,
  patch : @domain.PlacePatch,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  let body : @pubs_model.CatalogAgentUpdatePlaceBody = {
    patch: to_input_patch(patch),
  }
  spawn_api_call(
    async fn() {
      let updated = client.catalog_agent_update_place(id~, body~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_place(updated))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn delete_place(
  self : GolemHttpRepository,
  id : String,
  on_done : (Result[@domain.TombstoneEntry, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  spawn_api_call(
    async fn() {
      let tomb = client.catalog_agent_delete_place(id~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_tombstone(tomb))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn restore_place(
  self : GolemHttpRepository,
  id : String,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  spawn_api_call(
    async fn() {
      let restored = client.catalog_agent_restore_place(id~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_place(restored))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn load_tombstones(
  self : GolemHttpRepository,
  on_done : (Result[Array[@domain.TombstoneEntry], @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  spawn_api_call(
    async fn() {
      let tombs = client.catalog_agent_list_tombstones() catch {
        err => return Err(map_api_error(err))
      }
      Ok(tombs.map(from_output_tombstone))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn enrich_place(
  self : GolemHttpRepository,
  id : String,
  on_done : (Result[@domain.EnrichmentProposal, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.long_client
  spawn_api_call(
    async fn() {
      let proposal = client.catalog_agent_enrich_place(id~) catch {
        err => return Err(map_api_error(err))
      }
      from_output_enrichment_proposal(proposal)
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn load_enrichment(
  self : GolemHttpRepository,
  id : String,
  on_done : (Result[@domain.EnrichmentProposal?, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  spawn_api_call(
    async fn() {
      let proposal = client.catalog_agent_get_pending_enrichment(id~) catch {
        @pubs_api.ApiError::Api(status=404, ..) => return Ok(None)
        @pubs_api.ApiError::Decode(status~, body~, ..) if status >= 200 &&
          status < 300 => {
          let trimmed = body.trim()
          if trimmed.is_empty() || trimmed == "null" {
            return Ok(None)
          }
          return Err(Decode("Unexpected response schema for pending enrichment"))
        }
        err => return Err(map_api_error(err))
      }
      match from_output_enrichment_proposal(proposal) {
        Ok(p) => Ok(Some(p))
        Err(e) => Err(e)
      }
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn apply_enrichment(
  self : GolemHttpRepository,
  id : String,
  selected_fields : Array[String]?,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  let body : @pubs_model.CatalogAgentApplyEnrichmentBody = {
    request: { selected_fields, },
  }
  spawn_api_call(
    async fn() {
      let place = client.catalog_agent_apply_enrichment(id~, body~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_place(place))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn discard_enrichment(
  self : GolemHttpRepository,
  id : String,
  on_done : (Result[Unit, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  spawn_api_call(
    async fn() {
      client.catalog_agent_discard_enrichment(id~) catch {
        @pubs_api.ApiError::Api(status~, ..) if status >= 200 && status < 300 =>
          return Ok(())
        err => return Err(map_api_error(err))
      }
      Ok(())
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn quick_add_preview(
  self : GolemHttpRepository,
  req : @domain.QuickAddRequest,
  on_done : (Result[@domain.QuickAddDraft, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.long_client
  let body : @pubs_model.CatalogAgentQuickAddPreviewBody = {
    request: {
      query: req.query,
      city_hint: req.city_hint,
      country_hint: req.country_hint,
    },
  }
  spawn_api_call(
    async fn() {
      let draft = client.catalog_agent_quick_add_preview(body~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_quick_add_draft(draft))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn quick_add_commit(
  self : GolemHttpRepository,
  draft : @domain.QuickAddDraft,
  on_done : (Result[@domain.Place, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  let body : @pubs_model.CatalogAgentQuickAddCommitBody = {
    draft: to_input_quick_add_draft(draft),
  }
  spawn_api_call(
    async fn() {
      let created = client.catalog_agent_quick_add_commit(body~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_place(created))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn load_sync_status(
  self : GolemHttpRepository,
  on_done : (Result[@domain.SyncStatus, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  spawn_api_call(
    async fn() {
      let status = client.catalog_agent_get_sync_status() catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_sync_status(status))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn sync_untappd_csv(
  self : GolemHttpRepository,
  csv_text : String,
  on_done : (Result[@domain.ImportReport, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.long_client
  let body : @pubs_model.CatalogAgentSyncUntappdCsvBody = {
    request: { csv_text, },
  }
  spawn_api_call(
    async fn() {
      let report = client.catalog_agent_sync_untappd_csv(body~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_import_report(report))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn sync_untappd_rss(
  self : GolemHttpRepository,
  rss_url : String?,
  on_done : (Result[@domain.ImportReport, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.long_client
  let body : @pubs_model.CatalogAgentSyncUntappdRssBody = {
    request: { rss_url, },
  }
  spawn_api_call(
    async fn() {
      let report = client.catalog_agent_sync_untappd_rss(body~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_import_report(report))
    },
    on_done,
  )
}

///|
///|
fn to_input_source(src : @domain.PlaceSource) -> @pubs_model.InputPlaceSource {
  match src {
    Timeline => @pubs_model.InputPlaceSource::Timeline
    Untappd => @pubs_model.InputPlaceSource::Untappd
    Exposure => @pubs_model.InputPlaceSource::Exposure
    Manual => @pubs_model.InputPlaceSource::Manual
    Agent => @pubs_model.InputPlaceSource::Agent
    Other(_) => @pubs_model.InputPlaceSource::Manual
  }
}

///|
fn to_input_beer(b : @domain.BeerCheckin) -> @pubs_model.InputBeerCheckin {
  {
    abv: b.abv,
    beer_name: b.beer_name,
    beer_type: b.beer_type,
    brewery_name: b.brewery_name,
    checkin_id: b.checkin_id,
    checkin_url: b.checkin_url,
    created_at: b.created_at,
    photo_url: b.photo_url,
    rating: b.rating,
    serving_type: b.serving_type,
  }
}

///|
fn to_input_exposure(
  m : @domain.ExposureMention,
) -> @pubs_model.InputExposureMention {
  {
    category: to_input_category(m.category),
    city: m.city,
    country: m.country,
    excerpt: m.excerpt,
    id: m.id,
    name: m.name,
    named: m.named,
    published: m.published,
    story_slug: m.story_slug,
    story_title: m.story_title,
    story_url: m.story_url,
    website: m.website,
  }
}

///|
fn to_input_place(p : @domain.Place) -> @pubs_model.InputPlace {
  {
    address: p.address,
    business_status: p.business_status,
    category: to_input_category(p.category),
    city: p.city,
    country: p.country,
    exposure_mentions: p.exposure_mentions.map(to_input_exposure),
    first_seen: p.first_seen,
    flags: p.flags,
    google_maps_uri: p.google_maps_uri,
    google_place_id: p.google_place_id,
    google_primary_type: p.google_primary_type,
    google_types: p.google_types,
    id: p.id,
    last_seen: p.last_seen,
    location: p.location.map(to_input_geo),
    manually_edited: p.manually_edited.unwrap_or(false),
    name: p.name,
    notes: p.notes,
    photos: p.photos,
    relevance_score: p.relevance_score,
    sources: p.sources.map(to_input_source),
    status: to_input_status(p.status),
    total_duration_minutes: p.total_duration_minutes,
    untappd_avg_rating: p.untappd_avg_rating,
    untappd_beers: p.untappd_beers.map(to_input_beer),
    untappd_checkin_count: p.untappd_checkin_count,
    untappd_unique_beers: p.untappd_unique_beers,
    visit_count: p.visit_count,
    website: p.website,
  }
}

///|
fn to_input_tombstone(
  t : @domain.TombstoneEntry,
) -> @pubs_model.InputTombstoneEntry {
  {
    city: t.city,
    country: t.country,
    deleted_at: t.deleted_at,
    deleted_by: t.deleted_by,
    identity_keys: t.identity_keys,
    name: t.name,
    previous_status: to_input_status(t.previous_status),
    pub_id: t.pub_id,
  }
}

///|
fn to_input_backup_sync_config(
  cfg : @domain.BackupSyncConfig,
) -> @pubs_model.InputBackupSyncConfig {
  {
    enabled: cfg.enabled,
    interval_secs: cfg.interval_secs,
    rss_url_masked: cfg.rss_url_masked,
  }
}

///|
fn to_input_backup_snapshot(
  snap : @domain.BackupSnapshot,
) -> @pubs_model.InputBackupSnapshot {
  {
    deleted_places: snap.deleted_places.map(to_input_place),
    exported_at: snap.exported_at,
    exported_by: snap.exported_by,
    format: snap.format,
    next_manual_seq: snap.next_manual_seq,
    places: snap.places.map(to_input_place),
    schema_version: snap.schema_version,
    sync_config: snap.sync_config.map(to_input_backup_sync_config),
    tombstones: snap.tombstones.map(to_input_tombstone),
  }
}

///|
fn to_input_restore_mode(
  mode : @domain.RestoreMode,
) -> @pubs_model.InputRestoreMode {
  match mode {
    ReplaceAll => @pubs_model.InputRestoreMode::ReplaceAll
    Merge => @pubs_model.InputRestoreMode::Merge
  }
}

///|
fn from_output_backup_sync_config(
  cfg : @pubs_model.OutputBackupSyncConfig,
) -> @domain.BackupSyncConfig {
  {
    enabled: cfg.enabled,
    interval_secs: cfg.interval_secs,
    rss_url_masked: cfg.rss_url_masked,
  }
}

///|
fn from_output_backup_snapshot(
  snap : @pubs_model.OutputBackupSnapshot,
) -> @domain.BackupSnapshot {
  {
    format: snap.format,
    schema_version: snap.schema_version,
    exported_at: snap.exported_at,
    exported_by: snap.exported_by,
    next_manual_seq: snap.next_manual_seq,
    places: snap.places.map(from_output_place),
    tombstones: snap.tombstones.map(from_output_tombstone),
    deleted_places: snap.deleted_places.map(from_output_place),
    sync_config: snap.sync_config.map(from_output_backup_sync_config),
  }
}

///|
fn from_output_restore_report(
  r : @pubs_model.OutputRestoreReport,
) -> @domain.RestoreReport {
  {
    places_restored: r.places_restored,
    places_removed: r.places_removed,
    tombstones_restored: r.tombstones_restored,
    sync_schedule_updated: r.sync_schedule_updated,
    background_hydration_queued: r.background_hydration_queued,
    warnings: r.warnings,
  }
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn configure_sync_schedule(
  self : GolemHttpRepository,
  req : @domain.SyncScheduleRequest,
  on_done : (Result[@domain.SyncStatus, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  let body : @pubs_model.CatalogAgentConfigureSyncScheduleBody = {
    request: {
      enabled: req.enabled,
      interval_secs: req.interval_secs,
      rss_url: req.rss_url,
    },
  }
  spawn_api_call(
    async fn() {
      let status = client.catalog_agent_configure_sync_schedule(body~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_sync_status(status))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn export_backup(
  self : GolemHttpRepository,
  on_done : (Result[(@domain.BackupSnapshot, String), @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.long_client
  spawn_api_call(
    async fn() {
      let snap = client.catalog_agent_export_backup() catch {
        err => return Err(map_api_error(err))
      }
      let raw_json = snap.to_json().stringify()
      Ok((from_output_backup_snapshot(snap), raw_json))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn restore_backup(
  self : GolemHttpRepository,
  backup : @domain.BackupSnapshot,
  mode : @domain.RestoreMode,
  on_done : (Result[@domain.RestoreReport, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.long_client
  let body : @pubs_model.CatalogAgentRestoreBackupBody = {
    request: {
      backup: to_input_backup_snapshot(backup),
      mode: to_input_restore_mode(mode),
    },
  }
  spawn_api_call(
    async fn() {
      let report = client.catalog_agent_restore_backup(body~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_restore_report(report))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn list_users(
  self : GolemHttpRepository,
  on_done : (Result[Array[@domain.UserListEntry], @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  spawn_api_call(
    async fn() {
      let list = client.catalog_agent_list_users() catch {
        err => return Err(map_api_error(err))
      }
      Ok(list.map(from_output_user_entry))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn ban_user(
  self : GolemHttpRepository,
  email : String,
  reason : String?,
  on_done : (Result[@domain.UserListEntry, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  let body : @pubs_model.CatalogAgentBanUserBody = {
    request: { email, reason },
  }
  spawn_api_call(
    async fn() {
      let entry = client.catalog_agent_ban_user(body~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_user_entry(entry))
    },
    on_done,
  )
}

///|
pub impl CatalogRepository for GolemHttpRepository with fn unban_user(
  self : GolemHttpRepository,
  email : String,
  on_done : (Result[@domain.UserListEntry, @domain.RepoError]) -> Unit,
) -> Unit {
  let client = self.client
  let body : @pubs_model.CatalogAgentUnbanUserBody = { request: { email, } }
  spawn_api_call(
    async fn() {
      let entry = client.catalog_agent_unban_user(body~) catch {
        err => return Err(map_api_error(err))
      }
      Ok(from_output_user_entry(entry))
    },
    on_done,
  )
}
