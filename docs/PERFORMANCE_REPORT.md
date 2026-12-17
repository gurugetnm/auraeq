# Performance report

Measured on the development Mac: MacBook Pro, Apple M5, 16 GB, macOS (Darwin 27.3),
release build signed with the local identity, Sony WH-1000XM5 over Bluetooth at
44.1 kHz, 512-frame IO buffer. Every figure below was measured; nothing is
estimated unless labelled. Conditions are stated with each number because the
same app costs very different amounts with its window open or closed.

## DSP cost (offline, real kernel)

`auraeq-bench` renders 60 s of stereo audio per case through `RealtimeEQKernel`
and divides CPU time by audio time. Measured 2026-12-17, after the limiter was
added.

| Case | 44.1 kHz | 48 kHz | 96 kHz |
|---|---|---|---|
| Flat (enabled, no filters) | 0.059 % | 0.061 % | 0.124 % |
| 10-band graphic | 0.096 % | 0.102 % | 0.208 % |
| XM5 correction (10 PEQ) | 0.106 % | 0.108 % | 0.221 % |
| 20 sections | 0.176 % | 0.187 % | 0.377 % |
| 20 sections + limiter working (0.95 FS input, 6 dB boosts) | 0.194 % | 0.203 % | 0.387 % |

Percent of one core, 512-frame blocks; 1024-frame blocks are within 0.01 points.
The limiter adds about 0.02 points at 44.1 kHz. At 44.1 kHz/512 one block is
11.6 ms of audio; at 0.2 % the kernel uses about 23 µs of it.

## Whole app, live

`Scripts/cpu-sample.sh` reads the process's cumulative CPU time from `ps` over a
window. Footprint is from `footprint`, or from the app's own task_vm_info in the
debug diagnostics.

| When | Conditions | CPU (one core) | Footprint |
|---|---|---|---|
| 2026-12-16, before the meter rework | window open, music | 67.35 % (20 s) | — |
| 2026-12-16, after meters moved to Core Animation | window open, music | 0.93 % (30 s) | 67 MB |
| 2026-12-17, with limiter | window closed for most of the window, then opened by the user, preset changed, music | 1.83 % (60 s) | 79 MB |
| 2026-12-17, with limiter | window open, user dragging band sliders, music | 7.79 % (30 s) | 125 MB |

| 2026-12-17, with limiter | window hidden, steady playback, Deep Bass | **0.92 %** (60 s) | 91 MB |
| 2026-12-17, before the idle release | window hidden, **nothing playing**, IO still running in silence | 0.88 % (60 s) | 87 MB |
| 2026-12-17, with the idle release | window hidden, nothing playing, engine dormant (no IO, output released) | **0.33 %** (30 s) | 66 MB |
| 2026-12-17, with the idle release | window visible, nothing playing, engine dormant | 0.55 % (60 s) | 66 MB |
| 2026-12-18, old interface, before the redesign | window open (visibility not recorded), nothing playing, engine dormant | 0.62 % then 0.23 % (60 s each) | 74 MB |
| 2026-12-18, redesigned interface | window open on another Space (`appVisible: false`), nothing playing, engine dormant (`waitingForAudio`) | 0.57 % then 0.63 % (60 s each) | 71 → 75 MB |

The two 2026-12-18 rows bracket the interface redesign. They are close but not a
like-for-like comparison: the window's visibility in the first is unknown and the
second ran with the window hidden on another Space, so the meters were not
drawing in either case as far as is known. The redesign's cost with the window
visible and music playing has not been measured separately.

All of these ran with the debug diagnostics on, which writes a JSON line every second
and reads task and rusage counters; a release build without them should cost less, not
measured. The 0.88 % idle row is the multipoint bug in numbers: the IO ran in silence
and held the Bluetooth stream open (docs/RELIABILITY_REPORT.md). With the window
visible, the level meters redraw at 10 Hz, which is the difference between the last
two rows.

Dropped blocks were 0 and clip events 0 throughout. In the last run the limiter
reduced gain by more than 0.1 dB in about 57 % of blocks: the user's edited preset
had large boosts and the input peaked at −1 dBFS.

**Rapid preset switching** (2026-12-17): 400 preset changes 25 ms apart, with EQ
toggled off and on every 37th change, on live music. 0 dropped blocks, 0 clips. Six
probe captures during the switching, run through the click detector, gave a worst
spike of 1.28 dB, with no block over 3 dB.

**Not yet measured cleanly:**
- **Any of the above without debug diagnostics.**
- **Energy:** an Activity Monitor or `powermetrics` energy-impact reading. `powermetrics` needs sudo, which this project does not use, so this has to be read by hand from Activity Monitor.
- **Long session:** memory over hours. The footprint rose from 77 to 125 MB while sliders were being dragged. Whether that is SwiftUI caching that levels off or real growth is unknown until a long-session run.

## Latency

| | Value | Source |
|---|---|---|
| Output device latency reported by the HAL | 203.2 ms | XM5 over Bluetooth; most of it is the Bluetooth codec |
| Added by AuraEQ's limiter look-ahead | 65 frames = 1.47 ms at 44.1 kHz | constant, `RealtimeEQKernel.latencyFrames` |
| IO buffer | 512 frames = 11.6 ms | HAL |
| Time from engine start to first IO | 0.36–0.50 s over 7 launches | debug diagnostics `firstIOLatency` |
