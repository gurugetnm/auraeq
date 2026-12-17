<p align="center">
  <img src="docs/assets/banner.png" alt="AuraEQ — Your Sound. Your Rules. A native, system-wide equalizer for macOS, by Thevindu Guruge." width="100%">
</p>

<p align="center">
  <b>A native macOS equalizer that shapes every sound your Mac plays.</b><br>
  Precise parametric and graphic EQ, measurement-based headphone correction, and a
  realtime engine built on Core Audio, with no drivers, no kernel extensions and no cloud.
</p>

<p align="center">
  <a href="https://github.com/gurugetnm/auraeq/releases/tag/v0.1.0"><img src="https://img.shields.io/badge/Download-AuraEQ%200.1.0%20for%20macOS-7C3AED?style=for-the-badge&logo=apple&logoColor=white" alt="Download AuraEQ 0.1.0 for macOS"></a>
</p>

<p align="center">
  <a href="https://github.com/gurugetnm/auraeq/releases/tag/v0.1.0"><img src="https://img.shields.io/badge/version-0.1.0%20beta-8B5CF6" alt="Version 0.1.0 beta"></a>
  <img src="https://img.shields.io/badge/macOS-14.2%2B%20%C2%B7%20Apple%20silicon-6366F1?logo=apple&logoColor=white" alt="macOS 14.2 or later, Apple silicon">
  <img src="https://img.shields.io/badge/Swift-6-6366F1?logo=swift&logoColor=white" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-71717A" alt="MIT licence"></a>
  <a href="https://github.com/gurugetnm/auraeq/actions/workflows/ci.yml"><img src="https://github.com/gurugetnm/auraeq/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI build and tests"></a>
</p>

---

<p align="center">
  <img src="docs/assets/equalizer-dark.jpg" alt="AuraEQ's equalizer window in dark mode: response graph, ten-band EQ and the inspector" width="88%">
</p>

> **Beta.** AuraEQ 0.1.0 is the first public release. It is self-signed and not
> notarised by Apple, so macOS asks you to confirm it the first time you open it
> ([how](#installation)). Every feature listed below is built and tested; what
> has not been tested is listed under [Known limitations](#known-limitations).

## Contents

[Screenshots](#screenshots) · [Features](#features) · [Requirements](#system-requirements) ·
[Installation](#installation) · [First-time setup](#first-time-setup) · [Presets](#presets) ·
[Architecture](#architecture) · [Performance](#performance) · [Privacy](#privacy-and-security) ·
[Troubleshooting](#troubleshooting) · [Building from source](#building-from-source) ·
[Roadmap](#roadmap) · [Contributing](#contributing) · [License](#license) · [Credits](#credits)

## Screenshots

Every screenshot is of the real application running on macOS 27.3 with Sony
WH-1000XM5 headphones connected.

<table>
  <tr>
    <td width="50%"><img src="docs/assets/equalizer-dark.jpg" alt="Equalizer in dark mode"><br><sub><b>Equalizer · dark</b> — live response curve, ten-band EQ, inspector</sub></td>
    <td width="50%"><img src="docs/assets/equalizer-light.jpg" alt="Equalizer in light mode"><br><sub><b>Equalizer · light</b> — the same window in the light appearance</sub></td>
  </tr>
  <tr>
    <td><img src="docs/assets/presets.jpg" alt="Preset library"><br><sub><b>Preset library</b> — measured, by-ear and your own presets, kept apart</sub></td>
    <td><img src="docs/assets/devices.jpg" alt="Audio device management"><br><sub><b>Audio devices</b> — live device facts and a profile per device</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/assets/menu-bar.png" alt="Menu bar controller" width="62%"><br><sub><b>Menu bar controller</b> — switch, presets and preamp without opening the window</sub></td>
    <td><img src="docs/assets/permission.jpg" alt="Audio permission setup screen"><br><sub><b>First-time setup</b> — the permission screen, with steps</sub></td>
  </tr>
</table>

## Features

### In 0.1.0

| | Feature | What it does |
|---|---|---|
| 🎚 | **System-wide equalization** | Processes everything your Mac plays, through a Core Audio process tap. No virtual audio driver, no kernel extension, no helper process. |
| 📈 | **Parametric and 10-band graphic EQ** | Ten bands from 31 Hz to 16 kHz plus up to 22 parametric filters (peak, shelves, high and low pass, band pass, notch). Drag points on the live response graph, or type exact values. |
| 📐 | **Measurement-based correction** | Sony WH-1000XM5 correction from [AutoEQ](https://github.com/jaakkopasanen/AutoEq)'s published Rtings measurement, with its source, target curve and caveats shown in the app. |
| 🎧 | **WH-1000XM5 presets** | A measured reference preset and a balanced preset tuned by ear for the XM5, plus seven general presets. |
| 🛡 | **Automatic preamp and clipping protection** | A volume-matched preamp so presets don't just sound louder, and a 1.47 ms look-ahead limiter that catches any peak past full scale. |
| 🔀 | **Per-device profiles** | Remembers a preset for each output and switches automatically when you change headphones or speakers. |
| 📱 | **Bluetooth multipoint friendly** | Releases Bluetooth headphones when your Mac goes quiet, so they can switch to your phone. Tested with the WH-1000XM5 and an Android phone. |
| ⌨️ | **Native macOS controls** | Menu bar controller, keyboard shortcuts (⌘E on/off, ⌘' A/B compare), VoiceOver labels, Reduce Motion support. |
| 🆎 | **A/B and hold-to-bypass** | Flip between two presets, or hold a button to hear your Mac without any EQ. |
| 📦 | **Import and export** | AuraEQ presets as JSON; AutoEQ and REW parametric, fixed-band and graphic profiles as text. |
| 🌗 | **Light and dark** | Follows the system, or choose Light or Dark in Settings. |
| 🔒 | **Local-first** | No account, no network access, no analytics, no microphone. Your settings stay in a file on your Mac. |

### Planned

Not in 0.1.0, and not promised by any date. See [ROADMAP.md](ROADMAP.md).

- Corrections for more headphones, and an in-app AutoEQ profile browser
- Per-application EQ
- Separate left and right EQ
- Linear-phase (FIR) mode
- A notarised build, if an Apple Developer ID becomes available

## System requirements

| | |
|---|---|
| **Mac** | Apple silicon (M1 or later). This build does not run on Intel Macs. |
| **macOS** | 14.2 Sonoma or later (process taps arrived in 14.2). **Tested on macOS 27.3 only**; earlier versions are supported by the build but have not been run. |
| **Permission** | System Audio Recording, granted once in System Settings. No microphone access. |
| **Disk** | About 5 MB. |

## Installation

1. Download **`AuraEQ-v0.1.0-macOS-arm64.dmg`** from the
   [release page](https://github.com/gurugetnm/auraeq/releases/tag/v0.1.0).
2. *(Optional)* Check the download against `SHA256SUMS.txt` from the same page:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt --ignore-missing
   ```
3. Open the DMG and drag **AuraEQ** onto **Applications**.
4. Open AuraEQ from Applications. Because the app is not notarised, macOS stops it
   the first time and says it can't verify the developer. Click **Done**.
5. Open **System Settings › Privacy & Security**, scroll to **Security**, and
   click **Open Anyway** next to the AuraEQ message. Confirm with your password or
   Touch ID. macOS remembers this, so you only do it once per version.

You don't need to change any system-wide security setting; please don't disable
Gatekeeper. A ZIP of the same app is on the release page if you prefer it.

## First-time setup

AuraEQ needs macOS's **System Audio Recording** permission to read what your apps
play. It filters the audio and hands it straight back to your output; nothing is
recorded, stored or sent anywhere.

1. Play something audible: a song, a video, anything.
2. In AuraEQ, click **Run Audio Check**.
3. If macOS asks, click **Allow**. If it doesn't, open **System Settings ›
   Privacy & Security › Screen & System Audio Recording**, turn on AuraEQ under
   **System Audio Recording Only**, then run the check again.

The equalizer unlocks once the check confirms audio is flowing. Until then AuraEQ
never touches your audio, so a missing permission can't leave your Mac silent.

## Supported devices

AuraEQ works with any output macOS can play to: built-in speakers, wired
headphones, USB and Thunderbolt interfaces, displays and Bluetooth headphones.

| Device | Status |
|---|---|
| **Sony WH-1000XM5** | Recognised automatically. Measurement-based correction and dedicated presets. Tested over Bluetooth, including multipoint with a phone. |
| MacBook Pro speakers | Tested, including switching to and from the XM5 while playing. |
| Other headphones and speakers | General presets and your own EQ work; no measured correction yet. |

## Presets

| Preset | Kind | Notes |
|---|---|---|
| Flat | Measured | No filtering; bit-identical to bypass |
| XM5 Reference | Measured | AutoEQ correction for the WH-1000XM5 (Rtings, B&K 5128 target) |
| XM5 Balanced | By ear | The XM5 correction at 70 % strength with a +1.5 dB bass shelf added by ear |
| Hip-Hop · Deep Bass · Clear Vocals · Sinhala Music · Acoustic · Cinema · Late Night | By ear | General listening presets |
| Custom | Yours | A starting point for your own curve |

Measured presets come from published measurements against a target curve and are
never edited in place; by-ear presets are subjective. AuraEQ keeps the two apart in
the app and in the code, and never stacks a headphone correction on top of a
measured preset.

## Architecture

```mermaid
flowchart LR
    apps["Apps playing audio"] --> tap["Process tap<br/>(private, mutes the original)"]
    tap --> agg["Private aggregate device"]
    agg --> io["IOProc<br/>realtime thread"]
    io --> kernel["RealtimeEQKernel<br/>biquads · preamp · limiter"]
    kernel --> out["Your output device"]

    subgraph app["AuraEQ app"]
        ui["SwiftUI interface"] --> core["AuraEQCore<br/>presets · profiles · rules"]
        core --> composer["EQComposer<br/>one filter chain"]
    end
    composer -- "lock-free hand-off" --> kernel
```

| Module | Responsibility |
|---|---|
| `AuraEQDSP` | Filter design, the realtime kernel, response evaluation, AutoEQ / REW import. Foundation and Accelerate only. |
| `AuraEQCore` | Presets, corrections, device matching, settings, and the tested interface logic. |
| `AuraEQAudio` | Core Audio HAL: process taps, aggregate devices, device changes, recovery. |
| `AuraEQApp` | SwiftUI window, inspector, menu bar controller and settings. |

Nothing on the audio thread allocates, locks, logs or calls Foundation. Design
decisions are recorded in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

**Technology:** Swift 6 · SwiftUI · Core Audio (HAL process taps, aggregate
devices) · Accelerate · Core Animation for the meters · Swift Testing ·
Swift Package Manager.

## Performance

Measured on a MacBook Pro (Apple M5, 16 GB) with the WH-1000XM5 over Bluetooth at
44.1 kHz. Method and conditions for every figure are in
[docs/PERFORMANCE_REPORT.md](docs/PERFORMANCE_REPORT.md).

| Measurement | Result |
|---|---|
| DSP cost, 10-band graphic EQ | 0.10 % of one core |
| DSP cost, 20 filters with the limiter working | 0.19 % of one core |
| Whole app, playing, window hidden | 0.92 % of one core, 91 MB |
| Whole app, idle, output released | 0.33–0.63 % of one core, 66–75 MB |
| Latency added by AuraEQ | 1.47 ms limiter look-ahead, plus one 512-frame IO buffer |
| Dropped blocks and clipping across the reliability tests | 0 and 0 |

Live checks on real music measured every preset within 0.6 dB of its designed
curve, with Flat and bypass bit-identical to the input
([docs/AUDIO_VERIFICATION.md](docs/AUDIO_VERIFICATION.md)).

## Privacy and security

- **No network.** AuraEQ contains no networking code: no update check, no
  analytics, no crash reporting.
- **No recording.** Audio is filtered in memory, buffer by buffer, and played
  straight back. It is never written to disk.
- **No microphone.** Only the System Audio Recording permission is used.
- **Local settings.** Presets and settings live in
  `~/Library/Application Support/AuraEQ/settings.json`.
- **Fails safe.** AuraEQ won't mute system audio until it has confirmed it can
  hear it, and quitting or a crash leaves your audio playing normally.

To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Troubleshooting

<details>
<summary><b>macOS says AuraEQ can't be opened</b></summary>

The app isn't notarised. Use **System Settings › Privacy & Security › Open
Anyway**, as described under [Installation](#installation).
</details>

<details>
<summary><b>The EQ doesn't change the sound</b></summary>

Check the status at the top of the window. If it asks for the audio check, play
something and click **Run Audio Check**. If the permission is on but the check
fails, turn AuraEQ off and on again under **Screen & System Audio Recording**, then
quit and reopen AuraEQ.
</details>

<details>
<summary><b>My headphones won't switch to my phone</b></summary>

Pause playback on the Mac. AuraEQ releases a Bluetooth output about 2 seconds
after the Mac goes quiet, and the headphones can then switch. If anything on the
Mac is still playing, even silently, the headphones stay with the Mac.
</details>

<details>
<summary><b>A preset sounds too quiet or too loud</b></summary>

The **Match** preamp keeps presets about as loud as Flat. Switch the Preamp section
to **Manual** to set it yourself, or to **Headroom** for the most safety margin.
</details>

<details>
<summary><b>The audio check asks again after an update</b></summary>

macOS ties the permission to the app's signature. Releases are signed with the
same certificate, so this shouldn't happen; if it does, allow AuraEQ again under
**Screen & System Audio Recording**.
</details>

<details>
<summary><b>Start over</b></summary>

Quit AuraEQ and delete `~/Library/Application Support/AuraEQ/`. This removes your
presets too, so export any you want to keep first.
</details>

## Building from source

Builds with the Xcode Command Line Tools; full Xcode isn't required.

```bash
git clone https://github.com/gurugetnm/auraeq.git
cd auraeq
swift build                 # build everything
Scripts/test.sh             # run the 149 tests
Scripts/make-cert.sh        # once: create a stable local signing identity
Scripts/bundle.sh           # assemble and sign dist/AuraEQ.app
open dist/AuraEQ.app
```

A stable signing identity matters: macOS ties the audio permission to the app's
signature, so an ad-hoc signature would need the permission granted again after
every build. `Scripts/release.sh` builds the DMG, ZIP and checksums.

## Known limitations

- Not notarised; the first launch needs **Open Anyway** (see [Installation](#installation)).
- Apple silicon only, and tested on macOS 27.3 only.
- A measured correction exists only for the Sony WH-1000XM5.
- Not yet tested: sleep while playing, sample-rate changes while running,
  `coreaudiod` restarts, phone calls through the Mac, long sessions and battery use.
- A Bluetooth disconnect is inferred from the device list; there is no Bluetooth API.

The full list is in [docs/LIMITATIONS.md](docs/LIMITATIONS.md).

## Roadmap

- **Next:** the untested reliability cases above, a loopback latency measurement,
  and battery impact.
- **Later:** more headphone corrections, per-app EQ, left/right EQ, linear-phase mode.

Details and status are in [ROADMAP.md](ROADMAP.md); changes are in
[CHANGELOG.md](CHANGELOG.md).

## Contributing

Bug reports, measurements and pull requests are welcome. Please read
[CONTRIBUTING.md](CONTRIBUTING.md) first: it explains the build, the tests, and
the few rules the audio engine depends on.

## License

AuraEQ is released under the [MIT License](LICENSE). Copyright © 2026 Thevindu Guruge.

## Acknowledgements

- **[AutoEQ](https://github.com/jaakkopasanen/AutoEq)** by Jaakko Pasanen (MIT) — the
  WH-1000XM5 correction filters.
- **[Rtings](https://www.rtings.com)** — the headphone measurement behind AutoEQ's result.
- **Audio EQ Cookbook** by Robert Bristow-Johnson — the biquad filter formulas.
- **Apple Core Audio** — process taps and aggregate devices, which make a driverless
  system-wide EQ possible.

## Credits

<img src="docs/assets/app-icon.png" alt="" width="56" align="left">

**AuraEQ** is designed and developed by **Thevindu Guruge**
([@gurugetnm](https://github.com/gurugetnm)).

<br clear="left">
