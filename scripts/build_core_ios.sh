#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/throne.properties"

THRONE_DIR="${THRONE_DIR:-${RUNNER_TEMP:-/tmp}/Throne}"
DEST_FRAMEWORKS="$ROOT_DIR/Frameworks"
DEST_SCHEMA="$ROOT_DIR/ThroneApp/Resources/Assets/schema/sing-box.json"
INCLUDE_SIMULATOR="${INCLUDE_SIMULATOR:-0}"

# Full Throne mobile feature set + with_low_memory for iOS 50 MiB NetworkExtension Jetsam guard.
TAGS="with_gvisor,with_quic,with_wireguard,with_utls,with_clash_api,with_openvpn,with_openconnect,with_naive_outbound,with_low_memory,badlinkname,tfogo_checklinkname0"

if [ "$INCLUDE_SIMULATOR" = "1" ]; then
  TARGET="ios,iossimulator"
else
  TARGET="ios"
fi

echo "==> Fetching throneproj/Throne @ $THRONE_CORE_REF"
rm -rf "$THRONE_DIR"
git init -q "$THRONE_DIR"
git -C "$THRONE_DIR" remote add origin https://github.com/throneproj/Throne.git
git -C "$THRONE_DIR" fetch -q --depth 1 origin "$THRONE_CORE_REF"
git -C "$THRONE_DIR" checkout -q --detach FETCH_HEAD

echo "==> Applying iOS NetworkExtension patch to core/mobile"
python3 "$ROOT_DIR/CorePatch/apply_ios_patch.py" "$THRONE_DIR"

mkdir -p "$DEST_FRAMEWORKS" "$(dirname "$DEST_SCHEMA")"

echo "==> Building ThroneCore.xcframework (target=$TARGET, iosversion=$IOS_DEPLOYMENT_TARGET)"
pushd "$THRONE_DIR/core" >/dev/null

VERSION_SINGBOX="$(go list -m -f '{{.Version}}' github.com/sagernet/sing-box)"
echo "    sing-box version: $VERSION_SINGBOX"

gomobile bind -v \
  -o "$DEST_FRAMEWORKS/ThroneCore.xcframework" \
  -target "$TARGET" \
  -iosversion "$IOS_DEPLOYMENT_TARGET" \
  -trimpath \
  -ldflags "-s -w -checklinkname=0 -X github.com/sagernet/sing-box/constant.Version=${VERSION_SINGBOX} -X runtime.godebugDefault=multipathtcp=0,tlsdemote256ecc=0" \
  -tags "$TAGS" \
  ./mobile

echo "==> Generating sing-box JSON schema"
CGO_ENABLED=0 go run -trimpath -ldflags=-checklinkname=0 \
  -tags "${TAGS},with_purego" \
  ./cmd/schemagen -o "$DEST_SCHEMA"

popd >/dev/null

echo "==> Verifying ThroneCore.xcframework and schema"
test -d "$DEST_FRAMEWORKS/ThroneCore.xcframework/ios-arm64/ThroneCore.framework"
python3 -c 'import json, sys; json.load(open(sys.argv[1]))' "$DEST_SCHEMA"
ls -la "$DEST_FRAMEWORKS/ThroneCore.xcframework"
ls -la "$DEST_FRAMEWORKS/ThroneCore.xcframework/ios-arm64/ThroneCore.framework/Headers"
