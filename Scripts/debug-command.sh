#!/bin/bash
# Compile (once) and run the debug command sender. See debug-command.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
BIN=.build/debug-command
if [ ! -x "$BIN" ] || [ Scripts/debug-command.swift -nt "$BIN" ]; then
    swiftc -O Scripts/debug-command.swift -o "$BIN"
fi
exec "$BIN" "$@"
