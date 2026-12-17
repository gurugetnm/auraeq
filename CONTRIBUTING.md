# Contributing to AuraEQ

Thanks for helping. Bug reports, measurements, presets and code are all welcome.

## Before you start

- For anything larger than a small fix, open an issue first so we can agree on
  the approach.
- Be kind and specific. Describe what you saw, not what you assume.

## Building and testing

You need an Apple silicon Mac on macOS 14.2 or later, and the Xcode Command Line
Tools (full Xcode works too).

```bash
swift build                  # build everything
Scripts/test.sh              # run the tests (use this, not bare `swift test`)
Scripts/errors.sh swift build   # diagnostics only, without the noise
Scripts/make-cert.sh         # once: a stable local signing identity
Scripts/bundle.sh            # assemble and sign dist/AuraEQ.app
```

Use `Scripts/test.sh` rather than `swift test`: on a Command Line Tools install it
loads the Swift Testing macro plugin that SwiftPM doesn't register by itself.

## The rules the audio engine depends on

These protect people's audio. Pull requests that break them can't be merged.

1. **Nothing in the render callback may allocate, lock and wait, log, or call
   Foundation.** Expensive work belongs in `setConfiguration` on a normal thread;
   use `os_unfair_lock_trylock` only.
2. **Never mute system audio before capture is confirmed.** Without the permission
   macOS runs no IO at all, so a muting tap would silence the Mac with no visible
   cause. `AudioEngine` refuses to mute until `captureConfirmed`.
3. **Never stack two corrections.** `EQComposer` enforces this.
4. **Keep measured and by-ear presets distinguishable** in code, in the UI and in
   docs. They are different kinds of claim.
5. **Never present a number that wasn't measured.** Targets are labelled as
   targets; untested behaviour is listed as untested.
6. No kernel extensions, virtual audio drivers, sudo, cloud services, paid
   dependencies or microphone access.

## Where code goes

Dependencies point one way: `AuraEQDSP` → `AuraEQCore` → `AuraEQAudio` →
`AuraEQApp`. Anything that can be a pure value belongs in DSP or Core, where it
can be tested without hardware. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Pull requests

- Keep each pull request to one change, with tests for logic in DSP or Core.
- Use [Conventional Commits](https://www.conventionalcommits.org/) for commit
  messages (`fix(audio): …`, `feat(app): …`, `docs: …`).
- Run `Scripts/test.sh` before opening it, and say in the description what you
  tested by ear or on hardware, and what you didn't.
- Add a line to the `[Unreleased]` section of [CHANGELOG.md](CHANGELOG.md).

## Contributing a headphone correction

Corrections must come from a published, licensed measurement (for example an
AutoEQ result) and carry their source, rig, target curve and licence, as the
WH-1000XM5 correction does in `Sources/AuraEQCore/HeadphoneCorrection.swift` and
[docs/MEASUREMENTS.md](docs/MEASUREMENTS.md). Tuned-by-ear presets are welcome
too, labelled as listening presets.

## Licence

By contributing you agree that your contribution is released under the
[MIT License](LICENSE).
