# Self-Hosted Rauthy OIDC Provider on Railway (with Mailfence SMTP)

This directory deploys [**Rauthy**](https://github.com/sebadob/rauthy) (`v0.38.4`, embedded Hiqlite/SQLite) as a second service in your existing Railway project so users can sign into **Pubs** using:

- **Self-registration** with verified email + **Passkeys (WebAuthn)** or **Password** (via **Mailfence SMTP**)
- **Optional Sign in with Google** (as an upstream OIDC provider inside Rauthy)
- **Full MCP OAuth support** on `mcp.pubs.vigoo.dev`

Zero third-party auth SaaS, no PostgreSQL service required, and ~30–60 MB RAM.

---

## Step 1: Prepare Mailfence SMTP Credentials (Entry Plan & Above)

Mailfence **Entry** (and higher) plans include full SMTP access (`smtp.mailfence.com:465`, implicit TLS), up to 50 aliases, custom domain support, and up to **500 emails/day** (240 recipients/hour) — plenty for registration verification and password resets.

1. Log into [Mailfence](https://mailfence.com) → **Settings → Account → Security → Services access**.
2. Generate a dedicated **service-specific / app password** for SMTP (e.g. label it `Rauthy Pubs`) — required when 2FA is enabled and recommended even without 2FA so you never put your main mailbox password into Railway.
3. *(Optional)* Create a dedicated alias under **Settings → Messages → Aliases** (e.g. `pubs@vigoo.dev` or `noreply@vigoo.dev` if `vigoo.dev` is linked to Mailfence, or a `@mailfence.com` alias) to use as the sender address.
4. Keep this Mailfence rule in mind when setting Railway variables:
   - **`SMTP_USERNAME`** must be your **primary Mailfence email address or account username** (Mailfence rejects SMTP auth with an alias).
   - **`SMTP_FROM`** can be either your primary address or any active alias configured on your Mailfence account (e.g. `Pubs <noreply@vigoo.dev>`).
   - **Custom domain tip:** Ensure your domain DNS has Mailfence's SPF/DKIM/DMARC records configured so verification emails don't land in spam.

> Defaults in [`config.toml`](./config.toml): `smtp.mailfence.com`, port `465`, `smtp_tls_mode = "tls"` (implicit TLS). If you ever need STARTTLS instead, override `SMTP_PORT=587` and `SMTP_TLS_MODE=starttls`.

---

## Step 2: Generate Production Secrets

Run these locally and save them securely (e.g. in your password manager) — **never commit them**:

```bash
# 1. Rauthy encryption key (`key_id/base64-32-bytes` — keep forever or rotate cleanly!)
echo "k1/$(openssl rand -base64 32)"

# 2. Hiqlite Raft secret (>= 16 chars)
openssl rand -hex 24

# 3. Hiqlite API secret (>= 16 chars — must differ from #2)
openssl rand -hex 24

# 4. Initial Rauthy Admin password (for first boot only; remove env var after setting up your Passkey)
openssl rand -base64 24
```

> **Back up `ENC_KEYS`!** If you lose your encryption key, Rauthy cannot decrypt stored secrets in `/app/data`. To rotate later, add a second key on a new line in `ENC_KEYS` and set `ENC_KEY_ACTIVE=k2`.

---

## Step 3: Create the Rauthy Service on Railway

1. In your existing **Pubs** Railway project, click **+ New → GitHub Repo** and select this same repository.
2. Open the new service's **Settings**:
   - **Config as Code → Config file path:** `deploy/rauthy/railway.toml`
   - **Networking → Custom Domain:** add `auth.pubs.vigoo.dev` (target port `8080`, or whatever Railway assigns via `$PORT` — our entrypoint binds `$PORT` automatically).
   - **Volumes → + Add Volume:** mount path `/app/data` (500 MB–1 GB is plenty).
   - **Memory:** 256–512 MB is more than enough.
3. Add these **native Rauthy Variables** on the Rauthy service (`PUB_URL`, `RP_ID`, and `RP_ORIGIN` are already pre-set in [`config.toml`](./config.toml) for `auth.pubs.vigoo.dev`; override them only if you use a different domain — note `RP_ORIGIN` must always include `:443`):

   | Variable | Example Value | Notes |
   |---|---|---|
   | `ENC_KEYS` | `k1/<base64-32-bytes>` | Secret #1 from Step 2 |
   | `ENC_KEY_ACTIVE` | `k1` | Matches the key ID prefix in `ENC_KEYS` |
   | `HQL_SECRET_RAFT` | `<hex>` | Secret #2 from Step 2 |
   | `HQL_SECRET_API` | `<hex>` | Secret #3 from Step 2 |
   | `SMTP_USERNAME` | `you@mailfence.com` | Primary Mailfence email or username (not an alias) |
   | `SMTP_PASSWORD` | `<app-password>` | Mailfence service-specific password |
   | `SMTP_FROM` | `Pubs <noreply@vigoo.dev>` | Primary Mailfence email or active alias |
   | `RAUTHY_ADMIN_EMAIL` | `you@vigoo.dev` | Admin contact email |
   | `BOOTSTRAP_ADMIN_EMAIL` | `you@vigoo.dev` | First-boot admin login email |
   | `BOOTSTRAP_ADMIN_PASSWORD_PLAIN` | `<secret-4>` | First-boot admin password (delete after logging in!) |

4. Deploy the service and verify it came up cleanly:

   ```bash
   # 1. Verify OIDC Discovery (must return HTTPS URLs for issuer, authorize, token, jwks)
   curl -fsSL "https://auth.pubs.vigoo.dev/auth/v1/.well-known/openid-configuration" | jq '{issuer, authorization_endpoint, token_endpoint}'

   # 2. Verify Railway reverse-proxy IP extraction works (should show YOUR public IP, not a 100.64.x.x proxy IP)
   curl -fsSL "https://auth.pubs.vigoo.dev/auth/v1/whoami"
   ```

   > If `/auth/v1/whoami` returns a `403` / blocked error, check the Railway logs for the rejected proxy source IP and add its CIDR to `trusted_proxies` in [`config.toml`](./config.toml) (or via `TRUSTED_PROXIES`).

5. Open `https://auth.pubs.vigoo.dev/auth/v1/admin`, sign in with your bootstrap admin email/password, register a **Passkey** for your admin account, and then **delete `BOOTSTRAP_ADMIN_PASSWORD_PLAIN`** from Railway variables.

---

## Step 4: Configure Rauthy (Pubs Clients + Optional Google Login)

### 4A. Create the OIDC Client for Pubs Web + MCP

In Rauthy Admin UI → **Clients → Add New Client**:

- **Client ID:** `pubs`
- **Confidential:** `true` (checked)
- **Flows:** `authorization_code` (enable `refresh_token` if you want long-lived MCP sessions)
- **PKCE Challenges:** leave **unchecked** (Golem enforces `S256` PKCE between Browser ↔ Golem, and uses confidential `client_secret` authentication between Golem ↔ Rauthy without a second `code_challenge`)
- **Redirect URIs:**
  - `https://pubs.vigoo.dev/auth/callback`
  - `https://mcp.pubs.vigoo.dev/mcp/oauth/callback`
- **Post Logout Redirect URIs:**
  - `https://pubs.vigoo.dev/`
- **Allowed Origins (CORS):**
  - `https://pubs.vigoo.dev`
- **Scopes / Default Scopes:** include `openid`, `email`, `profile`
- Save, open the **Secret** tab, and copy the generated `CLIENT_SECRET`.

### 4B. Add Google as an Optional Login Method

1. In [Google Cloud Console → Credentials](https://console.cloud.google.com/apis/credentials), open your existing OAuth 2.0 Web Client and add this **Authorized redirect URI**:
   ```text
   https://auth.pubs.vigoo.dev/auth/v1/providers/callback
   ```
   *(Check the exact callback URI shown on Rauthy's **Providers → Add Provider** form — Rauthy displays it at the top of the modal.)*
2. In Rauthy Admin UI → **Providers → Add New Provider**:
   - Choose the **Google** template (or OIDC issuer `https://accounts.google.com`).
   - Paste your Google **Client ID** and **Client Secret**.
   - Scopes: `openid email profile`.
   - Enable **Auto Onboarding** if you want new Google users to be able to register seamlessly (same as email self-registration).
   - Save. Google now appears as an optional button alongside Email/Password & Passkeys on `https://auth.pubs.vigoo.dev`.

### 4C. Test Self-Registration & Mailfence SMTP

1. Open an incognito window and visit `https://auth.pubs.vigoo.dev/auth/v1/users/register`.
2. Register with a non-Google test email address.
3. Confirm the verification email arrives from Mailfence and that completing verification sets `email_verified: true` in Rauthy Admin UI → **Users**.

---

## Step 5: Switch Golem 1.6 to Rauthy

Once Rauthy is live and tested, register the two `custom` security schemes on your Railway Golem server:

```bash
export GOLEM_ADMIN_TOKEN="<your-golem-admin-token>"
export RAUTHY_ISSUER="https://auth.pubs.vigoo.dev/auth/v1/"
export RAUTHY_CLIENT_ID="pubs"
export RAUTHY_CLIENT_SECRET="<paste-secret-from-step-4A>"

# 1. Web UI + HTTP API scheme (PKCE Bearer mode for SPA + real Sign-out)
golem -E railway api security-scheme create rauthy-oidc \
  --provider-type custom \
  --custom-provider-name "Pubs Auth" \
  --custom-issuer-url "$RAUTHY_ISSUER" \
  --client-id "$RAUTHY_CLIENT_ID" \
  --client-secret "$RAUTHY_CLIENT_SECRET" \
  --redirect-url "https://pubs.vigoo.dev/auth/callback" \
  --login-mode authorization-code-pkce \
  --frontend-redirect-uri "https://pubs.vigoo.dev/" \
  --frontend-origin "https://pubs.vigoo.dev" \
  --scope openid --scope email --scope profile

# 2. MCP scheme
golem -E railway api security-scheme create rauthy-oidc-mcp \
  --provider-type custom \
  --custom-provider-name "Pubs Auth MCP" \
  --custom-issuer-url "$RAUTHY_ISSUER" \
  --client-id "$RAUTHY_CLIENT_ID" \
  --client-secret "$RAUTHY_CLIENT_SECRET" \
  --redirect-url "https://mcp.pubs.vigoo.dev/mcp/oauth/callback" \
  --scope openid --scope email --scope profile

# 3. Inspect the new scheme UUID for AuthAgent's PKCE URLs
golem -E railway api security-scheme get rauthy-oidc
```

Then update root [`golem.yaml`](../../golem.yaml):

1. Under `agents.AuthAgent.presets.app-env:railway.config`, replace the UUID in `pkce_authorize_url` and `pkce_token_url` with the UUID from `security-scheme get rauthy-oidc`:
   ```yaml
   pkce_authorize_url: "/.golem/oidc/<NEW_SCHEME_UUID>/authorize"
   pkce_token_url: "/.golem/oidc/<NEW_SCHEME_UUID>/token"
   ```
2. Under `httpApi.deployments.railway`, switch `AuthAgent` and `CatalogAgent` from `securityScheme: google-oidc` to `securityScheme: rauthy-oidc`.
3. Under `mcp.deployments.railway`, switch `CatalogAgent` from `securityScheme: google-oidc-mcp` to `securityScheme: rauthy-oidc-mcp`.
4. Commit, rebuild the frontend, and deploy:
   ```bash
   export PUBS_EDITOR_EMAIL="you@vigoo.dev"
   ./scripts/build-web-dist.sh
   golem -E railway deploy --yes --update-agents automatic
   ```

---

## Security Notes

- **Verified emails enforced end-to-end:** `CatalogAgent` rejects any OIDC token without `email_verified == true`. With Rauthy self-registration + Mailfence SMTP, Rauthy only marks a self-registered email as verified after the user clicks the emailed verification link.
- **Unique emails & admin allowlist:** Make sure `PUBS_EDITOR_EMAIL` matches your verified email in Rauthy. Rauthy enforces unique email addresses per user so no one can register a duplicate account with your admin email.
- **Keep Rauthy patched:** Rauthy is pre-1.0 (`v0.38.x`) with no LTS backports — periodically bump the pinned tag in [`deploy/rauthy/Dockerfile`](./Dockerfile) when new patch releases ship, and snapshot the `/app/data` Railway Volume before minor version upgrades.
