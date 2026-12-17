#!/bin/bash
# Print just the compiler diagnostics from a swift build/test run, without the
# full frontend command lines that drown them out, and exit with the command's
# own status so a failed build is never mistaken for a clean one.
#
# This toolchain prints diagnostics both as "path:line:col: error: ..." and as
# "error: path:line:col ..." (the latter from the Xcode-style build engine), so
# match "error:" / "warning:" anywhere, then drop the frontend command dumps.
OUTPUT="$("$@" 2>&1)"
STATUS=$?
printf '%s\n' "$OUTPUT" \
    | grep -E "(error|warning):" \
    | grep -vE "Failed frontend|builtin-SwiftDriver|ld: warning: search path" \
    | cut -c1-400 | sort -u
if [ $STATUS -ne 0 ]; then echo "FAILED (exit $STATUS)"; fi
exit $STATUS
