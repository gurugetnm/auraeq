#!/bin/bash
# Measure a running process's average CPU over a window, from the kernel's
# cumulative CPU-time counter rather than ps's decaying %cpu estimate.
# Usage: Scripts/cpu-sample.sh [seconds] [process-name]
set -euo pipefail
SECONDS_TO_SAMPLE="${1:-20}"
NAME="${2:-AuraEQ}"
PID="$(pgrep -x "$NAME" | head -1)" || { echo "$NAME is not running" >&2; exit 1; }

cpu_seconds() {
    # ps prints [dd-]hh:mm:ss.cc or mm:ss.cc
    ps -o time= -p "$PID" | awk '{
        n = split($1, part, ":"); s = 0
        for (i = 1; i <= n; i++) s = s * 60 + part[i]
        print s }'
}
START_CPU="$(cpu_seconds)"; START_T="$(date +%s.%N 2>/dev/null || python3 -c 'import time;print(time.time())')"
sleep "$SECONDS_TO_SAMPLE"
END_CPU="$(cpu_seconds)"; END_T="$(python3 -c 'import time;print(time.time())')"
RSS_KB="$(ps -o rss= -p "$PID" | tr -d ' ')"
FOOTPRINT="$(footprint -p "$PID" 2>/dev/null | sed -n 's/.*Footprint: \([0-9.]* [KMG]*B\).*/\1/p' | head -1)" || true
python3 - "$START_CPU" "$END_CPU" "$START_T" "$END_T" "$RSS_KB" "${FOOTPRINT:-n/a}" "$PID" <<'PY'
import sys
c0, c1, t0, t1 = map(float, sys.argv[1:5])
wall = t1 - t0
print(f"pid {sys.argv[7]}: {100*(c1-c0)/wall:.2f}% of one core over {wall:.1f} s "
      f"(cpu {c1-c0:.2f} s); RSS {int(sys.argv[5])/1024:.1f} MB; footprint {sys.argv[6]}")
PY
