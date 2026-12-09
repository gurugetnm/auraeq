#!/bin/bash
# Print just the compiler diagnostics from a swift build/test run, without the
# full frontend command lines that drown them out.
set -o pipefail
"$@" 2>&1 | grep -E "^[^ ].*(error|warning):" | grep -v "Failed frontend" | sort -u
