///|
/// Zero-overhead static file HTTP router serving the compiled MoonBit Rabbita SPA
/// from read-only Golem Initial Files (`/www/`) on the same origin as `/api/*`.
#derive.http_router
#derive.mount("/")
#derive.static_file("/", "/www/index.html")
#derive.static_file("/index.html", "/www/index.html")
#derive.static_file("/styles.css", "/www/styles.css")
#derive.static_file("/map_bridge.js", "/www/map_bridge.js")
#derive.static_file("/app.js", "/www/app.js")
#derive.file_response_header("referrer-policy", "same-origin")
pub struct WebAssetsAgent {}

///|
fn WebAssetsAgent::new() -> WebAssetsAgent {
  WebAssetsAgent::{ }
}
