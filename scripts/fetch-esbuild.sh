#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-0.28.2}"
DEST_DIR="$(cd "$(dirname "$0")/.." && pwd)/T3Pad/Resources/esbuild"
mkdir -p "$DEST_DIR"

echo "Fetching esbuild-wasm@${VERSION} into ${DEST_DIR}..."
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TARBALL_URL="https://registry.npmjs.org/esbuild-wasm/-/esbuild-wasm-${VERSION}.tgz"
curl -fsSL "$TARBALL_URL" -o "$TMP_DIR/esbuild-wasm.tgz"
tar -xzf "$TMP_DIR/esbuild-wasm.tgz" -C "$TMP_DIR"

cp "$TMP_DIR/package/lib/browser.min.js" "$DEST_DIR/browser.min.js"
cp "$TMP_DIR/package/esbuild.wasm" "$DEST_DIR/esbuild.wasm"

ls -lh "$DEST_DIR/browser.min.js" "$DEST_DIR/esbuild.wasm"
