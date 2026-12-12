#!/bin/sh
set -eu
export LC_ALL=C

# Entrypoint for single-executable Golem 1.6.4 on Railway.
# - Validates required production secrets (verifying valid padded base64 decoding to >= 32 raw bytes)
#   and refuses well-known default dev keys or key reuse
# - Maps clean Railway environment variables to GOLEM__* overrides
# - Fixes Railway root-mounted volume ownership safely without following symlinks
# - Drops root privileges via `setpriv --no-new-privs` (before `/usr/bin/tini` when PID 1)

CONFIG_FILE="${GOLEM_CONFIG_FILE:-/etc/golem/golem-railway.toml}"
DATA_DIR="${GOLEM_DATA_DIR:-/var/lib/golem}"
PORT_VAL="${PORT:-8080}"
SESSION_KEY_ID="${GOLEM_SESSION_TOKEN_KEY_ID:-railway-v1}"

WELL_KNOWN_ADMIN_TOKEN="5c832d93-ff85-4a8f-9803-513950fdfdb1"
WELL_KNOWN_WEBHOOK_HMAC="K34Co4pRMDl7dB3cYB+1/N0J3tMzJWI4FyPNOsmGHkE="
WELL_KNOWN_SESSION_KEY="0udALeSRcimBmmLXm6iKY1jg4+IZNXv6LaFkdIQ4hLA="

die() {
  echo "FATAL: $1" >&2
  exit 1
}

# Verify config file exists and is readable
[ -f "$CONFIG_FILE" ] && [ -r "$CONFIG_FILE" ] || die "GOLEM_CONFIG_FILE '$CONFIG_FILE' does not exist or is not readable."

# Validate PORT (1..65535)
case "$PORT_VAL" in
  ''|*[!0-9]*) die "PORT must be a numeric TCP port (1-65535)." ;;
esac
if [ "$PORT_VAL" -lt 1 ] || [ "$PORT_VAL" -gt 65535 ]; then
  die "PORT out of range (1-65535)."
fi

# Normalize trailing slashes on DATA_DIR (preserving lone '/') before validating path & symlink
while [ "${#DATA_DIR}" -gt 1 ]; do
  case "$DATA_DIR" in
    */) DATA_DIR="${DATA_DIR%/}" ;;
    *) break ;;
  esac
done

case "$DATA_DIR" in
  /|'') die "GOLEM_DATA_DIR must be a non-root absolute path." ;;
  /*) ;;
  *) die "GOLEM_DATA_DIR must be an absolute path." ;;
esac
case "/$DATA_DIR/" in
  */../* | */./*) die "GOLEM_DATA_DIR must not contain '.' or '..' path segments." ;;
esac
if [ -L "$DATA_DIR" ]; then
  die "GOLEM_DATA_DIR must not be a symlink."
fi

# Validate GOLEM_MANAGEMENT_HOST (strict RFC hostname allowlist; no scheme, port, path, or control chars)
MGMT_HOST="${GOLEM_MANAGEMENT_HOST:-}"
if [ -z "$MGMT_HOST" ]; then
  die "GOLEM_MANAGEMENT_HOST is required (e.g. golem-api.example.com or your-service.up.railway.app)."
fi
case "$MGMT_HOST" in
  *[!A-Za-z0-9.-]* | .* | *. | *..* | -* | *- | *.-* | *-.*)
    die "GOLEM_MANAGEMENT_HOST must be a bare RFC hostname without scheme, port, path, or whitespace."
    ;;
esac

# Validate GOLEM_ADMIN_TOKEN (>= 16 chars, [A-Za-z0-9_-], not well-known default)
ADMIN_TOKEN="${GOLEM_ADMIN_TOKEN:-}"
if [ -z "$ADMIN_TOKEN" ]; then
  die "GOLEM_ADMIN_TOKEN is required (generate with: openssl rand -hex 24)."
fi
if [ "$ADMIN_TOKEN" = "$WELL_KNOWN_ADMIN_TOKEN" ]; then
  die "GOLEM_ADMIN_TOKEN must not be Golem's well-known default dev token."
fi
if [ "${#ADMIN_TOKEN}" -lt 16 ]; then
  die "GOLEM_ADMIN_TOKEN must be at least 16 characters long."
fi
case "$ADMIN_TOKEN" in
  *[!A-Za-z0-9_-]*)
    die "GOLEM_ADMIN_TOKEN may contain only ASCII letters, digits, '-' and '_'."
    ;;
esac

# Validate a standard padded base64-encoded >= 32-byte key (rejecting whitespace, invalid base64, and well-known defaults)
validate_b64_key() {
  var_name="$1"
  val="$2"
  default_b64="$3"

  if [ -z "$val" ]; then
    die "$var_name is required (generate with: openssl rand -base64 32)."
  fi
  case "$val" in
    *[!A-Za-z0-9+/=]* | *=*[^=]* | *===*)
      die "$var_name must be valid standard base64 with no whitespace or control characters."
      ;;
  esac
  # Strip trailing '=' for canonical comparison against padded/unpadded well-known defaults
  stripped_val="${val%%=*}"
  stripped_def="${default_b64%%=*}"
  if [ "$val" = "$default_b64" ] || [ "$stripped_val" = "$stripped_def" ]; then
    die "$var_name must not be Golem's well-known default dev key."
  fi
  if [ $(( ${#val} % 4 )) -ne 0 ]; then
    die "$var_name must be standard padded base64 (generate with: openssl rand -base64 32)."
  fi
  if command -v base64 >/dev/null 2>&1; then
    printf '%s' "$val" | base64 -d >/dev/null 2>&1 || die "$var_name is not valid base64."
    decoded_len=$(printf '%s' "$val" | base64 -d | wc -c | tr -d '[:space:]')
    if [ "${decoded_len:-0}" -lt 32 ]; then
      die "$var_name must decode to at least 32 random bytes (generate with: openssl rand -base64 32)."
    fi
  elif [ "${#val}" -lt 44 ]; then
    die "$var_name must be at least 32 random bytes encoded as padded base64 (44+ chars)."
  fi
}

WEBHOOK_KEY="${GOLEM_WEBHOOK_HMAC_KEY:-}"
validate_b64_key "GOLEM_WEBHOOK_HMAC_KEY" "$WEBHOOK_KEY" "$WELL_KNOWN_WEBHOOK_HMAC"

SESSION_KEY="${GOLEM_SESSION_TOKEN_KEY:-}"
validate_b64_key "GOLEM_SESSION_TOKEN_KEY" "$SESSION_KEY" "$WELL_KNOWN_SESSION_KEY"

if [ "${WEBHOOK_KEY%%=*}" = "${SESSION_KEY%%=*}" ]; then
  die "GOLEM_WEBHOOK_HMAC_KEY and GOLEM_SESSION_TOKEN_KEY must be distinct random keys."
fi

# Validate GOLEM_SESSION_TOKEN_KEY_ID (must not be well-known dev id)
if [ -z "$SESSION_KEY_ID" ] || [ "$SESSION_KEY_ID" = "local-development" ]; then
  die "GOLEM_SESSION_TOKEN_KEY_ID must be non-empty and must not be 'local-development'."
fi
case "$SESSION_KEY_ID" in
  *[!A-Za-z0-9._-]*)
    die "GOLEM_SESSION_TOKEN_KEY_ID may contain only ASCII letters, digits, '.', '_' and '-'."
    ;;
esac

# Validate optional GOLEM_SYSTEM_MEMORY_OVERRIDE (integer quantity + optional unit, e.g. 2GiB or 1536MiB)
MEM_OVERRIDE="${GOLEM_SYSTEM_MEMORY_OVERRIDE:-}"
if [ -n "$MEM_OVERRIDE" ]; then
  case "$MEM_OVERRIDE" in
    [0-9]*)
      case "$MEM_OVERRIDE" in
        *[!0-9A-Za-z[:blank:]]*) die "GOLEM_SYSTEM_MEMORY_OVERRIDE contains invalid characters (example: 2GiB or 1536MiB)." ;;
      esac
      ;;
    *)
      die "GOLEM_SYSTEM_MEMORY_OVERRIDE must start with an integer (example: 2GiB or 1536MiB)."
      ;;
  esac
fi

# Map validated Railway env vars into Golem's GOLEM__* configuration overrides
export GOLEM__ROUTER__MANAGEMENT_HOST="$MGMT_HOST"
export GOLEM__REGISTRY_SERVICE__INITIAL_ACCOUNTS__ROOT__TOKEN="$ADMIN_TOKEN"
export GOLEM__WORKER_SERVICE__WEBHOOK_CALLBACK_HANDLER__HMAC_KEY="$WEBHOOK_KEY"
export GOLEM__WORKER_EXECUTOR__AGENT_WEBHOOKS_SERVICE__HMAC_KEY="$WEBHOOK_KEY"
export GOLEM__WORKER_SERVICE__INVOCATION_SESSION_TOKENS__ACTIVE_KEY__ID="$SESSION_KEY_ID"
export GOLEM__WORKER_SERVICE__INVOCATION_SESSION_TOKENS__ACTIVE_KEY__KEY="$SESSION_KEY"

# Clear raw input secret env vars before exec'ing Golem
unset GOLEM_ADMIN_TOKEN GOLEM_WEBHOOK_HMAC_KEY GOLEM_SESSION_TOKEN_KEY
unset ADMIN_TOKEN WEBHOOK_KEY SESSION_KEY

mkdir -p -- "$DATA_DIR"

# `-X` disables app manifest discovery so local testing from a repo checkout never
# inherits `localServer` ports or `.golem/ports.json` from golem.yaml.
set -- golem -X server run \
  --config "$CONFIG_FILE" \
  --data-dir "$DATA_DIR" \
  --router-port "$PORT_VAL"

if [ -n "$MEM_OVERRIDE" ]; then
  set -- "$@" --system-memory-override "$MEM_OVERRIDE"
fi

echo "Starting Golem 1.6.4 single-executable server (port=$PORT_VAL, data_dir=$DATA_DIR, management_host=$MGMT_HOST)"

# Use `/usr/bin/tini` when running as PID 1 in a container for proper zombie reaping & signal forwarding.
if [ "$$" -eq 1 ] && [ -x /usr/bin/tini ]; then
  set -- /usr/bin/tini -- "$@"
fi

if [ "$(id -u)" -eq 0 ]; then
  command -v setpriv >/dev/null 2>&1 || die "setpriv is required to drop root privileges."
  # Fix ownership on Railway root-mounted volume without following symlinks or rewriting already-owned files
  chown -h 65534:65534 "$DATA_DIR"
  find "$DATA_DIR" -xdev \( ! -uid 65534 -o ! -gid 65534 \) -exec chown -h 65534:65534 {} +
  export HOME="$DATA_DIR"
  # Drop root BEFORE tini/golem so zero processes remain running as UID 0
  exec setpriv --reuid=65534 --regid=65534 --clear-groups --no-new-privs "$@"
else
  exec "$@"
fi
