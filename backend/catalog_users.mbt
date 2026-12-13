// ---------- User Directory, Reader Auth-Gating, and Admin User Management ----------

///|
fn CatalogAgent::user_record_to_entry(
  self : Self,
  rec : UserRecord,
) -> UserListEntry {
  {
    email: rec.email,
    name: rec.name,
    picture: rec.picture,
    first_seen_at: rec.first_seen_at,
    last_seen_at: rec.last_seen_at,
    login_count: rec.login_count,
    is_admin: is_email_allowlisted(rec.email, self.allowed_editor_emails),
    banned: rec.banned,
    banned_at: rec.banned_at,
    banned_by: rec.banned_by,
    ban_reason: rec.ban_reason,
  }
}

///|
fn CatalogAgent::cache_user_record(self : Self, rec : UserRecord) -> Unit {
  self.known_users[rec.email] = true
  if rec.banned {
    self.banned_emails[rec.email] = rec.ban_reason.unwrap_or("")
  } else {
    self.banned_emails.remove(rec.email)
  }
}

///|
/// Hydrate `CatalogAgent`'s local user/ban cache from `UserDirectoryAgent` once
/// after cold start or snapshot restore so every subsequent read check is instant
/// and 100% consistent with durable ban state.
async fn CatalogAgent::sync_users_from_directory(
  self : Self,
) -> Result[Unit, ApiError] {
  if self.users_synced {
    return Ok(())
  }
  let records = match
    UserDirectoryAgentClient::scoped(async fn(ud) { ud.list_users() }) {
    Ok(list) => list
    Err(e) => return Err(e)
  }
  self.known_users.clear()
  self.banned_emails.clear()
  for rec in records {
    self.cache_user_record(rec)
  }
  self.users_synced = true
  Ok(())
}

///|
/// Authenticate and record a caller against `UserDirectoryAgent`, returning a
/// `SessionInfo` with `banned` populated (used by `GET /api/auth/me` and
/// `require_reader`).
async fn CatalogAgent::authorize_reader(
  self : Self,
  principal : @common.Principal,
  count_login~ : Bool = false,
) -> Result[SessionInfo, ApiError] {
  match principal {
    Oidc(oidc) => {
      if !(oidc.email_verified is Some(true)) {
        return Err(
          Forbidden("A verified Google email address is required to access Pubs"),
        )
      }
      let raw_email = match oidc.email {
        Some(em) => em
        None =>
          return Err(
            Forbidden("OIDC token did not include a verified email claim"),
          )
      }
      let norm_email = match @domain.normalize_user_email(raw_email) {
        Ok(e) => e
        Err(msg) => return Err(Forbidden("Invalid email claim: \{msg}"))
      }
      let is_admin = is_email_allowlisted(
        norm_email,
        self.allowed_editor_emails,
      )
      match self.sync_users_from_directory() {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      if count_login || !self.known_users.contains(norm_email) {
        let check = match
          UserDirectoryAgentClient::scoped(async fn(ud) {
            ud.record_and_check_user(
              norm_email,
              oidc.name,
              oidc.picture,
              is_admin,
              count_login,
            )
          }) {
          Ok(c) => c
          Err(e) => return Err(e)
        }
        self.cache_user_record(check.record)
        return Ok({
          authenticated: true,
          email: Some(norm_email),
          name: check.record.name,
          picture: check.record.picture,
          can_edit: is_admin && !check.banned,
          banned: check.banned,
          ban_reason: check.ban_reason,
        })
      }
      let (is_banned, ban_reason) = if is_admin {
        (false, None)
      } else {
        match self.banned_emails.get(norm_email) {
          Some(reason) =>
            (true, if reason.is_empty() { None } else { Some(reason) })
          None => (false, None)
        }
      }
      Ok({
        authenticated: true,
        email: Some(norm_email),
        name: oidc.name,
        picture: oidc.picture,
        can_edit: is_admin && !is_banned,
        banned: is_banned,
        ban_reason,
      })
    }
    GolemUser(_) =>
      Ok({
        authenticated: true,
        email: None,
        name: Some("Golem Admin"),
        picture: None,
        can_edit: true,
        banned: false,
        ban_reason: None,
      })
    Agent(ap) if is_same_component_agent(ap, "SyncAgent(") ||
      is_same_component_agent(ap, "CatalogAgent(") =>
      Ok({
        authenticated: true,
        email: None,
        name: Some(ap.agent_id.agent_id),
        picture: None,
        can_edit: false,
        banned: false,
        ban_reason: None,
      })
    Agent(_) | Anonymous =>
      Err(Forbidden("Sign in with Google to view this catalog"))
  }
}

///|
/// Require any non-banned authenticated user for read-only catalog endpoints.
async fn CatalogAgent::require_reader(
  self : Self,
  principal : @common.Principal,
) -> Result[SessionInfo, ApiError] {
  let sess = match self.authorize_reader(principal, count_login=false) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  if sess.banned {
    return Err(
      Forbidden("Your account has been banned from accessing this catalog"),
    )
  }
  Ok(sess)
}

///|
/// List every known user who has logged in (or been pre-banned), admin-only.
#derive.endpoint(get="/admin/users")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::list_users(
  self : Self,
  principal : @common.Principal,
) -> Result[Array[UserListEntry], ApiError] {
  match require_editor(principal, self.allowed_editor_emails) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let records = match
    UserDirectoryAgentClient::scoped(async fn(ud) { ud.list_users() }) {
    Ok(list) => list
    Err(e) => return Err(e)
  }
  self.known_users.clear()
  self.banned_emails.clear()
  let out : Array[UserListEntry] = []
  for rec in records {
    self.cache_user_record(rec)
    out.push(self.user_record_to_entry(rec))
  }
  self.users_synced = true
  out.sort_by((a, b) => {
    if a.is_admin != b.is_admin {
      if a.is_admin { -1 } else { 1 }
    } else if a.banned != b.banned {
      if a.banned { 1 } else { -1 }
    } else {
      let cmp = b.last_seen_at.compare(a.last_seen_at)
      if cmp != 0 { cmp } else { a.email.compare(b.email) }
    }
  })
  Ok(out)
}

///|
/// Ban an email address from reading the catalog (admin-only; refuses banning admins).
#derive.endpoint(post="/admin/users/ban")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::ban_user(
  self : Self,
  request : BanUserRequest,
  principal : @common.Principal,
) -> Result[UserListEntry, ApiError] {
  let actor = match require_editor(principal, self.allowed_editor_emails) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let email = match @domain.normalize_user_email(request.email) {
    Ok(e) => e
    Err(msg) => return Err(Validation(msg))
  }
  if is_email_allowlisted(email, self.allowed_editor_emails) {
    return Err(Validation("Cannot ban a configured admin email address"))
  }
  let rec = match
    UserDirectoryAgentClient::scoped(async fn(ud) {
      ud.ban_user(email, request.reason, actor)
    }) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  self.cache_user_record(rec)
  Ok(self.user_record_to_entry(rec))
}

///|
/// Unban a previously banned email address (admin-only).
#derive.endpoint(post="/admin/users/unban")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::unban_user(
  self : Self,
  request : UnbanUserRequest,
  principal : @common.Principal,
) -> Result[UserListEntry, ApiError] {
  match require_editor(principal, self.allowed_editor_emails) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let email = match @domain.normalize_user_email(request.email) {
    Ok(e) => e
    Err(msg) => return Err(Validation(msg))
  }
  let rec = match
    UserDirectoryAgentClient::scoped(async fn(ud) { ud.unban_user(email) }) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  self.cache_user_record(rec)
  Ok(self.user_record_to_entry(rec))
}
