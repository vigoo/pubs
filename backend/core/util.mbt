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
/// Fold common Latin diacritics and ligatures (both upper & lower case, since
/// MoonBit's `String::to_lower()` is ASCII-only) to ASCII equivalents.
fn fold_latin_char(ch : Char) -> String? {
  match ch {
    'Á' | 'À' | 'Â' | 'Ä' | 'Ã' | 'Å' | 'Ā' | 'Ă' | 'Ą'
    | 'á' | 'à' | 'â' | 'ä' | 'ã' | 'å' | 'ā' | 'ă' | 'ą' => Some("a")
    'Æ' | 'æ' => Some("ae")
    'Ç' | 'Ć' | 'Č' | 'Ĉ' | 'Ċ' | 'ç' | 'ć' | 'č' | 'ĉ' | 'ċ' => Some("c")
    'Ď' | 'Đ' | 'Ð' | 'ď' | 'đ' | 'ð' => Some("d")
    'É' | 'È' | 'Ê' | 'Ë' | 'Ē' | 'Ĕ' | 'Ė' | 'Ę' | 'Ě'
    | 'é' | 'è' | 'ê' | 'ë' | 'ē' | 'ĕ' | 'ė' | 'ę' | 'ě' => Some("e")
    'Ğ' | 'Ĝ' | 'Ġ' | 'Ģ' | 'ğ' | 'ĝ' | 'ġ' | 'ģ' => Some("g")
    'Ĥ' | 'Ħ' | 'ĥ' | 'ħ' => Some("h")
    'Í' | 'Ì' | 'Î' | 'Ï' | 'Ĩ' | 'Ī' | 'Ĭ' | 'Į' | 'İ'
    | 'í' | 'ì' | 'î' | 'ï' | 'ĩ' | 'ī' | 'ĭ' | 'į' | 'ı' => Some("i")
    'Ĵ' | 'ĵ' => Some("j")
    'Ķ' | 'ķ' => Some("k")
    'Ĺ' | 'Ļ' | 'Ľ' | 'Ŀ' | 'Ł' | 'ĺ' | 'ļ' | 'ľ' | 'ŀ' | 'ł' => Some("l")
    'Ñ' | 'Ń' | 'Ņ' | 'Ň' | 'ñ' | 'ń' | 'ņ' | 'ň' => Some("n")
    'Ó' | 'Ò' | 'Ô' | 'Ö' | 'Õ' | 'Ø' | 'Ō' | 'Ŏ' | 'Ő'
    | 'ó' | 'ò' | 'ô' | 'ö' | 'õ' | 'ø' | 'ō' | 'ŏ' | 'ő' => Some("o")
    'Œ' | 'œ' => Some("oe")
    'Ŕ' | 'Ŗ' | 'Ř' | 'ŕ' | 'ŗ' | 'ř' => Some("r")
    'Ś' | 'Ŝ' | 'Ş' | 'Š' | 'Ș' | 'ś' | 'ŝ' | 'ş' | 'š' | 'ș' => Some("s")
    'ẞ' | 'ß' => Some("ss")
    'Ţ' | 'Ť' | 'Ŧ' | 'Þ' | 'Ț' | 'ţ' | 'ť' | 'ŧ' | 'þ' | 'ț' => Some("t")
    'Ú' | 'Ù' | 'Û' | 'Ü' | 'Ũ' | 'Ū' | 'Ŭ' | 'Ů' | 'Ű' | 'Ų'
    | 'ú' | 'ù' | 'û' | 'ü' | 'ũ' | 'ū' | 'ŭ' | 'ů' | 'ű' | 'ų' => Some("u")
    'Ŵ' | 'ŵ' => Some("w")
    'Ý' | 'Ÿ' | 'Ŷ' | 'ý' | 'ÿ' | 'ŷ' => Some("y")
    'Ź' | 'Ż' | 'Ž' | 'ź' | 'ż' | 'ž' => Some("z")
    _ => None
  }
}

///|
/// Deterministic 32-bit FNV-1a hash formatted as 8 lowercase hex characters.
fn fnv1a_hex8(s : String) -> String {
  let mut h : UInt = 0x811c9dc5U
  for ch in s {
    let cp = ch.to_int().reinterpret_as_uint()
    // Mix all 3 bytes of the Unicode scalar value
    h = (h ^ (cp & 0xffU)) * 0x01000193U
    if cp > 0xffU {
      h = (h ^ ((cp >> 8) & 0xffU)) * 0x01000193U
    }
    if cp > 0xffffU {
      h = (h ^ ((cp >> 16) & 0xffU)) * 0x01000193U
    }
  }
  let hex = "0123456789abcdef"
  let sb = StringBuilder()
  for shift in [28, 24, 20, 16, 12, 8, 4, 0] {
    let nibble = ((h >> shift) & 0xfU).reinterpret_as_int()
    sb.write_char(hex[nibble].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
/// Lowercase URL-safe ASCII slug key used to deterministically identify
/// CountryAgent, TownAgent, and manual PubAgent instances.
///
/// Folds European Latin diacritics (`München` -> `munchen`, `Łódź` -> `lodz`)
/// and appends a deterministic FNV-1a hash whenever non-Latin characters are
/// present (`東京` -> `u-xxxxxxxx`) so distinct non-Latin names never collide.
pub fn slug_key(raw : String) -> String {
  let normalized = raw.trim().to_owned().to_lower()
  if normalized.is_empty() {
    return ""
  }
  let sb = StringBuilder()
  let mut last_dash = true
  let mut has_unfolded_non_ascii = false
  for ch in normalized {
    if (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') {
      sb.write_char(ch)
      last_dash = false
    } else if fold_latin_char(ch) is Some(folded) {
      sb.write_string(folded)
      last_dash = false
    } else if ch.to_int() > 127 {
      has_unfolded_non_ascii = true
      if !last_dash {
        sb.write_char('-')
        last_dash = true
      }
    } else if !last_dash {
      sb.write_char('-')
      last_dash = true
    }
  }
  let mut res = sb.to_string()
  if res.has_suffix("-") {
    res = res.strip_suffix("-").unwrap().to_owned()
  }
  if has_unfolded_non_ascii {
    let h = fnv1a_hex8(normalized)
    if res.is_empty() {
      "u-\{h}"
    } else {
      "\{res}-u\{h}"
    }
  } else {
    res
  }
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

///|
/// Normalize a list of flag strings (trim, drop empties, deduplicate preserving order).
pub fn normalize_flags(flags : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for f in flags {
    let t = f.trim().to_owned()
    if !t.is_empty() && !out.contains(t) {
      out.push(t)
    }
  }
  out
}

///|
/// Normalize common localized Untappd country names to canonical English names so
/// CSV sync matches existing Google Places venues and tombstones reliably.
/// Uses `slug_key` so uppercase/Title-Case Latin diacritics (`Österreich`, `Česko`,
/// `Česká republika`, `MAGYARORSZÁG`) fold reliably despite ASCII-only `to_lower()`.
pub fn normalize_country(raw : String) -> String {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    return ""
  }
  match trimmed {
    "Ελλάδα" | "ελλάδα" | "ΕΛΛΑΔΑ" | "ΕΛΛΆΔΑ" => return "Greece"
    "日本" => return "Japan"
    _ => ()
  }
  match slug_key(trimmed) {
    "magyarorszag" | "hungary" => "Hungary"
    "deutschland" | "germany" => "Germany"
    "osterreich" | "austria" => "Austria"
    "cesko" | "ceska-republika" | "czechia" | "czech-republic" => "Czechia"
    "slovensko" | "slovakia" => "Slovakia"
    "polska" | "poland" => "Poland"
    "italia" | "italy" => "Italy"
    "espana" | "spain" => "Spain"
    "france" => "France"
    "belgie" | "belgique" | "belgium" => "Belgium"
    "nederland" | "netherlands" | "the-netherlands" => "Netherlands"
    "schweiz" | "suisse" | "svizzera" | "switzerland" => "Switzerland"
    "danmark" | "denmark" => "Denmark"
    "sverige" | "sweden" => "Sweden"
    "norge" | "norway" => "Norway"
    "suomi" | "finland" => "Finland"
    "hrvatska" | "croatia" => "Croatia"
    "slovenija" | "slovenia" => "Slovenia"
    "romania" => "Romania"
    "ellada" | "greece" => "Greece"
    "portugal" => "Portugal"
    "uk" | "u-k" | "united-kingdom" | "great-britain" | "england" | "scotland" | "wales" =>
      "United Kingdom"
    "usa" | "u-s-a" | "us" | "u-s" | "united-states" | "united-states-of-america" =>
      "United States"
    "nihon" | "japan" => "Japan"
    _ => trimmed
  }
}

///|
/// Format Unix epoch seconds into UTC ISO-8601 (`YYYY-MM-DDTHH:MM:SSZ`)
/// using Howard Hinnant's civil-from-days algorithm.
pub fn format_utc_iso_from_epoch_secs(total_secs : Int64) -> String {
  let mut days = total_secs / 86400L
  let mut rem = total_secs % 86400L
  if rem < 0L {
    rem = rem + 86400L
    days = days - 1L
  }
  let hour = (rem / 3600L).to_int()
  let minute = ((rem % 3600L) / 60L).to_int()
  let second = (rem % 60L).to_int()
  let z = days + 719468L
  let era = (if z >= 0L { z } else { z - 146096L }) / 146097L
  let doe = (z - era * 146097L).to_int()
  let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
  let y0 = yoe.to_int64() + era * 400L
  let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp = (5 * doy + 2) / 153
  let d = doy - (153 * mp + 2) / 5 + 1
  let m = if mp < 10 { mp + 3 } else { mp - 9 }
  let y = if m <= 2 { y0 + 1L } else { y0 }
  let ys = y.to_string().pad_start(4, '0')
  let ms = m.to_string().pad_start(2, '0')
  let ds = d.to_string().pad_start(2, '0')
  let hs = hour.to_string().pad_start(2, '0')
  let mins = minute.to_string().pad_start(2, '0')
  let ss = second.to_string().pad_start(2, '0')
  "\{ys}-\{ms}-\{ds}T\{hs}:\{mins}:\{ss}Z"
}
