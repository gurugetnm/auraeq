# AuraEQ

A native macOS system-wide equaliser, built with SwiftUI and Core Audio, tuned
first for the Sony WH-1000XM5. No kernel extension, no virtual audio driver, no
Electron, no cloud, no subscription.

> **Status: in development.** The DSP engine and its measurement-based XM5
> correction are implemented and tested. The Core Audio capture engine and the
> SwiftUI interface are not written yet. Nothing in this README describes a
> feature that does not exist — see [Current state](#current-state).

## Current state

| Area | State |
|---|---|
| DSP engine (biquad designer, cascade, realtime kernel) | Implemented, 54 tests |
| Automatic preamp and clipping protection | Implemented, tested |
| AutoEQ / REW profile import and export | Implemented, 12 tests |
| Presets, device matching, settings persistence | Implemented, 50 tests |
| WH-1000XM5 measurement-based correction | Implemented, cross-checked against AutoEQ |
| Core Audio process tap capture engine | Implemented; **not yet proven end to end** — needs the macOS audio permission |
| SwiftUI window, menu bar and settings | Implemented; runs, not yet exercised with live audio |
| DSP cost on this machine | **Measured** — 0.149% of one core, worst case, at 48 kHz |
| Round-trip latency, CPU and battery of the running app | **Not measured** |
| Listening tests on real WH-1000XM5 | **Not performed** |

104 automated tests pass. The DSP cost figure above was measured on this machine
with `auraeq-bench`; see [Measured performance](#measured-performance). No audio
has yet flowed through a real tap, because macOS grants the System Audio
Recording permission only to a signed application bundle and that grant has not
been given yet — so no latency figure, no end-to-end CPU figure and no listening
result exists. Any number in this repository that has not been measured is
labelled as a target.

## Getting it running

```bash
Scripts/make-cert.sh     # once: prints how to create a local signing identity
Scripts/bundle.sh        # builds and signs dist/AuraEQ.app
open dist/AuraEQ.app
```

AuraEQ opens on a permission screen. Play something audible and press **Run the
audio check**; allow the macOS prompt if one appears, then run the check again.
The equaliser appears once capture has been confirmed.

Why a bundle rather than `swift run`: macOS attaches the System Audio Recording
permission to an application bundle's code signature, and a bare SwiftPM
executable cannot hold it. Why a certificate: an ad-hoc signature differs on
every build, so the permission would have to be granted again each time.

### Development

```bash
swift build          # build everything
Scripts/test.sh      # 104 tests
swift run auraeq-bench            # environment, devices, measured DSP cost
swift run auraeq-bench --capture  # live capture check, 10 seconds
```

## Measured performance

Measured with `auraeq-bench` on an Apple M5, 16 GB, macOS 27.2.1. These are
readings, not targets.

| Case | CPU, as a share of one core |
|---|---|
| Bypassed (master off) | 0.033–0.069% |
| 10-band graphic EQ, stereo, 48 kHz | ~0.08% |
| 20 sections, stereo, 48 kHz (worst case) | 0.149% |
| 20 sections, stereo, 96 kHz | 0.294% |

Resident memory of the benchmark process: 12.9 MB.

These cover the DSP kernel only — the part that runs on the audio thread. The
interface, metering and the HAL's own overhead are not included, and are not
measured yet.

## How it is meant to work

macOS 14.2 added Core Audio *process taps*: a driverless way to capture the audio
other applications are sending to an output device. AuraEQ's planned engine:

1. Create a process tap scoped to the current output device, excluding AuraEQ's
   own process so it cannot capture its own output and feed back.
2. Set the tap's mute behaviour to `mutedWhenTapped`, so the original,
   uncorrected audio stops reaching the headphones **only while AuraEQ is
   actively rendering**. If AuraEQ quits, crashes or stalls, the mute releases
   and normal audio returns on its own.
3. Build a private aggregate device containing the real output device and the
   tap. The output device drives the IO cycle, so one callback delivers the
   tapped input and the buffers to fill.
4. Equalise in that callback and write the result to the output device.

This gives one copy of the audio, not two, and no feedback path. See
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the detail and
[docs/LIMITATIONS.md](docs/LIMITATIONS.md) for what this approach cannot do.

## Requirements

- macOS 14.2 or later (process taps). macOS 14.4+ recommended.
- Apple silicon or Intel.
- **Xcode is not required.** The project builds with the Command Line Tools
  alone; see [Building](#building).

## Building

```bash
swift build -c release
```

Run the tests (the script handles the swift-testing macro plugin on a
Command Line Tools-only install):

```bash
./Scripts/test.sh
```

The app bundle and signing story are covered in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#build-and-packaging); in short,
process taps need a stable code-signing identity, and this is the part of the
setup that needs a decision from you.

## Equaliser

- **Graphic EQ** — ten fixed bands at 31 Hz, 62 Hz, 125 Hz, 250 Hz, 500 Hz,
  1 kHz, 2 kHz, 4 kHz, 8 kHz and 16 kHz, each −12 dB to +12 dB, Q 1.41.
- **Parametric EQ** — peak, low shelf, high shelf, low pass, high pass, band
  pass and notch, with free frequency, gain, Q and per-filter bypass.
- Filters are the Audio EQ Cookbook (Bristow-Johnson) biquads, which is what
  AutoEQ and REW use, so an imported profile reproduces its author's response.
- Parameter changes are ramped per sample, so moving a slider or switching a
  preset does not click.
- The automatic preamp measures the peak of the combined response and attenuates
  by that much plus a margin, so boosts cannot drive the signal past full scale.

## Presets

Measurement-based and by-ear presets are labelled differently throughout,
because they are different kinds of claim.

**Measurement-based:** Flat, XM5 Reference.
**Listening presets:** XM5 Balanced, Hip-Hop, Deep Bass, Clear Vocals, Sinhala
Music, Acoustic, Cinema, Late Night.
**Custom:** a scratch preset, plus any you create.

`XM5 Reference` is AutoEQ's published correction for the Sony WH-1000XM5,
reproduced unchanged, from Rtings' measurement on a Brüel & Kjær 5128 rig. Its
provenance, licence and caveats are in
[docs/MEASUREMENTS.md](docs/MEASUREMENTS.md). Nothing in it was invented or
tuned by ear.

If you use it, turn off Sony's own equaliser, Clear Bass and DSEE in the Sony
Headphones Connect app first. Two corrections stacked on top of each other is
the most common way an EQ setup ends up sounding wrong, and AuraEQ also refuses
to stack its own correction layer on top of a measurement-based preset.

## Repository layout

```
Sources/AuraEQDSP     Pure DSP. No Core Audio, no UI. Fully unit-tested.
Sources/AuraEQCore    Presets, profiles, device matching, settings.
Sources/AuraEQAudio   Core Audio HAL: taps, aggregate devices, the IOProc.
Sources/AuraEQApp     SwiftUI application.
Sources/AuraEQBench   Headless benchmark harness.
Tests/                93 tests.
docs/                 Architecture, measurements, limitations, manual testing.
```

## Licence

MIT — see [LICENSE](LICENSE). Third-party data and its licensing is documented
in [docs/MEASUREMENTS.md](docs/MEASUREMENTS.md).
