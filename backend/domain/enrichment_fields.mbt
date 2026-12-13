///|
/// Canonical field keys supported by selective `ApplyEnrichmentRequest.selected_fields`.
pub fn is_valid_enrichment_field(key : String) -> Bool {
  match key {
    "name"
    | "category"
    | "status"
    | "city"
    | "country"
    | "address"
    | "location"
    | "website"
    | "business_status"
    | "flags"
    | "notes"
    | "google_place_id"
    | "google_maps_uri"
    | "google_primary_type"
    | "google_types" => true
    _ => false
  }
}

///|
/// Normalize and validate an optional `selected_fields` list.
/// - `None` means apply all proposed fields.
/// - `Some(raw)` trims, validates against the allowlist, deduplicates while preserving order,
///   and rejects empty selections.
pub fn normalize_selected_enrichment_fields(
  selected : Array[String]?,
) -> Result[Array[String]?, String] {
  match selected {
    None => Ok(None)
    Some(raw) => {
      let clean : Array[String] = []
      for item in raw {
        let key = item.trim().to_owned()
        if key.is_empty() {
          continue
        }
        if !is_valid_enrichment_field(key) {
          return Err("Unknown enrichment field '\{key}'")
        }
        if !clean.contains(key) {
          clean.push(key)
        }
      }
      if clean.is_empty() {
        return Err("Select at least one proposed field to apply")
      }
      Ok(Some(clean))
    }
  }
}

///|
/// Return true when `key` is selected (`None` selects all fields).
pub fn enrichment_field_selected(
  selected : Array[String]?,
  key : String,
) -> Bool {
  match selected {
    None => true
    Some(keys) => keys.contains(key)
  }
}
