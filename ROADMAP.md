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

### Phase 2 — Capture engine
- Device-scoped process tap excluding AuraEQ's own process, private aggregate
  device clocked by the real output device, one IOProc doing the filtering.
- All HAL work on a dedicated serial queue; render callback touches only
  preallocated state.
- `mutedWhenTapped`, so audio returns by itself if AuraEQ dies.
- Both interleaved and non-interleaved stream layouts handled.
- Device-change observers with coalesced restart.
- Permission state inferred from the absence of IO cycles — see
  docs/ARCHITECTURE.md, "Measured behaviour of an unpermitted tap".
- Not yet proven end to end: that needs the permission below.

### Phase 5 — Interface
- Main window: output device and recognised-model header, master toggle,
  frequency-response curve, ten-band graphic EQ, parametric editor, preamp with
  headroom readout, preset picker with provenance, input and output meters,
  clipping indicator, correction layer with its full provenance and caveats.
- Menu bar item: device, state, quick toggle, preset list, open window, settings,
  quit.
- Settings: General, Devices, Diagnostics.
- Permission screen shown in place of the equaliser until capture is confirmed.

### Phase 6 — Persistence
- Settings and presets saved atomically; corrupt files recovered rather than
  overwritten.
- Per-device profiles, remembered preset, model override.
- Preset create, duplicate, rename, delete, import and export.
- Launch at login via `SMAppService`, reverting the toggle if registration fails.

## Blocked on you — one step, then the engine can be verified end to end

Everything up to the moment audio has to flow is built and tested. The last step
needs a human, twice:

1. **A stable signing identity.** Run `Scripts/make-cert.sh`; it prints the
   Keychain Access steps for a free self-signed code-signing certificate named
   "AuraEQ Local Signing", then re-run it to confirm. `Scripts/bundle.sh` picks it
   up automatically. Without it the build is signed ad-hoc and macOS asks for the
   audio permission again after every rebuild.
2. **The System Audio Recording permission.** Build with `Scripts/bundle.sh`, open
   `dist/AuraEQ.app`, play something audible, and press "Run the audio check". If
   macOS prompts, allow it and run the check again.

Until the check passes, the engine deliberately will not mute the tap, so the app
shows the permission screen instead of the equaliser. Nothing about the DSP,
presets, device detection or interface depends on this; only the live audio path
does.

## Next

### Phase 7 — Reliability and real measurements
- [ ] Bluetooth disconnect and reconnect while running.
- [ ] Default output device changed while running.
- [ ] Sleep and wake.
- [ ] Sample-rate change while running.
- [ ] `coreaudiod` restart (`sudo killall coreaudiod`) — needs your permission.
- [ ] Measure real round-trip latency with a loopback recording, rather than
      reporting the HAL's own number.
- [ ] Measure CPU and memory of the running app, not just the DSP kernel.
- [ ] Battery impact over a listening session.

### Phase 8 — Packaging and release
- [ ] App icon.
- [ ] A notarised build, if an Apple Developer account ever exists. Until then
      the app is self-signed and Gatekeeper will need a right-click → Open on
      another machine.
- [ ] Tag 0.1.0 once the audio path is verified on hardware.

## Backlog
- More headphone corrections, and an in-app AutoEQ profile browser.
- Per-application EQ (process taps can scope to specific processes).
- Channel-independent EQ for asymmetric hearing.
- Linear-phase / FIR mode using AutoEQ's minimum-phase impulse responses.
- Optionally fit parametric filters to an imported graphic curve, instead of
  resampling onto ten bands.
