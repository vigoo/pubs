///|
/// Typed error raised when RFC 4180 CSV parsing fails (e.g. bare quote, unterminated quote, size cap).
#derive(Debug, Eq)
pub(all) suberror CsvError {
  ParseError(String)
}

///|
/// Parse RFC 4180 CSV content into rows of string fields via `moonbitstack/mooncsv`.
/// Strips an optional leading UTF-8 BOM and permits ragged rows (`flexible_arity: true`).
/// Raises `CsvError::ParseError` instead of silently dropping data on malformed CSV.
pub fn parse_rows(input : String) -> Array[Array[String]] raise CsvError {
  let clean : StringView = match input.strip_prefix("\u{FEFF}") {
    Some(rest) => rest
    None => input[:]
  }
  let dialect : @mooncsv.Dialect = {
    ..@mooncsv.Dialect::csv(),
    has_header: false,
    flexible_arity: true,
    max_field_bytes: 1_048_576,
    max_record_bytes: 4_194_304,
  }
  let (_, records) = @mooncsv.parse_string(clean, dialect~) catch {
    err => raise CsvError::ParseError("Failed to parse CSV: \{err}")
  }
  records.map(rec => rec.fields().to_owned())
}

///|
/// Parse CSV with the first row treated as column headers.
pub fn parse_records(
  input : String,
) -> Array[Map[String, String]] raise CsvError {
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
