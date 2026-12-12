///|
/// Ephemeral browser-only HTTP agent handling OIDC login redirects so
/// browser-redirect endpoints never pollute MCP `tools/list`.
#derive.agent("ephemeral")
#derive.mount("/auth")
#derive.mount_auth(false)
pub struct AuthAgent {}

///|
fn AuthAgent::new() -> AuthAgent {
  AuthAgent::{ }
}

///|
/// Browser OIDC login entrypoint: triggers Golem's Google OAuth flow and
/// 307-redirects straight back to `/` once the session cookie is set.
#derive.endpoint(get="/login")
#derive.endpoint_auth(true)
pub fn AuthAgent::login(
  self : Self,
  principal : @common.Principal,
) -> @schema.UnstructuredText[@schema.AnyLanguage] {
  let _ = self
  let _ = principal
  @schema.UnstructuredText::url("/")
}
