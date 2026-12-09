# Known limitations

Written from what has actually been verified, not from what the design hopes for.

## Verified on this machine

- **No Xcode.** Only the Command Line Tools are installed, so `xcodebuild` does
  not run. The project builds with SwiftPM instead. This is a working setup, not
  a workaround with consequences — but it does mean no Xcode previews, no
  Instruments integration from a project file, and the `.app` bundle has to be
  assembled by a script.
- **No code-signing identity.** `security find-identity -v -p codesigning`
  reports zero valid identities. Process taps reportedly need a stable signature
  for the System Audio Recording permission to persist, so the permission is
  likely to need re-granting after every rebuild until a self-signed or Developer
  ID certificate exists. See ARCHITECTURE.md § Build and packaging.
- **Core Audio tap creation works unsigned.** `AudioHardwareCreateProcessTap`
  returned success from an unsigned command-line binary. That only proves tap
  *creation*; it says nothing about whether audio flows, which depends on TCC.

## Toolchain

- **No Xcode on this machine, only the Command Line Tools.** The consequences are
  real rather than cosmetic: no `xcodebuild`, no `XCTest.framework` (so the tests
  are swift-testing, loaded through `Scripts/test.sh` with an explicit plugin
  path), no SwiftUI previews, and no `SwiftUIMacros` — which is why the app uses
  `ObservableObject` rather than `@Observable` and `@State`. See ADR 6.
- **No code-signing identity exists on this machine yet.** Builds are signed
  ad-hoc, and an ad-hoc signature changes on every rebuild, so macOS treats each
  build as a new application and asks for the audio permission again. Run
  `Scripts/make-cert.sh` once to fix this.

## Inherent to the approach

- **macOS 14.2 minimum**, and realistically 14.4+. Process taps do not exist
  before that, and there is no fallback path that avoids a virtual audio driver.
- **No API to request or check the audio-capture permission.** Without the
  permission the tap succeeds and delivers permanent digital silence rather than
  an error. AuraEQ therefore must confirm audio is flowing through an unmuted tap
  before it ever creates a muting one.
- **Latency cannot be zero.** The audio makes an extra trip through AuraEQ's
  render callback. The added latency is one buffer at the device's current size
  — typically a few milliseconds — and has **not been measured yet**.
- **Bluetooth codecs are lossy.** AAC, SBC and LDAC discard information before
  AuraEQ ever sees the audio. An equaliser changes frequency balance; it cannot
  recover what the codec removed.
- **Sony's own DSP is invisible to AuraEQ.** The headphone's internal EQ, Clear
  Bass, DSEE upscaling and noise cancelling all alter the response and cannot be
  read or compensated for. They have to be turned off by hand.
- **Measurement-based corrections are approximations.** One unit, one rig, one
  firmware state, one ANC setting. See MEASUREMENTS.md.
- **A graphic (sampled curve) import is lossy.** Resampling a 127-point curve
  onto ten octave bands loses detail. AuraEQ does this rather than fitting
  filters to the curve, because fitting would mean inventing filter parameters
  the source never published.
- **Applications that bypass the HAL will not be captured.** Anything that talks
  to hardware outside Core Audio's normal output path is out of scope for a
  process tap.

## Measured, and awkward

- **A missing audio permission produces no error.** Core Audio creates the tap and
  the aggregate device, `AudioDeviceStart` succeeds, and then no IO cycle is ever
  scheduled. AuraEQ infers the permission state from the absence of render calls
  after 2 seconds. This is inference from observed behaviour, not a documented
  API contract, and a future macOS version could change it.
- **There is no public API to query or request the System Audio Recording
  permission.** AuraEQ cannot show its real state, cannot prompt for it directly,
  and cannot deep-link to its own row in System Settings — only to the Privacy &
  Security pane. The Diagnostics tab reports what the engine observed, not what
  TCC thinks.
- **AuraEQ will not engage while the permission is unconfirmed.** A muting tap
  without the permission would produce a silent Mac with no visible cause, so the
  engine refuses to mute until a capture check has succeeded once.

## Not yet known

These are genuinely unmeasured, and nothing in this repository should be read as
a claim about them:

- CPU usage, idle or active.
- Memory footprint.
- Added latency.
- Battery impact.
- Behaviour across Bluetooth disconnect/reconnect, sleep/wake, output-device
  changes, sample-rate changes and `coreaudiod` restarts.
- Whether the correction sounds right on real WH-1000XM5 hardware.
