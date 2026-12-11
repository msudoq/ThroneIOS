#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/throne.properties"

BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/build}"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
CONFIGURATION="${CONFIGURATION:-Release}"
BUNDLE_ID_OVERRIDE="${APP_BUNDLE_ID_OVERRIDE:-$APP_BUNDLE_ID}"
VERSION_OVERRIDE="${APP_VERSION_OVERRIDE:-$APP_VERSION}"
BUILD_NUM_OVERRIDE="${BUILD_NUMBER_OVERRIDE:-$BUILD_NUMBER}"

echo "==> Packaging unsigned IPA for $BUNDLE_ID_OVERRIDE v$VERSION_OVERRIDE ($BUILD_NUM_OVERRIDE)"

APP_PATH="$BUILD_DIR/Build/Products/${CONFIGURATION}-iphoneos/Throne.app"
if [ ! -d "$APP_PATH" ]; then
  echo "ERROR: Built app not found at $APP_PATH" >&2
  find "$BUILD_DIR" -maxdepth 4 -name "*.app" || true
  exit 1
fi

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR/Payload"
cp -R "$APP_PATH" "$DIST_DIR/Payload/Throne.app"

# Remove any stale code signature artifacts so external signers start clean.
find "$DIST_DIR/Payload/Throne.app" -name "_CodeSignature" -type d -exec rm -rf {} +
find "$DIST_DIR/Payload/Throne.app" -name "embedded.mobileprovision" -type f -delete

# Verify Mach-O arm64 binaries for app and extensions.
echo "==> Verifying Mach-O binaries:"
file "$DIST_DIR/Payload/Throne.app/Throne"
lipo -info "$DIST_DIR/Payload/Throne.app/Throne" | grep -q "arm64"

for ext in PacketTunnel.appex ThroneWidget.appex; do
  EXT_PATH="$DIST_DIR/Payload/Throne.app/PlugIns/$ext"
  if [ ! -d "$EXT_PATH" ]; then
    echo "ERROR: Missing embedded extension $EXT_PATH" >&2
    exit 1
  fi
  BIN_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$EXT_PATH/Info.plist")"
  file "$EXT_PATH/$BIN_NAME"
  lipo -info "$EXT_PATH/$BIN_NAME" | grep -q "arm64"
done

IPA_NAME="ThroneIOS-${VERSION_OVERRIDE}-unsigned.ipa"
pushd "$DIST_DIR" >/dev/null
zip -qry "$IPA_NAME" Payload
rm -rf Payload
shasum -a 256 "$IPA_NAME" > SHA256SUMS
popd >/dev/null

echo "==> Created unsigned IPA:"
ls -lh "$DIST_DIR/$IPA_NAME"
cat "$DIST_DIR/SHA256SUMS"
