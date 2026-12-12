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
/// Fold non-decomposing lowercase Latin letters that Unicode NFKD does not break down
/// into base ASCII + combining marks, plus Catalan `ŀ` (replaced pre-NFKD).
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
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    return ""
  }
  // Pre-fold Catalan `Ŀ`/`ŀ` -> `l` before NFKD so it doesn't decompose into `l` + middle dot `·`.
  let folded = @moonucd.fold(trimmed).replace_all(old="ŀ", new="l")
  let decomposed = @ucd_norm.normalize(NFKD, folded)
  let sb = StringBuilder()
  let mut last_dash = true
  let mut has_unfolded_non_ascii = false
  for ch in decomposed {
    match @moonucd.category(ch) {
      Mn | Mc | Me => continue
      _ => ()
    }
    if (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') {
      sb.write_char(ch)
      last_dash = false
    } else if fold_non_decomposing_latin(ch) is Some(rep) {
      sb.write_string(rep)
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
    let h = fnv1a_hex8(folded)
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
/// Normalize a list of flag strings in O(N) time (trim, drop empties/oversized,
/// deduplicate preserving order, and cap to 64 flags).
pub fn normalize_flags(flags : Array[String]) -> Array[String] {
  let out : Array[String] = []
  let seen : Map[String, Bool] = Map([])
  for f in flags {
    if out.length() >= 64 {
      break
    }
    let t = f.trim().to_owned()
    if !t.is_empty() && t.length() <= 128 && !seen.contains(t) {
      seen[t] = true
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
  match @ucd_norm.normalize(NFC, @moonucd.lower(trimmed)) {
    "ελλάδα" | "ελλαδα" => return "Greece"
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
/// using `moonbitstack/moondate`.
pub fn format_utc_iso_from_epoch_secs(total_secs : Int64) -> String {
  @moondate.Moment::of_epoch(total_secs).isoformat(fraction=0)
}
