#!/usr/bin/env python3
"""Click detector for a probe taken while a steady low tone was playing.

A 200 Hz tone has essentially no energy above a few kHz, so the fourth
difference of the output (a very steep high-pass) is tiny unless the waveform
has a discontinuity. Reports the largest fourth-difference sample of the output
and of the input, in the 0.25 s..1.35 s window where the tone is steady.
Usage: Scripts/analyze-tone-clicks.py <label>
"""
import os, sys, json
import numpy as np
base = os.path.expanduser(f"~/Library/Logs/AuraEQ/probe-{sys.argv[1]}")
x = np.fromfile(base + ".in.f32", dtype=np.float32).astype(float)
y = np.fromfile(base + ".out.f32", dtype=np.float32).astype(float)
a, b = int(0.05*44100), int(1.45*44100)
hx, hy = np.abs(np.diff(x[a:b], 4)), np.abs(np.diff(y[a:b], 4))
rms_y = np.sqrt(np.mean(y[a:b] ** 2))
print(json.dumps({"label": sys.argv[1],
    "toneRmsOutDB": round(20*np.log10(rms_y + 1e-12), 1),
    "hfPeakInDB": round(20*np.log10(hx.max() + 1e-12), 1),
    "hfPeakOutDB": round(20*np.log10(hy.max() + 1e-12), 1),
    "hfPeakOutRelToToneDB": round(20*np.log10(hy.max()/(rms_y+1e-12) + 1e-12), 1),
    "hfPeakAtSeconds": round((a + int(np.argmax(hy)))/44100, 3)}))
