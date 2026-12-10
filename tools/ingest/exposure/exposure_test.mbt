///|
test "parse_exposure decodes valid JSON and returns typed error on invalid JSON" {
  let sample =
    #|{
    #|  "source": "https://vigoo.exposure.co",
    #|  "scanned_at": "2026-12-10",
    #|  "total_stories": 1,
    #|  "stories": [],
    #|  "mentions": []
    #|}
  let ds = @exposure.parse_exposure(sample)
  assert_eq(ds.total_stories, 1)
  try @exposure.parse_exposure("{bad") catch {
    @exposure.ExposureError::JsonParseError(_) => ()
    _ => fail("expected JsonParseError")
  } noraise {
    _ => fail("expected error")
  }
}
