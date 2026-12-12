///|
/// Google Places API (New) client adapter over `WasiHttpP3Transport`.

///|
const PLACES_SEARCH_FIELD_MASK : String = "places.id,places.displayName,places.formattedAddress,places.location,places.websiteUri,places.googleMapsUri,places.primaryType,places.types,places.businessStatus,places.addressComponents"

///|
const PLACES_DETAILS_FIELD_MASK : String = "id,displayName,formattedAddress,location,websiteUri,googleMapsUri,primaryType,types,businessStatus,addressComponents"

///|
fn map_gp_error(label : String, err : @gp.ApiError) -> String raise {
  match err {
    @gp.ApiError::Transport(@runtime.TransportError::Cancelled) => {
      @asyncCore.check_cancellation()
      "\{label} request cancelled"
    }
    @gp.ApiError::Api(status~, ..) => "\{label} API returned HTTP \{status}"
    @gp.ApiError::Transport(e) => {
      @asyncCore.check_cancellation()
      "\{label} transport error: \{repr(e)}"
    }
    @gp.ApiError::Decode(message~, ..) => "\{label} decode error: \{message}"
    @gp.ApiError::InvalidParam(message~, ..) =>
      "\{label} parameter error: \{message}"
  }
}

///|
/// Fetch authoritative Google Places API (New) details by known `google_place_id`
/// using the OpenAPI-generated `GooglePlacesClient` over `WasiHttpP3Transport`.
pub async fn fetch_google_place_details(
  api_key : String,
  google_place_id : String,
) -> Result[@llm.GooglePlaceCandidate?, String] {
  if !@domain.is_safe_google_place_id(google_place_id) {
    return Err("Invalid google_place_id format")
  }
  let client = @gp.GooglePlacesClient::new(wasi_p3_transport())
  let place = client.get_place(
    place_id=google_place_id,
    x_goog_api_key=api_key,
    x_goog_field_mask=PLACES_DETAILS_FIELD_MASK,
  ) catch {
    @gp.ApiError::Api(status=404, ..) => return Ok(None)
    err => return Err(map_gp_error("Google Place Details", err))
  }
  let cand = @llm.google_place_model_to_candidate(place)
  if cand.is_empty() { Ok(None) } else { Ok(Some(cand)) }
}

///|
/// Query Google Places API (New) `places:searchText` with optional `locationBias`
/// using the OpenAPI-generated `GooglePlacesClient` over `WasiHttpP3Transport`.
pub async fn search_google_place(
  api_key : String,
  text_query : String,
  bias_lat_lng~ : (Double, Double)? = None,
) -> Result[@llm.GooglePlaceCandidate?, String] {
  let location_bias : @gpModel.LocationBias? = match bias_lat_lng {
    Some((lat, lng)) if @domain.is_valid_coords(lat, lng) =>
      Some(
        @gpModel.LocationBias::new(
          circle={
            center: @gpModel.LatLng::new(latitude=lat, longitude=lng),
            radius: 5000.0,
          },
        ),
      )
    _ => None
  }
  let req = @gpModel.SearchTextRequest::new(
    text_query=@domain.trim_truncate(text_query, 240),
    page_size=1,
    location_bias?,
  )
  let client = @gp.GooglePlacesClient::new(wasi_p3_transport())
  let resp = client.search_text(
    x_goog_api_key=api_key,
    x_goog_field_mask=PLACES_SEARCH_FIELD_MASK,
    body=req,
  ) catch {
    err => return Err(map_gp_error("Google Places", err))
  }
  let places = resp.places.unwrap_or([])
  if places.is_empty() {
    return Ok(None)
  }
  let cand = @llm.google_place_model_to_candidate(places[0])
  if cand.is_empty() { Ok(None) } else { Ok(Some(cand)) }
}
