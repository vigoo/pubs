///|
/// Errors raised when parsing a curated `exposure-mentions.json` file.
#derive(Debug, Eq)
pub(all) suberror ExposureError {
  JsonParseError(String)
  JsonDecodeError(String)
}

///|
/// Recursively strip `null`-valued object fields before decoding with MoonBit's
/// `#derive(FromJson)` so human-edited JSON files containing `"website": null`
/// or `"cover_image": null` decode cleanly into `Option::None`.
fn strip_null_object_fields(j : Json) -> Json {
  match j {
    Object(map) => {
      let out : Map[String, Json] = Map([])
      for k, v in map {
        if !(v is Null) {
          out[k] = strip_null_object_fields(v)
        }
      }
      Json::object(out)
    }
    Array(arr) => Json::array(arr.map(strip_null_object_fields))
    other => other
  }
}

///|
/// Parse the curated `exposure-mentions.json` dataset.
pub fn parse_exposure(
  raw_json : String,
) -> @model.ExposureDataset raise ExposureError {
  let j = @json.parse(raw_json) catch {
    e => raise ExposureError::JsonParseError(e.to_string())
  }
  let normalized = strip_null_object_fields(j)
  @json.from_json(normalized) catch {
    e => raise ExposureError::JsonDecodeError(e.to_string())
  }
}
