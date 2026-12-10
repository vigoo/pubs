///|
/// Render an external anchor only if the URL passes `safe_http_url`, with `escape=true`
/// so future Rabbita SPA link routing never hijacks external links.
fn safe_external_link(
  raw_url : String,
  class~ : String,
  label~ : String,
) -> @html.Html {
  match @domain.safe_http_url(raw_url) {
    Some(href) =>
      @html.a(
        class~,
        href~,
        target=Blank,
        rel="noopener noreferrer",
        escape=true,
        label,
      )
    None => @html.nothing
  }
}

///|
/// Render the right-hand slide-over detail panel for a selected place.
pub fn view_detail_panel(
  p : @domain.Place,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let cat_key = p.category.css_key()
  let badges : Array[@html.Html] = [
    @html.span(class="badge badge-\{cat_key}", [
      @html.span(
        class="dot dot-\{cat_key}",
        attrs=@html.Attrs::build().aria_hidden("true"),
        "",
      ),
      @html.span(p.category.label()),
    ]),
  ]
  if @domain.is_closed(p) {
    badges.push(@html.span(class="badge badge-closed", "Permanently Closed"))
  }
  if p.status == Included {
    badges.push(@html.span(class="badge badge-included", "Curated"))
  }
  for src in p.sources {
    badges.push(@html.span(class="badge badge-source", src.label()))
  }
  let loc_str = @domain.place_location_label(p)
  let actions : Array[@html.Html] = []
  if p.location is Some(loc) && @domain.is_valid_coords(loc.lat, loc.lng) {
    actions.push(
      @html.button(
        type_="button",
        class="action-btn primary",
        on_click=emit(FocusSelectedPlace),
        "Focus on Map",
      ),
    )
  }
  if p.google_maps_uri is Some(uri) {
    actions.push(
      safe_external_link(uri, class="action-btn", label="Google Maps ↗"),
    )
  }
  if p.website is Some(uri) {
    actions.push(
      safe_external_link(uri, class="action-btn", label="Website ↗"),
    )
  }
  let header = @html.div(class="detail-header", [
    @html.div(class="detail-top-row", [
      @html.div(class="detail-badges", badges),
      @html.button(
        type_="button",
        class="close-btn",
        title="Close details (Esc)",
        attrs=@html.Attrs::build().aria_label("Close place details"),
        on_click=emit(CloseDetail),
        "×",
      ),
    ]),
    @html.h2(class="detail-title", p.name),
    @html.p(class="detail-location", loc_str),
    match p.address {
      Some(addr) if !addr.trim().is_empty() =>
        @html.p(class="detail-address", addr)
      _ => @html.nothing
    },
    @html.div(class="detail-actions", actions),
  ])
  let sections : Array[@html.Html] = []
  // 1. Stats strip
  let hours = p.total_duration_minutes / 60.0
  let visit_stat = if p.visit_count > 0 { "\{p.visit_count}" } else { "—" }
  let beer_stat = if p.untappd_checkin_count > 0 {
    "\{p.untappd_checkin_count} (\{p.untappd_unique_beers})"
  } else {
    "—"
  }
  let third_val = match p.untappd_avg_rating {
    Some(r) => "★ \{@domain.format_one_decimal(r)}"
    None =>
      if hours >= 0.5 {
        "\{@domain.format_one_decimal(hours)}h"
      } else {
        "—"
      }
  }
  let third_lbl = match p.untappd_avg_rating {
    Some(_) => "Avg Rating"
    None => "Time Spent"
  }
  sections.push(
    @html.div(class="stats-grid", [
      @html.div(class="stat-box", [
        @html.div(class="stat-value", visit_stat),
        @html.div(class="stat-label", "Visits"),
      ]),
      @html.div(class="stat-box", [
        @html.div(class="stat-value", beer_stat),
        @html.div(class="stat-label", "Check-ins (Beers)"),
      ]),
      @html.div(class="stat-box", [
        @html.div(class="stat-value", third_val),
        @html.div(class="stat-label", third_lbl),
      ]),
    ]),
  )
  // First / Last seen date range (handles single-sided and empty/whitespace strings safely)
  let first_opt : String? = match p.first_seen {
    Some(fs) if !fs.trim().is_empty() => Some(@domain.short_date(fs))
    _ => None
  }
  let last_opt : String? = match p.last_seen {
    Some(ls) if !ls.trim().is_empty() => Some(@domain.short_date(ls))
    _ => None
  }
  let date_note : String? = match (first_opt, last_opt) {
    (Some(d1), Some(d2)) =>
      if d1 == d2 {
        Some("Visited on \{d1}")
      } else {
        Some("First seen \{d1} · Last seen \{d2}")
      }
    (Some(d1), None) => Some("Visited on \{d1}")
    (None, Some(d2)) => Some("Visited on \{d2}")
    (None, None) => None
  }
  if date_note is Some(dn) {
    sections.push(@html.div(class="meta-note", dn))
  }
  // Personal notes (populated when non-readonly editing is added)
  if p.notes is Some(note_text) && !note_text.trim().is_empty() {
    sections.push(
      @html.div([
        @html.h3(class="section-title", "Personal Notes"),
        @html.p(class="notes-card", note_text),
      ]),
    )
  }
  // 2. Exposure Travelogue Mentions
  if !p.exposure_mentions.is_empty() {
    let cards : Array[@html.Html] = []
    for m in p.exposure_mentions {
      cards.push(
        @html.div(class="story-card", [
          @html.div(class="story-header", [
            @html.span(class="story-title", m.story_title),
            @html.span(class="story-date", m.published),
          ]),
          @html.p(class="story-excerpt", "\"\{m.excerpt}\""),
          safe_external_link(
            m.story_url,
            class="story-link",
            label="Read full story on Exposure ↗",
          ),
        ]),
      )
    }
    let blog_heading = if p.exposure_mentions.length() == 1 {
      "Travel Blog Mention"
    } else {
      "Travel Blog Mentions (\{p.exposure_mentions.length()})"
    }
    sections.push(
      @html.div([
        @html.h3(class="section-title", blog_heading),
        @html.div(class="beer-list", cards),
      ]),
    )
  }
  // 3. Photos (strictly validated URLs + lazy + no-referrer + numbered alt text)
  let valid_photos : Array[String] = []
  for ph in p.photos {
    if @domain.safe_http_url(ph) is Some(safe_u) {
      valid_photos.push(safe_u)
    }
  }
  if !valid_photos.is_empty() {
    let imgs : Array[@html.Html] = []
    for idx, ph in valid_photos {
      let img_attrs = @html.Attrs::build()
        .loading("lazy")
        .referrerpolicy("no-referrer")
      imgs.push(
        @html.a(
          href=ph,
          target=Blank,
          rel="noopener noreferrer",
          escape=true,
          @html.img(
            src=ph,
            alt="\{p.name} — photo \{idx + 1}",
            class="photo-thumb",
            attrs=img_attrs,
          ),
        ),
      )
    }
    sections.push(
      @html.div([
        @html.h3(class="section-title", "Photos (\{valid_photos.length()})"),
        @html.div(class="photo-grid", imgs),
      ]),
    )
  }
  // 4. Untappd Beer Log (already pre-sorted most recent first in CatalogSnapshot)
  if !p.untappd_beers.is_empty() {
    let items : Array[@html.Html] = []
    for b in p.untappd_beers {
      let rating_el : @html.Html = match b.rating {
        Some(r) =>
          @html.span(
            class="beer-rating",
            "★ \{@domain.format_one_decimal(r)}",
          )
        None => @html.nothing
      }
      let abv_str = match b.abv {
        Some(a) if a > 0.0 => " · \{@domain.format_one_decimal(a)}%"
        _ => ""
      }
      let serve_str = match b.serving_type {
        Some(st) if !st.is_empty() => " · \{st}"
        _ => ""
      }
      let link_el : @html.Html = match b.checkin_url {
        Some(u) => safe_external_link(u, class="", label="Untappd ↗")
        None => @html.nothing
      }
      items.push(
        @html.div(class="beer-item", [
          @html.div(class="beer-top", [
            @html.span(class="beer-name", b.beer_name),
            rating_el,
          ]),
          @html.div(
            class="beer-sub",
            "\{b.brewery_name} — \{b.beer_type}\{abv_str}\{serve_str}",
          ),
          @html.div(class="beer-footer", [
            @html.span(@domain.short_date(b.created_at)),
            link_el,
          ]),
        ]),
      )
    }
    sections.push(
      @html.div([
        @html.h3(
          class="section-title",
          "Untappd Check-ins (\{p.untappd_beers.length()})",
        ),
        @html.div(class="beer-list", items),
      ]),
    )
  }
  // 5. Google type metadata
  if p.google_primary_type is Some(pt) && !pt.trim().is_empty() {
    sections.push(@html.div(class="meta-note", "Google Places category: \{pt}"))
  }
  @html.aside(
    id="detail-panel",
    class="detail-panel",
    attrs=@html.Attrs::build()
      .tabindex(-1)
      .aria_label("Place details for \{p.name}"),
    [header, @html.div(class="detail-scroll", sections)],
  )
}
