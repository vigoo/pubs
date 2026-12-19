# Deploying Pubs on Railway (Single-Executable Golem 1.6.5)

This directory contains everything needed to run **Pubs** on a single [Railway](https://railway.com) service powered by Golem 1.6.5's all-in-one single-executable server (`golemservices/golem:v1.6.5`) with persistent SQLite + blob storage on a Railway Volume.

## Architecture on Railway

Railway routes public HTTPS traffic to a single container `$PORT`. Using Golem 1.6's host-based single-port router (`router.management_host`), one container cleanly serves all three surfaces while keeping every internal gRPC service bound to loopback `127.0.0.1`:

| Hostname | Routed Surface | Authentication |
|---|---|---|
| `GOLEM_MANAGEMENT_HOST` (e.g. `golem-api.yourdomain.com`) | Golem Management API (`golem deploy`, `golem api ...`) | `GOLEM_ADMIN_TOKEN` (static bearer token) |
| `PUBS_PUBLIC_DOMAIN` (e.g. `pubs.yourdomain.com`) | Pubs Web UI (`/`) + HTTP API (`/api/*`) | OIDC login required (`rauthy-oidc` or `google-oidc`) + email allowlist for edits & admin ban list |
| `PUBS_MCP_DOMAIN` (e.g. `mcp.pubs.yourdomain.com`) | Streamable HTTP MCP Server (`/mcp`) | OIDC (`rauthy-oidc-mcp` or `google-oidc-mcp`) |

All durable agent state (`registry.db`, `shard_manager.db`, `scheduler.db`, `gateway-sessions.db`, `kv-store/*.db`, `blobs/`) persists on a single Railway Volume mounted at `/var/lib/golem`.

> **Single-replica constraint:** Because state is stored in local SQLite + blobs on `/var/lib/golem`, keep Railway configured to **exactly 1 replica** (`numReplicas = 1` in [`railway.toml`](../railway.toml)). Do not horizontally scale replicas while using SQLite.

---

## Step 1: Generate Production Secrets

Golem 1.6 refuses to bind non-loopback listeners while well-known development secrets are active. Generate three independent secrets locally:

```bash
# 1. Management API admin token (>= 16 chars, ASCII letters/digits/-/_)
openssl rand -hex 24

# 2. Webhook HMAC signing key (32 random bytes, base64)
openssl rand -base64 32

# 3. Invocation session token signing key (32 random bytes, base64 — MUST be distinct from #2)
openssl rand -base64 32
```

---

## Step 2: Create the Railway Service & Volume

1. Create a new Railway project from this Git repository. Railway automatically reads root [`railway.toml`](../railway.toml) and builds [`deploy/Dockerfile`](./Dockerfile). (Root [`.dockerignore`](../.dockerignore) ensures personal data exports and build caches are never sent to Docker.)
2. **Attach a Persistent Volume** to the service mounted at:
   ```text
   /var/lib/golem
   ```
3. **Memory sizing**: Allocate **at least 2 GiB RAM (4 GiB recommended)** for catalogs with 500–1,000+ venues. [`deploy/golem-railway.toml`](./golem-railway.toml) caps `worker_executor.limits.max_active_agents = 128` and `active_agents.ttl = "30m"` so idle `PubAgent` instances are cleanly evicted while remaining durably persisted on disk.
4. **Configure Domains** in Railway Networking (point all of them at the same single Railway service):
   - Management domain (can use Railway's generated `*.up.railway.app` domain or a custom domain like `golem-api.yourdomain.com`)
   - Public app domain (e.g. `pubs.yourdomain.com`)
   - Optional MCP domain (e.g. `mcp.pubs.yourdomain.com`)
5. **Set Railway Environment Variables**:
   - `GOLEM_MANAGEMENT_HOST` = bare hostname of your management domain (e.g. `golem-api.yourdomain.com` — no `https://` or port)
   - `GOLEM_ADMIN_TOKEN` = secret #1 from Step 1
   - `GOLEM_WEBHOOK_HMAC_KEY` = secret #2 from Step 1
   - `GOLEM_SESSION_TOKEN_KEY` = secret #3 from Step 1
   - *(Optional)* `GOLEM_SESSION_TOKEN_KEY_ID` = `railway-v1` (must not be `local-development`)
   - *(Optional)* `GOLEM_SYSTEM_MEMORY_OVERRIDE` = integer memory cap (e.g. `2GiB` or `4GiB`) if you want to override Golem's container cgroup RAM detection explicitly
   - *(Optional)* `GOLEM__WORKER_SERVICE__ROUTE_RESOLVER__TRUSTED_INGRESS_ADDRESSES` = narrow CIDR list **only** if an upstream proxy rewrites `Host` and forwards the original domain via `X-Forwarded-Host`. **Never** set `["0.0.0.0/0", "::/0"]` — trusting arbitrary `X-Forwarded-Host` headers allows callers to spoof routing to `GOLEM_MANAGEMENT_HOST`.

Wait for the Railway service to boot (note: on a brand-new empty volume, Golem downloads ~300 MB of built-in tools once into `/var/lib/golem` and answers `503 SERVER_STARTING` for ~45–90 seconds; subsequent restarts take a few seconds). Verify the management API healthcheck:

```bash
curl -fsSL "https://${GOLEM_MANAGEMENT_HOST}/healthcheck"
# Expected: {}
```

---

## Step 3: Configure OIDC Authentication & Railway CLI Profile

> **Recommended (Self-Hosted Rauthy — Passkeys, Email/Password Registration + Optional Google):**
> See [`deploy/rauthy/README.md`](./rauthy/README.md) to deploy a lightweight self-hosted Rauthy OIDC service on Railway with Mailfence SMTP and register `rauthy-oidc` / `rauthy-oidc-mcp`.
>
> Alternatively, to use Google OAuth 2.0 directly without a self-hosted IdP:

In [Google Cloud Console → APIs & Services → Credentials](https://console.cloud.google.com/apis/credentials):

1. Create an **OAuth 2.0 Client ID** (Application type: **Web application**).
2. Add **Authorized redirect URIs**:
   - `https://<PUBS_PUBLIC_DOMAIN>/auth/callback`
   - `https://<PUBS_MCP_DOMAIN>/mcp/oauth/callback` *(for MCP OAuth)*
3. Create a Golem CLI profile pointing at your Railway management host (`--auth static` prompts securely with masked input so the admin token never appears in shell history or `ps`), then register the security schemes:

```bash
export GOLEM_MANAGEMENT_HOST="golem-api.yourdomain.com"
export PUBS_PUBLIC_DOMAIN="pubs.yourdomain.com"
export PUBS_MCP_DOMAIN="mcp.pubs.yourdomain.com"

# Register a local CLI profile for your Railway Golem server (prompts for GOLEM_ADMIN_TOKEN)
golem profile new railway \
  --url "https://${GOLEM_MANAGEMENT_HOST}" \
  --auth static

# Web UI + HTTP API security scheme
golem --profile railway -E railway api security-scheme create google-oidc \
  --provider-type google \
  --client-id "$GOOGLE_OAUTH_CLIENT_ID" \
  --client-secret "$GOOGLE_OAUTH_CLIENT_SECRET" \
  --redirect-url "https://${PUBS_PUBLIC_DOMAIN}/auth/callback" \
  --scope openid --scope email --scope profile

# MCP security scheme
golem --profile railway -E railway api security-scheme create google-oidc-mcp \
  --provider-type google \
  --client-id "$GOOGLE_OAUTH_CLIENT_ID" \
  --client-secret "$GOOGLE_OAUTH_CLIENT_SECRET" \
  --redirect-url "https://${PUBS_MCP_DOMAIN}/mcp/oauth/callback" \
  --scope openid --scope email --scope profile
```

> **Always pass `--profile railway` with `-E railway`:** `environments.railway` in `golem.yaml` intentionally omits `server:` so credentials live in `~/.golem/config.json`. Omitting `--profile railway` falls back to your active CLI profile (typically `local`).

---

## Step 4: Configure Domains, Build Frontend & Deploy Application

1. Update the placeholder `railway` domains (`pubs.example.com` and `mcp.pubs.example.com`) in root [`golem.yaml`](../golem.yaml) to your real domains (Golem validates manifest deployment domains as literal RFC hostnames).
2. Commit that change on your deployment branch/fork before deploying (Golem's `version.git` rejects dirty working trees on non-local environments unless you explicitly add `version: { git: { allowDirty: true } }` under `environments.railway`).
3. Export your editor allowlist email(s) — single email or comma-separated list (e.g. `"you@gmail.com,friend@gmail.com"`):

```bash
export PUBS_EDITOR_EMAIL="you@gmail.com"
```

4. Build the production frontend bundle (`web-dist/`) and deploy the release Wasm component to Railway:

```bash
./scripts/build-web-dist.sh
golem --profile railway -E railway deploy --yes
```

5. *(Optional)* Enable Google Places + AI Enrichment by setting production secrets out-of-band via stdin (so keys never enter `golem.yaml`, `argv`, or shell history; subsequent deploys preserve existing secrets automatically):

```bash
printf '%s' "$GOOGLE_PLACES_API_KEY" | golem --profile railway -E railway secret update googlePlacesApiKey --value-stdin
printf '%s' "$LLM_API_KEY"           | golem --profile railway -E railway secret update llmApiKey --value-stdin
```

Open `https://<PUBS_PUBLIC_DOMAIN>/` in desktop and mobile browsers:
- Anonymous visitors immediately see the full read-only map and catalog.
- Clicking **Sign In** initiates Google OIDC; allowlisted emails (`PUBS_EDITOR_EMAIL`) unlock **+ Add**, **Edit**, **AI Enrich**, **Delete / Trash**, **Inbox Triage**, and **Sync**.

---

## Step 5: Seed Your Initial Catalog (Optional)

You can seed venues in either of two ways:

1. **In the browser**: Sign in with Google, click **Sync**, and upload your Untappd CSV export (or configure your personal Untappd RSS feed for recurring durable sync).
2. **Via the native MoonBit CLI (`pubs-ingest push`)**: Copy your authenticated session cookie from your browser DevTools after signing in at `https://<PUBS_PUBLIC_DOMAIN>/`, then run:

```bash
moon -C tools/ingest build --target native --release
PUBS_AUTH_COOKIE="<session-cookie-name>=<value>" \
  ./tools/_build/native/release/build/vigoo/pubs_ingest/cmd/main/main.exe push \
  --db ./data/database.json \
  --url "https://${PUBS_PUBLIC_DOMAIN}" \
  --batch-size 50
```

> **Note:** `pubs-ingest push` strictly refuses to transmit `--cookie` over plaintext `http://` to non-localhost URLs, and refuses `--test-auth-email` for any non-localhost URL.

---

## Testing the Railway Config Locally

You can validate `deploy/golem-railway.toml` and `deploy/entrypoint.sh` locally (without Docker or Railway) against a temporary directory. Pass `GOLEM__ROUTER__ADDRESS=127.0.0.1` so the local test port stays loopback-only, and custom internal ports if your local dev server is already running on `9006`/`9007`:

```bash
GOLEM_MANAGEMENT_HOST=mgmt.localhost \
GOLEM_ADMIN_TOKEN="$(openssl rand -hex 24)" \
GOLEM_WEBHOOK_HMAC_KEY="$(openssl rand -base64 32)" \
GOLEM_SESSION_TOKEN_KEY="$(openssl rand -base64 32)" \
GOLEM_DATA_DIR=/tmp/golem-railway-test \
GOLEM_CONFIG_FILE=./deploy/golem-railway.toml \
GOLEM__ROUTER__ADDRESS=127.0.0.1 \
GOLEM__WORKER_SERVICE__CUSTOM_REQUEST_PORT=19006 \
GOLEM__WORKER_SERVICE__MCP_PORT=19007 \
PORT=18080 \
./deploy/entrypoint.sh
```

Then verify:
- `curl -H "Host: mgmt.localhost" http://127.0.0.1:18080/healthcheck` returns `{}` (HTTP 200).
- `curl -H "Host: pubs.example.com" http://127.0.0.1:18080/healthcheck` returns `404 ROUTE_NOT_FOUND`, proving host-based isolation between management API and public traffic.

---

## Backups & Upgrades

- **Backups**: Enable Railway Volume snapshots on `/var/lib/golem`. Because Golem uses SQLite + immutable blobs inside `/var/lib/golem`, periodic volume snapshots preserve all agents, deletion tombstones, and oplogs.
- **Upgrades (including editor allowlist updates/revocations)**: Export `PUBS_EDITOR_EMAIL`, rebuild `web-dist/`, and pass `--update-agents automatic` so live durable agents (`CatalogAgent`, `PubAgent`, `TownAgent`, `CountryAgent`, `SyncAgent`) migrate to the new component revision and reload updated `allowed_editor_emails` without wiping state:

```bash
export PUBS_EDITOR_EMAIL="you@gmail.com"
./scripts/build-web-dist.sh
golem --profile railway -E railway deploy --yes --update-agents automatic
```
