///|
/// Durable singleton agent tracking every known user who has authenticated to Pubs
/// and maintaining the persistent email ban list.
///
/// All mutating and query methods are restricted to internal same-component
/// orchestrators (`CatalogAgent`) or Golem admins via `require_internal_caller`.
#derive.agent(snapshotting="every_n(10)")
#derive(ToJson, FromJson)
pub struct UserDirectoryAgent {
  priv users : Map[String, UserRecord]
}

///|
fn UserDirectoryAgent::new() -> UserDirectoryAgent {
  { users: Map([]) }
}

///|
fn clean_optional_text(raw : String?, max_len : Int) -> String? {
  match raw {
    Some(s) => {
      let t = @domain.trim_truncate(s, max_len)
      if t.is_empty() { None } else { Some(t) }
    }
    None => None
  }
}

///|
/// Record or update an authenticated user and report whether they are allowed
/// (non-banned, or configured admin).
pub fn UserDirectoryAgent::record_and_check_user(
  self : Self,
  email_raw : String,
  name : String?,
  picture : String?,
  is_admin : Bool,
  count_login : Bool,
  principal : @common.Principal,
) -> Result[UserAccessCheck, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let email = match @domain.normalize_user_email(email_raw) {
    Ok(e) => e
    Err(msg) => return Err(Validation(msg))
  }
  let now = now_utc_iso()
  let clean_name = clean_optional_text(name, 160)
  let clean_pic = match picture {
    Some(u) => safe_http_url(u)
    None => None
  }
  let updated : UserRecord = match self.users.get(email) {
    Some(existing) => {
      let next_name = match clean_name {
        Some(n) => Some(n)
        None => existing.name
      }
      let next_pic = match clean_pic {
        Some(p) => Some(p)
        None => existing.picture
      }
      // Configured admins can never be locked out even if previously banned.
      let effective_banned = if is_admin { false } else { existing.banned }
      let next_count = if count_login {
        existing.login_count + 1
      } else {
        existing.login_count
      }
      {
        ..existing,
        name: next_name,
        picture: next_pic,
        last_seen_at: now,
        login_count: next_count,
        banned: effective_banned,
        banned_at: if effective_banned { existing.banned_at } else { None },
        banned_by: if effective_banned { existing.banned_by } else { None },
        ban_reason: if effective_banned { existing.ban_reason } else { None },
      }
    }
    None =>
      {
        email,
        name: clean_name,
        picture: clean_pic,
        first_seen_at: now,
        last_seen_at: now,
        login_count: if count_login { 1 } else { 1 },
        banned: false,
        banned_at: None,
        banned_by: None,
        ban_reason: None,
      }
  }
  self.users[email] = updated
  Ok({
    allowed: !updated.banned,
    banned: updated.banned,
    ban_reason: updated.ban_reason,
    record: updated,
  })
}

///|
/// List every known user (sorted by last seen descending, then email ascending).
pub fn UserDirectoryAgent::list_users(
  self : Self,
  principal : @common.Principal,
) -> Result[Array[UserRecord], ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let out : Array[UserRecord] = []
  for _, rec in self.users {
    out.push(rec)
  }
  out.sort_by((a, b) => {
    let cmp = b.last_seen_at.compare(a.last_seen_at)
    if cmp != 0 { cmp } else { a.email.compare(b.email) }
  })
  Ok(out)
}

///|
/// Ban a user email (supports pre-banning emails that have never logged in yet).
pub fn UserDirectoryAgent::ban_user(
  self : Self,
  email_raw : String,
  reason : String?,
  actor : String,
  principal : @common.Principal,
) -> Result[UserRecord, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let email = match @domain.normalize_user_email(email_raw) {
    Ok(e) => e
    Err(msg) => return Err(Validation(msg))
  }
  let now = now_utc_iso()
  let clean_reason = clean_optional_text(reason, 300)
  let updated : UserRecord = match self.users.get(email) {
    Some(existing) =>
      {
        ..existing,
        banned: true,
        banned_at: Some(now),
        banned_by: Some(actor),
        ban_reason: clean_reason,
      }
    None =>
      {
        email,
        name: None,
        picture: None,
        first_seen_at: now,
        last_seen_at: "",
        login_count: 0,
        banned: true,
        banned_at: Some(now),
        banned_by: Some(actor),
        ban_reason: clean_reason,
      }
  }
  self.users[email] = updated
  Ok(updated)
}

///|
/// Remove a ban for an email address so the user may sign in and read again.
pub fn UserDirectoryAgent::unban_user(
  self : Self,
  email_raw : String,
  principal : @common.Principal,
) -> Result[UserRecord, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let email = match @domain.normalize_user_email(email_raw) {
    Ok(e) => e
    Err(msg) => return Err(Validation(msg))
  }
  let existing = match self.users.get(email) {
    Some(r) => r
    None => return Err(NotFound("User '\{email}' not found"))
  }
  let updated : UserRecord = {
    ..existing,
    banned: false,
    banned_at: None,
    banned_by: None,
    ban_reason: None,
  }
  self.users[email] = updated
  Ok(updated)
}
