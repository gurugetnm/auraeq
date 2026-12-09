# AuraEQ — working notes

A native macOS system-wide equaliser (SwiftUI + Core Audio), tuned first for the
Sony WH-1000XM5. Private repository: `gurugetnm/auraeq`.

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
   flowing.** Without the TCC permission a tap succeeds and delivers silence
   forever; muting on top of that is a silent Mac with no visible cause.
3. **Nothing in a render callback may allocate, lock-and-wait, log, or call
   Foundation.** Expensive work goes in `setConfiguration` on a normal thread.
   `os_unfair_lock_trylock` only.
4. **Never stack two corrections.** `EQComposer` enforces this; keep it that way.
5. **Keep measurement-based and by-ear presets distinguishable** in code, in the
   UI and in docs. They are different kinds of claim.
6. No sudo, no kernel extensions, no virtual audio drivers, no paid
   dependencies, no cloud. No microphone permission.
7. Commits: Conventional Commits, small, no Claude co-author attribution, no
   force-push. Repository stays private until asked otherwise.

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

93 tests pass (`./Scripts/test.sh`). DSP, presets, corrections, import/export,
device matching and persistence are implemented. The Core Audio engine and the
SwiftUI app are not. See `ROADMAP.md` for what is next and why.

Keep `ROADMAP.md` current — it is how the next session picks up without
re-deriving the architecture.
