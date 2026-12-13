///|
/// Check whether an email matches any entry in the configured allowlist (case-insensitive).
pub fn is_email_allowlisted(
  email : String,
  allowed_emails : Array[String],
) -> Bool {
  @domain.is_email_allowlisted(email, allowed_emails)
}

///|
/// Verify the calling agent lives in the SAME component as this agent (preventing
/// cross-component agent-name spoofing) and matches an expected agent type prefix.
fn is_same_component_agent(
  ap : @common.AgentPrincipal,
  expected_prefix : String,
) -> Bool {
  let self_meta = @api.get_self_metadata()
  ap.agent_id.component_id == self_meta.agent_id.component_id &&
  ap.agent_id.agent_id.has_prefix(expected_prefix)
}

///|
fn is_trusted_orchestrator_agent(ap : @common.AgentPrincipal) -> Bool {
  is_same_component_agent(ap, "CatalogAgent(") ||
  is_same_component_agent(ap, "SyncAgent(")
}

///|
fn is_trusted_catalog_writer_agent(ap : @common.AgentPrincipal) -> Bool {
  is_same_component_agent(ap, "SyncAgent(")
}

///|
/// Convert a host-injected `@common.Principal` into a `SessionInfo` DTO for the frontend.
pub fn session_from_principal(
  principal : @common.Principal,
  allowed_emails : Array[String],
) -> SessionInfo {
  match principal {
    Oidc(oidc) => {
      let verified = oidc.email_verified is Some(true)
      let can_edit = match oidc.email {
        Some(em) if verified => is_email_allowlisted(em, allowed_emails)
        _ => false
      }
      {
        authenticated: true,
        email: oidc.email,
        name: oidc.name,
        picture: oidc.picture,
        can_edit,
        banned: false,
        ban_reason: None,
      }
    }
    GolemUser(_) =>
      {
        authenticated: true,
        email: None,
        name: Some("Golem Admin"),
        picture: None,
        can_edit: true,
        banned: false,
        ban_reason: None,
      }
    Agent(ap) =>
      {
        authenticated: true,
        email: None,
        name: Some(ap.agent_id.agent_id),
        picture: None,
        can_edit: false,
        banned: false,
        ban_reason: None,
      }
    Anonymous =>
      {
        authenticated: false,
        email: None,
        name: None,
        picture: None,
        can_edit: false,
        banned: false,
        ban_reason: None,
      }
  }
}

///|
/// Enforce editor authorization for mutating endpoints on `CatalogAgent`,
/// returning an auditable actor label on success.
pub fn require_editor(
  principal : @common.Principal,
  allowed_emails : Array[String],
) -> Result[String, ApiError] {
  match principal {
    Oidc(oidc) => {
      if !(oidc.email_verified is Some(true)) {
        return Err(Forbidden("Verified email address is required for editing"))
      }
      match oidc.email {
        Some(em) if is_email_allowlisted(em, allowed_emails) =>
          Ok(em.trim().to_owned())
        Some(em) =>
          Err(Forbidden("Account '\{em}' is not authorized to edit this catalog"))
        None =>
          Err(Forbidden("OIDC token did not include an email claim"))
      }
    }
    GolemUser(u) =>
      Ok("golem-admin:\{u.account_id.uuid.high_bits}:\{u.account_id.uuid.low_bits}")
    Agent(ap) =>
      Err(
        Forbidden(
          "Agent '\{ap.agent_id.agent_id}' is not authorized to perform interactive editor mutations",
        ),
      )
    Anonymous => Err(Forbidden("Sign in with an authorized Google account to edit"))
  }
}

///|
/// Least-privilege guard for `CatalogAgent::import_scheduled_untappd_places`:
/// permits ONLY same-component `SyncAgent` (or Golem admin), rejecting OIDC editors and anonymous callers.
pub fn require_sync_agent(
  principal : @common.Principal,
) -> Result[String, ApiError] {
  match principal {
    Agent(ap) if is_trusted_catalog_writer_agent(ap) =>
      Ok("agent:\{ap.agent_id.agent_id}")
    GolemUser(u) =>
      Ok("golem-admin:\{u.account_id.uuid.high_bits}:\{u.account_id.uuid.low_bits}")
    Agent(ap) =>
      Err(
        Forbidden(
          "Agent '\{ap.agent_id.agent_id}' is not authorized to invoke scheduled sync import",
        ),
      )
    Oidc(_) | Anonymous =>
      Err(
        Forbidden(
          "Scheduled sync import may only be invoked by internal SyncAgent",
        ),
      )
  }
}

///|
/// Strict guard for `UserDirectoryAgent`: permits ONLY same-component `CatalogAgent`
/// so `CatalogAgent`'s transient ban cache can never drift from direct external mutations.
pub fn require_catalog_agent(
  principal : @common.Principal,
) -> Result[String, ApiError] {
  match principal {
    Agent(ap) if is_same_component_agent(ap, "CatalogAgent(") =>
      Ok("agent:\{ap.agent_id.agent_id}")
    Agent(ap) =>
      Err(
        Forbidden(
          "Agent '\{ap.agent_id.agent_id}' is not authorized to access UserDirectoryAgent",
        ),
      )
    GolemUser(_) | Oidc(_) | Anonymous =>
      Err(
        Forbidden(
          "UserDirectoryAgent may only be accessed via CatalogAgent admin endpoints",
        ),
      )
  }
}

///|
/// Defense-in-depth guard for internal domain agents (`PubAgent`, `TownAgent`, `CountryAgent`).
/// Permits only same-component orchestrators (`CatalogAgent`, `SyncAgent`) or Golem admins.
pub fn require_internal_caller(
  principal : @common.Principal,
) -> Result[String, ApiError] {
  match principal {
    Agent(ap) =>
      if is_trusted_orchestrator_agent(ap) {
        Ok("agent:\{ap.agent_id.agent_id}")
      } else {
        Err(
          Forbidden(
            "Agent '\{ap.agent_id.agent_id}' is not authorized to invoke internal domain agent",
          ),
        )
      }
    GolemUser(u) =>
      Ok("golem-admin:\{u.account_id.uuid.high_bits}:\{u.account_id.uuid.low_bits}")
    Oidc(_) | Anonymous =>
      Err(Forbidden("Direct external mutation of internal domain agents is forbidden"))
  }
}
