#!/usr/bin/env python3
"""Compare the live engine's measured transfer function with its designed one.

Reads a capture written by AuraEQ's debug probe (probe-<label>.in.f32,
.out.f32 and .json in ~/Library/Logs/AuraEQ) and prints, per 1/3-octave band,
the measured gain (H = Sxy / Sxx, Welch-averaged), the coherence and the
designed gain from the configuration the engine was running.

Bands whose coherence is below the threshold, or whose input energy is too low
to measure (music rarely fills every band), are reported as unmeasured rather
than guessed. The output soft-clips above its knee, so a band that the input
drove into the knee can legitimately read low; the peak column says how close
the output came to full scale.

Usage: Scripts/analyze-probe.py <label> [--json]
"""
import json
import os
import sys

import numpy as np

LOG_DIR = os.path.expanduser("~/Library/Logs/AuraEQ")
COHERENCE_MIN = 0.98


def welch(x, y, fs, nperseg=4096):
    window = np.hanning(nperseg)
    step = nperseg // 2
    sxx = np.zeros(nperseg // 2 + 1)
    syy = np.zeros_like(sxx)
    sxy = np.zeros_like(sxx, dtype=complex)
    count = 0
    for start in range(0, len(x) - nperseg + 1, step):
        fx = np.fft.rfft(x[start:start + nperseg] * window)
        fy = np.fft.rfft(y[start:start + nperseg] * window)
        sxx += np.abs(fx) ** 2
        syy += np.abs(fy) ** 2
        sxy += np.conj(fx) * fy
        count += 1
    freqs = np.fft.rfftfreq(nperseg, 1 / fs)
    return freqs, sxx / count, syy / count, sxy / count


def analyse(label):
    base = os.path.join(LOG_DIR, f"probe-{label}")
    meta = json.load(open(base + ".json"))
    x = np.fromfile(base + ".in.f32", dtype=np.float32).astype(np.float64)
    y = np.fromfile(base + ".out.f32", dtype=np.float32).astype(np.float64)
    fs = meta["sampleRate"]
    # The kernel delays its output by a fixed look-ahead; align before comparing.
    delay = int(meta.get("latencyFrames", 0) or 0)
    if delay > 0:
        x, y = x[:-delay], y[delay:]
    designed = np.array(meta["designedDB"]) if meta["designedDB"] else None
    # Two resolutions: long segments for the bass, where bins are otherwise wider
    # than a third of an octave, shorter (more averages) above.
    spectra = {n: welch(x, y, fs, nperseg=n) for n in (4096, 16384)}

    centres = [25 * 2 ** (i / 3) for i in range(0, 30)]
    centres = [c for c in centres if c < min(20000, fs * 0.45)]
    rows = []
    for centre in centres:
        freqs, sxx, syy, sxy = spectra[16384 if centre < 250 else 4096]
        with np.errstate(divide="ignore", invalid="ignore"):
            h = np.abs(sxy) / sxx
            coherence = np.abs(sxy) ** 2 / (sxx * syy)
        floor = 1e-12 * len(freqs)
        lo, hi = centre / 2 ** (1 / 6), centre * 2 ** (1 / 6)
        sel = (freqs >= lo) & (freqs < hi) & (coherence > COHERENCE_MIN) & (sxx > floor)
        if sel.sum() == 0:
            rows.append(dict(f=centre, measured=None, designed=None, coherence=None))
            continue
        weights = sxx[sel] / np.sum(sxx[sel])
        measured = 20 * np.log10(np.sum(h[sel] * weights))
        # The design, weighted by the same input spectrum over the same bins, so
        # measured and designed are averaged identically.
        if not meta["eqEnabled"]:
            designed_db = 0.0
        elif designed is not None:
            design_bins = np.interp(np.log10(freqs[sel]), np.log10(designed[:, 0]), designed[:, 1])
            designed_db = 20 * np.log10(np.sum(10 ** (design_bins / 20) * weights))
        else:
            designed_db = None
        rows.append(dict(f=centre, measured=float(measured),
                         designed=None if designed_db is None else float(designed_db),
                         coherence=float(np.mean(coherence[sel]))))

    identical = bool(np.array_equal(x, y))
    max_abs_diff = float(np.max(np.abs(x - y)))
    peak_out = float(20 * np.log10(max(np.max(np.abs(y)), 1e-12)))
    peak_in = float(20 * np.log10(max(np.max(np.abs(x)), 1e-12)))
    errors = [abs(r["measured"] - r["designed"]) for r in rows
              if r["measured"] is not None and r["designed"] is not None]
    return dict(label=label, preset=meta["preset"], eqEnabled=meta["eqEnabled"], fs=fs,
                frames=len(x), inputSilent=bool(np.max(np.abs(x)) == 0),
                bitIdentical=identical, maxAbsDiff=max_abs_diff,
                peakInDB=peak_in, peakOutDB=peak_out, bands=rows,
                measuredBands=len(errors),
                worstErrorDB=max(errors) if errors else None,
                meanErrorDB=float(np.mean(errors)) if errors else None)


def main():
    label = sys.argv[1]
    result = analyse(label)
    if "--json" in sys.argv:
        print(json.dumps(result))
        return
    print(f"{result['preset']}  (EQ {'on' if result['eqEnabled'] else 'off'}, "
          f"{result['fs']:.0f} Hz, {result['frames']} frames)")
    print(f"  input peak {result['peakInDB']:.1f} dBFS, output peak {result['peakOutDB']:.1f} dBFS, "
          f"bit-identical: {result['bitIdentical']}")
    print(f"  {'band':>7} {'measured':>9} {'designed':>9} {'error':>7} {'coh':>6}")
    for r in result["bands"]:
        m = "   —" if r["measured"] is None else f"{r['measured']:+8.2f}"
        d = "   —" if r["designed"] is None else f"{r['designed']:+8.2f}"
        e = ("" if r["measured"] is None or r["designed"] is None
             else f"{r['measured'] - r['designed']:+6.2f}")
        c = "" if r["coherence"] is None else f"{r['coherence']:.3f}"
        print(f"  {r['f']:7.0f} {m:>9} {d:>9} {e:>7} {c:>6}")
    if result["worstErrorDB"] is not None:
        print(f"  measured bands {result['measuredBands']}, worst |error| "
              f"{result['worstErrorDB']:.3f} dB, mean {result['meanErrorDB']:.3f} dB")
    else:
        print("  no band had enough coherent input to measure")


if __name__ == "__main__":
    main()
