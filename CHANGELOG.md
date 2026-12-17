# Changelog

All notable changes to AuraEQ. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versioning follows
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-18

First public beta. Apple silicon only, self-signed and not notarised (see
[Known limitations](#known-limitations-in-010)).

### Added

**Audio engine**
- System-wide equalization through a Core Audio process tap and a private
  aggregate device. No kernel extension, virtual audio driver or helper.
- Allocation-free realtime kernel: double-precision biquads (Audio EQ Cookbook)
  with per-sample coefficient ramping for click-free changes, a non-blocking
  parameter hand-off, and a 65-frame (1.47 ms at 44.1 kHz) look-ahead limiter.
- Volume-matched automatic preamp, a manual preamp, and a headroom mode, so
  presets do not change loudness or clip.
- The engine never mutes system audio before capture has been confirmed, and
  lifts the mute after 2 s of tap silence while another process is playing.
- Bluetooth multipoint: AuraEQ releases a Bluetooth output when the Mac goes
  idle, so headphones can hand over to a phone, and takes it back on playback.
- Recovery on output changes, Bluetooth disconnect and reconnect; single
  instance; quit or crash leaves system audio playing.

**Equalizer and presets**
- 10-band graphic EQ (31 Hz–16 kHz) and a parametric layer of up to 22 filters
  (peak, shelves, pass, notch), applied together as one filter chain.
- Sony WH-1000XM5 correction from AutoEQ's published Rtings measurement, with
  its source, target and caveats shown in the app. A correction is never
  stacked on a measurement-based preset.
- Built-in presets: Flat and XM5 Reference (measurement-based); XM5 Balanced,
  Hip-Hop, Deep Bass, Clear Vocals, Sinhala Music, Acoustic, Cinema and Late
  Night (by ear); Custom.
- Preset library: duplicate, rename, delete, import and export of AuraEQ JSON
  and AutoEQ / REW text profiles. Editing a built-in or measured preset makes a
  copy that can be reset to its source.
- A/B comparison of two presets (⌘') and hold-to-bypass.

**Interface**
- Native three-column window: sidebar with the connected device, an
  interactive response graph with draggable points, precision band sliders
  (arrow keys, typed values, double-click reset, VoiceOver adjustable), and an
  inspector with preset, correction, preamp, A/B and live level meters.
- Presets, Audio Devices and Settings pages; per-device profiles with
  automatic switching; remembered devices.
- Status screens for the audio permission, the capture check, no output device
  and engine failure, each with recovery steps.
- Menu bar controller with master switch, device, status, presets and preamp.
- Light, dark and system appearances; original icon and menu bar symbol.

**Project**
- 149 automated tests (`Scripts/test.sh`), including a cross-check of the
  biquad designer against AutoEQ's own computed response.
- Diagnostics, benchmark harness and live verification scripts; reports on
  audio verification, reliability and performance in `docs/`.
- `Scripts/release.sh` builds the signed app, a DMG, a ZIP and checksums.

### Fixed
- The clipping indicator reported samples entering the limiter's knee as
  clipping; it now reports only samples that would have passed full scale.
- AuraEQ held a Bluetooth output open in silence, which blocked multipoint
  handover to a phone.
- A launch with nothing playing was mistaken for a refused permission.
- Revoking the audio permission while running could keep system audio muted.
- CI failed on macOS's bash 3.2 when the test script had no extra arguments.

### Known limitations in 0.1.0
- Self-signed, not notarised: macOS asks for confirmation on first launch.
- Apple silicon only; tested on macOS 27.3. macOS 14.2 is the minimum the code
  builds for, but older systems have not been tested.
- Only the Sony WH-1000XM5 has a measurement-based correction.
- Not yet tested: sleep while playing, sample-rate changes while running,
  `coreaudiod` restarts, phone calls, long sessions and battery impact.
- See [docs/LIMITATIONS.md](docs/LIMITATIONS.md) for the full list.

[Unreleased]: https://github.com/gurugetnm/auraeq/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/gurugetnm/auraeq/releases/tag/v0.1.0
