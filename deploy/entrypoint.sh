#!/bin/sh
set -eu

DATA_DIR="${GOLEM_DATA_DIR:-/var/lib/golem}"
CONFIG_FILE="${GOLEM_CONFIG_FILE:-/etc/golem/golem-railway.toml}"
PORT_VAL="${PORT:-8080}"

export GOLEM__ROUTER__MANAGEMENT_HOST="${GOLEM_MANAGEMENT_HOST:?GOLEM_MANAGEMENT_HOST is required}"
export GOLEM__REGISTRY_SERVICE__INITIAL_ACCOUNTS__ROOT__TOKEN="${GOLEM_ADMIN_TOKEN:?GOLEM_ADMIN_TOKEN is required}"
export GOLEM__WORKER_SERVICE__WEBHOOK_CALLBACK_HANDLER__HMAC_KEY="${GOLEM_WEBHOOK_HMAC_KEY:?GOLEM_WEBHOOK_HMAC_KEY is required}"
export GOLEM__WORKER_EXECUTOR__AGENT_WEBHOOKS_SERVICE__HMAC_KEY="$GOLEM_WEBHOOK_HMAC_KEY"
export GOLEM__WORKER_SERVICE__INVOCATION_SESSION_TOKENS__ACTIVE_KEY__ID="${GOLEM_SESSION_TOKEN_KEY_ID:-railway-v1}"
export GOLEM__WORKER_SERVICE__INVOCATION_SESSION_TOKENS__ACTIVE_KEY__KEY="${GOLEM_SESSION_TOKEN_KEY:?GOLEM_SESSION_TOKEN_KEY is required}"

unset GOLEM_ADMIN_TOKEN GOLEM_WEBHOOK_HMAC_KEY GOLEM_SESSION_TOKEN_KEY

mkdir -p "$DATA_DIR"

set -- golem -X server run \
  --config "$CONFIG_FILE" \
  --data-dir "$DATA_DIR" \
  --router-port "$PORT_VAL"

if [ -n "${GOLEM_SYSTEM_MEMORY_OVERRIDE:-}" ]; then
  set -- "$@" --system-memory-override "$GOLEM_SYSTEM_MEMORY_OVERRIDE"
fi

if [ "$(id -u)" -eq 0 ]; then
  chown -R 65534:65534 "$DATA_DIR"
  export HOME="$DATA_DIR"
  exec setpriv --reuid=65534 --regid=65534 --clear-groups --no-new-privs /usr/bin/tini -- "$@"
fi

exec "$@"
