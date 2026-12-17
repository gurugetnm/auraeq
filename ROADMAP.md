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

### Real audio, verified on hardware (2026-12-16/17)
- Self-signed "AuraEQ Local Signing" identity in use; the permission survives
  rebuilds. The System Audio Recording permission is granted and the audio check passed.
- Every preset measured on live music through the real tap against its designed
  curve; Flat and bypass bit-identical. See `docs/AUDIO_VERIFICATION.md`.
- Volume-matched preamp and look-ahead limiter; presets no longer drop loudness.
- Quit and crash restore system audio (by ear).
- **Bluetooth multipoint:** AuraEQ releases a Bluetooth output when the Mac goes
  idle and resumes on its own; tested with the XM5 and a phone. See
  `docs/RELIABILITY_REPORT.md` for the root cause and results.
- Launching with nothing playing no longer drops the permission confirmation.

Debugging aids: `defaults write com.gurugetnm.auraeq AuraEQDebugDiagnostics -bool true`
writes `~/Library/Logs/AuraEQ/diagnostics.jsonl` (1 Hz state plus lifecycle events)
and enables `Scripts/debug-command.sh` (preset, eq, restart, probe).
`Scripts/verify-presets.sh` measures every preset on whatever is playing.

## Next

### Phase 7 — Reliability and real measurements
- [x] Bluetooth disconnect and reconnect while running (XM5 off/on).
- [x] Default output device changed while running (speakers ↔ XM5).
- [x] Bluetooth multipoint handover with AuraEQ running.
- [~] Sleep and wake: one sleep while dormant confirmed; sleep while playing
      reported working but not confirmed in the power log.
- [ ] Incoming phone call during Mac playback; Apple Music.
- [ ] Sample-rate change while running.
- [ ] `coreaudiod` restart (`sudo killall coreaudiod`) — needs your permission.
- [ ] Measure real round-trip latency with a loopback recording, rather than
      reporting the HAL's own number.
- [x] Measure CPU and memory of the running app (`docs/PERFORMANCE_REPORT.md`).
- [ ] Long session: memory growth over hours.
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
