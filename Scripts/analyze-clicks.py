#!/usr/bin/env python3
"""Look for clicks in a probe capture taken while presets were switching.

A click is broadband energy in the output that the input does not have. The
equaliser changes the high-frequency level legitimately, so instead of a fixed
threshold this compares, block by block, the output's high-frequency content
(second difference, which is a steep high-pass) with the input's, and reports
the largest jump of that ratio relative to its median. A ramped coefficient
change moves the ratio smoothly; a discontinuity produces a one-block spike.

Usage: Scripts/analyze-clicks.py <label> [block]
"""
import os, sys, json
import numpy as np
label = sys.argv[1]; block = int(sys.argv[2]) if len(sys.argv) > 2 else 128
base = os.path.expanduser(f"~/Library/Logs/AuraEQ/probe-{label}")
x = np.fromfile(base + ".in.f32", dtype=np.float32).astype(float)
y = np.fromfile(base + ".out.f32", dtype=np.float32).astype(float)
# Align for the kernel's constant look-ahead delay, when the probe records it.
meta = json.load(open(base + ".json")) if os.path.exists(base + ".json") else {}
delay = int(meta.get("latencyFrames", 0) or 0)
if delay > 0:
    x, y = x[:-delay], y[delay:]
dx, dy = np.diff(x, 2), np.diff(y, 2)
n = len(dx) // block
ex = np.sqrt(np.mean(dx[:n*block].reshape(n, block) ** 2, axis=1)) + 1e-9
ey = np.sqrt(np.mean(dy[:n*block].reshape(n, block) ** 2, axis=1)) + 1e-9
ratio_db = 20 * np.log10(ey / ex)
# Compare each block with the median of its neighbours (±8 blocks).
spikes = []
for i in range(n):
    neighbourhood = np.concatenate([ratio_db[max(0, i-8):i], ratio_db[i+1:i+9]])
    spikes.append(ratio_db[i] - np.median(neighbourhood))
spikes = np.array(spikes)
worst = int(np.argmax(spikes))
print(json.dumps({"label": label, "blocks": n, "blockFrames": block,
                  "worstSpikeDB": round(float(spikes[worst]), 2),
                  "worstAtSeconds": round(worst * block / 44100, 3),
                  "blocksOver3dB": int(np.sum(spikes > 3)),
                  "maxStepOut": float(np.max(np.abs(np.diff(y)))),
                  "maxStepIn": float(np.max(np.abs(np.diff(x))))}))
