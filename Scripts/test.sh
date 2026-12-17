#!/bin/bash
# Run the test suite.
#
# swift-testing's macros need the TestingMacros compiler plugin. A full Xcode
# install provides it automatically; a Command Line Tools-only install ships the
# plugin but does not register it, so it has to be loaded explicitly. Detect which
# situation we are in rather than hardcoding either.
set -euo pipefail
cd "$(dirname "$0")/.."

ARGS=()
CLT_PLUGIN="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
DEFAULT_PLUGIN_DIR="$(dirname "$(xcrun --find swift-frontend)")/../lib/swift/host/plugins"

if [ ! -f "$DEFAULT_PLUGIN_DIR/libTestingMacros.dylib" ] && [ -f "$CLT_PLUGIN" ]; then
    ARGS+=(-Xswiftc -load-plugin-library -Xswiftc "$CLT_PLUGIN")
fi

# bash 3.2 (macOS) treats an empty array as unbound under set -u.
exec swift test ${ARGS[@]+"${ARGS[@]}"} "$@"
