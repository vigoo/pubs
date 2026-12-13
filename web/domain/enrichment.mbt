///|
/// A single selectable field change displayed in the AI enrichment diff card.
#derive(Debug, Eq)
pub(all) struct EnrichmentDiffRow {
  key : String
  label : String
  old_value : String
  new_value : String
}

///|
fn string_patch_diff_entry(
  key : String,
  label : String,
  current : String?,
  patch : PatchField[String],
) -> EnrichmentDiffRow? {
  let cur_str = match current {
    Some(s) if !s.trim().is_empty() => s
    _ => "—"
  }
  match patch {
    Keep => None
    Clear => Some({ key, label, old_value: cur_str, new_value: "(clear)" })
    Set(v) => Some({ key, label, old_value: cur_str, new_value: v })
  }
}

///|
/// Build the ordered list of proposed field changes for `(p, prop)`.
/// Shared between `web/state` (default selection keys) and `web/ui` (diff rows)
/// so selectable keys and rendered checkboxes never drift.
pub fn build_enrichment_diff_rows(
  p : Place,
  prop : EnrichmentProposal,
) -> Array[EnrichmentDiffRow] {
  let rows : Array[EnrichmentDiffRow] = []
  if prop.patch.name is Some(n) {
    rows.push({ key: "name", label: "Name", old_value: p.name, new_value: n })
  }
  if prop.patch.category is Some(c) {
    rows.push({
      key: "category",
      label: "Category",
      old_value: p.category.label(),
      new_value: c.label(),
    })
  }
  if prop.patch.status is Some(st) {
    rows.push({
      key: "status",
      label: "Status",
      old_value: p.status.label(),
      new_value: st.label(),
    })
  }
  if string_patch_diff_entry("city", "City", p.city, prop.patch.city) is Some(r) {
    rows.push(r)
  }
  if string_patch_diff_entry("country", "Country", p.country, prop.patch.country)
    is Some(r) {
    rows.push(r)
  }
  if string_patch_diff_entry("address", "Address", p.address, prop.patch.address)
    is Some(r) {
    rows.push(r)
  }
  match prop.patch.location {
    Keep => ()
    Clear =>
      rows.push({
        key: "location",
        label: "Coordinates",
        old_value: "Set",
        new_value: "(clear)",
      })
    Set(loc) => {
      let old_loc = match p.location {
        Some(o) => "\{format_coord(o.lat)}, \{format_coord(o.lng)}"
        None => "—"
      }
      rows.push({
        key: "location",
        label: "Coordinates",
        old_value: old_loc,
        new_value: "\{format_coord(loc.lat)}, \{format_coord(loc.lng)}",
      })
    }
  }
  if string_patch_diff_entry("website", "Website", p.website, prop.patch.website)
    is Some(r) {
    rows.push(r)
  }
  if string_patch_diff_entry(
      "business_status",
      "Business Status",
      p.business_status,
      prop.patch.business_status,
    )
    is Some(r) {
    rows.push(r)
  }
  if prop.patch.flags is Some(new_flags) {
    let old_f = if p.flags.is_empty() { "—" } else { p.flags.join(", ") }
    let new_f = if new_flags.is_empty() {
      "(none)"
    } else {
      new_flags.join(", ")
    }
    rows.push({
      key: "flags",
      label: "Flags",
      old_value: old_f,
      new_value: new_f,
    })
  }
  if string_patch_diff_entry("notes", "Notes", p.notes, prop.patch.notes)
    is Some(r) {
    rows.push(r)
  }
  // Google Places metadata updates
  if !p.id.has_prefix("google:") &&
    prop.google_place_id is Some(gpid) &&
    p.google_place_id != Some(gpid) {
    rows.push({
      key: "google_place_id",
      label: "Google Place ID",
      old_value: p.google_place_id.unwrap_or("—"),
      new_value: gpid,
    })
  }
  if prop.google_maps_uri is Some(gm) && p.google_maps_uri != Some(gm) {
    rows.push({
      key: "google_maps_uri",
      label: "Google Maps Link",
      old_value: p.google_maps_uri.unwrap_or("—"),
      new_value: gm,
    })
  }
  if prop.google_primary_type is Some(gpt) &&
    p.google_primary_type != Some(gpt) {
    rows.push({
      key: "google_primary_type",
      label: "Google Type",
      old_value: p.google_primary_type.unwrap_or("—"),
      new_value: gpt,
    })
  }
  if !prop.google_types.is_empty() && prop.google_types != p.google_types {
    let old_gt = if p.google_types.is_empty() {
      "—"
    } else {
      p.google_types.join(", ")
    }
    rows.push({
      key: "google_types",
      label: "Google Types",
      old_value: old_gt,
      new_value: prop.google_types.join(", "),
    })
  }
  rows
}

///|
/// Return the ordered canonical field keys proposed by `prop` against `p`.
pub fn proposed_enrichment_keys(
  p : Place,
  prop : EnrichmentProposal,
) -> Array[String] {
  build_enrichment_diff_rows(p, prop).map(r => r.key)
}
