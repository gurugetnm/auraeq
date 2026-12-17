#!/bin/bash
# Assemble AuraEQ.app from the SwiftPM build product.
#
# SwiftPM does not produce application bundles, and AuraEQ needs one: the System
# Audio Recording permission is granted to a bundle carrying
# NSAudioCaptureUsageDescription, and macOS keys the permission to the bundle's
# code signature.
#
# Usage: Scripts/bundle.sh [--debug] [--identity "Developer ID Application: ..."]
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIGURATION=release
IDENTITY=""
# The single source of the version; --version overrides it for test builds.
VERSION="$(tr -d '[:space:]' < VERSION)"

while [ $# -gt 0 ]; do
    case "$1" in
        --debug) CONFIGURATION=debug; shift ;;
        --identity) IDENTITY="$2"; shift 2 ;;
        --version) VERSION="$2"; shift 2 ;;
        *) echo "unknown option: $1" >&2; exit 2 ;;
    esac
done

echo "==> building ($CONFIGURATION)"
swift build -c "$CONFIGURATION" --product AuraEQ

BINARY="$(swift build -c "$CONFIGURATION" --product AuraEQ --show-bin-path)/AuraEQ"
if [ ! -f "$BINARY" ]; then
    # The Xcode-style build layout puts products elsewhere than --show-bin-path
    # reports on a Command Line Tools install.
    BINARY="$(find .build -type f -perm +111 -name AuraEQ | grep -i "/$CONFIGURATION/" | head -1)"
fi
[ -f "$BINARY" ] || { echo "could not find the built AuraEQ binary" >&2; exit 1; }
echo "==> binary: $BINARY"

APP="dist/AuraEQ.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BINARY" "$APP/Contents/MacOS/AuraEQ"
BUILD_NUMBER="$(date +%Y%m%d%H%M)"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" \
    Resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
# The icon is drawn by Scripts/make-icon.swift (no actool without Xcode).
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

plutil -lint "$APP/Contents/Info.plist" >/dev/null
echo "==> bundle assembled: $APP"

echo "==> signing"
if [ -z "$IDENTITY" ]; then
    # Prefer a real identity if the machine has one; fall back to ad-hoc.
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)"
fi
if [ -z "$IDENTITY" ]; then
    # The local identity is a self-signed root, so `find-identity -v` hides it
    # (CSSMERR_TP_NOT_TRUSTED). Trust is irrelevant here: codesign signs with it,
    # and TCC keys the permission to the designated requirement, which pins the
    # certificate's hash. Sign by hash so a duplicate certificate cannot make the
    # choice ambiguous.
    IDENTITY="$(security find-identity -p codesigning 2>/dev/null \
        | awk '/"AuraEQ Local Signing"/ { print $2; exit }')"
fi

if [ -n "$IDENTITY" ]; then
    echo "    identity: $IDENTITY"
    codesign --force --sign "$IDENTITY" \
        --identifier com.gurugetnm.auraeq \
        --options runtime \
        --timestamp=none \
        "$APP"
else
    echo "    no signing identity found; signing ad-hoc."
    echo "    NOTE: an ad-hoc signature changes on every rebuild, so macOS is likely"
    echo "    to ask for the System Audio Recording permission again after each build."
    echo "    Run Scripts/make-cert.sh once to create a stable local identity."
    codesign --force --sign - --identifier com.gurugetnm.auraeq "$APP"
fi

codesign --verify --verbose=2 "$APP" 2>&1 | sed 's/^/    /'
echo
echo "==> done: $APP"
echo "    open \"$APP\""
