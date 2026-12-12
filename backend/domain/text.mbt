///|
/// Pure Unicode/ASCII text normalization, slugging, truncation, and flag helpers.

///|
/// Truncate a string cleanly to at most `max_chars` Unicode scalar values (without trimming).
pub fn truncate_chars(s : String, max_chars : Int) -> String {
  if max_chars <= 0 {
    return ""
  }
  if s.length() <= max_chars {
    return s
  }
  let sb = StringBuilder()
  let mut n = 0
  for ch in s {
    if n >= max_chars {
      break
    }
    sb.write_char(ch)
    n += 1
  }
  sb.to_string()
}

///|
/// Trim leading/trailing whitespace and truncate cleanly to at most `max_chars` Unicode characters.
pub fn trim_truncate(s : String, max_chars : Int) -> String {
  truncate_chars(s.trim().to_owned(), max_chars)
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
