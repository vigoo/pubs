///|
/// Pure DOM interaction helpers (focus management, sidebar scroll, body CSS state,
/// and smart Escape key handling), kept cleanly separate from `map_port`.
extern "js" fn ffi_scroll_sidebar_to_place(place_id : String) -> Unit =
  #|(placeId) => {
  #|  if (!placeId) return;
  #|  const esc = (typeof CSS !== "undefined" && typeof CSS.escape === "function")
  #|    ? CSS.escape(placeId)
  #|    : String(placeId).replace(/["\\]/g, "\\$&");
  #|  const el = document.querySelector(`[data-place-id="${esc}"]`);
  #|  if (el && typeof el.scrollIntoView === "function") {
  #|    const reduced = typeof window.matchMedia === "function" &&
  #|      window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  #|    el.scrollIntoView({ block: "nearest", behavior: reduced ? "auto" : "smooth" });
  #|  }
  #|}

///|
extern "js" fn ffi_focus_detail_panel() -> Unit =
  #|() => {
  #|  const el = document.getElementById("detail-panel");
  #|  if (el && typeof el.focus === "function") {
  #|    el.focus({ preventScroll: true });
  #|  }
  #|}

///|
extern "js" fn ffi_focus_place_card(place_id : String) -> Unit =
  #|(placeId) => {
  #|  if (!placeId) return;
  #|  const esc = (typeof CSS !== "undefined" && typeof CSS.escape === "function")
  #|    ? CSS.escape(placeId)
  #|    : String(placeId).replace(/["\\]/g, "\\$&");
  #|  const el = document.querySelector(`[data-place-id="${esc}"]`);
  #|  if (el && typeof el.focus === "function") {
  #|    el.focus({ preventScroll: true });
  #|  }
  #|}

///|
extern "js" fn ffi_set_body_detail_open(open : Bool) -> Unit =
  #|(open) => {
  #|  if (document && document.body) {
  #|    document.body.classList.toggle("detail-open", !!open);
  #|  }
  #|}

///|
/// Attach a global `Escape` listener that ignores IME composition and form inputs
/// (`<input>`, `<textarea>`, `<select>`, `contentEditable`), returning a teardown function.
extern "js" fn ffi_on_escape_key(cb : () -> Unit) -> () -> Unit =
  #|(cb) => {
  #|  const handler = (ev) => {
  #|    if (ev.key !== "Escape" || ev.isComposing) return;
  #|    const active = document.activeElement;
  #|    if (active) {
  #|      const tag = (active.tagName || "").toUpperCase();
  #|      if (tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT" || active.isContentEditable) {
  #|        return;
  #|      }
  #|    }
  #|    cb();
  #|  };
  #|  window.addEventListener("keydown", handler);
  #|  return () => window.removeEventListener("keydown", handler);
  #|}

///|
pub fn scroll_sidebar_to_place(place_id : String) -> Unit {
  ffi_scroll_sidebar_to_place(place_id)
}

///|
pub fn focus_detail_panel() -> Unit {
  ffi_focus_detail_panel()
}

///|
pub fn focus_place_card(place_id : String) -> Unit {
  ffi_focus_place_card(place_id)
}

///|
pub fn set_body_detail_open(open : Bool) -> Unit {
  ffi_set_body_detail_open(open)
}

///|
pub fn on_escape_key(cb : () -> Unit) -> () -> Unit {
  ffi_on_escape_key(cb)
}
