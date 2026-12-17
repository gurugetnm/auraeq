#!/bin/bash
# Build AuraEQ's release artifacts: a signed app, a DMG, a ZIP and SHA-256 sums.
#
# Runs locally, not in CI: the app is signed with the "AuraEQ Local Signing"
# identity in this Mac's keychain (Scripts/make-cert.sh), which keeps the System
# Audio Recording permission valid across updates. A Developer ID identity is
# used instead if one exists. Neither the app nor the DMG is notarised.
#
# Usage: Scripts/release.sh        (writes dist/release/)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(tr -d '[:space:]' < VERSION)"
ARCH="$(uname -m)"
NAME="AuraEQ-v$VERSION-macOS-$ARCH"
OUT="dist/release"

./Scripts/test.sh >/dev/null
./Scripts/bundle.sh >/dev/null
APP="dist/AuraEQ.app"

echo "==> checking $APP"
shown="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[ "$shown" = "$VERSION" ] || { echo "bundle says $shown, VERSION says $VERSION" >&2; exit 1; }
identifier="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist")"
[ "$identifier" = "com.gurugetnm.auraeq" ] || { echo "unexpected identifier $identifier" >&2; exit 1; }
archs="$(lipo -archs "$APP/Contents/MacOS/AuraEQ")"
[ "$archs" = "$ARCH" ] || { echo "binary is $archs, expected $ARCH" >&2; exit 1; }
codesign --verify --strict --verbose=2 "$APP"
echo "    version $shown, $identifier, $archs"

rm -rf "$OUT"
mkdir -p "$OUT"

echo "==> zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/$NAME.zip"

echo "==> dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/AuraEQ.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "AuraEQ $VERSION" -srcfolder "$STAGE" -fs HFS+ \
    -format UDZO -imagekey zlib-level=9 -ov "$OUT/$NAME.dmg"
hdiutil verify -quiet "$OUT/$NAME.dmg"

echo "==> checksums"
( cd "$OUT" && shasum -a 256 "$NAME.dmg" "$NAME.zip" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt )

ls -l "$OUT"
