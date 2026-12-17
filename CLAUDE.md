# AuraEQ — working notes

A native macOS system-wide equaliser (SwiftUI + Core Audio), tuned first for the
Sony WH-1000XM5. Public repository: `gurugetnm/auraeq` (made public 2026-12-18).

**The rules in this file win inside this folder.** The `CLAUDE.md` one level up
in `~/Documents/Projects/` is about a video production brand and has nothing to
do with this project — ignore it here.

## Environment constraints that are easy to forget

- **Xcode is not installed.** Command Line Tools only. `xcodebuild` does not
  work. Build with `swift build`; do not create or try to build an
  `.xcodeproj`.
- **swift-testing's macro plugin is not registered** on a CLT-only install.
  Run tests with `./Scripts/test.sh`, never bare `swift test`. XCTest is not
  available at all (no `XCTest.framework` in the CLT SDK).
- **No code-signing identity exists.** See `docs/ARCHITECTURE.md`.
- Use `./Scripts/errors.sh swift build` to see diagnostics; a raw build drowns
  them in frontend command lines.

## Non-negotiables

1. **Never fabricate a measurement, benchmark or test result.** If it was not
   run, say it was not run. Targets are labelled as targets. This applies to
   README badges, docs and commit messages.
2. **Never create a muting process tap before audio has been confirmed
   flowing.** Measured on this machine: without the TCC permission every object
   is created, `AudioDeviceStart` returns `noErr`, and then the IOProc is never
   called at all — not silence, no IO. Muting on top of that is a silent Mac with
   no visible cause. `AudioEngine` refuses to mute until `captureConfirmed`.
3. **Nothing in a render callback may allocate, lock-and-wait, log, or call
   Foundation.** Expensive work goes in `setConfiguration` on a normal thread.
   `os_unfair_lock_trylock` only.
4. **Never stack two corrections.** `EQComposer` enforces this; keep it that way.
5. **Keep measurement-based and by-ear presets distinguishable** in code, in the
   UI and in docs. They are different kinds of claim.
6. No sudo, no kernel extensions, no virtual audio drivers, no paid
   dependencies, no cloud. No microphone permission.
7. Commits: Conventional Commits, small, no Claude co-author attribution, no
   force-push. The repository is public: never commit secrets, signing material, personal paths or device identifiers.

## Layout

```
Sources/AuraEQDSP     Pure DSP — Foundation + Accelerate only. Swift 6 mode.
Sources/AuraEQCore    Presets, corrections, device rules, settings. Swift 6 mode.
Sources/AuraEQAudio   Core Audio HAL. Swift 5 mode (C callbacks).
Sources/AuraEQApp     SwiftUI. Swift 5 mode.
Sources/AuraEQBench   Headless benchmark harness.
```

Dependencies point one way only. Anything that can be a pure value belongs in
DSP or Core so it stays testable without hardware. Resist putting decision logic
in `AuraEQAudio`.

## State

149 tests pass (`./Scripts/test.sh`). Real audio flows through the tap on this
Mac with the self-signed identity; presets, bypass, the limiter and Bluetooth
multipoint release were verified on hardware (`docs/AUDIO_VERIFICATION.md`,
`docs/RELIABILITY_REPORT.md`, `docs/PERFORMANCE_REPORT.md`).

Measured HAL behaviour that the engine now depends on: with nothing playing, a
started tap + aggregate runs **no IO** and holds no stream open until a process
plays; once IO runs, AuraEQ's IOProc keeps the device running until it is torn
down. So the engine always starts unmuted (standby), engages the mute on first IO,
and rebuilds into standby when the Mac goes idle. No IO is not proof of a refused
permission.
Revoking the permission *while running* does not stop IO: the tap delivers zeros
and keeps muting. So the mute engages only on real signal, and is lifted after 2 s
of tap silence while another process plays (the `AudioEngine` silence guard).

Two constraints that followed from having no Xcode, both easy to trip over again:
`@State` is a macro whose plugin ships only with Xcode, so the app uses
`ObservableObject` / `@StateObject` (ADR 6); and the permission is keyed to the
bundle's code signature, so an ad-hoc signature means re-granting it after every
rebuild (`Scripts/make-cert.sh`, ADR 7).

Releases: bump `VERSION`, move `[Unreleased]` in `CHANGELOG.md`, run
`Scripts/release.sh` (local only: it needs the signing identity in this keychain,
which is why there is no release workflow in CI), then draft the GitHub release.
Never publish a release without the user's approval.

See `ROADMAP.md` for what is next and why.

Keep `ROADMAP.md` current — it is how the next session picks up without
re-deriving the architecture.
