#!/bin/bash
# Create a stable self-signed code-signing identity for local AuraEQ builds.
#
# Why this exists: macOS keys the System Audio Recording permission to an
# application's code signature. An ad-hoc signature changes on every rebuild, so
# the permission has to be granted again each time. A self-signed certificate is
# free, needs no Apple Developer account, and stays the same across rebuilds.
#
# This script cannot create the certificate for you: `security` has no
# non-interactive way to generate a self-signed code-signing certificate, and the
# steps below need your login keychain password. It prints what to do and then
# checks whether it worked.
set -euo pipefail

NAME="AuraEQ Local Signing"

# No -v: a self-signed root is reported as CSSMERR_TP_NOT_TRUSTED and `-v` hides
# it, even though codesign can sign with it and the signature is stable. Marking
# it trusted is not needed and would add a root to your trust settings.
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$NAME\""; then
    echo "The '$NAME' identity already exists:"
    security find-identity -p codesigning | grep "\"$NAME\"" | sort -u
    COUNT="$(security find-identity -p codesigning | grep "\"$NAME\"" | awk '{print $2}' | sort -u | wc -l | tr -d ' ')"
    if [ "$COUNT" -gt 1 ]; then
        echo
        echo "WARNING: $COUNT certificates share this name. bundle.sh uses the first."
        echo "Delete the extras in Keychain Access so the signature stays the same."
    fi
    echo
    echo "Scripts/bundle.sh will use it automatically."
    exit 0
fi

cat <<EOF
No '$NAME' identity found. To create one:

  1. Open Keychain Access (it is in /Applications/Utilities).
  2. Menu: Keychain Access > Certificate Assistant > Create a Certificate…
  3. Name:             $NAME
     Identity Type:    Self Signed Root
     Certificate Type: Code Signing
  4. Tick "Let me override defaults" only if you want to change the validity
     period; the defaults are fine otherwise.
  5. Create it, and leave it in the login keychain.

Then run this script again to confirm, and build with:

  Scripts/bundle.sh

Existing code-signing identities on this machine:
EOF
security find-identity -v -p codesigning 2>/dev/null | sed 's/^/  /' || echo "  none"
exit 1
