///|
/// Ephemeral browser-only HTTP agent handling OIDC login redirects so
/// browser-redirect endpoints never pollute MCP `tools/list`.
#derive.agent("ephemeral")
#derive.mount("/auth")
#derive.mount_auth(false)
pub struct AuthAgent {
  priv config : @config.Config[AuthConfig]
}

///|
fn AuthAgent::new(config : @config.Config[AuthConfig]) -> AuthAgent {
  AuthAgent::{ config, }
}

///|
/// Browser OIDC login entrypoint: triggers Golem's Google OAuth flow and
/// 307-redirects straight back to the configured absolute `public_origin`
/// once the session cookie is set.
#derive.endpoint(get="/login")
#derive.endpoint_auth(true)
pub fn AuthAgent::login(
  self : Self,
  principal : @common.Principal,
) -> @schema.UnstructuredText[@schema.AnyLanguage] {
  let _ = principal
  let raw = self.config.value.public_origin.trim().to_owned()
  let target = match safe_http_url(raw) {
    Some(valid) => valid
    None => "https://pubs.vigoo.dev/"
  }
  @schema.UnstructuredText::url(target)
}
