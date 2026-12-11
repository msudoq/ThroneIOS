#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ASSETS_DIR="$ROOT_DIR/ThroneApp/Resources/Assets"
RP_DIR="$ASSETS_DIR/routeprofiles"
DASH_DIR="$ASSETS_DIR/sb-dashboard"

echo "==> Fetching throneproj/routeprofiles snapshot"
rm -rf "$RP_DIR"
mkdir -p "$RP_DIR/profile"
curl -fsSL --retry 3 -o "$RP_DIR/srslist.h" \
  https://raw.githubusercontent.com/throneproj/routeprofiles/rule-set/srslist.h
test -s "$RP_DIR/srslist.h"
curl -fsSL --retry 3 https://codeload.github.com/throneproj/routeprofiles/tar.gz/refs/heads/profile \
  | tar -xz --strip-components=1 -C "$RP_DIR/profile"

echo "==> Fetching SagerNet/sing-box-dashboard snapshot"
rm -rf "$DASH_DIR"
mkdir -p "$DASH_DIR"
curl -fsSL --retry 3 https://codeload.github.com/SagerNet/sing-box-dashboard/tar.gz/refs/heads/gh-pages \
  | tar -xz --strip-components=1 -C "$DASH_DIR"
find "$DASH_DIR" -type f -name '.*' -delete
test -s "$DASH_DIR/index.html"

echo "==> Assets ready:"
du -sh "$RP_DIR" "$DASH_DIR"
