# Self-hosted Rauthy OIDC Identity Provider for Pubs on Railway.
# Copies the official Rauthy binary (built on Debian 12 distroless with embedded
# Hiqlite/SQLite support) into Debian Bookworm slim solely to fix Railway's
# root-mounted /app/data volume ownership and drop privileges to non-root UID 65534.
FROM ghcr.io/sebadob/rauthy:0.38.4 AS rauthy

FROM debian:bookworm-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates tini \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /app/data /app/tls /etc/rauthy \
 && chown 65534:65534 /app/data /app/tls

# Match upstream Rauthy jemalloc tuning from official Dockerfile
ENV MALLOC_CONF="abort_conf:true,narenas:8,tcache_max:4096,dirty_decay_ms:5000,muzzy_decay_ms:5000"

WORKDIR /app

COPY --from=rauthy --chown=65534:65534 /app/rauthy /app/rauthy
COPY deploy/rauthy/config.toml /etc/rauthy/config.toml
COPY deploy/rauthy/entrypoint.sh /entrypoint.sh

RUN chmod 0644 /etc/rauthy/config.toml \
 && chmod 0755 /entrypoint.sh

EXPOSE 8080

ENTRYPOINT ["/entrypoint.sh"]
