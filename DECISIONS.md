# Decisions where the PRD was ambiguous

- **Calibration is analytic, not a re-plan loop.** Every random decision is independent of the speed scale, so the
  planner records each stroke's scalable part and rescales it (up to 8 passes, 1% tolerance) instead of re-running the
  planner. Result is identical to "re-plan with the same seed"; it keeps 100k-char plans well under 2 s.
  Backspace gaps and correction pauses are unscalable (counted as typing time, per "corrections count as typing").
- **Scale update uses the scalable part only** (`scale *= (target - fixed) / scalable`) so it converges even with many corrections.
- **Pauses attach to the next key that is not space / newline / tab** (PRD says "non-space"); keeps a paragraph pause before the text, not before a second blank Enter.
- **Backspace as "previous key"**: after a correction, the first retyped key has no finger/bigram multiplier (the last physical key was Backspace).
- **Backspace gap n** in `max(0.8, 1 - 0.04n)` is the index of the backspace within its run (0 for the first).
- **Reaction pause is added to the first Backspace's flight**; the short pre-retype pause to the first `fix` stroke's flight.
- **Lookahead k counts characters** (word chars + one trailing space) and is capped (`min`) rather than re-sampled.
- **Typo chance** uses PRD formula per ASCII letter; letters consumed inside a correction get no new typo trial, so the
  realised rate is ~2% under the setting (inside the ±25% test band).
- **Timeline starts at t = 0.09 s** so a Shift-down that leads the first key never has a negative timestamp.
- **Timeline randomness continues the planner's single `random.Random(seed)` stream** (its state is stored on the Plan), so one seed fully determines plan + events.
- **Shifted keys are released >= 8 ms before the next unshifted press**, so Shift can always go up >= 4 ms before it (PRD constraints would otherwise conflict under rollover).
- **Non-US chars** use keycode 0 + unicode string; their "physical key" identity is the character itself, not keycode 0, so they don't clash with `a`.
- **Resume re-presses Shift only if the plan says it is held**; paused time is added to the schedule so nothing bursts on resume.
- **`--type FILE`** (extra CLI flag) exists for the Milestone 5 manual test of the real Quartz backend.
- **Settings file** also stores the preset name; unknown/invalid values are dropped and clamped.
- **Non-macOS GUI** falls back to a terminal-printing backend so the GUI can be developed/tested elsewhere.
