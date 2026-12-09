# Measurement sources and provenance

AuraEQ ships exactly one measurement-based headphone correction. This file says
where every number in it came from. Nothing here was tuned by ear, estimated or
invented; the by-ear presets are documented separately as listening presets and
are not described as corrections.

## Sony WH-1000XM5

| | |
|---|---|
| Correction id | `sony-wh-1000xm5-autoeq-rtings-5128` |
| Filter values from | AutoEQ (`jaakkopasanen/AutoEq`), file `results/Rtings/Bruel & Kjaer 5128 over-ear/Sony WH-1000XM5/Sony WH-1000XM5 ParametricEQ.txt` |
| Underlying measurement | Rtings |
| Measurement rig | Brüel & Kjær 5128 head-and-torso simulator |
| Target curve | AutoEQ's default target for its B&K 5128 over-ear dataset |
| Published preamp | −4.2 dB |
| Retrieved | 2026-12-09 |
| AutoEQ licence | MIT (`LICENSE`, "Copyright (c) 2018-2022 Jaakko Pasanen") |
| Measurement data | Rtings' own measurement, redistributed within the MIT-licensed AutoEQ repository |

The ten parametric filters are reproduced unchanged in
`Sources/AuraEQCore/HeadphoneCorrection.swift`.

### Verification

`Tests/AuraEQDSPTests/AutoEQReferenceTests.swift` compares AuraEQ's own
magnitude response for these filters against AutoEQ's independently computed
`parametric_eq` curve (695 points from 20 Hz to 20 kHz, in
`Tests/AuraEQDSPTests/Fixtures/`). Measured agreement at 44.1 kHz:

- worst deviation **0.084 dB**
- RMS deviation **0.033 dB**

The residual is AutoEQ rounding its published parameters to one decimal of gain
and two of Q before writing the file. An independent reimplementation of the
same cookbook formulas reproduces AuraEQ's numbers to floating-point noise,
which is what identifies rounding rather than an implementation difference as
the cause. 0.084 dB is well below the roughly 0.5–1 dB a listener can detect.

The same filter set is also parsed back out of the published text file and
checked to produce an identical response to the hardcoded table, so the shipped
values and the importer cannot drift apart.

### Caveats

These are surfaced in the app, not just recorded here:

- **One sample.** Unit-to-unit variation between nominally identical headphones
  is normally a decibel or two above 5 kHz, and more at the very top.
- **A rig is not your head.** The B&K 5128 is a good simulator and still not
  your ears. Treat the treble corrections as approximate.
- **The XM5's response is not fixed.** It changes with noise cancelling, ambient
  mode and firmware version. The measurement reflects one such state. A
  correction measured with ANC on is not strictly valid with ANC off.
- **Do not stack corrections.** Turn off Sony's own equaliser, Clear Bass and
  DSEE in the Sony Headphones Connect app. AuraEQ cannot see those settings and
  cannot compensate for them. AuraEQ does enforce this on its own side: selecting
  a measurement-based preset switches its separate correction layer off rather
  than adding to it.
- **Bluetooth is lossy.** AAC, LDAC and SBC all discard information. An
  equaliser changes the frequency balance; it cannot undo codec artefacts.
- **A correction is not a preference.** It aims at a target curve. Liking it is a
  separate question, which is what `XM5 Balanced` and the genre presets are for.

## Listening presets

`XM5 Balanced`, `Hip-Hop`, `Deep Bass`, `Clear Vocals`, `Sinhala Music`,
`Acoustic`, `Cinema` and `Late Night` were chosen by ear. They carry
`provenance: .subjective` and are labelled as listening presets throughout the
app. They are not measurements and make no claim to accuracy.

`XM5 Balanced` starts from the measured correction at 70% strength and adds a
+1.5 dB low shelf below 90 Hz. Because that shelf is a judgement, the preset is
labelled subjective rather than measurement-based, even though most of its shape
comes from the measurement.

One design rule is applied across the bass-forward presets and enforced by a
test: a bass lift with an untouched 250–500 Hz band is what makes a preset sound
muddy, so those presets hold 250 Hz and 500 Hz at or below flat. The
vocal-forward presets are likewise tested to keep 1 kHz and 2 kHz at or above
flat.

## Adding your own

AuraEQ imports AutoEQ and REW text profiles directly — parametric, fixed band
and graphic formats. An imported profile keeps its own numbers; AuraEQ does not
adjust them. A graphic (sampled curve) import is resampled onto the ten fixed
bands and its overall offset removed, which is a lossy conversion and is
reported as such at import time.
