#!/usr/bin/env bash
set -euo pipefail

# Bootstrap the MoonBit RC1 Golem 1.6 SDK (`golem_sdk` + `golem_sdk_tools`) from
# https://github.com/golemcloud/golem/pull/4887 into `./.golem-rc1-sdk/` (gitignored).
#
# Only needed locally to build/deploy the MoonBit Wasm backend before PR #4887 is
# published to mooncakes.io. Railway deployment uses the official
# `golemservices/golem:v1.6.4` server image and does not require this directory.

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SDK_DIR="$ROOT_DIR/.golem-rc1-sdk"
GOLEM_REPO="${GOLEM_REPO:-https://github.com/golemcloud/golem.git}"
GOLEM_REF="${GOLEM_REF:-refs/pull/4887/head}"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/golem-rc1-sdk.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Fetching sdks/moonbit/{golem_sdk,golem_sdk_tools} from $GOLEM_REPO ($GOLEM_REF) ..."
git init -q "$TMP_DIR"
git -C "$TMP_DIR" remote add origin "$GOLEM_REPO"
git -C "$TMP_DIR" config core.sparseCheckout true
git -C "$TMP_DIR" sparse-checkout set sdks/moonbit/golem_sdk sdks/moonbit/golem_sdk_tools
git -C "$TMP_DIR" fetch --depth=1 --filter=blob:none origin "$GOLEM_REF"
git -C "$TMP_DIR" checkout -q FETCH_HEAD

mkdir -p "$SDK_DIR"
rm -rf "$SDK_DIR/golem_sdk" "$SDK_DIR/golem_sdk_tools"
cp -R "$TMP_DIR/sdks/moonbit/golem_sdk" "$SDK_DIR/golem_sdk"
cp -R "$TMP_DIR/sdks/moonbit/golem_sdk_tools" "$SDK_DIR/golem_sdk_tools"

echo "Building golem_sdk_tools (native release) ..."
moon -C "$SDK_DIR/golem_sdk_tools" build --target native --release

echo "Ready: $SDK_DIR"
