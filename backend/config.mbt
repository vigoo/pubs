///|
/// Typed configuration for `AuthAgent`, provisioned in `golem.yaml` per environment.
/// Controls the browser login mode (`"pkce"`, `"cookie"`, or `"local_test"`),
/// PKCE endpoint paths, and the absolute public origin URL for post-login redirects.
#derive.config
pub(all) struct AuthConfig {
  public_origin : String
  auth_mode : String
  pkce_authorize_url : String
  pkce_token_url : String
}

///|
/// Typed configuration for `CatalogAgent`, provisioned in `golem.yaml` per environment.
/// Controls which authenticated Google OIDC email addresses are permitted to edit the catalog.
#derive.config
pub(all) struct CatalogConfig {
  allowed_editor_emails : Array[String]
}

///|
/// Typed configuration and secrets for the ephemeral `EnricherAgent`.
/// Secrets are managed via `golem secret create llmApiKey --type String`
/// and `golem secret create googlePlacesApiKey --type String`.
#derive.config
pub(all) struct EnricherConfig {
  /// LLM provider selector: `"gemini"` (default), `"openai"`, or `"anthropic"`.
  llm_provider : String
  /// Model identifier for the selected provider (e.g. `"gemini-2.5-flash"`).
  llm_model : String
  /// API key for the selected `llm_provider` (`llmApiKey` secret).
  llm_api_key : @config.Secret[String]
  /// Optional Google Places API (New) key (`googlePlacesApiKey` secret).
  google_places_api_key : @config.Secret[String]
}
