#!/bin/bash
# Measure every built-in preset, and bypass, on whatever is playing right now,
# through the running AuraEQ. Needs AuraEQ launched with debug diagnostics on
# (see Sources/AuraEQApp/DebugDiagnostics.swift) and real audio playing.
# Restores Flat and EQ on when done.
set -euo pipefail
cd "$(dirname "$0")/.."
STAMP="$(date +%H%M%S)"
PRESETS=("Flat" "XM5 Reference" "XM5 Balanced" "Hip-Hop" "Deep Bass" "Clear Vocals"
         "Sinhala Music" "Acoustic" "Cinema" "Late Night")
Scripts/debug-command.sh eq on
for preset in "${PRESETS[@]}"; do
    label="$STAMP-$(echo "$preset" | tr 'A-Z ' 'a-z-')"
    Scripts/debug-command.sh preset "$preset"
    sleep 0.8          # past the 30 ms coefficient ramp, with margin
    Scripts/debug-command.sh probe "$label"
    sleep 2.4          # 65536 frames at 44.1 kHz is 1.49 s
    python3 Scripts/analyze-probe.py "$label" --json
done
Scripts/debug-command.sh preset "Deep Bass"
Scripts/debug-command.sh eq off
sleep 0.8
Scripts/debug-command.sh probe "$STAMP-bypass"
sleep 2.4
python3 Scripts/analyze-probe.py "$STAMP-bypass" --json
Scripts/debug-command.sh eq on
Scripts/debug-command.sh preset "Flat"
