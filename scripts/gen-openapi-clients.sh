#!/usr/bin/env bash
set -euo pipefail

# Regenerate all MoonBit OpenAPI clients under clients/ from openapi/*.{json,yaml}.
#
# Usage:
#   OPENAPI_MOONBIT_BIN=/path/to/openapi_moonbit.exe ./scripts/gen-openapi-clients.sh
#
# Optional:
#   REFRESH_PUBS_SPEC=1  Pull a fresh openapi/pubs-api.json from $PUBS_OPENAPI_URL
#                        (default: http://pubs.localhost:9006/openapi.json) before generating.

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OPENAPI_MOONBIT_BIN="${OPENAPI_MOONBIT_BIN:-openapi_moonbit}"
PUBS_OPENAPI_URL="${PUBS_OPENAPI_URL:-http://pubs.localhost:9006/openapi.json}"

if [[ ! -x "$OPENAPI_MOONBIT_BIN" ]] && ! command -v "$OPENAPI_MOONBIT_BIN" >/dev/null 2>&1; then
  echo "ERROR: openapi_moonbit binary not found ('$OPENAPI_MOONBIT_BIN')." >&2
  echo "Build https://github.com/vigoo/openapi-moonbit and pass OPENAPI_MOONBIT_BIN=/path/to/openapi_moonbit.exe." >&2
  exit 1
fi

if [[ "${REFRESH_PUBS_SPEC:-0}" == "1" ]]; then
  echo "Fetching live Golem OpenAPI spec from $PUBS_OPENAPI_URL ..."
  TMP_SPEC="$(mktemp "$ROOT_DIR/openapi/pubs-api.json.tmp.XXXXXX")"
  trap 'rm -f "$TMP_SPEC"' EXIT
  curl -fsSL "$PUBS_OPENAPI_URL" -o "$TMP_SPEC"
  python3 -m json.tool "$TMP_SPEC" >/dev/null
  mv "$TMP_SPEC" "$ROOT_DIR/openapi/pubs-api.json"
  trap - EXIT
fi

echo "Generating clients/pubs_api_client ..."
"$OPENAPI_MOONBIT_BIN" generate \
  -s "$ROOT_DIR/openapi/pubs-api.json" \
  -o "$ROOT_DIR/clients/pubs_api_client" \
  --module vigoo/pubs_api_client \
  --client-name PubsApiClient \
  --ignore-path '/webhooks/*' \
  --ignore-path '/openapi*' \
  --ignore-path '/auth/*' \
  --emit-typed-errors \
  --lenient

echo "Generating clients/google_places_client ..."
"$OPENAPI_MOONBIT_BIN" generate \
  -s "$ROOT_DIR/openapi/google-places-v1.yaml" \
  -o "$ROOT_DIR/clients/google_places_client" \
  --module vigoo/google_places_client \
  --client-name GooglePlacesClient

echo "Generating clients/gemini_client ..."
"$OPENAPI_MOONBIT_BIN" generate \
  -s "$ROOT_DIR/openapi/gemini-v1beta.yaml" \
  -o "$ROOT_DIR/clients/gemini_client" \
  --module vigoo/gemini_client \
  --client-name GeminiClient

echo "Generating clients/openai_client ..."
"$OPENAPI_MOONBIT_BIN" generate \
  -s "$ROOT_DIR/openapi/openai-responses-v1.yaml" \
  -o "$ROOT_DIR/clients/openai_client" \
  --module vigoo/openai_client \
  --client-name OpenAiClient

echo "Generating clients/anthropic_client ..."
"$OPENAPI_MOONBIT_BIN" generate \
  -s "$ROOT_DIR/openapi/anthropic-messages-v1.yaml" \
  -o "$ROOT_DIR/clients/anthropic_client" \
  --module vigoo/anthropic_client \
  --client-name AnthropicClient

echo "Done regenerating all 5 OpenAPI clients."
