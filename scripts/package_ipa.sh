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
APP_GROUP_ID="group.${BUNDLE_ID_OVERRIDE}"

echo "==> Packaging unsigned IPA for $BUNDLE_ID_OVERRIDE v$VERSION_OVERRIDE ($BUILD_NUM_OVERRIDE)"

APP_PATH="$BUILD_DIR/Build/Products/${CONFIGURATION}-iphoneos/Throne.app"
if [ ! -d "$APP_PATH" ]; then
  echo "ERROR: Built app not found at $APP_PATH" >&2
  find "$BUILD_DIR" -maxdepth 4 -name "*.app" || true
  exit 1
fi

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR/Payload"
APP_OUT="$DIST_DIR/Payload/Throne.app"
cp -R "$APP_PATH" "$APP_OUT"

# Remove any stale code signature artifacts so external signers start clean.
find "$APP_OUT" -name "_CodeSignature" -type d -exec rm -rf {} +
find "$APP_OUT" -name "embedded.mobileprovision" -type f -delete

# Verify Mach-O arm64 binaries for app and extensions.
echo "==> Verifying Mach-O binaries:"
file "$APP_OUT/Throne"
lipo -info "$APP_OUT/Throne" | grep -q "arm64"

for ext in PacketTunnel.appex ThroneWidget.appex; do
  EXT_PATH="$APP_OUT/PlugIns/$ext"
  if [ ! -d "$EXT_PATH" ]; then
    echo "ERROR: Missing embedded extension $EXT_PATH" >&2
    exit 1
  fi
  BIN_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$EXT_PATH/Info.plist")"
  file "$EXT_PATH/$BIN_NAME"
  lipo -info "$EXT_PATH/$BIN_NAME" | grep -q "arm64"
done

# Strict Info.plist validation to catch XcodeGen or build-setting regressions early.
assert_plist_eq() {
  local plist="$1"
  local key="$2"
  local expected="$3"
  local actual
  actual="$(/usr/libexec/PlistBuddy -c "Print :$key" "$plist" 2>/dev/null || true)"
  if [ "$actual" != "$expected" ]; then
    echo "ERROR: $plist key '$key' mismatch: expected '$expected', got '$actual'" >&2
    exit 1
  fi
}

assert_plist_nonempty() {
  local plist="$1"
  local key="$2"
  local actual
  actual="$(/usr/libexec/PlistBuddy -c "Print :$key" "$plist" 2>/dev/null || true)"
  if [ -z "$actual" ]; then
    echo "ERROR: $plist missing or empty key '$key'" >&2
    exit 1
  fi
}

assert_plist_exists() {
  local plist="$1"
  local key="$2"
  if ! /usr/libexec/PlistBuddy -c "Print :$key" "$plist" >/dev/null 2>&1; then
    echo "ERROR: $plist missing required key '$key'" >&2
    exit 1
  fi
}

echo "==> Validating Info.plist files:"
APP_PLIST="$APP_OUT/Info.plist"
assert_plist_eq "$APP_PLIST" "CFBundleIdentifier" "$BUNDLE_ID_OVERRIDE"
assert_plist_eq "$APP_PLIST" "CFBundleShortVersionString" "$VERSION_OVERRIDE"
assert_plist_eq "$APP_PLIST" "CFBundleVersion" "$BUILD_NUM_OVERRIDE"
assert_plist_eq "$APP_PLIST" "CFBundleDisplayName" "Throne"
assert_plist_exists "$APP_PLIST" "UILaunchScreen"
assert_plist_exists "$APP_PLIST" "UIApplicationSceneManifest"
assert_plist_eq "$APP_PLIST" "CFBundleURLTypes:0:CFBundleURLSchemes:0" "throne"
assert_plist_nonempty "$APP_PLIST" "NSCameraUsageDescription"
assert_plist_eq "$APP_PLIST" "ThroneAppGroupIdentifier" "$APP_GROUP_ID"
assert_plist_eq "$APP_PLIST" "ThroneTunnelBundleIdentifier" "${BUNDLE_ID_OVERRIDE}.tunnel"

TUNNEL_PLIST="$APP_OUT/PlugIns/PacketTunnel.appex/Info.plist"
assert_plist_eq "$TUNNEL_PLIST" "CFBundleIdentifier" "${BUNDLE_ID_OVERRIDE}.tunnel"
assert_plist_eq "$TUNNEL_PLIST" "CFBundleShortVersionString" "$VERSION_OVERRIDE"
assert_plist_eq "$TUNNEL_PLIST" "CFBundleVersion" "$BUILD_NUM_OVERRIDE"
assert_plist_eq "$TUNNEL_PLIST" "NSExtension:NSExtensionPointIdentifier" "com.apple.networkextension.packet-tunnel"
assert_plist_eq "$TUNNEL_PLIST" "NSExtension:NSExtensionPrincipalClass" "PacketTunnel.PacketTunnelProvider"

WIDGET_PLIST="$APP_OUT/PlugIns/ThroneWidget.appex/Info.plist"
assert_plist_eq "$WIDGET_PLIST" "CFBundleIdentifier" "${BUNDLE_ID_OVERRIDE}.widget"
assert_plist_eq "$WIDGET_PLIST" "CFBundleShortVersionString" "$VERSION_OVERRIDE"
assert_plist_eq "$WIDGET_PLIST" "CFBundleVersion" "$BUILD_NUM_OVERRIDE"
assert_plist_eq "$WIDGET_PLIST" "NSExtension:NSExtensionPointIdentifier" "com.apple.widgetkit-extension"

# Expand and ad-hoc sign with entitlements (no embedded.mobileprovision, no --options runtime)
# so tools like Sideloadly / AltStore / SideStore / TrollStore / zsign detect required capabilities cleanly.
TMP_ENT_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_ENT_DIR"' EXIT

for name in ThroneApp PacketTunnel ThroneWidget; do
  SRC_ENT="$ROOT_DIR/Entitlements/${name}.entitlements"
  OUT_ENT="$TMP_ENT_DIR/${name}.entitlements"
  sed "s|\$(APP_GROUP_ID)|${APP_GROUP_ID}|g" "$SRC_ENT" > "$OUT_ENT"
  plutil -lint "$OUT_ENT" >/dev/null
  if grep -q '\$(' "$OUT_ENT"; then
    echo "ERROR: Unexpanded build variable in $OUT_ENT" >&2
    exit 1
  fi
done

echo "==> Applying ad-hoc signatures with expanded entitlements:"
codesign --force --sign - --entitlements "$TMP_ENT_DIR/PacketTunnel.entitlements" "$APP_OUT/PlugIns/PacketTunnel.appex"
codesign --force --sign - --entitlements "$TMP_ENT_DIR/ThroneWidget.entitlements" "$APP_OUT/PlugIns/ThroneWidget.appex"
codesign --force --sign - --entitlements "$TMP_ENT_DIR/ThroneApp.entitlements" "$APP_OUT"

echo "==> Verifying embedded ad-hoc entitlements:"
for target_info in \
  "Throne.app|$APP_OUT|1" \
  "PacketTunnel.appex|$APP_OUT/PlugIns/PacketTunnel.appex|1" \
  "ThroneWidget.appex|$APP_OUT/PlugIns/ThroneWidget.appex|0"; do
  IFS='|' read -r label target_path require_ne <<< "$target_info"
  ENT_DUMP="$(codesign -d --entitlements :- "$target_path" 2>/dev/null || true)"
  if ! echo "$ENT_DUMP" | grep -q "$APP_GROUP_ID"; then
    echo "ERROR: $label missing App Group entitlement $APP_GROUP_ID" >&2
    exit 1
  fi
  if [ "$require_ne" = "1" ] && ! echo "$ENT_DUMP" | grep -q "packet-tunnel-provider"; then
    echo "ERROR: $label missing packet-tunnel-provider entitlement" >&2
    exit 1
  fi
done

if [ -n "$(find "$APP_OUT" -name 'embedded.mobileprovision' -type f)" ]; then
  echo "ERROR: Unexpected embedded.mobileprovision found inside unsigned IPA" >&2
  exit 1
fi

IPA_NAME="ThroneIOS-${VERSION_OVERRIDE}-unsigned.ipa"
pushd "$DIST_DIR" >/dev/null
zip -qry "$IPA_NAME" Payload
rm -rf Payload
shasum -a 256 "$IPA_NAME" > SHA256SUMS
popd >/dev/null

echo "==> Created unsigned IPA:"
ls -lh "$DIST_DIR/$IPA_NAME"
cat "$DIST_DIR/SHA256SUMS"
