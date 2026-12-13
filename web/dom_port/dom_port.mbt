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
/// Attach a global `Escape` listener that ignores IME composition and the sidebar
/// search input, while allowing Escape inside modal dialogs and the detail panel.
extern "js" fn ffi_on_escape_key(cb : () -> Unit) -> () -> Unit =
  #|(cb) => {
  #|  const handler = (ev) => {
  #|    if (ev.key !== "Escape" || ev.isComposing) return;
  #|    const active = document.activeElement;
  #|    if (active) {
  #|      const tag = (active.tagName || "").toUpperCase();
  #|      // Never hijack Escape while dismissing a native <select> dropdown.
  #|      if (tag === "SELECT") return;
  #|      const insideOverlay = typeof active.closest === "function" &&
  #|        !!active.closest('[role="dialog"], #detail-panel');
  #|      if (!insideOverlay) {
  #|        if (tag === "INPUT" || tag === "TEXTAREA" || active.isContentEditable) {
  #|          return;
  #|        }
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
extern "js" fn ffi_is_localhost() -> Bool =
  #|() => {
  #|  try {
  #|    const h = (window.location && window.location.hostname || "").toLowerCase();
  #|    return h === "localhost" || h.endsWith(".localhost");
  #|  } catch (_) {
  #|    return false;
  #|  }
  #|}

///|
extern "js" fn ffi_set_local_test_auth(enabled : Bool) -> Unit =
  #|(enabled) => {
  #|  try {
  #|    const h = (window.location && window.location.hostname || "").toLowerCase();
  #|    if (h !== "localhost" && !h.endsWith(".localhost")) return;
  #|    if (enabled) {
  #|      window.sessionStorage.setItem(
  #|        "pubs_local_test_auth",
  #|        JSON.stringify({
  #|          subject: "local-dev-editor",
  #|          email: "editor@local.test",
  #|          email_verified: true,
  #|          name: "Local Editor",
  #|        })
  #|      );
  #|    } else {
  #|      window.sessionStorage.removeItem("pubs_local_test_auth");
  #|    }
  #|  } catch (_) {}
  #|}

///|
extern "js" fn ffi_navigate_same_origin(path : String) -> Unit =
  #|(path) => {
  #|  try {
  #|    if (typeof path !== "string") return;
  #|    const u = new URL(path, window.location.origin);
  #|    if (u.origin === window.location.origin) {
  #|      window.location.assign(u.href);
  #|    }
  #|  } catch (_) {}
  #|}

///|
extern "js" fn ffi_focus_modal_dialog() -> Unit =
  #|() => {
  #|  const el = document.getElementById("active-modal-dialog");
  #|  if (el && typeof el.focus === "function") {
  #|    el.focus({ preventScroll: true });
  #|  }
  #|}

///|
extern "js" fn ffi_clear_file_input(element_id : String) -> Unit =
  #|(elementId) => {
  #|  const el = document.getElementById(elementId);
  #|  if (el) {
  #|    el.value = "";
  #|  }
  #|}

///|
extern "js" fn ffi_read_file_input(
  element_id : String,
  on_read : (String, String) -> Unit,
  on_error : (String) -> Unit,
) -> Unit =
  #|(elementId, onRead, onError) => {
  #|  const el = document.getElementById(elementId);
  #|  if (!el || !el.files || el.files.length === 0) {
  #|    onError("No file selected.");
  #|    return;
  #|  }
  #|  const file = el.files[0];
  #|  const maxBytes = 10 * 1024 * 1024;
  #|  if (file.size > maxBytes) {
  #|    onError("CSV file exceeds the 10 MiB upload limit.");
  #|    return;
  #|  }
  #|  const reader = new FileReader();
  #|  reader.onload = () => {
  #|    onRead(file.name || "untappd.csv", typeof reader.result === "string" ? reader.result : "");
  #|  };
  #|  reader.onerror = () => {
  #|    onError("Failed to read the selected CSV file.");
  #|  };
  #|  reader.readAsText(file, "utf-8");
  #|}

///|
extern "js" fn ffi_read_json_file_input(
  element_id : String,
  on_read : (String, String) -> Unit,
  on_error : (String) -> Unit,
) -> Unit =
  #|(elementId, onRead, onError) => {
  #|  const el = document.getElementById(elementId);
  #|  if (!el || !el.files || el.files.length === 0) {
  #|    // User cleared or cancelled file selection; state was already cleared on change.
  #|    return;
  #|  }
  #|  const file = el.files[0];
  #|  const maxBytes = 25 * 1024 * 1024;
  #|  if (file.size > maxBytes) {
  #|    onError("Backup JSON file exceeds the 25 MiB upload limit.");
  #|    return;
  #|  }
  #|  const reader = new FileReader();
  #|  reader.onload = () => {
  #|    onRead(file.name || "backup.json", typeof reader.result === "string" ? reader.result : "");
  #|  };
  #|  reader.onerror = () => {
  #|    onError("Failed to read the selected backup JSON file.");
  #|  };
  #|  reader.readAsText(file, "utf-8");
  #|}

///|
extern "js" fn ffi_download_json_file(
  filename : String,
  raw_json : String,
) -> Unit =
  #|(filename, rawJson) => {
  #|  try {
  #|    let pretty = rawJson;
  #|    try {
  #|      pretty = JSON.stringify(JSON.parse(rawJson), null, 2) + "\n";
  #|    } catch (_) {}
  #|    const blob = new Blob([pretty], { type: "application/json;charset=utf-8" });
  #|    const url = URL.createObjectURL(blob);
  #|    const a = document.createElement("a");
  #|    a.href = url;
  #|    a.download = filename || "pubs-backup.json";
  #|    a.rel = "noopener";
  #|    a.style.display = "none";
  #|    document.body.appendChild(a);
  #|    a.click();
  #|    document.body.removeChild(a);
  #|    setTimeout(() => {
  #|      try { URL.revokeObjectURL(url); } catch (_) {}
  #|    }, 30000);
  #|  } catch (_) {}
  #|}

///|
pub fn on_escape_key(cb : () -> Unit) -> () -> Unit {
  ffi_on_escape_key(cb)
}

///|
pub fn is_localhost() -> Bool {
  ffi_is_localhost()
}

///|
/// Probe `/auth/login` on localhost with `redirect: "manual"` to detect whether
/// a real OIDC security scheme (3xx / opaqueredirect) or Golem's built-in
/// `testSessionHeaderName: X-Test-Auth` (401 without redirect) is configured.
extern "js" fn ffi_probe_local_login(on_result : (Bool) -> Unit) -> Unit =
  #|(onResult) => {
  #|  try {
  #|    const h = (window.location && window.location.hostname || "").toLowerCase();
  #|    if (h !== "localhost" && !h.endsWith(".localhost")) {
  #|      onResult(true);
  #|      return;
  #|    }
  #|    fetch("/auth/login", {
  #|      method: "GET",
  #|      credentials: "same-origin",
  #|      redirect: "manual",
  #|    })
  #|      .then((resp) => {
  #|        const isRedirect =
  #|          resp.type === "opaqueredirect" ||
  #|          (resp.status >= 300 && resp.status < 400);
  #|        onResult(isRedirect);
  #|      })
  #|      .catch(() => onResult(false));
  #|  } catch (_) {
  #|    onResult(false);
  #|  }
  #|}

///|
pub fn set_local_test_auth(enabled : Bool) -> Unit {
  ffi_set_local_test_auth(enabled)
}

///|
pub fn probe_local_login(on_result : (Bool) -> Unit) -> Unit {
  ffi_probe_local_login(on_result)
}

///|
pub fn navigate_same_origin(path : String) -> Unit {
  ffi_navigate_same_origin(path)
}

///|
pub fn read_file_input(
  element_id : String,
  on_read : (String, String) -> Unit,
  on_error : (String) -> Unit,
) -> Unit {
  ffi_read_file_input(element_id, on_read, on_error)
}

///|
pub fn read_json_file_input(
  element_id : String,
  on_read : (String, String) -> Unit,
  on_error : (String) -> Unit,
) -> Unit {
  ffi_read_json_file_input(element_id, on_read, on_error)
}

///|
pub fn download_json_file(filename : String, raw_json : String) -> Unit {
  ffi_download_json_file(filename, raw_json)
}

///|
pub fn focus_modal_dialog() -> Unit {
  ffi_focus_modal_dialog()
}

///|
pub fn clear_file_input(element_id : String) -> Unit {
  ffi_clear_file_input(element_id)
}
