# Manual testing checklist

Everything here needs physical hardware, a human ear, or a system permission, so
none of it can be automated. **Nothing on this list has been performed yet.**

Record the result and the date next to each item as you go. An unticked box
means untested, not failed.

## Setup

- [ ] A stable code-signing identity exists (self-signed or Developer ID).
- [ ] `AuraEQ.app` is built, signed and launches.
- [ ] System Audio Recording permission granted in System Settings → Privacy &
      Security.
- [ ] Sony Headphones Connect: equaliser **off**, Clear Bass **0**, DSEE
      **off**. Note the firmware version and the ANC setting used.

## Core audio engine

- [ ] Audio plays through AuraEQ with the EQ enabled: one copy only, no echo, no
      doubling, no feedback.
- [ ] Spotify, Chrome, YouTube in Chrome, Apple Music and VLC are all affected.
- [ ] Toggling the master switch during playback produces no click or dropout.
- [ ] Switching presets during playback produces no click.
- [ ] Bypass sounds identical to AuraEQ not running (A/B it).
- [ ] Quitting AuraEQ restores normal audio immediately.
- [ ] **Force-quitting** AuraEQ mid-playback restores normal audio (this is the
      `mutedWhenTapped` safety net — verify it, do not assume it).
- [ ] `killall -9 AuraEQ` during playback: audio returns.

## Device and interruption handling

- [ ] Turn the XM5 off mid-playback, then on: audio recovers, profile reapplies.
- [ ] Walk out of Bluetooth range and back.
- [ ] Switch default output to built-in speakers and back.
- [ ] Plug in and remove a USB or wired output.
- [ ] Sleep and wake the Mac mid-playback.
- [ ] Change the output device's sample rate in Audio MIDI Setup while playing.
- [ ] `sudo killall coreaudiod` (a deliberate audio-service restart): AuraEQ
      recovers or fails safely into bypass.
- [ ] Deny the audio-capture permission: AuraEQ says so clearly and does not
      mute the output.

## Measurement and correction

- [ ] XM5 Reference: audibly flatter and less bass-heavy than flat. No harshness.
- [ ] XM5 Balanced: warmer than Reference, vocals still clear.
- [ ] Selecting XM5 Reference with the correction layer on shows the
      "correction suppressed" explanation, and does not sound doubly corrected.

## Listening presets

Judge each against Flat on material you know well.

- [ ] Hip-Hop — kick and 808 weight without the vocal getting buried.
- [ ] Deep Bass — heavy but not muddy; no clipping indicator on loud tracks.
- [ ] Clear Vocals — dialogue and podcasts more intelligible.
- [ ] Sinhala Music — vocals forward, percussion present, not boomy.
- [ ] Acoustic, Cinema, Late Night.

## Level and clipping

- [ ] Meters track real level and read zero in silence.
- [ ] The clipping indicator stays dark on loud material with the automatic
      preamp on.
- [ ] With automatic preamp off and a large boost, the indicator lights and the
      sound degrades gently rather than crackling.

## Performance (measure, do not estimate)

Record actual figures from Activity Monitor and `powermetrics`:

- [ ] Idle CPU %: ______
- [ ] Active CPU % during playback: ______
- [ ] Memory footprint: ______
- [ ] Added latency, measured: ______
- [ ] Battery drain over an hour of playback vs without AuraEQ: ______
