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
    if ch.is_control() || ch.is_whitespace() {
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
  // Require a non-empty authority/host (reject "https://", "https:///path")
  if rest.is_empty() || rest[0] == '/' || rest[0] == '?' || rest[0] == '#' {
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
fn is_combining_mark(cp : Int32) -> Bool {
  (cp >= 0x0300 && cp <= 0x036F) ||
  (cp >= 0x1AB0 && cp <= 0x1AFF) ||
  (cp >= 0x1DC0 && cp <= 0x1DFF) ||
  (cp >= 0x20D0 && cp <= 0x20FF) ||
  (cp >= 0xFE20 && cp <= 0xFE2F)
}

///|
fn fold_non_latin_case(ch : Char) -> Char {
  let cp = ch.to_int()
  if cp >= 0x0410 && cp <= 0x042F {
    (cp + 0x20).unsafe_to_char()
  } else if cp >= 0x0400 && cp <= 0x040F {
    (cp + 0x50).unsafe_to_char()
  } else if cp >= 0x0391 && cp <= 0x03AB && cp != 0x03A2 {
    (cp + 0x20).unsafe_to_char()
  } else {
    match ch {
      'Ά' => 'ά'
      'Έ' => 'έ'
      'Ή' => 'ή'
      'Ί' => 'ί'
      'Ό' => 'ό'
      'Ύ' => 'ύ'
      'Ώ' => 'ώ'
      'ς' => 'σ'
      _ => ch
    }
  }
}

///|
/// Fold European Latin diacritics & ligatures (`ß -> ss`, Icelandic, Polish, Czech, Hungarian,
/// Romanian, Turkish, Latvian, Vietnamese) to lowercase ASCII, strip NFD combining marks,
/// fold fullwidth ASCII, and case-fold Cyrillic/Greek scripts while ignoring emojis/symbols.
pub fn normalize_text(raw : String) -> String {
  let sb = StringBuilder()
  let mut last_space = true
  for ch in raw {
    let raw_cp = ch.to_int()
    if is_combining_mark(raw_cp) {
      continue
    }
    let c = if raw_cp >= 0xFF01 && raw_cp <= 0xFF5E {
      (raw_cp - 0xFEE0).unsafe_to_char()
    } else {
      ch
    }
    if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') {
      sb.write_char(c)
      last_space = false
    } else if c >= 'A' && c <= 'Z' {
      sb.write_char(c.to_ascii_lowercase())
      last_space = false
    } else {
      match fold_latin_str(c) {
        Some(s) => {
          sb.write_string(s)
          last_space = false
        }
        None => {
          let cp = c.to_int()
          let is_non_latin = cp >= 0x00C0 &&
            !c.is_whitespace() &&
            !c.is_control() &&
            !(cp >= 0x2000 && cp <= 0x2BFF) &&
            !(cp >= 0x3000 && cp <= 0x303F) &&
            !(cp >= 0xFE00 && cp <= 0xFE0F) &&
            !(cp >= 0xFF00 && cp <= 0xFF0F) &&
            cp < 0x1F000
          if is_non_latin {
            sb.write_char(fold_non_latin_case(c))
            last_space = false
          } else if !last_space {
            sb.write_char(' ')
            last_space = true
          }
        }
      }
    }
  }
  sb.to_string().trim().to_owned()
}

///|
fn fold_latin_str(ch : Char) -> String? {
  match ch {
    'ß' | 'ẞ' => Some("ss")
    'æ' | 'Æ' => Some("ae")
    'œ' | 'Œ' => Some("oe")
    'á'
    | 'à'
    | 'â'
    | 'ä'
    | 'ã'
    | 'å'
    | 'ā'
    | 'ă'
    | 'ą'
    | 'ạ'
    | 'ả'
    | 'ấ'
    | 'ầ'
    | 'ẩ'
    | 'ẫ'
    | 'ậ'
    | 'ắ'
    | 'ằ'
    | 'ẳ'
    | 'ẵ'
    | 'ặ'
    | 'Á'
    | 'À'
    | 'Â'
    | 'Ä'
    | 'Ã'
    | 'Å'
    | 'Ā'
    | 'Ă'
    | 'Ą'
    | 'Ạ'
    | 'Ả'
    | 'Ấ'
    | 'Ầ'
    | 'Ẩ'
    | 'Ẫ'
    | 'Ậ'
    | 'Ắ'
    | 'Ằ'
    | 'Ẳ'
    | 'Ẵ'
    | 'Ặ' => Some("a")
    'é'
    | 'è'
    | 'ê'
    | 'ë'
    | 'ē'
    | 'ĕ'
    | 'ė'
    | 'ę'
    | 'ě'
    | 'ẹ'
    | 'ẻ'
    | 'ẽ'
    | 'ế'
    | 'ề'
    | 'ể'
    | 'ễ'
    | 'ệ'
    | 'É'
    | 'È'
    | 'Ê'
    | 'Ë'
    | 'Ē'
    | 'Ĕ'
    | 'Ė'
    | 'Ę'
    | 'Ě'
    | 'Ẹ'
    | 'Ẻ'
    | 'Ẽ'
    | 'Ế'
    | 'Ề'
    | 'Ể'
    | 'Ễ'
    | 'Ệ' => Some("e")
    'í'
    | 'ì'
    | 'î'
    | 'ï'
    | 'ĩ'
    | 'ī'
    | 'ĭ'
    | 'į'
    | 'ı'
    | 'İ'
    | 'ỉ'
    | 'ị'
    | 'Í'
    | 'Ì'
    | 'Î'
    | 'Ï'
    | 'Ĩ'
    | 'Ī'
    | 'Ĭ'
    | 'Į'
    | 'Ỉ'
    | 'Ị' => Some("i")
    'ó'
    | 'ò'
    | 'ô'
    | 'ö'
    | 'ő'
    | 'õ'
    | 'ø'
    | 'ō'
    | 'ŏ'
    | 'ơ'
    | 'ọ'
    | 'ỏ'
    | 'ố'
    | 'ồ'
    | 'ổ'
    | 'ỗ'
    | 'ộ'
    | 'ớ'
    | 'ờ'
    | 'ở'
    | 'ỡ'
    | 'ợ'
    | 'Ó'
    | 'Ò'
    | 'Ô'
    | 'Ö'
    | 'Ő'
    | 'Õ'
    | 'Ø'
    | 'Ō'
    | 'Ŏ'
    | 'Ơ'
    | 'Ọ'
    | 'Ỏ'
    | 'Ố'
    | 'Ồ'
    | 'Ổ'
    | 'Ỗ'
    | 'Ộ'
    | 'Ớ'
    | 'Ờ'
    | 'Ở'
    | 'Ỡ'
    | 'Ợ' => Some("o")
    'ú'
    | 'ù'
    | 'û'
    | 'ü'
    | 'ű'
    | 'ũ'
    | 'ū'
    | 'ŭ'
    | 'ů'
    | 'ų'
    | 'ư'
    | 'ụ'
    | 'ủ'
    | 'ứ'
    | 'ừ'
    | 'ử'
    | 'ữ'
    | 'ự'
    | 'Ú'
    | 'Ù'
    | 'Û'
    | 'Ü'
    | 'Ű'
    | 'Ũ'
    | 'Ū'
    | 'Ŭ'
    | 'Ů'
    | 'Ų'
    | 'Ư'
    | 'Ụ'
    | 'Ủ'
    | 'Ứ'
    | 'Ừ'
    | 'Ử'
    | 'Ữ'
    | 'Ự' => Some("u")
    'ý'
    | 'ÿ'
    | 'ỳ'
    | 'ỵ'
    | 'ỷ'
    | 'ỹ'
    | 'Ý'
    | 'Ÿ'
    | 'Ỳ'
    | 'Ỵ'
    | 'Ỷ'
    | 'Ỹ' => Some("y")
    'ñ' | 'ń' | 'ň' | 'ņ' | 'Ñ' | 'Ń' | 'Ň' | 'Ņ' => Some("n")
    'ç' | 'ć' | 'č' | 'ĉ' | 'ċ' | 'Ç' | 'Ć' | 'Č' | 'Ĉ' | 'Ċ' =>
      Some("c")
    'š' | 'ś' | 'ş' | 'ș' | 'ŝ' | 'Š' | 'Ś' | 'Ş' | 'Ș' | 'Ŝ' =>
      Some("s")
    'ž' | 'ź' | 'ż' | 'Ž' | 'Ź' | 'Ż' => Some("z")
    'ł' | 'ļ' | 'ĺ' | 'ľ' | 'Ł' | 'Ļ' | 'Ĺ' | 'Ľ' => Some("l")
    'ř' | 'ŕ' | 'ŗ' | 'Ř' | 'Ŕ' | 'Ŗ' => Some("r")
    'đ' | 'ď' | 'ð' | 'Đ' | 'Ď' | 'Ð' => Some("d")
    'þ' | 'Þ' => Some("th")
    'ť' | 'ţ' | 'ț' | 'Ť' | 'Ţ' | 'Ț' => Some("t")
    'ğ' | 'ģ' | 'ĝ' | 'ġ' | 'Ğ' | 'Ģ' | 'Ĝ' | 'Ġ' => Some("g")
    'ķ' | 'Ķ' => Some("k")
    _ => None
  }
}
