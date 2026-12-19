# Single-executable Golem 1.6.5 container for Railway.
# Official multi-arch image (`linux/amd64` + `linux/arm64`) containing the all-in-one
# `golem` server binary, running as non-root UID/GID 65534 via `/usr/bin/tini` + `setpriv`
# after fixing Railway persistent volume ownership on `/var/lib/golem`.
FROM golemservices/golem:v1.6.5

USER root

COPY deploy/golem-railway.toml /etc/golem/golem-railway.toml
COPY deploy/entrypoint.sh /usr/local/bin/golem-railway-entrypoint.sh

RUN chmod 0644 /etc/golem/golem-railway.toml \
 && chmod 0755 /usr/local/bin/golem-railway-entrypoint.sh \
 && mkdir -p /var/lib/golem \
 && chown 65534:65534 /var/lib/golem

# Note: Attach a Railway Persistent Volume at /var/lib/golem in the Railway service settings.
EXPOSE 8080

ENTRYPOINT ["/usr/local/bin/golem-railway-entrypoint.sh"]
