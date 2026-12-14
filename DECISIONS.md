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

# Swift rewrite (SwiftUI, macOS 26)

- **SwiftPM, not Xcode/XcodeGen.** The Mac had only the Command Line Tools (no `xcodebuild`), so the project is a Swift package and `scripts/build_app.sh` assembles, signs and installs the `.app`. Without Xcode there is also no `SwiftUIMacros` plugin, so `@State` can't be used; the one place that needed it lives in the `@Observable` session instead.
- **Test runner.** The CLT don't expose the Swift Testing macro plugin to SwiftPM, so `scripts/test.sh` passes its path explicitly.
- **Engine is a direct port.** Same constants and tables as the Python version; randomness is a seeded SplitMix64 + xoshiro256** (streams differ from Python, statistics match). Text is split into `Character`s, so emoji and combining accents are single keystrokes.
- **`releaseAll()` keeps the "Shift wanted" flag**, so resuming after a pause re-presses Shift inside a Shift group (caught by the pause/resume test).
- **Pointer-corner check uses `CGEvent(source: nil).location`**, which already has a top-left origin, instead of converting `NSEvent.mouseLocation`.
- **Player clock** is a small protocol over `ContinuousClock` so tests can drive a fake clock.
- **Typed-text progress** shows the prefix that will never be erased; the caret sits on the next character as an accent highlight (no reflow, unlike an inserted glyph).
- **Sliders snap in their binding** rather than using `step:`, which draws a tick for every value. End labels sit under the track so every track shares one edge.
- **Inspector section "Pace"** (not "Speed") to avoid a section and a row with the same name.
- **Resume from the window** keeps the run paused until the user clicks into another app, so nothing is ever typed into Human Typer itself.
- **Signing.** A stable identity is needed for the Accessibility grant to survive rebuilds; see the README.
- **Demo mode** (`--demo <state> --appearance light|dark`) drives the UI with a silent backend for design review; it never posts key events.
- **Not verified here:** Increase Contrast and Reduce Transparency variants, and the manual acceptance run (TextEdit diff, Esc/corner/Stop with no stuck Shift, Shift-Return in chat apps, Notes unicode, browser and Docs). These need keystrokes and are left for you.
- **Known oddity:** the Python CLI once aborted with "Esc pressed" about 180 characters into a TextEdit run, with no known cause. The Swift build keeps the same Esc check; if it recurs, look there first.

# Formatted text

- **Formatting is extra strokes, never different timing.** Bold is a `⌘B` stroke (`StrokeKey.command`), tagged `format`, whose flight counts as a pause, so the WPM calibration and the typing/effective WPM numbers keep their meaning. List markers are ordinary typed characters. Plain text takes the original code path with no extra random draws; `PlainTextGoldenTests` pins 54 stroke-and-event fingerprints recorded from the plain-text engine.
- **Typos never cross a formatting keystroke.** Swap/shift/omit typos are skipped when a toggle falls right after the letter, and the lookahead is capped at the next toggle, because editors reset the typing style differently after a Backspace.
- **Lists: the app continues them by default.** The first marker is typed and one extra Return ends the list (the source's own newline creates the next item). "Type Every Marker" is for plain-text targets. Nested items are flattened for now.
- **Shortcuts and Shift never overlap.** Shift groups and ⌘ shortcuts are built in one left-to-right pass so ⌘ is up before Shift goes down and the other way round (found by a fuzz test).
- **Background delivery cannot send ⌘B.** Measured in TextEdit: with the target in front every bold run was exact; in the background every ⌘B was ignored. The player therefore holds at a bold toggle until the target is frontmost (`KeyboardBackend.shortcutsReady`), shifting the rest of the schedule like a pause. The headless command line uses the window list for this check because `NSWorkspace` goes stale when nothing runs the main run loop.
- **AppKit editor.** SwiftUI's `TextEditor` can't keep pasted lists, so the text area is an `NSTextView` styled like the old one. Pasted HTML/RTF keeps bold, italic, underline, size and lists; colours and web fonts are dropped so text stays readable in dark mode. Plain pastes take the normal path and keep exact line endings; the trailing paragraph break that HTML conversion adds is removed for rich pastes only.
- **Stale layout.** Text set before the view had a width could lose a list marker on screen; the editor relayouts after it is sized. The data was always correct (checked by a text-view round trip in `--parse-rich --via-textview`).
- **Not verified:** list auto-continuation in real apps (Docs, Word, Notes, Slack), and bold in browsers. Only TextEdit was tested.

# Esc shortcuts

- **Global Esc and ⌘Esc through a session event tap** (`Hotkeys`). Esc pauses a run or cancels the countdown; ⌘Esc starts a run or resumes a paused one. A second Esc while paused is deliberately not a stop: it passes through to the app in front. Stopping is the Stop button, ⌘. or the pointer corner.
- **Swallowed only when acted on**, including the key-up and auto-repeats of a handled press, so the app being typed into never receives the Esc that paused it, and Esc behaves normally in every other situation.
- **Fallback:** if the tap can't be installed (no Accessibility yet), Esc keeps its old meaning, an immediate stop polled by the player. The tap is retried each time the app becomes active.
- **Tested** in demo mode (silent backend) with TextEdit in front: ⌘Esc start, Esc pause, Esc ignored while paused, ⌘Esc resume, Esc cancels the countdown.
