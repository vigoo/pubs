///|
test "parse_timeline aggregates visits, skips Home/Work, and parses trips" {
  let sample =
    #|[
    #|  {
    #|    "startTime": "2024-06-08T10:00:00Z",
    #|    "endTime": "2024-06-08T11:30:00Z",
    #|    "visit": {
    #|      "hierarchyLevel": "0",
    #|      "topCandidate": {
    #|        "placeID": "ChIJ_PUB",
    #|        "placeLocation": "geo:47.5,19.05",
    #|        "semanticType": "Unknown",
    #|        "probability": "0.9"
    #|      }
    #|    }
    #|  },
    #|  {
    #|    "startTime": "2024-06-08T08:00:00Z",
    #|    "endTime": "2024-06-08T09:00:00Z",
    #|    "visit": {
    #|      "hierarchyLevel": "0",
    #|      "topCandidate": {
    #|        "placeID": "ChIJ_HOME",
    #|        "placeLocation": "geo:47.8,19.1",
    #|        "semanticType": "Home",
    #|        "probability": "0.99"
    #|      }
    #|    }
    #|  },
    #|  {
    #|    "startTime": "2024-06-07T00:00:00Z",
    #|    "endTime": "2024-06-10T00:00:00Z",
    #|    "timelineMemory": {
    #|      "distanceFromOriginKms": "250",
    #|      "destinations": [{"identifier": "ChIJ_PUB"}]
    #|    }
    #|  }
    #|]
  let ds = @timeline.parse_timeline(sample)
  assert_eq(ds.places.length(), 1)
  assert_eq(ds.total_visits, 1)
  assert_eq(ds.skipped_home_work_places, 1)
  assert_eq(ds.skipped_home_work_visits, 1)
  assert_eq(ds.trips.length(), 1)
  assert_eq(ds.places[0].place_id, "ChIJ_PUB")
  assert_true((ds.places[0].total_duration_minutes - 90.0).abs() < 0.01)
}

///|
test "parse_timeline raises TimelineError on non-array root" {
  try @timeline.parse_timeline("{\"not\": \"array\"}") catch {
    @timeline.TimelineError::InvalidRootFormat(_) => ()
    _ => fail("expected InvalidRootFormat")
  } noraise {
    _ => fail("expected error")
  }
}
