#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_IPA="${1:-$ROOT/build/LingQiong.ipa}"

cd "$ROOT"
echo "==> Generating Xcode project via xcodegen..."
xcodegen generate

echo "==> Building Release arm64 iOS application..."
xcodebuild \
  -project PocketQwen4.xcodeproj \
  -scheme PocketQwen4 \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$ROOT/build" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP="$ROOT/build/Build/Products/Release-iphoneos/PocketQwen4.app"
STAGE="$ROOT/build/ipa_stage"
rm -rf "$STAGE" "$OUT_IPA"
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/PocketQwen4.app"

echo "==> Embedding increased-memory-limit entitlement (ad-hoc pre-sign)..."
for fw in "$STAGE/Payload/PocketQwen4.app/Frameworks/"*.framework; do
  [ -d "$fw" ] && codesign --force --sign - "$fw"
done
codesign --force --sign - --entitlements "$ROOT/PocketQwen4.entitlements" "$STAGE/Payload/PocketQwen4.app"

echo "==> Packaging IPA -> $OUT_IPA"
mkdir -p "$(dirname "$OUT_IPA")"
(cd "$STAGE" && zip -qr "$OUT_IPA" Payload)
ls -lh "$OUT_IPA"
