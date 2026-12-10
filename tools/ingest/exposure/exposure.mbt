///|
/// Errors raised when parsing a curated `exposure-mentions.json` file.
#derive(Debug, Eq)
pub(all) suberror ExposureError {
  JsonParseError(String)
  JsonDecodeError(String)
}

///|
/// Parse the curated `exposure-mentions.json` dataset.
pub fn parse_exposure(
  raw_json : String,
) -> @model.ExposureDataset raise ExposureError {
  let j = @json.parse(raw_json) catch {
    e => raise ExposureError::JsonParseError(e.to_string())
  }
  @json.from_json(j) catch {
    e => raise ExposureError::JsonDecodeError(e.to_string())
  }
}
