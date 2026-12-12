///|
test "parse_exposure decodes valid JSON including explicit null optionals and returns typed error on invalid JSON" {
  let sample =
    #|{
    #|  "source": "https://vigoo.exposure.co",
    #|  "scanned_at": "2026-12-10",
    #|  "total_stories": 1,
    #|  "stories": [
    #|    {
    #|      "slug": "livorno-trip",
    #|      "title": "Livorno",
    #|      "url": "https://vigoo.exposure.co/livorno",
    #|      "published": "2026-12-01",
    #|      "cover_image": null
    #|    }
    #|  ],
    #|  "mentions": [
    #|    {
    #|      "id": "m1",
    #|      "name": "Piano B",
    #|      "named": true,
    #|      "category": "craft_beer",
    #|      "city": "Livorno",
    #|      "country": "Italy",
    #|      "story_slug": "livorno-trip",
    #|      "story_title": "Livorno",
    #|      "story_url": "https://vigoo.exposure.co/livorno",
    #|      "published": "2026-12-01",
    #|      "website": null,
    #|      "excerpt": "Great craft beer pub"
    #|    }
    #|  ]
    #|}
  let ds = @exposure.parse_exposure(sample)
  assert_eq(ds.total_stories, 1)
  assert_eq(ds.stories[0].cover_image, None)
  assert_eq(ds.mentions[0].website, None)
  try @exposure.parse_exposure("{bad") catch {
    @exposure.ExposureError::JsonParseError(_) => ()
    _ => fail("expected JsonParseError")
  } noraise {
    _ => fail("expected error")
  }
}
