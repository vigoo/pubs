///|
/// Strict SSRF-safe Untappd personal RSS URL validation and query-secret masking.

///|
/// Strictly validate an Untappd personal RSS feed URL against SSRF and path traversal.
/// Accepts ONLY `https://untappd.com/rss/...` (exact host `untappd.com`, HTTPS,
/// safe ASCII URI characters, no `..`, `%2e`, `%2f`, or `//` in path).
/// Returns `(authority, path_with_query)`.
pub fn parse_untappd_rss_url(raw : String) -> Result[(String, String), String] {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    return Err("Untappd RSS URL cannot be empty")
  }
  if trimmed.length() > 1024 {
    return Err("Untappd RSS URL is too long")
  }
  for ch in trimmed {
    let cp = ch.to_int()
    if cp < 0x21 ||
      cp > 0x7E ||
      ch == '\\' ||
      ch == '#' ||
      ch == '<' ||
      ch == '>' ||
      ch == '"' ||
      ch == '{' ||
      ch == '}' ||
      ch == '|' ||
      ch == '^' ||
      ch == '`' {
      return Err("Untappd RSS URL contains invalid characters")
    }
  }
  let prefix = "https://untappd.com"
  let lower = trimmed.to_lower()
  if !lower.has_prefix(prefix) {
    return Err(
      "Only official Untappd RSS URLs starting with https://untappd.com/rss/ are permitted",
    )
  }
  let chars = trimmed.to_array()
  let plen = prefix.to_array().length()
  if chars.length() <= plen || chars[plen] != '/' {
    return Err(
      "Only official Untappd RSS URLs starting with https://untappd.com/rss/ are permitted",
    )
  }
  let sb = StringBuilder()
  for i = plen; i < chars.length(); i = i + 1 {
    sb.write_char(chars[i])
  }
  let path_with_query = sb.to_string()
  let path_only_sb = StringBuilder()
  for ch in path_with_query {
    if ch == '?' {
      break
    }
    path_only_sb.write_char(ch)
  }
  let path_only = path_only_sb.to_string()
  let path_lower = path_only.to_lower()
  if !path_lower.has_prefix("/rss/") ||
    path_only.length() <= 5 ||
    path_lower.contains("//") ||
    path_lower.contains("..") ||
    path_lower.contains("%") {
    return Err(
      "Untappd RSS URL path must start with /rss/<feed> without traversal or percent-encoding",
    )
  }
  for seg in path_only.split("/") {
    if seg == "." || seg == ".." {
      return Err("Untappd RSS URL path cannot contain dot segments")
    }
  }
  Ok(("untappd.com", path_with_query))
}

///|
/// Mask query parameters (e.g. `?key=...`) from an Untappd RSS URL before returning in status DTOs.
pub fn mask_rss_url(url : String) -> String {
  let chars = url.to_array()
  let sb = StringBuilder()
  for ch in chars {
    if ch == '?' {
      sb.write_string("?key=***")
      return sb.to_string()
    }
    sb.write_char(ch)
  }
  sb.to_string()
}
