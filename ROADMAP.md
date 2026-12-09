# Roadmap

Maintained so a later session can continue without re-deriving the architecture.
Read `docs/ARCHITECTURE.md` first — it holds the decisions and why they were
made.

## Done

### Phase 1 — Environment, research, architecture, repository
- Environment inspected and recorded in `docs/ARCHITECTURE.md`. The two findings
  that shaped everything: **no Xcode** and **no code-signing identity**.
- Core Audio process tap API read from the SDK headers; tap creation verified to
  succeed on this machine from an unsigned binary.
- SwiftUI, AppKit, CoreAudio, AudioToolbox and Accelerate confirmed to compile
  and link against the Command Line Tools SDK.
- Capture architecture chosen and written up as five ADRs.
- Real WH-1000XM5 measurement data located, fetched, attributed and licensed.
- Repository, docs, CI workflow, MIT licence.

### Phase 3 — DSP engine (done ahead of Phase 2, because the engine needs it)
- Audio EQ Cookbook biquad designer, all seven shapes, stability-checked.
- Discrete-time magnitude response, shared by the graph, the preamp and the tests.
- `RealtimeEQKernel`: allocation-free, per-sample coefficient ramping, non-blocking
  parameter hand-off, soft-knee output protection, metering.
- Automatic preamp derived from the measured peak of the combined response.
- AutoEQ / REW import (parametric, fixed band, graphic) and parametric export.
- **Cross-checked against AutoEQ's own computed curve: worst 0.084 dB, RMS
  0.033 dB.**

### Phase 4 (partial) — XM5 presets
- Measurement-based correction with full provenance, plus ten built-in presets
  and Custom, with measurement-based and by-ear presets kept distinct.
- Headphone name matching, per-device profiles, atomic settings persistence with
  corrupt-file recovery, preset library CRUD.
- `EQComposer`, which refuses to stack a correction on a measurement-based preset.

93 tests, all passing.

## Open decision — needed before Phase 2 can be finished

**Code signing.** Process taps need a stable signature for the System Audio
Recording permission to persist. This machine has no identity. Pick one:

1. **Self-signed certificate** in Keychain Access — free, stable across
   rebuilds, a few manual steps. Recommended for local use.
2. **Ad-hoc** (`codesign -s -`) — zero setup, but expect to re-grant the
   permission after every build.
3. **Apple Developer ID** — paid, needed only for distributing to other Macs.

Phase 2 can be built and unit-tested without resolving this; it cannot be
*verified end to end* without it.

## Next

### Phase 2 — Working capture, processing and playback
The design is settled (ADR 1); this is implementation.
- `ProcessTap`: create, configure, destroy, read `kAudioTapPropertyFormat`.
- `AggregateDevice`: build the private aggregate (output device as sub-device and
  clock, tap in the tap list), tear it down reliably.
- `RealtimeRenderer`: the `AudioDeviceIOProc`, wiring the tap input through
  `RealtimeEQKernel` to the output buffers.
- **HAL setup must not run on the main thread** — creating an aggregate device
  makes Core Audio call back into the process, and on the main queue the app
  deadlocks. Use a dedicated serial queue.
- First-run permission flow, which must confirm non-silent audio through an
  **unmuted** tap before any muting tap is created (see CLAUDE.md rule 2).
- Output-device change, sample-rate change and `coreaudiod` restart listeners.
- Safe teardown on quit, and verification that force-quit restores audio.

### Phase 5 — SwiftUI interface and menu bar
Main window: output device, headphone status, master switch, interactive
frequency-response graph, ten-band EQ, parametric editor, preamp, preset
selector, level meters, clipping indicator. Menu bar: device, quick toggle,
preset list, open window, settings, quit. Settings: launch at login, automatic
detection, per-device profiles, restore preset, automatic preamp, diagnostics,
import/export.

Do not display a device state or a level that is not a real reading.

### Phase 6 — Persistence and automatic switching
Wire `SettingsStore`, `PresetLibrary` and `DeviceProfile` into the app; automatic
profile switching on device change; launch at login via `SMAppService`.

### Phase 7 — Benchmarking and reliability
Fill in `Sources/AuraEQBench`. Measure and record real figures for idle CPU,
active CPU, memory, added latency and battery. Work through
`docs/MANUAL-TESTING.md` on real hardware. Targets (not claims): idle CPU < 1%,
active < 3%, memory < 100 MB.

### Phase 8 — Documentation, packaging, release
`Scripts/bundle.sh` to assemble and sign `AuraEQ.app`; `Scripts/make-cert.sh` for
the self-signed identity; release notes; packaging.

## Backlog
- More headphone corrections, and an in-app AutoEQ profile browser.
- Per-application EQ (process taps can scope to specific processes).
- Channel-independent EQ for asymmetric hearing.
- Linear-phase / FIR mode using AutoEQ's minimum-phase impulse responses.
- Optionally fit parametric filters to an imported graphic curve, instead of
  resampling onto ten bands.
