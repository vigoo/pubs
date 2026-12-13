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
/// Public auth metadata endpoint so the SPA knows whether to initiate OAuth2 PKCE
/// (with real Sign-out), gateway cookie login, or local `X-Test-Auth`.
#derive.endpoint(get="/config")
#derive.endpoint_auth(false)
pub fn AuthAgent::config_info(self : Self) -> AuthClientConfig {
  let mode = self.config.value.auth_mode.trim().to_owned().to_lower()
  let effective_mode = if mode.is_empty() { "cookie" } else { mode }
  let auth_url_raw = self.config.value.pkce_authorize_url.trim().to_owned()
  let tok_url_raw = self.config.value.pkce_token_url.trim().to_owned()
  {
    auth_mode: effective_mode,
    authorize_url: if auth_url_raw.is_empty() { None } else { Some(auth_url_raw) },
    token_url: if tok_url_raw.is_empty() { None } else { Some(tok_url_raw) },
  }
}

///|
/// Browser OIDC login entrypoint (cookie fallback): triggers Golem's Google OAuth flow
/// and 307-redirects straight back to the configured absolute `public_origin`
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
