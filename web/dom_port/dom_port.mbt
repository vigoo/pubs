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
extern "js" fn ffi_set_local_test_auth_user(
  email : String,
  name : String,
) -> Unit =
  #|(email, name) => {
  #|  try {
  #|    const h = (window.location && window.location.hostname || "").toLowerCase();
  #|    if (h !== "localhost" && !h.endsWith(".localhost")) return;
  #|    window.sessionStorage.setItem(
  #|      "pubs_local_test_auth",
  #|      JSON.stringify({
  #|        subject: "local-" + String(email || "dev"),
  #|        email: String(email || "editor@local.test"),
  #|        email_verified: true,
  #|        name: String(name || "Local User"),
  #|      })
  #|    );
  #|  } catch (_) {}
  #|}

///|
extern "js" fn ffi_clear_auth_session() -> Unit =
  #|() => {
  #|  try {
  #|    window.sessionStorage.removeItem("pubs_auth_token");
  #|    window.sessionStorage.removeItem("pubs_local_test_auth");
  #|    window.sessionStorage.removeItem("pubs_pkce_verifier");
  #|    window.sessionStorage.removeItem("pubs_pkce_state");
  #|    window.sessionStorage.removeItem("pubs_pkce_token_url");
  #|    window.sessionStorage.removeItem("pubs_pkce_redirect_uri");
  #|  } catch (_) {}
  #|}

///|
/// Complete an incoming OAuth2 PKCE redirect (`?code=...&state=...`) on startup.
/// Exchanges the authorization code at Golem's `/.golem/oidc/<id>/token` endpoint,
/// stores the Bearer access token in `sessionStorage`, strips query parameters
/// from the address bar, and invokes `on_done(ok, error_msg)`.
extern "js" fn ffi_complete_pkce_callback(
  on_done : (Bool, String) -> Unit,
) -> Unit =
  #|(onDone) => {
  #|  try {
  #|    const params = new URLSearchParams(window.location.search || "");
  #|    const oauthErr = params.get("error");
  #|    const code = params.get("code");
  #|    const state = params.get("state");
  #|    if (!oauthErr && !code) {
  #|      onDone(true, "");
  #|      return;
  #|    }
  #|    try {
  #|      window.history.replaceState({}, "", window.location.pathname || "/");
  #|    } catch (_) {}
  #|    const expectedState = window.sessionStorage.getItem("pubs_pkce_state") || "";
  #|    const verifier = window.sessionStorage.getItem("pubs_pkce_verifier") || "";
  #|    const tokenUrl = window.sessionStorage.getItem("pubs_pkce_token_url") || "";
  #|    const redirectUri = window.sessionStorage.getItem("pubs_pkce_redirect_uri") || (window.location.origin + "/");
  #|    window.sessionStorage.removeItem("pubs_pkce_state");
  #|    window.sessionStorage.removeItem("pubs_pkce_verifier");
  #|    window.sessionStorage.removeItem("pubs_pkce_token_url");
  #|    window.sessionStorage.removeItem("pubs_pkce_redirect_uri");
  #|    if (oauthErr) {
  #|      if (!state || !expectedState || state !== expectedState) {
  #|        onDone(true, "");
  #|        return;
  #|      }
  #|      const staticErrors = {
  #|        access_denied: "Sign-in was cancelled or access was denied.",
  #|        invalid_request: "Sign-in request was rejected by the identity provider.",
  #|        unauthorized_client: "This application is not authorized for sign-in.",
  #|        server_error: "Identity provider encountered a temporary error. Please try again.",
  #|        temporarily_unavailable: "Sign-in service is temporarily unavailable. Please try again.",
  #|      };
  #|      onDone(false, staticErrors[oauthErr] || "Sign-in failed. Please try again.");
  #|      return;
  #|    }
  #|    if (!state || state !== expectedState || !verifier || !tokenUrl) {
  #|      onDone(false, "Sign-in session expired or state mismatch. Please try signing in again.");
  #|      return;
  #|    }
  #|    const body = new URLSearchParams({
  #|      grant_type: "authorization_code",
  #|      code: code,
  #|      code_verifier: verifier,
  #|      redirect_uri: redirectUri,
  #|    });
  #|    fetch(tokenUrl, {
  #|      method: "POST",
  #|      credentials: "omit",
  #|      headers: {
  #|        "Content-Type": "application/x-www-form-urlencoded",
  #|        "Accept": "application/json",
  #|      },
  #|      body: body.toString(),
  #|    })
  #|      .then(async (resp) => {
  #|        if (!resp.ok) {
  #|          onDone(false, "Token exchange failed (HTTP " + resp.status + "). Please try again.");
  #|          return;
  #|        }
  #|        const json = await resp.json();
  #|        const tok = json && typeof json.access_token === "string" ? json.access_token : "";
  #|        if (!tok) {
  #|          onDone(false, "Token exchange returned no access token.");
  #|          return;
  #|        }
  #|        window.sessionStorage.setItem("pubs_auth_token", tok);
  #|        onDone(true, "");
  #|      })
  #|      .catch((err) => {
  #|        onDone(false, "Sign-in network error: " + (err && err.message ? err.message : String(err)));
  #|      });
  #|  } catch (err) {
  #|    onDone(false, "Sign-in error: " + String(err));
  #|  }
  #|}

///|
/// Discover auth mode via `GET /auth/config` and start the appropriate flow:
/// - `"pkce"`: generate S256 PKCE verifier/challenge + state and navigate to Golem's authorize endpoint
/// - `"local_test"` (localhost only): report `"local_test"` to MoonBit state
/// - `"cookie"` (fallback): navigate to `/auth/login`
extern "js" fn ffi_start_auth_login(
  on_result : (String, String) -> Unit,
) -> Unit =
  #|(onResult) => {
  #|  const toBase64Url = (bytes) => {
  #|    let bin = "";
  #|    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
  #|    return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
  #|  };
  #|  const randomUrlSafe = (len) => {
  #|    const arr = new Uint8Array(len);
  #|    window.crypto.getRandomValues(arr);
  #|    return toBase64Url(arr);
  #|  };
  #|  (async () => {
  #|    try {
  #|      const resp = await fetch("/auth/config", {
  #|        method: "GET",
  #|        credentials: "omit",
  #|        cache: "no-store",
  #|        headers: { "Accept": "application/json" },
  #|      });
  #|      if (!resp.ok) {
  #|        onResult("error", "Unable to reach authentication service (HTTP " + resp.status + "). Please try again.");
  #|        return;
  #|      }
  #|      const cfg = await resp.json();
  #|      const mode = String((cfg && cfg.auth_mode) || "cookie").toLowerCase();
  #|      const h = (window.location && window.location.hostname || "").toLowerCase();
  #|      const isLocal = h === "localhost" || h.endsWith(".localhost");
  #|      if (mode === "local_test" && isLocal) {
  #|        onResult("local_test", "");
  #|        return;
  #|      }
  #|      if (mode === "pkce" && cfg.authorize_url && cfg.token_url) {
  #|        if (!window.crypto || !window.crypto.subtle || typeof window.crypto.getRandomValues !== "function") {
  #|          onResult("error", "A secure HTTPS browser context is required for sign-in.");
  #|          return;
  #|        }
  #|        const verifier = randomUrlSafe(48);
  #|        const state = randomUrlSafe(24);
  #|        const data = new TextEncoder().encode(verifier);
  #|        const digest = await window.crypto.subtle.digest("SHA-256", data);
  #|        const challenge = toBase64Url(new Uint8Array(digest));
  #|        const redirectUri = window.location.origin + "/";
  #|        const authUrl = new URL(cfg.authorize_url, window.location.origin);
  #|        if (authUrl.origin !== window.location.origin) {
  #|          onResult("error", "Refusing cross-origin authorize URL.");
  #|          return;
  #|        }
  #|        const tokUrl = new URL(cfg.token_url, window.location.origin);
  #|        if (tokUrl.origin !== window.location.origin) {
  #|          onResult("error", "Refusing cross-origin token URL.");
  #|          return;
  #|        }
  #|        window.sessionStorage.setItem("pubs_pkce_verifier", verifier);
  #|        window.sessionStorage.setItem("pubs_pkce_state", state);
  #|        window.sessionStorage.setItem("pubs_pkce_token_url", tokUrl.pathname);
  #|        window.sessionStorage.setItem("pubs_pkce_redirect_uri", redirectUri);
  #|        authUrl.searchParams.set("response_type", "code");
  #|        authUrl.searchParams.set("redirect_uri", redirectUri);
  #|        authUrl.searchParams.set("state", state);
  #|        authUrl.searchParams.set("code_challenge", challenge);
  #|        authUrl.searchParams.set("code_challenge_method", "S256");
  #|        window.addEventListener(
  #|          "pageshow",
  #|          (ev) => {
  #|            if (ev && ev.persisted) {
  #|              onResult("cancelled", "");
  #|            }
  #|          },
  #|          { once: true }
  #|        );
  #|        window.location.assign(authUrl.href);
  #|        return;
  #|      }
  #|      onResult("error", "Sign-in is not configured for PKCE on this server.");
  #|    } catch (err) {
  #|      onResult("error", "Failed to start sign-in: " + (err && err.message ? err.message : String(err)));
  #|    }
  #|  })();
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
pub fn set_local_test_auth_user(email : String, name : String) -> Unit {
  ffi_set_local_test_auth_user(email, name)
}

///|
pub fn clear_auth_session() -> Unit {
  ffi_clear_auth_session()
}

///|
pub fn complete_pkce_callback(on_done : (Bool, String) -> Unit) -> Unit {
  ffi_complete_pkce_callback(on_done)
}

///|
pub fn start_auth_login(on_result : (String, String) -> Unit) -> Unit {
  ffi_start_auth_login(on_result)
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
