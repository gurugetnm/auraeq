# Changelog

All notable changes to AuraEQ. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versioning follows
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Native redesign: three-column window with sidebar, equalizer workspace and
  inspector; Presets, Audio Devices and Settings pages; status screens for
  permission, capture check, no output device and engine failure; menu bar
  popover. Interactive response graph with draggable band and filter points;
  precision band sliders with keyboard, typed entry and double-click reset.
- A/B comparison of two presets (⌘'), hold-to-bypass, manual preamp that
  persists, System/Light/Dark appearance setting.
- Design-token system with dynamic light and dark colours; an original app icon
  and menu bar symbol.
- `AuraEQCore/InterfaceLogic.swift`: tested engine-status resolution, A/B, gain
  stepping, graph scale and output-change classification. Presets remember the
  preset they were copied from so an edited copy can be reset.

### Changed
- Editing a built-in or measured preset creates an editable copy rather than
  changing it; settings saves during drags are debounced.
- Releasing and retaking an idle Bluetooth output shows as Ready, not as
  recovering.

- `AuraEQCore`: `DeviceActivationPolicy`, the pure decision function for what
  happens when the output device changes — automatic correction activation on a
  recognised headphone, bypass on an unrecognised one, and a hard rule that a
  preset measured for one headphone is never carried over to another. 11 tests.
- `AuraEQAudio`: working capture engine — process tap, private aggregate device
  and render callback, with device-change handling and coalesced restarts.
- `AuraEQAudio`: permission detection based on whether macOS schedules any IO at
  all, which is the only observable signal; reports "capture works", "capture
  works but nothing was playing" and "blocked by permission" as distinct results.
- `AuraEQApp`: SwiftUI interface — main window, menu bar item, three settings
  tabs, and a permission screen that explains what macOS needs and why.
- `Scripts/bundle.sh`, `Resources/Info.plist`: assembles and signs
  `dist/AuraEQ.app` with `NSAudioCaptureUsageDescription`.
- `Scripts/make-cert.sh`: checks for a stable local signing identity and prints
  how to create one.
- Repository scaffolding: Swift package with five targets, MIT licence, CI
  workflow, architecture and measurement documentation.
- `AuraEQDSP`: Audio EQ Cookbook biquad designer for peak, low shelf, high
  shelf, low pass, high pass, band pass and notch filters, with stability
  checking and clamping of hostile parameters.
- `AuraEQDSP`: discrete-time magnitude response evaluation, shared by the
  on-screen curve, the automatic preamp and the tests.
- `AuraEQDSP`: `RealtimeEQKernel`, an allocation-free render kernel with
  per-sample coefficient ramping for click-free parameter changes, a non-blocking
  cross-thread parameter hand-off, soft-knee output protection and metering.
- `AuraEQDSP`: AutoEQ / REW profile importer (parametric, fixed band and graphic
  formats) and parametric exporter.
- `AuraEQCore`: ten built-in presets plus Custom, with measurement-based and
  by-ear presets distinguished by provenance.
- `AuraEQCore`: Sony WH-1000XM5 correction from AutoEQ's published result, with
  its measurement source, rig, target curve, licence and caveats carried
  alongside the filter values.
- `AuraEQCore`: headphone name matching, per-device profiles, atomic settings
  persistence with corrupt-file recovery, and preset library management.
- `AuraEQCore`: `EQComposer`, which refuses to stack a headphone correction on
  top of a measurement-based preset.
- 93 automated tests, including a cross-check of the biquad designer against
  AutoEQ's own computed response for the shipped XM5 filter set.

### Fixed
- The clipping indicator reported any sample entering the −1 dBFS soft knee as
  clipping. It now only reports samples that would genuinely have exceeded full
  scale, so the indicator means what it says.

### Not yet implemented
- The Core Audio process tap capture engine.
- The SwiftUI interface and menu bar item.
- Any performance measurement on real hardware.
