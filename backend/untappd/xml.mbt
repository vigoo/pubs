///|
/// Linear-time XML element, attribute, and single-pass entity helpers for Untappd RSS.

///|
/// O(1)-slice helper on pre-converted `Array[Char]` (eliminates O(N * items) allocations).
fn find_in_chars(
  haystack : Array[Char],
  needle : Array[Char],
  from_idx : Int,
) -> Int? {
  let hlen = haystack.length()
  let nlen = needle.length()
  if nlen == 0 || from_idx < 0 || from_idx + nlen > hlen {
    return None
  }
  for i = from_idx; i <= hlen - nlen; i = i + 1 {
    let mut matched = true
    for j = 0; j < nlen; j = j + 1 {
      if haystack[i + j] != needle[j] {
        matched = false
        break
      }
    }
    if matched {
      return Some(i)
    }
  }
  None
}

///|
fn slice_from_chars(chars : Array[Char], start : Int, end : Int) -> String {
  let sb = StringBuilder()
  let lo = if start < 0 { 0 } else { start }
  let hi = if end > chars.length() { chars.length() } else { end }
  for i = lo; i < hi; i = i + 1 {
    sb.write_char(chars[i])
  }
  sb.to_string()
}

///|
/// Parse a numeric HTML/XML character reference body (`#39`, `#x27`, `#8217`) to `Char`.
fn parse_numeric_entity(body : String) -> Char? {
  let chars = body.to_array()
  if chars.length() < 2 || chars[0] != '#' {
    return None
  }
  let mut val = 0
  if chars[1] == 'x' || chars[1] == 'X' {
    if chars.length() < 3 || chars.length() > 8 {
      return None
    }
    for i = 2; i < chars.length(); i = i + 1 {
      let c = chars[i]
      let digit = if c >= '0' && c <= '9' {
        c.to_int() - '0'.to_int()
      } else if c >= 'a' && c <= 'f' {
        10 + c.to_int() - 'a'.to_int()
      } else if c >= 'A' && c <= 'F' {
        10 + c.to_int() - 'A'.to_int()
      } else {
        return None
      }
      val = val * 16 + digit
    }
  } else {
    if chars.length() > 8 {
      return None
    }
    for i = 1; i < chars.length(); i = i + 1 {
      let c = chars[i]
      if c >= '0' && c <= '9' {
        val = val * 10 + (c.to_int() - '0'.to_int())
      } else {
        return None
      }
    }
  }
  if val > 0 && val <= 0x10FFFF && !(val >= 0xD800 && val <= 0xDFFF) {
    Some(val.unsafe_to_char())
  } else {
    None
  }
}

///|
/// Single-pass XML/HTML entity decoder (no double-unescaping of `&amp;lt;`),
/// returning `<![CDATA[...]]>` bodies verbatim without entity decoding.
fn decode_xml_text(raw : String) -> String {
  let s = raw.trim().to_owned()
  if s.has_prefix("<![CDATA[") && s.has_suffix("]]>") {
    return s
      .strip_prefix("<![CDATA[")
      .unwrap()
      .strip_suffix("]]>")
      .unwrap()
      .trim()
      .to_owned()
  }
  let chars = s.to_array()
  let n = chars.length()
  let sb = StringBuilder()
  let mut i = 0
  while i < n {
    if chars[i] == '&' {
      let mut semi = -1
      let limit = if i + 12 < n { i + 12 } else { n }
      for j = i + 1; j < limit; j = j + 1 {
        if chars[j] == ';' {
          semi = j
          break
        }
        if chars[j] == '&' || chars[j].is_whitespace() {
          break
        }
      }
      if semi > i + 1 {
        let ent = slice_from_chars(chars, i + 1, semi)
        let decoded : Char? = match ent {
          "amp" => Some('&')
          "lt" => Some('<')
          "gt" => Some('>')
          "quot" => Some('"')
          "apos" => Some('\'')
          _ => parse_numeric_entity(ent)
        }
        if decoded is Some(ch) {
          sb.write_char(ch)
          i = semi + 1
          continue
        }
      }
    }
    sb.write_char(chars[i])
    i += 1
  }
  sb.to_string().trim().to_owned()
}

///|
/// Extract an XML element body matching `<tag>` OR `<tag attr="...">` up to `</tag>`.
fn extract_xml_tag_chars(block : Array[Char], tag : String) -> String? {
  let open_prefix = "<\{tag}".to_array()
  let close_tag = "</\{tag}>".to_array()
  let n = block.length()
  let mut search_from = 0
  for ;; {
    let start = match find_in_chars(block, open_prefix, search_from) {
      Some(s) => s
      None => return None
    }
    let after_name = start + open_prefix.length()
    if after_name >= n {
      return None
    }
    let next_ch = block[after_name]
    if next_ch == '>' ||
      next_ch == ' ' ||
      next_ch == '\t' ||
      next_ch == '\n' ||
      next_ch == '\r' ||
      next_ch == '/' {
      // Find closing '>' of the opening tag
      let mut gt = -1
      for j = after_name; j < n; j = j + 1 {
        if block[j] == '>' {
          gt = j
          break
        }
      }
      if gt < 0 {
        return None
      }
      // Self-closing tag `<tag .../>` has no body
      if gt > after_name && block[gt - 1] == '/' {
        search_from = gt + 1
        continue
      }
      let body_start = gt + 1
      match find_in_chars(block, close_tag, body_start) {
        Some(e) =>
          return Some(decode_xml_text(slice_from_chars(block, body_start, e)))
        None => return None
      }
    }
    search_from = after_name
  }
}

///|
/// Extract `<enclosure ... url="..." />` or `url='...'`, strictly bounded to the `<enclosure>` tag.
fn extract_enclosure_url_chars(block : Array[Char]) -> String? {
  let needle = "<enclosure".to_array()
  let n = block.length()
  let mut search_from = 0
  let mut start = -1
  for ;; {
    match find_in_chars(block, needle, search_from) {
      Some(s) => {
        let after = s + needle.length()
        if after >= n {
          return None
        }
        let ch = block[after]
        if ch == ' ' ||
          ch == '\t' ||
          ch == '\n' ||
          ch == '\r' ||
          ch == '>' ||
          ch == '/' {
          start = s
          break
        }
        search_from = after
      }
      None => return None
    }
  }
  let mut gt = -1
  for j = start + needle.length(); j < n; j = j + 1 {
    if block[j] == '>' {
      gt = j
      break
    }
  }
  if gt < 0 {
    return None
  }
  let tag_chars : Array[Char] = []
  for j = start; j <= gt; j = j + 1 {
    tag_chars.push(block[j])
  }
  for quote_pair in [("url=\"", '"'), ("url='", '\'')] {
    let (attr_open, qch) = quote_pair
    let open_arr = attr_open.to_array()
    let mut from = 0
    for ;; {
      match find_in_chars(tag_chars, open_arr, from) {
        Some(u_start) => {
          // Ensure attribute name boundary (preceded by whitespace, not e.g. `data-url=`)
          let boundary_ok = u_start > 0 &&
            (tag_chars[u_start - 1] == ' ' ||
              tag_chars[u_start - 1] == '\t' ||
              tag_chars[u_start - 1] == '\n' ||
              tag_chars[u_start - 1] == '\r')
          if boundary_ok {
            let val_start = u_start + open_arr.length()
            for k = val_start; k < tag_chars.length(); k = k + 1 {
              if tag_chars[k] == qch {
                let raw_url = decode_xml_text(
                  slice_from_chars(tag_chars, val_start, k),
                )
                return @domain.safe_http_url(raw_url)
              }
            }
            break
          }
          from = u_start + 1
        }
        None => break
      }
    }
  }
  None
}
