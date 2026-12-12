///|
test "parse_rows handles BOM, quotes, escaped quotes, unicode, and multiline fields" {
  let sample = "\u{FEFF}a,b,c\r\n1,\"hello, \"\"world\"\"\",\"line1\nline2\"\r\n3,Élesztő 🍺,5\n"
  let rows = @csv.parse_rows(sample)
  json_inspect(rows, content=[
    ["a", "b", "c"],
    ["1", "hello, \"world\"", "line1\nline2"],
    ["3", "Élesztő 🍺", "5"],
  ])
}

///|
test "parse_rows preserves explicit empty quoted single-column rows and empty trailing fields" {
  let sample = "col\n\"\"\nval\n"
  let rows = @csv.parse_rows(sample)
  json_inspect(rows, content=[["col"], [""], ["val"]])
  let trailing = "a,b,c\n1,2,\n"
  json_inspect(@csv.parse_rows(trailing), content=[
    ["a", "b", "c"],
    ["1", "2", ""],
  ])
}

///|
test "parse_records maps headers to fields and fills missing short rows" {
  let sample = "beer,venue,city\nIPA,\"The \"\"Black\"\" Sheep\"\n"
  let recs = @csv.parse_records(sample)
  assert_eq(recs.length(), 1)
  assert_eq(recs[0]["beer"], "IPA")
  assert_eq(recs[0]["venue"], "The \"Black\" Sheep")
  assert_eq(recs[0]["city"], "")
}

///|
test "parse_rows raises CsvError on bare or unterminated quotes instead of returning empty" {
  let raised = try {
    let _ = @csv.parse_rows("a,b\n1,7\" Single IPA\n")
    false
  } catch {
    @csv.CsvError::ParseError(_) => true
  }
  assert_true(raised)
}
