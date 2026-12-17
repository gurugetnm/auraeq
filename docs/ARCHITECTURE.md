# AuraEQ architecture

## Environment this was designed against

Inspected on 2026-12-09, on the machine AuraEQ is being built for:

| | |
|---|---|
| macOS | 27.2.1 (build 26B131) |
| Hardware | Apple M5, 16 GB |
| Swift | 6.4.2 (swiftlang-6.4.2.1.9) |
| Developer tools | **Command Line Tools only — Xcode is not installed** |
| SDK | MacOSX.sdk 27.2 |
| Code-signing identities | **none** (`security find-identity`: 0 valid identities) |
| git / gh | 2.56.0 / 2.102.0, authenticated as `gurugetnm` |

Two of these shaped the architecture: no Xcode, and no signing identity.

## Module boundaries

```
AuraEQApp     SwiftUI views, menu bar, app lifecycle
    |
AuraEQAudio   Core Audio HAL: process tap, aggregate device, IOProc
    |
AuraEQCore    Presets, corrections, device matching, settings
    |
AuraEQDSP     Biquads, response maths, realtime kernel, AutoEQ import
```

Dependencies point one way. `AuraEQDSP` imports nothing but Foundation and
Accelerate; `AuraEQCore` adds no Core Audio. That is what lets 93 tests run in
half a second with no audio hardware and no permissions: the filter maths, the
preset rules, the device-matching rules and the persistence are all testable as
pure values. Only `AuraEQAudio` needs a real Mac with a real output device.

## ADR 1 — Driverless capture via Core Audio process taps

**Decision.** Use `AudioHardwareCreateProcessTap` plus a private aggregate
device. No kernel extension, no virtual audio driver, no `BlackHole`-style
loopback.

**Why.** The alternatives all cost more than they are worth here. A virtual
audio driver (the classic approach, and what older macOS equalisers use) means
an installer, an admin password, a system extension approval, and an audio
device that persists after the app is gone. Process taps are a first-party API
that needs none of that, and it was verified on this machine that
`AudioHardwareCreateProcessTap` succeeds from an unsigned binary.

**How the loop closes without duplicating audio.** This is the part that has to
be right:

1. Build a `CATapDescription` with
   `initExcludingProcesses:andDeviceUID:withStream:`, excluding AuraEQ's own
   audio process object and naming the current output device. A device-scoped tap
   takes the format of that device's stream, which preserves the sample rate and
   channel count instead of forcing a mixdown.
2. Set `privateTap = true`, so the tap is not visible to other applications.
3. Set `muteBehavior = .mutedWhenTapped`. The original audio stops reaching the
   hardware *only while the tap is being actively read*. Nothing else mutes the
   output, so there is one copy of the audio, not two.
4. Create a private aggregate device whose `subdevices` list holds the real
   output device and whose `taps` list holds the tap. The output device is the
   clock and drives the IO cycle; a tap-only aggregate never fires its IOProc at
   all, and the mute then silently never engages.
5. One `AudioDeviceIOProc` receives the tapped input and the output buffers,
   already clock-synchronised. Equalise and write.

Excluding AuraEQ's own process from the tap is what prevents a feedback loop:
the audio AuraEQ writes to the output device is not captured by the tap that
feeds AuraEQ.

**Failure behaviour, which was the deciding factor.** `.mutedWhenTapped` means
the mute is held by the act of rendering. If AuraEQ quits, is force-quit,
crashes, or its render thread stalls, the mute releases and the user's audio
comes back without any cleanup code having to run. A design that muted the
device explicitly would leave a silent Mac behind after a crash.

**Status:** validated as feasible (tap creation confirmed, API surface read from
the SDK headers), **not yet implemented**.

## ADR 2 — Swift Package Manager, not an Xcode project

**Decision.** Build with SwiftPM and assemble the `.app` bundle with a script.

**Why.** Xcode is not installed on this machine, so `xcodebuild` does not run
and an `.xcodeproj` could not be built. The Command Line Tools SDK does contain
SwiftUI, AppKit, CoreAudio, AudioToolbox and Accelerate — all of them were
test-compiled and linked before this decision was made — so nothing about the
app actually needs Xcode. A SwiftPM package also opens directly in Xcode if it
is installed later, so this costs no future flexibility.

The cost is that SwiftPM does not produce an `.app` bundle, so Info.plist,
`NSAudioCaptureUsageDescription`, the icon and the code signature have to be
assembled by a script.

## ADR 3 — Double-precision biquads in transposed direct form II

**Decision.** `Double` coefficients and `Double` state, TDF-II, one cascade per
channel. Not `vDSP_biquadm`.

**Why.** A 31 Hz filter at 96 kHz has poles close enough to the unit circle that
`Float` coefficient quantisation moves them audibly. `Double` removes the
question at a cost that does not matter: 32 sections across 2 channels at 48 kHz
is about 3 million biquad evaluations a second, which is small on an M5.
`vDSP_biquadm` would be faster and offers coefficient interpolation, but it
works in `Float` and would add a dependency on its setup/teardown lifecycle in
the realtime path. If measurement later shows the scalar path is too expensive,
this is the decision to revisit — it is isolated in `RealtimeEQKernel.process`.

## ADR 4 — Fixed section count, ramped coefficients

**Decision.** The kernel always has `maxSections` (32) sections; unused ones hold
identity coefficients. Configuration changes interpolate coefficients per sample
over 30 ms.

**Why.** Any configuration can then be reached from any other by interpolating
one-to-one, with no section appearing or disappearing mid-stream. Sections
appearing and disappearing is what makes naive preset switching click. This is
the same mechanism Accelerate's `vDSP_biquadm` uses. After a ramp lands, the
kernel shrinks its active window so identity sections stop costing anything.

A test drives a 200 Hz sine through repeated preset changes and asserts that the
largest sample-to-sample step stays within a small multiple of the signal's own
slope. An un-ramped switch steps by roughly the signal amplitude.

## ADR 5 — Non-blocking parameter hand-off

**Decision.** The parameter producer writes a complete coefficient set under an
`os_unfair_lock`. The render callback uses `os_unfair_lock_trylock`.

**Why.** The render callback must never wait on another thread. `trylock` cannot
block, cannot allocate and cannot invert priority, because the audio thread
never waits. If the lock happens to be held when a callback runs, the callback
keeps its current coefficients and picks the change up a few milliseconds later.
A late parameter change is imperceptible; a missed deadline is a dropout.

All of the expensive work — `pow`, `sin`, `log10`, array allocation, peak
searching for the automatic preamp — happens in `setConfiguration` on a normal
thread. The audio thread only copies doubles.

## ADR 6 — `ObservableObject`, not `@Observable`

`@Observable` is the current idiom, and the `Observation` macro plugin is present
in the Command Line Tools, so the model class itself would compile. The problem is
owning it: a view holds an `@Observable` object in `@State`, and in this SDK
`State` is declared twice — as the original `@propertyWrapper struct State<Value>`
and as an `@attached(accessor)` macro. Swift resolves `@State var x = ...` to the
macro, whose implementation lives in `SwiftUIMacros`, which ships only inside
Xcode:

```
error: external macro implementation type 'SwiftUIMacros.StateMacro' could not be
found for macro 'State()'; plugin for module 'SwiftUIMacros' not found
```

`@StateObject`, `@ObservedObject`, `@Binding`, `@Environment` and `@FocusState`
are all still plain property wrappers, so `ObservableObject` with `@Published`
compiles here and behaves identically for this app's purposes. Where a view needs
a scrap of local state, it holds a one-field `ObservableObject` instead of a
`@State` (see `TextBuffer`, `SheetState`, `DisclosureState`).

The cost is `@Published` boilerplate and coarser invalidation: any change to
`AppModel` redraws everything observing it, where `@Observable` would track
per-property reads. At this UI's size that is not measurable. Revisit if the
project moves to a full Xcode install.

## ADR 7 — An application bundle is mandatory, and the signature must be stable

The System Audio Recording permission is granted to a bundle, and macOS keys the
grant to that bundle's code signature and `CFBundleIdentifier`. Two consequences:

- SwiftPM's bare executable can never hold the permission, whatever is done to
  it. `Scripts/bundle.sh` assembles `dist/AuraEQ.app` around the built binary with
  an `Info.plist` carrying `NSAudioCaptureUsageDescription`.
- An ad-hoc signature (`codesign -s -`) is a different signature on every build,
  so the permission has to be granted again after each rebuild. A self-signed
  code-signing certificate in the login keychain is free, needs no Apple
  Developer account, and stays constant. `Scripts/make-cert.sh` checks for one and
  prints the Keychain Access steps; `bundle.sh` uses it automatically when it
  exists and falls back to ad-hoc with a warning when it does not.

This machine has no code-signing identity at all
(`security find-identity -v -p codesigning` → 0 valid identities), so the
self-signed certificate is the path here.

## ADR 8 — Colours and the icon are built without an asset catalog

Asset catalogs are compiled by `actool`, which ships only with Xcode. So:

- **Colours** live in `Sources/AuraEQApp/DesignSystem.swift` as
  `NSColor(name:dynamicProvider:)` values, one light and one dark value each,
  wrapped as SwiftUI `Color`s in `Theme`. They follow the window's effective
  appearance, including the in-app System/Light/Dark setting, which sets
  `NSApp.appearance`. Spacing, radii, type, shadows and motion sit in the same
  file so every view takes them from one place.
- **The icon** is drawn by `Scripts/make-icon.swift` with Core Graphics at every
  `.iconset` size and packed by `iconutil` (part of the Command Line Tools) into
  `Resources/AppIcon.icns`, which `bundle.sh` copies and `Info.plist` names in
  `CFBundleIconFile`. Small sizes are drawn with thicker strokes rather than
  scaled down. Rerun the script after changing the artwork; the `.icns` is
  committed so a build does not depend on it.
- **The menu bar symbol** is a template `NSImage` drawn in code from the same
  wave geometry as the wordmark, dimmed when AuraEQ is not equalizing.

Testable interface decisions (engine status, A/B, gain stepping, graph scale,
output-change messages, preset editing rules) live in
`Sources/AuraEQCore/InterfaceLogic.swift` with tests, not in views.

## Measured behaviour of an unpermitted tap

Documented because it contradicts the common description, and because the whole
permission flow is built on it.

A low-level probe on this machine, as an unsigned command-line binary with no
bundle, produced:

```
create tap: ok id=151
tap format: ok
  44100.0 Hz, 2 ch, flags 9, bits 32, bytesPerFrame 8
create aggregate: ok id=152
  agg rate=44100.0 buffer=512
  agg streams: input=1 output=1
create ioproc: ok
device start: ok
  t=1s calls=0 inBufs=0 outBufs=0 frames=0 nonZeroBlocks=0
  ...
  t=6s calls=0 inBufs=0 outBufs=0 frames=0 nonZeroBlocks=0
```

Every object is created, `AudioDeviceStart` returns `noErr`, and then **the IOProc
is never invoked at all**. Not silence — no IO cycles.

Two things follow. First, there is no error code to check for; the only signal is
the absence of calls. Second, this is a *better* signal than silence would be: an
aggregate device's IO cycle is driven by its clock device, so it runs whether or
not anything is playing. `renderedFrames == 0` after a couple of seconds
therefore means the permission is missing, and `renderedFrames > 0` with every
block silent means capture works but nothing is playing. `AudioEngine.CaptureCheck`
reports those as two distinct outcomes, and the app shows two different
explanations.

The grace period is 2 seconds, which is generous against the 512-frame /
~11.6 ms buffer this device reports, and leaves room for a Bluetooth device to
get going.

Also measured, and worth recording because the fast path assumed otherwise: the
tap's format on this machine is **interleaved** stereo float (`mFormatFlags` 9 =
`kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked`, `mBytesPerFrame` 8), not the
non-interleaved layout most sample code shows. `RenderContext` handles both,
deciding per block from the buffer list it is handed rather than from an
assumption made at setup time.

## Build and packaging

An `.app` bundle is needed because `NSAudioCaptureUsageDescription` must be in
an Info.plist, and because macOS attributes the System Audio Recording TCC
permission to a bundle.

**The signing problem.** Community reports are consistent that process taps need
a *stable* code-signing identity, because TCC keys its permission record off the
signature. This machine has no signing identity, so the options are:

1. **Ad-hoc signing** (`codesign -s -`). Works, but the signature changes on
   every rebuild, so the System Audio Recording permission is likely to need
   re-granting after each build.
2. **A self-signed certificate** created in Keychain Access. Stable across
   rebuilds, no Apple Developer account, no cost. This is the recommended local
   setup and needs a few manual steps in Keychain Access.
3. **An Apple Developer ID.** Stable and distributable; a paid account.

This is an open decision — see ROADMAP.md.

## Permission behaviour

There is no public API to request or query the System Audio Recording
permission. Without it, `AudioHardwareCreateProcessTap` still *succeeds* and the
tap simply delivers digital silence forever.

That makes one rule non-negotiable: **AuraEQ must never create a muting tap
before it has confirmed that audio is actually flowing through an unmuted one.**
Muting the output while receiving silence is a silent Mac with no obvious cause.
`AppSettings.audioCapturePermissionConfirmed` records that confirmation, and the
first-run flow is responsible for obtaining it.
