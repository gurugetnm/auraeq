# Audio verification

What has been checked on real audio through a real process tap, and how. Every
number here was measured on this project's development Mac (MacBook Pro M5, 16 GB),
Sony WH-1000XM5 over Bluetooth, 44.1 kHz, music from Spotify, unless stated. Where
something has not been checked it says so.

This document is being built up as verification proceeds. Sections still to come:
listening tests, multi-app playback, quit and force-quit restoring audio.

## Method

`Scripts/verify-presets.sh` drives the running app (debug diagnostics on) through
every built-in preset and bypass. For each it captures 65 536 frames of the tap's
input and the kernel's output on the audio thread (preallocated buffers, copied
before output), and `Scripts/analyze-probe.py` estimates the transfer function
H = Sxy/Sxx (Welch), keeps 1/3-octave bands with coherence ≥ 0.98, and compares
them with the designed curve weighted the same way. The output is aligned by the
kernel's constant look-ahead delay (65 frames at 44.1 kHz) before comparison.

## Volume-matched preamp and limiter (2026-12-17)

**Problem.** With the clip-safe automatic preamp, the preamp cancels each preset's
largest boost. On the user's music that made presets sound much quieter than Flat
(K-weighted loudness change, measured from live probes): Deep Bass −9.7 dB,
XM5 Reference −6.6, Hip-Hop −5.6, Late Night −4.6, Cinema −3.6, Clear Vocals −3.5,
XM5 Balanced −3.1, Sinhala Music −1.9, Acoustic −1.8.

**Change.** The default automatic preamp is now volume matched: it is set so the
response's K-weighted (BS.1770) power over a pink spectrum equals Flat's, bounded
between the clip-safe preamp and 6 dB above it. A stereo-linked look-ahead peak
limiter (1.5 ms, threshold −1 dBFS, 100 ms release) after the filters catches what
would exceed full scale. "Maximum headroom" (the old behaviour) remains an option.
Flat and bypass bypass the limiter and stay bit-exact apart from the constant delay.

**Choosing the 6 dB bound.** `auraeq-bench limiter-study` runs captured music
(12 probe captures, 17.8 s) through the real kernel for every preset at bounds of
0, 3, 6, 9 and 12 dB. With the music peak-normalised to −0.1 dBFS (the hardest
case: a loud master), at a 6 dB bound:

| Preset | Preamp (dB) | Loudness vs Flat | Blocks limited > 1 dB | Deepest limiting |
|---|---|---|---|---|
| Deep Bass | −3.8 | −1.2 | 24.6 % | −4.5 dB |
| Hip-Hop | −1.3 | −0.6 | 25.6 % | −4.0 dB |
| Cinema | −1.5 | −0.7 | 17.4 % | −2.5 dB |
| Sinhala Music | −1.6 | −0.2 | 2.6 % | −1.5 dB |
| Late Night | −0.6 | −1.1 | 0.4 % | −1.4 dB |
| others | | | 0 % | ≤ 0.8 dB |

At 9 dB, Deep Bass reaches −7 dB of limiting in a third of blocks for 1.1 dB more
loudness, which is past where peak limiting stays inaudible. 6 dB is the bound.
At the music's real level (peak −4.7 dBFS) no preset was limited by more than 1 dB
in any block. Zero clip events in every run.

These are offline runs of the real kernel on real recorded audio, not a listening
test.

**Listening check (2026-12-17).** The user compared presets against Flat on the
XM5 with their own music after the change and reported that they "sound right":
no longer quieter than Flat, no audible limiting. One listener, one session, own
music; not a blind test. Loud, heavily mastered material at high bass boost is
the case most likely to expose limiting and has not been tried specifically.

**Live check after the change** (rebuilt, signed bundle; Spotify):

| Preset | Mean / worst error vs design (dB) | Loudness out vs in (dB) |
|---|---|---|
| Flat | bit-identical | 0 |
| XM5 Reference | 0.008 / 0.10 | −1.6 |
| XM5 Balanced | 0.006 / 0.026 | −1.0 |
| Hip-Hop | 0.033 / 0.60 | −1.2 |
| Deep Bass | 0.012 / 0.25 | −2.2 |
| Clear Vocals | 0.006 / 0.081 | +0.1 |
| Sinhala Music | 0.007 / 0.10 | +0.3 |
| Acoustic | 0.003 / 0.034 | −0.7 |
| Cinema | 0.008 / 0.095 | −1.8 |
| Late Night | 0.008 / 0.056 | +1.2 |
| Bypass (EQ off) | bit-identical | 0 |

The limiter reduced gain by more than 0.1 dB in 4 blocks over the sweep; clip
events 0; dropped blocks 0. Live loudness differs from the offline estimate
because each preset was probed on a different 1.5 s of a different passage.

## Quit and crash leave system audio playing (2026-12-17)

With music playing and AuraEQ running its muting tap (`tapIsMuting` true, audio
flowing):

| Exit | How | Result |
|---|---|---|
| Crash | `kill -9` on the app process | Music kept playing on the XM5, confirmed by ear by the user |
| Normal quit | `osascript -e 'quit app "AuraEQ"'` (same path as the Quit menu) | Process gone within 0.25 s; music kept playing, confirmed by ear |

After the crash, the HAL reported the XM5 as the default output, still running,
device mute off. AuraEQ's tap and aggregate device are private, so other processes
cannot list them; the confirmation that nothing stayed muted is by ear, not by
enumeration. Mechanism: the tap and aggregate are owned by the AuraEQ process, and
coreaudiod destroys them when that process dies.

Not yet tested: a quit during sleep, or while the output device is changing.

## After the interface redesign (2026-12-18)

`Scripts/verify-presets.sh` on the redesigned build, signed bundle, XM5 over
Bluetooth at 44.1 kHz, the user's own music playing. The redesign changed no file
in `AuraEQDSP`, `AuraEQAudio` or `EQComposer`.

| Preset | Mean / worst error vs design (dB), 29 bands |
|---|---|
| Flat | bit-identical |
| XM5 Reference | 0.011 / 0.052 |
| XM5 Balanced | 0.005 / 0.023 |
| Hip-Hop | 0.021 / 0.254 |
| Deep Bass | 0.085 / 0.565 |
| Clear Vocals | 0.010 / 0.107 |
| Sinhala Music | 0.009 / 0.085 |
| Acoustic | 0.003 / 0.031 |
| Cinema | 0.048 / 0.256 |
| Late Night | 0.015 / 0.207 |
| Bypass (EQ off, Deep Bass loaded) | bit-identical |

0 clip events, 0 dropped blocks. The limiter reduced gain by more than 0.1 dB in
161 blocks over the session, far more than the 4 in the earlier sweep: this music
peaked near −2 dBFS going in. Deep Bass's worst band is 0.565 dB against 0.25 dB
earlier, while Hip-Hop's is 0.254 against 0.60, so the worst-band figure moves
with programme material and limiting rather than in one direction. That reading
is an inference; the same track was not replayed through the old build to
compare directly.

