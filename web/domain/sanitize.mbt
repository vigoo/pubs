///|
/// Validate an external URL for safe rendering in `href` and `src` attributes.
/// Strictly allowlists `http://` and `https://` with a non-empty host and rejects
/// whitespace and control characters to prevent stored XSS (`javascript:`, `data:`, `vbscript:`).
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
  let auth_sb = StringBuilder()
  for ch in rest {
    if ch == '/' || ch == '?' || ch == '#' {
      break
    }
    auth_sb.write_char(ch)
  }
  let authority = auth_sb.to_string()
  if authority.is_empty() || authority.contains("@") {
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
/// Return `true` iff `(lat, lng)` is a valid finite WGS84 coordinate.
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
/// Format a finite `Double` to 1 decimal place safely (handling negative numbers,
/// `-0.0`, and non-finite inputs without producing malformed output like `"-1.-2"`).
pub fn format_one_decimal(v : Double) -> String {
  if v.is_nan() || v.is_inf() || v.abs() >= 1.0e14 {
    return "—"
  }
  let neg = v < 0.0
  let abs_v = v.abs()
  let tenths = (abs_v * 10.0 + 0.5).to_int64()
  let whole = tenths / 10L
  let frac = tenths % 10L
  if neg && tenths > 0L {
    "-\{whole}.\{frac}"
  } else {
    "\{whole}.\{frac}"
  }
}

///|
/// Format a finite `Double` to 6 decimal places safely for coordinate form inputs.
pub fn format_coord(v : Double) -> String {
  if v.is_nan() || v.is_inf() || v.abs() > 180.0 {
    return ""
  }
  let neg = v < 0.0
  let abs_v = v.abs()
  let scaled = (abs_v * 1000000.0 + 0.5).to_int64()
  let whole = scaled / 1000000L
  let frac = scaled % 1000000L
  let frac_raw = frac.to_string()
  let sb = StringBuilder()
  if neg && scaled > 0L {
    sb.write_char('-')
  }
  sb.write_string(whole.to_string())
  sb.write_char('.')
  for _ in frac_raw.length()..<6 {
    sb.write_char('0')
  }
  sb.write_string(frac_raw)
  sb.to_string()
}

///|
/// Extract a safe `YYYY-MM-DD` date prefix if the input starts with an ISO date,
/// otherwise return the trimmed string untouched.
pub fn short_date(raw : String) -> String {
  let s = raw.trim()
  if s.length() >= 10 && s[4] == '-' && s[7] == '-' {
    match s.get_view(start=0, end=10) {
      Some(v) => v.to_owned()
      None => s.to_owned()
    }
  } else {
    s.to_owned()
  }
}

///|
fn fold_non_decomposing_latin(ch : Char) -> String? {
  match ch {
    'æ' => Some("ae")
    'œ' => Some("oe")
    'ø' => Some("o")
    'ł' | 'ŀ' => Some("l")
    'đ' | 'ð' => Some("d")
    'þ' => Some("th")
    'ŧ' => Some("t")
    'ħ' => Some("h")
    'ı' => Some("i")
    _ => None
  }
}

///|
/// Fold Unicode text into a canonical lowercase, diacritic-stripped search key using
/// `moonbitstack/moonucd` (full Unicode 17 case folding + NFKD decomposition +
/// general-category combining-mark stripping + `Alphabetic`/numeric check), plus a small
/// supplementary map for non-decomposing Latin letters (`æ`, `œ`, `ø`, `ł`, `đ`, `ð`, `þ`, `ŧ`, `ħ`, `ı`).
pub fn normalize_text(raw : String) -> String {
  let sb = StringBuilder()
  let mut last_space = true
  let folded = @moonucd.fold(raw).replace_all(old="ŀ", new="l")
  let decomposed = @ucd_norm.normalize(NFKD, folded)
  for c in decomposed {
    match @moonucd.category(c) {
      Mn | Mc | Me => continue
      _ => ()
    }
    match fold_non_decomposing_latin(c) {
      Some(s) => {
        sb.write_string(s)
        last_space = false
      }
      None =>
        if @moonucd.has(c, Alphabetic) || c.is_numeric() {
          sb.write_char(c)
          last_space = false
        } else if !last_space {
          sb.write_char(' ')
          last_space = true
        }
    }
  }
  sb.to_string().trim().to_owned()
}
