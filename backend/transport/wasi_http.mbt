///|
/// Bounded WASI HTTP Preview 3 transport adapter bridging Golem's `wasi:http@0.3.0`
/// bindings into `vigoo/openapi_client_runtime/transport/wasi_http_p3` for all
/// OpenAPI-generated backend clients (`GooglePlacesClient`, `GeminiClient`,
/// `OpenAiClient`, `AnthropicClient`) and `SyncAgent`'s `http_get_text` helper.
///
/// URL parsing, RFC 9110 header validation, hop-by-hop stripping, and ms->ns timeout
/// conversion are delegated to `WasiHttpP3Transport`; this module only bridges the
/// component-owned `golem_sdk/http` WASI Preview 3 resources, stream/future LIFO
/// drop lifecycle, 2 MiB response byte cap, and cooperative cancellation.

///|
const DEFAULT_MAX_HTTP_RESPONSE_BYTES : Int = 2_097_152

///|
const DEFAULT_CONNECT_TIMEOUT_MS : UInt64 = 10_000UL

///|
const DEFAULT_FIRST_BYTE_TIMEOUT_MS : UInt64 = 45_000UL

///|
const DEFAULT_BETWEEN_BYTES_TIMEOUT_MS : UInt64 = 15_000UL

///|
const RSS_FIRST_BYTE_TIMEOUT_MS : UInt64 = 20_000UL

///|
fn map_wasi_error_code(
  err : @http.ErrorCode,
  context : String,
) -> @wasiP3.WasiP3Error {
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
/// Core bounded WASI HTTP Preview 3 executor bridging `WasiP3Request` to Golem's
/// `wasi:http@0.3.0` (`golem_sdk/http`) bindings with safe LIFO resource cleanup.
#warnings("-cancellable_defer")
async fn execute_wasi_p3(
  req : @wasiP3.WasiP3Request,
  max_bytes : Int,
) -> @wasiP3.WasiP3Response raise @wasiP3.WasiP3Error {
  if max_bytes <= 0 {
    raise @wasiP3.WasiP3Error::Protocol("HTTP max_bytes must be positive")
  }
  let hdr_list : Array[(String, FixedArray[Byte])] = req.headers.map(pair => {
    (pair.0, Bytes::to_fixedarray(pair.1))
  })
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
/// Send an HTTP(S) GET request via `WasiHttpP3Transport` and return `(status_code, utf8_body)`.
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
  if !path.has_prefix("/") {
    return Err("HTTP path must start with '/'")
  }
  let scheme = if is_https { "https" } else { "http" }
  let req = @runtime.Request::new(
    http_method="GET",
    url="\{scheme}://\{authority}\{path}",
  )
  for pair in extra_headers {
    let _ = req.with_header(pair.0, pair.1)
  }
  let transport = wasi_p3_transport(
    max_bytes~,
    first_byte_timeout_ms=RSS_FIRST_BYTE_TIMEOUT_MS,
  )
  let resp = transport.send(req) catch {
    err => {
      @asyncCore.check_cancellation()
      return Err(
        match err {
          @runtime.TransportError::Timeout => "HTTP request timed out"
          @runtime.TransportError::Cancelled => "HTTP request cancelled"
          @runtime.TransportError::InvalidUrl(m) => m
          @runtime.TransportError::Network(m) => m
          @runtime.TransportError::Protocol(m) => m
        },
      )
    }
  }
  Ok((resp.status(), @utf8.decode_lossy(resp.body()[:])))
}
