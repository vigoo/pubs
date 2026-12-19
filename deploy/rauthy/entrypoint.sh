#!/bin/sh
set -e

mkdir -p /app/data
chown -R 65534:65534 /app/data
export HOME=/app/data
export LISTEN_PORT_HTTP="${PORT:-8080}"

exec setpriv --reuid=65534 --regid=65534 --clear-groups --no-new-privs \
  /usr/bin/tini -- /app/rauthy serve -c /etc/rauthy/config.toml
