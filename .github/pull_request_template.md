## What this changes

<!-- One change per pull request. Link the issue if there is one. -->

## How it was tested

- [ ] `Scripts/test.sh` passes
- [ ] Tested on hardware with real audio (say what you played and on which output)
- [ ] Not tested on hardware (say why)

## Audio engine rules

- [ ] Nothing new runs in the render callback, or it doesn't allocate, lock, log or call Foundation
- [ ] No path mutes system audio before capture is confirmed
- [ ] Measured and by-ear presets stay distinguishable
- [ ] Any number in docs or the UI was measured, or is labelled as a target

## Changelog

- [ ] Added a line under `[Unreleased]` in `CHANGELOG.md`
