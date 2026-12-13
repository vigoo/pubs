///|
/// Pure validation helpers for coordinates, URLs, IDs, allowlists, and numeric sanitization.

///|
/// Validate finite WGS84 coordinates.
pub fn is_valid_coords(lat : Double, lng : Double) -> Bool {
  !lat.is_nan() &&
  !lat.is_inf() &&
  !lng.is_nan() &&
  !lng.is_inf() &&
  lat >= -90.0 &&
  lat <= 90.0 &&
  lng >= -180.0 &&
  lng <= 180.0
}

///|
/// Strictly allowlist `http://` and `https://` URLs with a valid non-empty host
/// and no whitespace, control chars, backslashes, or HTML-breaking quotes/angles.
pub fn safe_http_url(raw : String) -> String? {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    return None
  }
  for ch in trimmed {
    if ch.is_control() ||
      ch.is_whitespace() ||
      ch == '\\' ||
      ch == '<' ||
      ch == '>' ||
      ch == '"' ||
      ch == '\'' ||
      ch == '`' {
      return None
    }
  }
  let lower = trimmed.to_lower()
  let rest : StringView = if lower.has_prefix("https://") {
    lower.strip_prefix("https://").unwrap()
  } else if lower.has_prefix("http://") {
    lower.strip_prefix("http://").unwrap()
  } else {
    return None
  }
  if rest.is_empty() {
    return None
  }
  // Extract authority (everything before first '/', '?', '#')
  let auth_sb = StringBuilder()
  for ch in rest {
    if ch == '/' || ch == '?' || ch == '#' {
      break
    }
    auth_sb.write_char(ch)
  }
  let authority = auth_sb.to_string()
  if authority.is_empty() {
    return None
  }
  // Disallow userinfo '@' (phishing/credential URLs) and empty host before ':port'
  if authority.contains("@") {
    return None
  }
  let host_sb = StringBuilder()
  for ch in authority {
    if ch == ':' {
      break
    }
    host_sb.write_char(ch)
  }
  let host = host_sb.to_string()
  if host.is_empty() || host == "." || host == ".." {
    return None
  }
  Some(trimmed)
}

///|
/// Validate and normalize a user email address (trimmed, lowercased, basic RFC structure).
pub fn normalize_user_email(raw : String) -> Result[String, String] {
  let clean = raw.trim().to_owned().to_lower()
  if clean.is_empty() || clean.length() > 254 {
    return Err("Email address must be between 1 and 254 characters")
  }
  let mut at_count = 0
  let mut at_pos = -1
  let mut i = 0
  for ch in clean {
    if ch.is_control() || ch.is_whitespace() {
      return Err("Email address must not contain whitespace or control characters")
    }
    if ch == '@' {
      at_count += 1
      at_pos = i
    }
    i += 1
  }
  if at_count != 1 || at_pos <= 0 || at_pos >= clean.length() - 1 {
    return Err("Invalid email address format")
  }
  let domain_part = clean.unsafe_substring(start=at_pos + 1, end=clean.length())
  if !domain_part.contains(".") ||
    domain_part.has_prefix(".") ||
    domain_part.has_suffix(".") ||
    domain_part.contains("..") {
    return Err("Invalid email domain")
  }
  Ok(clean)
}

///|
/// Check whether an email matches any entry in the configured allowlist (case-insensitive).
/// Supports comma- or semicolon-separated entries inside a single allowlist string
/// (e.g. `PUBS_EDITOR_EMAIL="alice@example.com,bob@example.com"`).
pub fn is_email_allowlisted(
  email : String,
  allowed_emails : Array[String],
) -> Bool {
  let target = email.trim().to_owned().to_lower()
  if target.is_empty() {
    return false
  }
  for entry in allowed_emails {
    for part in entry.split(",") {
      for sub in part.split(";") {
        if sub.trim().to_owned().to_lower() == target {
          return true
        }
      }
    }
  }
  false
}

///|
/// Validate that a venue ID is non-empty and safe for URL path segments
/// (no '.', '..', whitespace, control chars, '/', '\\', '?', '#', or '%').
pub fn is_safe_place_id(id : String) -> Bool {
  if id.is_empty() || id == "." || id == ".." {
    return false
  }
  for ch in id {
    if ch.is_control() ||
      ch.is_whitespace() ||
      ch == '/' ||
      ch == '\\' ||
      ch == '?' ||
      ch == '#' ||
      ch == '%' {
      return false
    }
  }
  true
}

///|
/// Strict validator for a raw Google Place ID (e.g. `ChIJ...`).
/// Rejects empty, `.`, `..`, `google:` double-prefix, length > 256, and any char
/// outside `[A-Za-z0-9_=-]`.
pub fn is_safe_google_place_id(id : String) -> Bool {
  if id.is_empty() ||
    id == "." ||
    id == ".." ||
    id.has_prefix("google:") ||
    id.length() > 256 {
    return false
  }
  for ch in id {
    let ok = (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '_' ||
      ch == '-' ||
      ch == '='
    if !ok {
      return false
    }
  }
  true
}

///|
/// Normalize Google Places `types` array (trim, drop control chars/empties,
/// deduplicate, and cap to 32 entries).
pub fn normalize_google_types(types : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for raw in types {
    if out.length() >= 32 {
      break
    }
    let t = raw.trim().to_owned()
    if t.is_empty() {
      continue
    }
    let mut bad = false
    for ch in t {
      if ch.is_control() {
        bad = true
        break
      }
    }
    if !bad && !out.contains(t) {
      out.push(t)
    }
  }
  out
}

///|
/// Return `Some(v)` only if `v` is finite (not NaN/Inf), else `None`.
pub fn finite_double_opt(v : Double?) -> Double? {
  match v {
    Some(x) if !x.is_nan() && !x.is_inf() => Some(x)
    _ => None
  }
}

///|
/// Return `v` if finite and >= 0.0, else `0.0`.
pub fn nonneg_finite_double(v : Double) -> Double {
  if v.is_nan() || v.is_inf() || v < 0.0 { 0.0 } else { v }
}
