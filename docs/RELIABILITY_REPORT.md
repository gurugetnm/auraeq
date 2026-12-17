# Reliability report

What has been tested on real hardware, how, and what has not. Hardware: MacBook
Pro (Apple M5, 16 GB), macOS (Darwin 27.3), Sony WH-1000XM5 over Bluetooth, in
multipoint with a Samsung Galaxy S25 Ultra. "Confirmed by ear" means the user
listened and reported; "log" means AuraEQ's debug diagnostics and a HAL watcher
that polled the output device every 0.5 s.

## 1. Bluetooth multipoint (release-blocking, fixed 2026-12-17)

### Symptom
With AuraEQ running, the XM5 would not switch to the phone after Mac playback
stopped. It stayed on the Mac until AuraEQ quit.

### Root cause (measured, not assumed)

| Observation | Evidence |
|---|---|
| With everything on the Mac silent, AuraEQ was the only process running audio output | `kAudioProcessPropertyIsRunningOutput` over the process list: only `com.gurugetnm.auraeq` |
| The XM5 was running only because of AuraEQ | `kAudioDevicePropertyDeviceIsRunningSomewhere` = 1; within 1 s of quitting AuraEQ it was 0, and nothing else was running output |
| AuraEQ kept IO running in digital silence indefinitely | `renderedFrames` kept rising with input at −120 dBFS (no signal); this also explained an idle CPU of 0.88 % |
| It blocks multipoint | User test: phone audio stayed silent while AuraEQ held the stream; after AuraEQ quit, the phone played at once |

So the cause was AuraEQ's own IOProc. Once IO had started, it kept the
aggregate device, and through it the XM5, running. That held the Mac's A2DP
stream open, and the headphones would not hand over to the second source.
Muting or writing zeros could not help: a running stream of zeros is still a
running stream.

A second finding made the fix possible. A freshly started tap and aggregate
device does not run IO, and does not hold the stream open, until some process
starts playing. Then IO starts by itself, about 0.3 s after the player's output
begins (measured with Spotify). So "suspended" does not need a new mechanism:
rebuilding the engine returns it to that dormant state.

The same finding exposed a launch bug, fixed separately (commit 1b68925). A launch
with nothing playing saw no IO, treated it as a refused permission, stopped the
engine and cleared the capture confirmation.

### What changed
- **Idle detection** (`OutputIdlePolicy`, `OutputIdleTracker` in AuraEQCore,
  unit-tested). While processing, the engine checks twice a second whether any
  process other than AuraEQ is running output, and whether the input has been
  digitally silent. When both have held for the configured time (default 2 s),
  the engine releases.
  - **Why the process signal.** It tells a pause from a quiet passage. Spotify
    keeps its output running through quiet music and through rapid pause/play,
    and stops it about 1.5 s after a pause. Measured twice: 1.4 s and 1.6 s.
- **Suspend** is a rebuild into the dormant standby, on `halQueue`:
  - the tap is unmuted and AuraEQ's output silent, so a suspended engine can never mute anything;
  - presets and settings carry over (`pendingConfiguration`);
  - if the rebuild fails, nothing of AuraEQ's is left and system audio is native, and a normal restart is scheduled.
- **Resume** is automatic: the first IO cycle engages the mute on the live tap (`kAudioTapPropertyDescription`, documented as settable). While dormant, nothing polls quickly:
  - for 10 s after a rebuild it polls every 50 ms;
  - after that, a listener on the device's running state wakes it, backed by a 2 s poll.
- **Lifecycle** (`AudioEngine.Activity`, logged with timestamps):

  | Requested state | Implementation |
  |---|---|
  | Idle | `State.stopped` |
  | Error | `State.failed` |
  | Bypassed | `State.bypassed` (idle release applies too) |
  | Processing | `processing` |
  | Suspended | `waitingForAudio` |
  | Suspending, Resuming | transient, one pass each on `halQueue` |
  | Recovering | `recovering` (device, rate or system change) |

  Nothing in the lifecycle runs on the audio thread. The render callback only
  updates counters, as before.
- **Failed resume → Recovering → Error.** If the output device is running for
  another client (audio is playing) but the dormant engine has had no IO for 4 s,
  the engine rebuilds once. If the rebuilt engine is starved too, it tears down
  (system audio is native, as it already was: a dormant tap is unmuted), reports
  `failed`, and the app shows the permission screen. This is what a permission
  revoked while running looks like. Before this, the app would say "ready" for ever
  while nothing was equalised.
- **Setting:** Bluetooth multipoint compatibility, on by default, applies to
  Bluetooth outputs. "Release the headphones after" can be 1, 2, 5 or 15 s, or 1 min.
- **Bug found and fixed while testing:**
  - **What happened.** The dormant listener's handler captured the engine that
    installed it. A notification delivered after a rebuild bumped the wait
    generation and killed the new engine's wait for IO. That engine was then
    left with IO running and the mute never engaged, holding the stream open
    again. Seen once, in an automated race test.
  - **Fix.** The handler now wakes the current engine only, and stale listeners
    are ignored by serial number.
  - **Re-test.** The same race was repeated with 8 gaps around the release moment.
    It gave 8 releases and 7 resumes (one gap was shorter than the release time,
    correctly), and never IO without the mute.

### Physical test results

| Test | Result | How confirmed |
|---|---|---|
| Mac → phone after pausing Spotify | Switched | By ear; log: Spotify output stopped 263.5 s, AuraEQ released 265.6 s, stream gone 265.9 s |
| Phone → Mac | Mac audio back, EQ'd, clean start | By ear; log: Spotify output 282.7 s, processing 283.0 s |
| Rapid pause/play ×5 in Spotify | Clean, EQ stayed on | By ear; log: Spotify held its stream throughout, so no release mid-sequence |
| YouTube in Chrome, pause, phone | Switched | By ear; log: Chrome helper output stopped 358.5 s, released 360.8 s |
| EQ off (bypass), pause, phone | Switched | By ear; log: released with `eqEnabled` false |
| Output to MacBook speakers and back, while playing | Audio continued both ways, EQ'd | By ear; log: each switch rebuilt (recovering → processing ≈ 0.5 s) |
| XM5 off and on while playing | Fell back to speakers, then returned to the XM5 and processing within ≈ 1 s of reconnecting | Log, and by ear |
| Phone switch after that reconnect | Switched | By ear; log: paused 587.0 s, released 589.4 s |
| Mac system sleep while dormant (≈ 4 min, 06:27–06:31) | Everything worked afterwards | `pmset` log, later tests |
| Sleep while playing | **Not tested.** The user's attempt left no sleep in `pmset`, and AuraEQ's log has no wall-clock gap then, so the Mac did not sleep. Audio was fine afterwards | `pmset`, log |
| Dropped blocks, clip events across all of the above | 0, 0 | Log |

| 20 min idle, dormant (06:44–07:04) | XM5 released for 1059 of 1080 s; one Chrome playback in between was processed and released again; resumed normally afterwards | HAL watcher at 1 Hz, log |

**Not tested:**
- **Apple Music** (skipped this session).
- **An incoming phone call** (no second line available).
- **A `coreaudiod` restart** (needs sudo, which this project does not use).

### Remaining limitations
- **The release takes about 3.5 s.** The player's own stream hold (Spotify ≈ 1.5 s) plus the 2 s setting. Native macOS takes a similar order of time; it was not measured side by side.
- **Resume has a short unprocessed start.** The first moment of resumed audio plays natively for the time between IO starting and the mute engaging: 0.3 s after Spotify's output began, and 0.64 s after `afplay` started when dormant for longer than 10 s. Most of that time is the Bluetooth stream itself starting. The user heard no un-equalised start, but it has not been measured at the sample level.
- **A process that keeps an output stream open while silent** (some browsers, call apps) keeps the XM5 on the Mac. That is also what happens without AuraEQ, because the stream is that app's.
- **The process check is not per device.** A process playing to another output counts as "audio running". That errs towards keeping the stream, the safe direction.
- **A release can race a new playback starting** within the same 0.5 s poll. The new engine then wakes about 2 s later and the start plays natively. Safe, but un-equalised for that moment. Seen in automated tests only.

## 2. Permission revoked while running (found and fixed 2026-12-17)

**Found.** The user turned AuraEQ off under System Audio Recording while it was
processing and Spotify was playing. **The Mac went silent.**
- **Log.** IO kept running and the tap delivered only zeros (−120 dBFS) while
  still muting Spotify.
- **What this corrects.** The earlier measurement, "no permission means no IO at
  all", holds for a tap created without the permission. It does not hold for one
  that loses it mid-session.
- **Immediate action.** I quit AuraEQ, the user confirmed audio was back, and the
  permission was turned on again.

**Fixed (commit a9e8b0d).** Two rules:
- **Engage only on signal.** The mute engages only when the tap carries real
  signal, not on the first IO cycle.
- **Silence guard.** After 2 s of digital silence from the tap while another
  process is running output, the mute is lifted in place. AuraEQ's output is
  silenced and the tap unmuted, and real signal engages the mute again. A player
  that really sends zeros is unmuted too, which costs nothing audible. This runs
  on every output device, not only Bluetooth.

**Re-tested:**

| Case | Result | How confirmed |
|---|---|---|
| Permission revoked; macOS relaunched AuraEQ (a new pid appeared, most likely "Quit & Reopen") | Music audible, un-equalised. AuraEQ got IO with zeros, never engaged the mute, guarded | By ear and log |
| A player streaming zeros from a cold start | Never muted; released when it stopped | Automated (`afplay` of a silent file) |
| Zeros while processing, then a tone | Mute lifted 2 s after the signal stopped; re-engaged when the tone started (≈ 20 ms poll); released at the end | Automated, lifecycle log |
| Revoked live, no relaunch, new build | **Not physically re-tested.** The code path is the same as the zeros-while-processing case above. At worst about 2 s of silence before the guard lifts the mute | — |

**Remaining limitations:**
- **A revoked permission shows no warning.** AuraEQ says "ready, waiting for
  audio" while music plays un-equalised. The tap can't tell a revoked permission
  from a player streaming silence, and a false warning would be worse.
- **Digital silence inside a track** (≥ 2 s) also lifts the mute. The next sound
  then plays natively for about one poll interval, then equalised.

## 3. Earlier reliability results

| Test | Result | Date |
|---|---|---|
| Crash (`kill -9`) while processing | Music kept playing; confirmed by ear | 2026-12-17 |
| Normal quit while processing | Music kept playing; confirmed by ear | 2026-12-17 |
| Two instances (relaunch racing a slow quit) | Fixed with a single-instance guard; a second `open -n` exits before any HAL call | 2026-12-16 |
| Launch with nothing playing | Fixed: the engine waits dormant, keeps the confirmation, and engages when audio starts | 2026-12-17 |
| 400 rapid preset switches with EQ toggles on live audio | 0 dropped blocks, 0 clips; 6 captures during switching, worst click-detector spike 1.28 dB (none over 3 dB) | 2026-12-17 |

## 4. Still to test
- Sample-rate change while running (an app requesting 48 kHz).
- `coreaudiod` restart.
- Permission revoked live without a relaunch, on the new build (see section 2).
- Apple Music; an incoming phone call.
- Launch at login with nothing playing, end to end through a real login.
- Several apps playing at once (Spotify and YouTube together).
- Long session (hours): memory and stability.
