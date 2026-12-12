///|
/// Strongly typed domain key wrappers preventing accidental transposition of
/// `PlaceId`, `CountryKey`, and `TownKey` strings across agent RPC boundaries.

///|
#derive(Debug, Eq, Hash)
pub struct PlaceId(String)

///|
pub fn PlaceId::parse(raw : String) -> Result[PlaceId, String] {
  let trimmed = raw.trim().to_owned()
  if is_safe_place_id(trimmed) {
    Ok(PlaceId(trimmed))
  } else {
    Err(
      "Venue id must be non-empty and contain no whitespace, control chars, '/', '?', '#', or '%'",
    )
  }
}

///|
pub fn PlaceId::from_trusted(raw : String) -> PlaceId {
  PlaceId(raw)
}

///|
pub fn PlaceId::as_str(self : PlaceId) -> String {
  self.0
}

///|
#derive(Debug, Eq, Hash)
pub struct CountryKey(String)

///|
pub fn CountryKey::from_name(country_name : String) -> CountryKey {
  let s = slug_key(country_name)
  CountryKey(if s.is_empty() { "unknown" } else { s })
}

///|
pub fn CountryKey::from_raw(raw : String) -> CountryKey {
  CountryKey(raw)
}

///|
pub fn CountryKey::as_str(self : CountryKey) -> String {
  self.0
}

///|
#derive(Debug, Eq, Hash)
pub struct TownKey(String)

///|
pub fn TownKey::from_name(town_name : String) -> TownKey {
  let s = slug_key(town_name)
  TownKey(if s.is_empty() { "unspecified" } else { s })
}

///|
pub fn TownKey::from_raw(raw : String) -> TownKey {
  TownKey(raw)
}

///|
pub fn TownKey::as_str(self : TownKey) -> String {
  self.0
}
