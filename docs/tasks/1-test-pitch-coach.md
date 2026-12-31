# Test Pitch Coach for reuse

## Parent

None.

## What to build

Test the existing song mode of Pitch Coach with wired headphones and local audio supplied by the user or original test tones. Start with a short clip, then a complete song and a duet. Compare an accurate take with one deliberately sharp note. Test the existing product only. Do not build a UI or copy code. Stop if the product meets all needs. Otherwise identify only the missing functions.

Sources:

- https://pitch-coach.pages.dev/
- https://github.com/zacharyfmarion/pitch-coach

Questions:

1. Which requirements pass in song mode, independently of exercise mode?
2. What limits apply to local processing, browser support, WebGPU and song duration?
3. Which components can we use directly or adapt under verified code and model licenses?

The result is one report: `docs/research/pitch-coach.json`.

## Specification

SRS-PR-01 to SRS-PR-05 and SDD-1.1.1 to SDD-1.1.5. This task changes no item.

## Acceptance criteria

- [ ] The report records the tested version, environment, inputs and repeatable steps.
- [ ] Each requirement has a pass, fail or untested result with evidence or a specific blocker.
- [ ] The report compares measured note errors and scores with the specified tone and silence cases.
- [ ] The report records delay, drift, separation quality and the effect of vocal mute.
- [ ] The report cites license evidence and treats uncertain reuse rights as unresolved.
- [ ] The report counts supported requirements and recommends direct use, adaptation or replacement for each component.

## Blocked by

None: can start now.
