///|
/// Return `true` iff `v` is finite (not NaN and not ±Infinity).
pub fn is_finite(v : Double) -> Bool {
  !v.is_nan() && !v.is_inf()
}

///|
/// Return `true` iff `(lat, lng)` is a valid finite WGS84 coordinate.
pub fn is_valid_coords(lat : Double, lng : Double) -> Bool {
  is_finite(lat) &&
  is_finite(lng) &&
  lat >= -90.0 &&
  lat <= 90.0 &&
  lng >= -180.0 &&
  lng <= 180.0
}

///|
/// Parse a Google Timeline RFC 5870 `geo:lat,lng[,alt][;params]` coordinate string.
pub fn parse_geo_uri(raw : StringView) -> @model.GeoPoint? {
  guard raw.trim().strip_prefix("geo:") is Some(rest) else { return None }
  // Strip optional RFC 5870 parameters (e.g. `;u=35`)
  let coords_part = match rest.split_once(";") {
    Some((before, _)) => before
    None => rest
  }
  guard coords_part.split_once(",") is Some((lat_s, after_lat)) else {
    return None
  }
  // Ignore optional third altitude component
  let lng_s = match after_lat.split_once(",") {
    Some((lng_part, _)) => lng_part
    None => after_lat
  }
  let lat : Double = @string.from_str(lat_s.trim()) catch { _ => return None }
  let lng : Double = @string.from_str(lng_s.trim()) catch { _ => return None }
  if !is_valid_coords(lat, lng) {
    return None
  }
  Some({ lat, lng, })
}

///|
/// Compute great-circle distance in meters between two GeoPoints (Haversine).
pub fn haversine_meters(a : @model.GeoPoint, b : @model.GeoPoint) -> Double {
  let earth_r = 6371000.0
  let deg_to_rad = @math.PI / 180.0
  let p1 = a.lat * deg_to_rad
  let p2 = b.lat * deg_to_rad
  let dp = (b.lat - a.lat) * deg_to_rad
  let dl = (b.lng - a.lng) * deg_to_rad
  let s1 = @math.sin(dp / 2.0)
  let s2 = @math.sin(dl / 2.0)
  let h = s1 * s1 + @math.cos(p1) * @math.cos(p2) * s2 * s2
  let clamped = if h > 1.0 { 1.0 } else if h < 0.0 { 0.0 } else { h }
  2.0 * earth_r * @math.asin(clamped.sqrt())
}

///|
/// Fast bounding-box pre-filter for `radius_meters`, accounting for high-latitude
/// longitude compression (`cos(lat)`) and antimeridian (±180°) wrapping.
pub fn is_within_rough_radius(
  a : @model.GeoPoint,
  b : @model.GeoPoint,
  radius_meters~ : Double,
) -> Bool {
  let lat_deg = radius_meters / 111000.0 + 0.0005
  if (a.lat - b.lat).abs() > lat_deg {
    return false
  }
  let cos_lat = @math.cos(a.lat * @math.PI / 180.0).abs()
  let eff_cos = if cos_lat < 0.01 { 0.01 } else { cos_lat }
  let lng_deg = lat_deg / eff_cos
  let raw_dlng = (a.lng - b.lng).abs()
  let wrapped_dlng = if raw_dlng > 180.0 { 360.0 - raw_dlng } else { raw_dlng }
  wrapped_dlng <= lng_deg
}

///|
/// Normalize localized Foursquare/Untappd/Google country names into canonical English names.
pub fn normalize_country(raw : String) -> String {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    return ""
  }
  let lower = trimmed.to_lower()
  match lower {
    "magyarország" | "hungary" => "Hungary"
    "españa" | "espanya" | "spain" => "Spain"
    "ประเทศไทย" | "thailand" => "Thailand"
    "česká republika" | "česko" | "czech republic" | "czechia" => "Czechia"
    "việt nam" | "vietnam" => "Vietnam"
    "polska" | "poland" => "Poland"
    "日本" | "japan" => "Japan"
    "slovenija" | "slovenia" => "Slovenia"
    "българия" | "bulgaria" => "Bulgaria"
    "norge" | "norway" => "Norway"
    "deutschland" | "germany" => "Germany"
    "österreich" | "austria" => "Austria"
    "hrvatska" | "croatia" => "Croatia"
    "srbija" | "србија" | "serbia" => "Serbia"
    "italia" | "italy" => "Italy"
    "slovensko" | "slovakia" => "Slovakia"
    "românia" | "romania" => "Romania"
    "ελλάδα" | "greece" => "Greece"
    "belgië" | "belgique" | "belgium" => "Belgium"
    "nederland" | "netherlands" => "Netherlands"
    "schweiz" | "suisse" | "svizzera" | "switzerland" => "Switzerland"
    "suomi" | "finland" => "Finland"
    "sverige" | "sweden" => "Sweden"
    "danmark" | "denmark" => "Denmark"
    "ísland" | "iceland" => "Iceland"
    "latvija" | "latvia" => "Latvia"
    "lietuva" | "lithuania" => "Lithuania"
    "eesti" | "estonia" => "Estonia"
    "crna gora" | "црна гора" | "montenegro" => "Montenegro"
    "bosna i hercegovina" | "bosnia and herzegovina" => "Bosnia and Herzegovina"
    "საქართველო" | "georgia" => "Georgia"
    "香港" | "hong kong" => "Hong Kong"
    "éire" | "ireland" => "Ireland"
    "lëtzebuerg" | "luxembourg" => "Luxembourg"
    "portugal" => "Portugal"
    "france" => "France"
    "united kingdom" | "uk" | "scotland" | "england" | "wales" =>
      "United Kingdom"
    "united states" | "usa" | "us" => "United States"
    "canada" => "Canada"
    "argentina" => "Argentina"
    "chile" => "Chile"
    "puerto rico" => "Puerto Rico"
    "ישראל" | "israel" => "Israel"
    "san marino" => "San Marino"
    "méxico" | "mexico" => "Mexico"
    "brasil" | "brazil" => "Brazil"
    "perú" | "peru" => "Peru"
    "한국" | "대한민국" | "south korea" => "South Korea"
    "臺灣" | "台灣" | "taiwan" => "Taiwan"
    "中国" | "china" => "China"
    "türkiye" | "turkey" => "Turkey"
    "україна" | "ukraine" => "Ukraine"
    "россия" | "russia" => "Russia"
    "македонија" | "north macedonia" => "North Macedonia"
    "shqipëria" | "albania" => "Albania"
    _ => trimmed
  }
}

///|
fn fold_non_latin_case(ch : Char) -> Char {
  let cp = ch.to_int()
  // Cyrillic uppercase А..Я (U+0410..U+042F -> +0x20), Ѐ..Џ (U+0400..U+040F -> +0x50)
  if cp >= 0x0410 && cp <= 0x042F {
    (cp + 0x20).unsafe_to_char()
  } else if cp >= 0x0400 && cp <= 0x040F {
    (cp + 0x50).unsafe_to_char()
  } else if cp >= 0x0391 && cp <= 0x03AB && cp != 0x03A2 {
    // Greek uppercase Α..Ϋ -> α..ϋ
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
fn is_combining_mark(cp : Int32) -> Bool {
  (cp >= 0x0300 && cp <= 0x036F) ||
  (cp >= 0x1AB0 && cp <= 0x1AFF) ||
  (cp >= 0x1DC0 && cp <= 0x1DFF) ||
  (cp >= 0x20D0 && cp <= 0x20FF) ||
  (cp >= 0xFE20 && cp <= 0xFE2F)
}

///|
/// Fold European Latin diacritics and ligatures (`ß -> ss`, `æ -> ae`, `œ -> oe`,
/// Icelandic, Polish, Czech, Hungarian, Romanian, Turkish, Latvian, Vietnamese) to lowercase ASCII.
/// Strips Unicode NFD combining marks, folds fullwidth ASCII, lowercases non-Latin scripts
/// (Cyrillic/Greek/etc.), and ignores emojis/symbols so names match cleanly across sources.
pub fn normalize_name(raw : String) -> String {
  let sb = StringBuilder()
  let mut last_space = true
  // Lowercase first so Cyrillic/Greek/Turkish scripts fold uniformly
  let lowered = raw.to_lower()
  for ch in lowered {
    let raw_cp = ch.to_int()
    if is_combining_mark(raw_cp) {
      continue
    }
    // Fold fullwidth ASCII forms (U+FF01..U+FF5E -> U+0021..U+007E)
    let c = if raw_cp >= 0xFF01 && raw_cp <= 0xFF5E {
      (raw_cp - 0xFEE0).unsafe_to_char().to_ascii_lowercase()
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
          let is_non_latin_word = cp >= 0x00C0 &&
            !c.is_whitespace() &&
            !c.is_control() &&
            !(cp >= 0x2000 && cp <= 0x2BFF) && // punctuation, arrows, math, dingbats, symbols
            !(cp >= 0x3000 && cp <= 0x303F) && // CJK punctuation
            !(cp >= 0xFE00 && cp <= 0xFE0F) && // variation selectors
            !(cp >= 0xFF00 && cp <= 0xFF0F) &&
            cp < 0x1F000 // emojis & supplemental symbols
          if is_non_latin_word {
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

///|
/// Compute bounded Levenshtein edit distance between two strings.
/// Returns `max_dist + 1` early if distance exceeds `max_dist`.
pub fn levenshtein_bounded(a : String, b : String, max_dist : Int32) -> Int32 {
  if max_dist < 0 {
    return 1
  }
  let ca = a.to_array()
  let cb = b.to_array()
  let la = ca.length()
  let lb = cb.length()
  if (la - lb).abs() > max_dist {
    return max_dist + 1
  }
  if la == 0 {
    return lb
  }
  if lb == 0 {
    return la
  }
  let mut prev = Array::makei(lb + 1, j => j)
  let mut curr = Array::make(lb + 1, 0)
  for i in 1..<=la {
    curr[0] = i
    let mut row_min = i
    for j in 1..<=lb {
      let cost = if ca[i - 1] == cb[j - 1] { 0 } else { 1 }
      let del = prev[j] + 1
      let ins = curr[j - 1] + 1
      let sub = prev[j - 1] + cost
      let best = if del < ins {
        if del < sub {
          del
        } else {
          sub
        }
      } else if ins < sub {
        ins
      } else {
        sub
      }
      curr[j] = best
      if best < row_min {
        row_min = best
      }
    }
    if row_min > max_dist {
      return max_dist + 1
    }
    let tmp = prev
    prev = curr
    curr = tmp
  }
  prev[lb]
}
