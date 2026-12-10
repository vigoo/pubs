///|
/// Parse RFC 4180 CSV content into rows of string fields.
/// Strips an optional leading UTF-8 BOM and scans UTF-16 code units directly
/// without allocating a full-file `Array[Char]`.
pub fn parse_rows(input : String) -> Array[Array[String]] {
  let clean : StringView = if input.has_prefix("\u{FEFF}") {
    input.strip_prefix("\u{FEFF}").unwrap()
  } else {
    input[:]
  }
  let len = clean.length()
  let rows : Array[Array[String]] = []
  let mut row : Array[String] = []
  let field = StringBuilder()
  let mut in_quotes = false
  let mut field_started = false
  let mut was_quoted = false
  let mut i = 0
  while i < len {
    let cu = clean[i]
    if in_quotes {
      if cu == '"' {
        if i + 1 < len && clean[i + 1] == '"' {
          field.write_char('"')
          i += 2
          continue
        } else {
          in_quotes = false
          i += 1
          continue
        }
      } else {
        // Copy a run of non-quote code units in bulk via StringView slice
        let run_start = i
        while i < len && clean[i] != '"' {
          i += 1
        }
        if clean.get_view(start=run_start, end=i) is Some(seg) {
          field.write_stringview(seg)
        }
        continue
      }
    } else if !field_started && cu == '"' {
      in_quotes = true
      field_started = true
      was_quoted = true
      i += 1
      continue
    } else if cu == ',' {
      row.push(field.to_string())
      field.reset()
      field_started = false
      was_quoted = false
      i += 1
      continue
    } else if cu == '\r' || cu == '\n' {
      if cu == '\r' && i + 1 < len && clean[i + 1] == '\n' {
        i += 2
      } else {
        i += 1
      }
      row.push(field.to_string())
      field.reset()
      if !(row.length() == 1 && row[0].is_empty() && !was_quoted) {
        rows.push(row)
      }
      field_started = false
      was_quoted = false
      row = []
      continue
    } else {
      let run_start = i
      while i < len && clean[i] != ',' && clean[i] != '\r' && clean[i] != '\n' {
        i += 1
      }
      if clean.get_view(start=run_start, end=i) is Some(seg) {
        field.write_stringview(seg)
      }
      field_started = true
      continue
    }
  }
  if field_started || row.length() > 0 {
    row.push(field.to_string())
    if !(row.length() == 1 && row[0].is_empty() && !was_quoted) {
      rows.push(row)
    }
  }
  rows
}

///|
/// Parse CSV with the first row treated as column headers.
pub fn parse_records(input : String) -> Array[Map[String, String]] {
  let rows = parse_rows(input)
  guard rows.length() >= 2 else { return [] }
  let headers = rows[0].map(h => h.trim().to_owned())
  let records : Array[Map[String, String]] = []
  for r in 1..<rows.length() {
    let row = rows[r]
    let rec : Map[String, String] = Map([])
    for c in 0..<headers.length() {
      let val = if c < row.length() { row[c] } else { "" }
      rec[headers[c]] = val
    }
    records.push(rec)
  }
  records
}
