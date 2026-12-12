#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$HOME/.moon/bin:$PATH"

moon -C "$ROOT_DIR/web" build --target js --release

STAGE_DIR="$(mktemp -d "$ROOT_DIR/.web-dist.tmp.XXXXXX")"
cleanup() {
  rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

cp "$ROOT_DIR/web/styles.css" "$STAGE_DIR/styles.css"
cp "$ROOT_DIR/web/map_bridge.js" "$STAGE_DIR/map_bridge.js"
cp "$ROOT_DIR/web/_build/js/release/build/vigoo/pubs_web/app/app.js" "$STAGE_DIR/app.js"

# Rewrite index.html to load ./app.js directly from WebAssetsAgent
sed \
  -e 's|./_build/js/release/build/vigoo/pubs_web/app/app.js|./app.js|g' \
  -e '/catalog_data\.js/d' \
  "$ROOT_DIR/web/index.html" > "$STAGE_DIR/index.html"

if ! grep -q 'src="./app.js"' "$STAGE_DIR/index.html"; then
  echo "ERROR: staged index.html does not reference ./app.js after rewrite" >&2
  exit 1
fi

rm -rf "$ROOT_DIR/web-dist"
mv "$STAGE_DIR" "$ROOT_DIR/web-dist"
trap - EXIT

echo "Built web-dist/ ($(du -sh "$ROOT_DIR/web-dist" | awk '{print $1}'))"
