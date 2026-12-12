///|
/// Bounded WASI HTTP Preview 3 transport adapter bridging Golem's `wasi:http@0.3.0`
/// bindings into `vigoo/openapi_client_runtime/transport/wasi_http_p3` for all
/// OpenAPI-generated backend clients (`GooglePlacesClient`, `GeminiClient`,
/// `OpenAiClient`, `AnthropicClient`), plus a shared `http_get_text` helper for
/// non-OpenAPI XML feeds (Untappd RSS).
///
/// Guarantees:
/// - RFC 9110 header name/value validation and strict authority/path validation
/// - Real WASI `RequestOptions` timeouts (`connect`, `first-byte`, `between-bytes`) with safe cleanup
/// - Accurate WASI `ErrorCode` timeout classification (`WasiP3Error::Timeout`)
/// - Safe WASI resource lifecycle (`options`/`request` dropped on pre-send error, `Fields` dropped after `copy_all`, `incoming` dropped before `completed` via LIFO defer)
/// - Cooperative cancellation propagation (`@asyncCore.check_cancellation()`)
/// - Overflow-safe response byte cap (`DEFAULT_MAX_HTTP_RESPONSE_BYTES = 2 MiB`)
/// - 4xx/5xx status preservation if upstream closes request body stream early.

///|
const DEFAULT_MAX_HTTP_RESPONSE_BYTES : Int = 2_097_152

///|
const DEFAULT_CONNECT_TIMEOUT_MS : UInt64 = 10_000UL

///|
const DEFAULT_FIRST_BYTE_TIMEOUT_MS : UInt64 = 45_000UL

///|
const DEFAULT_BETWEEN_BYTES_TIMEOUT_MS : UInt64 = 15_000UL

///|
const RSS_FIRST_BYTE_TIMEOUT_NS : UInt64 = 20_000_000_000UL

///|
fn is_valid_header_value_bytes(raw : Bytes) -> Bool {
  for i = 0; i < raw.length(); i = i + 1 {
    let b = raw[i].to_int()
    // Reject NUL, CR, LF, other ASCII controls (except HTAB 0x09), and DEL (0x7F)
    if (b < 0x20 && b != 0x09) || b == 0x7F {
      return false
    }
  }
  true
}

///|
fn is_valid_request_path(path : String) -> Bool {
  if path.is_empty() || !path.has_prefix("/") {
    return false
  }
  for i = 0; i < path.length(); i = i + 1 {
    let c = path.code_unit_at(i).to_int()
    if c <= 0x20 || c == 0x7F || c == 0x23 || c == 0x5C {
      // Reject whitespace, controls, '#', and '\'
      return false
    }
  }
  true
}

///|
fn map_wasi_error_code(err : @http.ErrorCode, context : String) -> @wasiP3.WasiP3Error {
  match err {
    DnsTimeout
    | ConnectionTimeout
    | ConnectionReadTimeout
    | ConnectionWriteTimeout
    | HttpResponseTimeout =>
      @wasiP3.WasiP3Error::Timeout("\{context}: upstream timed out")
    HttpRequestUriInvalid | HttpRequestUriTooLong =>
      @wasiP3.WasiP3Error::InvalidUrl("\{context}: invalid request URI")
    HttpRequestMethodInvalid
    | HttpProtocolError
    | HttpResponseIncomplete
    | HttpResponseTransferCoding(_)
    | HttpResponseContentCoding(_)
    | HttpUpgradeFailed
    | LoopDetected =>
      @wasiP3.WasiP3Error::Protocol("\{context}: HTTP protocol error")
    _ => @wasiP3.WasiP3Error::Network("\{context}: upstream transport failed")
  }
}

///|
fn map_wasi_method(m : @wasiP3.WasiP3Method) -> @http.Method {
  match m {
    Get => @http.Method::Get
    Head => @http.Method::Head
    Post => @http.Method::Post
    Put => @http.Method::Put
    Delete => @http.Method::Delete
    Connect => @http.Method::Connect
    Options => @http.Method::Options
    Trace => @http.Method::Trace
    Patch => @http.Method::Patch
    Other(s) => @http.Method::Other(s)
  }
}

///|
fn map_wasi_scheme(s : @wasiP3.WasiP3Scheme) -> @http.Scheme {
  match s {
    Http => @http.Scheme::Http
    Https => @http.Scheme::Https
    Other(other) => @http.Scheme::Other(other)
  }
}

///|
fn copy_and_drop_fields(fields : @http.Fields) -> Array[(String, Bytes)] {
  defer fields.drop()
  let raw = fields.copy_all()
  let out : Array[(String, Bytes)] = []
  for entry in raw {
    let (k, v) = entry
    out.push((k, Bytes::from_array(v[:])))
  }
  out
}

///|
/// Core bounded WASI HTTP Preview 3 request executor shared by `wasi_p3_transport()`
/// and `http_get_text`.
#warnings("-cancellable_defer")
async fn execute_wasi_p3(
  req : @wasiP3.WasiP3Request,
  max_bytes : Int,
) -> @wasiP3.WasiP3Response raise @wasiP3.WasiP3Error {
  if max_bytes <= 0 {
    raise @wasiP3.WasiP3Error::Protocol("HTTP max_bytes must be positive")
  }
  if !@runtime.is_valid_authority(req.authority) {
    raise @wasiP3.WasiP3Error::InvalidUrl("Invalid HTTP authority")
  }
  if !is_valid_request_path(req.path_with_query) {
    raise @wasiP3.WasiP3Error::InvalidUrl("Invalid HTTP request path")
  }
  let hdr_list : Array[(String, FixedArray[Byte])] = []
  for pair in req.headers {
    let (k, v) = pair
    if !@runtime.is_valid_http_token(k) {
      raise @wasiP3.WasiP3Error::Header("Invalid HTTP header name")
    }
    if !is_valid_header_value_bytes(v) {
      raise @wasiP3.WasiP3Error::Header("Invalid HTTP header value")
    }
    hdr_list.push((k, Bytes::to_fixedarray(v)))
  }
  let headers = match @http.Fields::from_list(hdr_list) {
    Ok(h) => h
    Err(_) =>
      raise @wasiP3.WasiP3Error::Header("Failed to construct HTTP headers")
  }
  let mut headers_moved = false
  defer {
    if !headers_moved {
      headers.drop()
    }
  }
  let has_any_timeout = req.connect_timeout_ns is Some(_) ||
    req.first_byte_timeout_ns is Some(_) ||
    req.between_bytes_timeout_ns is Some(_)
  let req_options : @http.RequestOptions? = if has_any_timeout {
    let opts = @http.RequestOptions::request_options()
    let mut opts_ok = false
    defer {
      if !opts_ok {
        opts.drop()
      }
    }
    if req.connect_timeout_ns is Some(ns) {
      if opts.set_connect_timeout(Some(ns)) is Err(_) {
        raise @wasiP3.WasiP3Error::Protocol("Failed to set connect timeout")
      }
    }
    if req.first_byte_timeout_ns is Some(ns) {
      if opts.set_first_byte_timeout(Some(ns)) is Err(_) {
        raise @wasiP3.WasiP3Error::Protocol("Failed to set first-byte timeout")
      }
    }
    if req.between_bytes_timeout_ns is Some(ns) {
      if opts.set_between_bytes_timeout(Some(ns)) is Err(_) {
        raise @wasiP3.WasiP3Error::Protocol(
          "Failed to set between-bytes timeout",
        )
      }
    }
    opts_ok = true
    Some(opts)
  } else {
    None
  }
  let contents : @http.Stream[Byte]? = match req.body {
    Some(payload) if !payload.is_empty() => {
      let encoded = Bytes::to_fixedarray(payload)
      Some(
        @http.Stream::produce(async fn(sink) {
          if sink.write_all(encoded[:]) {
            sink.close()
          }
        }),
      )
    }
    _ => None
  }
  headers_moved = true
  let (request, sent) = @http.Request::new(
    headers,
    contents,
    @http.Future::ready(Ok(None)),
    req_options,
  )
  defer (@asyncCore.protect_from_cancel(() => sent.drop()) catch { _ => () })
  let mut request_sent = false
  defer {
    if !request_sent {
      request.drop()
    }
  }
  if request.set_method(map_wasi_method(req.http_method)) is Err(_) {
    raise @wasiP3.WasiP3Error::Protocol("Failed to set HTTP method")
  }
  if request.set_scheme(Some(map_wasi_scheme(req.scheme))) is Err(_) {
    raise @wasiP3.WasiP3Error::InvalidUrl("Failed to set HTTP scheme")
  }
  if request.set_authority(Some(req.authority)) is Err(_) {
    raise @wasiP3.WasiP3Error::InvalidUrl("Failed to set HTTP authority")
  }
  if request.set_path_with_query(Some(req.path_with_query)) is Err(_) {
    raise @wasiP3.WasiP3Error::InvalidUrl("Failed to set HTTP path")
  }
  request_sent = true
  let send_res = try @http.send(request) catch {
    _ if @asyncCore.is_being_cancelled() => raise @wasiP3.WasiP3Error::Cancelled
    _ => raise @wasiP3.WasiP3Error::Network("Upstream HTTP transport aborted")
  }
  let response = match send_res {
    Ok(r) => r
    Err(code) => raise map_wasi_error_code(code, "Upstream HTTP send")
  }
  let status_int = response.get_status_code().reinterpret_as_int()
  let status_u16 = status_int.to_uint16()
  let resp_headers = copy_and_drop_fields(response.get_headers())
  let (incoming, completed) = @http.Response::consume_body(
    response,
    @http.Future::ready(Ok(())),
  )
  // Register `completed` before `incoming` so LIFO defer drops `incoming` FIRST
  defer (@asyncCore.protect_from_cancel(() => completed.drop()) catch {
    _ => ()
  })
  defer (@asyncCore.protect_from_cancel(() => incoming.drop()) catch {
    _ => ()
  })
  let bytes : Array[Byte] = []
  let mut exceeded = false
  for ;; {
    let chunk_opt = try incoming.read(65536) catch {
      _ if @asyncCore.is_being_cancelled() =>
        raise @wasiP3.WasiP3Error::Cancelled
      _ =>
        raise @wasiP3.WasiP3Error::Network(
          "Upstream HTTP response stream aborted",
        )
    }
    match chunk_opt {
      Some(chunk) => {
        if chunk.length() > max_bytes - bytes.length() {
          exceeded = true
          break
        }
        for b in chunk {
          bytes.push(b)
        }
      }
      None => break
    }
  }
  if exceeded {
    raise @wasiP3.WasiP3Error::Protocol(
      "Upstream HTTP response exceeded maximum size (\{max_bytes} bytes)",
    )
  }
  let completed_res = try completed.get() catch {
    _ if @asyncCore.is_being_cancelled() => raise @wasiP3.WasiP3Error::Cancelled
    _ =>
      raise @wasiP3.WasiP3Error::Network(
        "Upstream HTTP response completion aborted",
      )
  }
  let trailers : Array[(String, Bytes)] = match completed_res {
    Err(code) =>
      raise map_wasi_error_code(code, "Upstream HTTP response stream")
    Ok(Some(tr)) => copy_and_drop_fields(tr)
    Ok(None) => []
  }
  // If upstream returned 4xx/5xx early, preserve status even if server closed request body stream early
  let sent_res = try sent.get() catch {
    _ if @asyncCore.is_being_cancelled() => raise @wasiP3.WasiP3Error::Cancelled
    _ =>
      if status_int >= 400 {
        return {
          status: status_u16,
          headers: resp_headers,
          trailers,
          body: Bytes::from_array(bytes),
        }
      } else {
        raise @wasiP3.WasiP3Error::Network(
          "Upstream HTTP request transmission aborted",
        )
      }
  }
  match sent_res {
    Err(code) if status_int < 400 =>
      raise map_wasi_error_code(code, "Upstream HTTP request body transmission")
    _ => ()
  }
  {
    status: status_u16,
    headers: resp_headers,
    trailers,
    body: Bytes::from_array(bytes),
  }
}

///|
/// Construct a `WasiHttpP3Transport` usable by any `openapi-moonbit` generated client,
/// configured with bounded default connect/first-byte/between-bytes timeouts.
pub fn wasi_p3_transport(
  max_bytes~ : Int = DEFAULT_MAX_HTTP_RESPONSE_BYTES,
  connect_timeout_ms~ : UInt64 = DEFAULT_CONNECT_TIMEOUT_MS,
  first_byte_timeout_ms~ : UInt64 = DEFAULT_FIRST_BYTE_TIMEOUT_MS,
  between_bytes_timeout_ms~ : UInt64 = DEFAULT_BETWEEN_BYTES_TIMEOUT_MS,
) -> @wasiP3.WasiHttpP3Transport[@wasiP3.WasiP3ClientFn] {
  @wasiP3.WasiHttpP3Transport::from_fn(
    async fn(req) raise @wasiP3.WasiP3Error {
      execute_wasi_p3(req, max_bytes)
    },
    connect_timeout_ms~,
    first_byte_timeout_ms~,
    between_bytes_timeout_ms~,
  )
}

///|
/// Send an HTTP(S) GET request and return `(status_code, utf8_body)`.
/// Used by `SyncAgent` for non-OpenAPI Untappd personal RSS XML feeds.
/// Propagates cooperative cancellation so scheduled ticks never record a
/// cancellation as a network failure.
pub async fn http_get_text(
  is_https : Bool,
  authority : String,
  path : String,
  extra_headers : Array[(String, String)],
  max_bytes~ : Int = DEFAULT_MAX_HTTP_RESPONSE_BYTES,
) -> Result[(Int, String), String] {
  let hdrs : Array[(String, Bytes)] = []
  for pair in extra_headers {
    let (k, v) = pair
    if !@runtime.is_valid_http_token(k) || !@runtime.is_valid_header_value(v) {
      return Err("Invalid HTTP header")
    }
    hdrs.push((k, @utf8.encode(v[:])))
  }
  let req : @wasiP3.WasiP3Request = {
    http_method: Get,
    scheme: if is_https { Https } else { Http },
    authority,
    path_with_query: path,
    headers: hdrs,
    body: None,
    connect_timeout_ns: Some(DEFAULT_CONNECT_TIMEOUT_MS * 1_000_000UL),
    first_byte_timeout_ns: Some(RSS_FIRST_BYTE_TIMEOUT_NS),
    between_bytes_timeout_ns: Some(
      DEFAULT_BETWEEN_BYTES_TIMEOUT_MS * 1_000_000UL,
    ),
  }
  let resp = execute_wasi_p3(req, max_bytes) catch {
    @wasiP3.WasiP3Error::Cancelled => {
      @asyncCore.check_cancellation()
      return Err("HTTP request cancelled")
    }
    @wasiP3.WasiP3Error::InvalidUrl(m) => {
      @asyncCore.check_cancellation()
      return Err(m)
    }
    @wasiP3.WasiP3Error::Network(m) => {
      @asyncCore.check_cancellation()
      return Err(m)
    }
    @wasiP3.WasiP3Error::Protocol(m) => {
      @asyncCore.check_cancellation()
      return Err(m)
    }
    @wasiP3.WasiP3Error::Header(m) => {
      @asyncCore.check_cancellation()
      return Err(m)
    }
    @wasiP3.WasiP3Error::Timeout(m) => {
      @asyncCore.check_cancellation()
      return Err(m)
    }
  }
  Ok((resp.status.to_int(), @utf8.decode_lossy(resp.body[:])))
}
