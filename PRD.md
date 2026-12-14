# Human Typer for macOS — PRD

Dec 13, 2026 · @Karm

## Overview

Human Typer is a small macOS desktop app. The user pastes text, clicks **Type**, then clicks into any other app. Human Typer then types the text there with OS-level keystrokes, at a human pace, making and fixing realistic typos. When it finishes, the target app holds exactly the pasted text, character for character.

**Problem.** The usual auto-typers send one key every N milliseconds. The rhythm is robotic, they never make mistakes, and many break on capitals, symbols or newlines. Apps that block pasting, live demos and screen recordings all need typing that looks like a person did it.

**Goals**

1. **Exact output.** After corrections, the final text matches the input exactly in every supported app. This is the top requirement.
2. **Human timing.** Speed is set in WPM. Rhythm varies by letter pair, finger, hand, word and punctuation, and drifts over time. It must not be a fixed delay with random noise added.
3. **Human mistakes.** Typos come from the keyboard's geometry: neighbouring keys, swapped letters, skipped letters, doubled letters, shift held too long. Sometimes they are caught at once and sometimes a few letters later, then backspaced and retyped the way people do it.
4. **Customizable.** Presets plus sliders for speed, rhythm variation, typo rate, how fast typos get noticed, and thinking pauses. Settings persist between launches.
5. **Safe.** Esc, a mouse-corner failsafe and a Stop button all halt typing instantly. It never types into its own window, and it never leaves a key stuck down.

**Non-goals for v1**

- Windows or Linux support
- Mouse movement, clicking or app switching during a run
- Rewriting or paraphrasing the text, or leaving typos uncorrected (v1 always ends with the exact input)
- Global hotkey to start typing (Esc to stop is the only global input)
- Mac App Store distribution, code signing or notarization

## Users and user stories

The primary user runs it on their own Mac, is comfortable using Terminal once for setup, and then just uses the window.

| # | As a user, I want to… | So that… |
| --- | --- | --- |
| U1 | paste text and click Type, then click into another app | the text gets typed there with no extra steps |
| U2 | set a target speed in WPM or choose a preset | it types as fast as a specific kind of typist |
| U3 | set how many typos happen and how quickly they get caught | the mistakes look natural, not constant or absent |
| U4 | see an ETA and the planned typo count before starting | I know how long it will take |
| U5 | pause, resume and stop at any time, including with Esc | I stay in control of my keyboard |
| U6 | have it pause automatically if I click back into the Typer window | it never types into its own text box |
| U7 | choose between Enter and Shift+Enter for new lines | multi-line text works in chat apps that send on Enter |
| U8 | strip leading indentation | code editors that auto-indent don't double the indentation |
| U9 | preview the typing in Terminal without touching my keyboard | I can check the settings safely |
| U10 | have my settings remembered | I don't have to set them up again each time |

## Tech stack and architecture

The app is built with Python 3.10+ and a tkinter/ttk GUI, and posts keystrokes directly through Apple's Quartz event APIs via PyObjC. It does not use pynput, pyautogui or keyboard libraries. They hide key-down/key-up timing and shift handling, and pynput's listener crashes alongside tkinter on recent macOS versions.

| Layer | Choice | Why |
| --- | --- | --- |
| Language | Python 3.10+ | Runs anywhere, no compile step, easy for Claude Code to test |
| GUI | tkinter + ttk | Included with python.org Python; Homebrew needs `brew install python-tk` |
| Key output | `pyobjc-framework-Quartz` (`CGEventCreateKeyboardEvent`, `CGEventKeyboardSetUnicodeString`, `CGEventPost`) | Full control of keycodes, flags and press/release timing |
| Permission check | `pyobjc-framework-ApplicationServices` (`AXIsProcessTrustedWithOptions`) | Detects missing Accessibility permission and shows the system prompt |
| Settings | JSON at `~/.human_typer.json` | Simple, readable |
| Tests | `pytest` | The engine is pure Python, so it runs on any OS |

**Core design rule: plan first, then play.** The engine turns the text into a full keystroke plan before any key is pressed. The plan is a list of strokes, each with its key, the gap since the previous press, how long the key is held, and a tag (`type`, `error`, `backspace`, `fix`, `pause`). The plan is then converted into a timeline of key-down and key-up events, and a player posts those events at the right moments. This gives an exact ETA and a typo count before starting, makes runs reproducible from a seed, and lets tests prove the output is correct without a Mac.

&#91;embedded content: plan-then-play pipeline · 5 stages\]

Only the last two stages touch real time or macOS, so everything that decides what gets typed can be tested without a Mac.

**Modules**

1. `engine/planner.py`: text plus profile and seed in, list of `Stroke` out. Pure Python, no OS imports.
2. `engine/keyboard_model.py`: QWERTY geometry, neighbour map, finger and hand map, common bigrams and words.
3. `engine/timeline.py`: strokes in, sorted `Event` list out (key down/up, shift down/up, with overlap for rollover).
4. `engine/player.py`: plays events through a backend with pause, resume, stop and abort checks. Backend-agnostic.
5. `backends/mac_quartz.py`: the real keyboard backend. `backends/terminal_preview.py` animates the typing in Terminal. `backends/recording.py` records events for tests.
6. `app/gui.py`: tkinter window, countdown, focus guard, progress, settings binding.
7. `human_typer.py`: entry point. `--preview` runs the Terminal simulation; `--dry-run` prints plan stats.

## Functional requirements

The app is a single window, about 560×720 px and resizable, in three areas: the text box, typing style settings, and run controls.

**Text area**

- F1. A multi-line, scrollable text box with a placeholder ("Paste the text to type here…"). It keeps unicode, tabs and blank lines as they are.
- F2. Buttons: **Paste from clipboard**, **Clear**. A live counter: characters, words.
- F3. Line endings are normalised to `\n` (`\r\n` and `\r` become `\n`) before planning.

**Typing style settings** (every control updates the estimate within 400 ms, debounced)

| Control | Type | Range | Default | Meaning |
| --- | --- | --- | --- | --- |
| Preset | dropdown | see presets table | Average | Sets the sliders below. Changing any slider shows "Custom" |
| Speed | slider | 15–160 WPM | 60 | Typing speed while actively typing, including corrections. Thinking pauses are extra time |
| Rhythm variation | slider | 0–100 | 50 | How uneven the keystroke timing is |
| Typos | slider | 0–20 per 100 words | 4 | How often mistakes are made |
| Typo noticing | slider | 0 (late) – 100 (instant) | 55 | How many extra letters get typed before a typo is caught |
| Thinking pauses | slider | 0–100 | 40 | How often and how long it pauses before words |
| Punctuation and paragraph pauses | checkbox | on/off | on | Pauses after `, . ! ?` and new lines |
| Speed drift | checkbox | on/off | on | Speed rises and falls slowly over the run |
| Key rollover | checkbox | on/off | on | The next key can go down before the previous one is released |
| New line key | dropdown | Enter / Shift+Enter | Enter | Shift+Enter for Slack, Discord, ChatGPT and similar apps |
| Strip leading indentation | checkbox | on/off | off | Removes spaces and tabs at the start of each line, for auto-indenting editors |
| Start delay | spinbox | 1–30 s | 5 | Countdown before typing starts |

**Presets**

| Preset | WPM | Variation | Typos /100 words | Noticing | Thinking |
| --- | --- | --- | --- | --- | --- |
| Hunt and peck | 28 | 75 | 7 | 70 | 70 |
| Casual | 45 | 60 | 5 | 50 | 50 |
| Average | 60 | 50 | 4 | 55 | 40 |
| Proficient | 80 | 40 | 3 | 60 | 30 |
| Fast | 105 | 35 | 2.5 | 70 | 20 |
| Pro | 135 | 30 | 1.5 | 80 | 10 |

**Run controls**

- F4. An estimate line, always visible and updated live, for example: `≈ 3 min 12 s · 9 typos planned · 52 WPM effective incl. pauses`. It comes from the exact plan that will run, using the same seed.
- F5. **Type** button: saves settings, freezes the plan and seed, then starts the countdown ("Click into the target window… 5, 4, 3…"). Disabled when the text is empty.
- F6. Focus guard: when the countdown ends, if the Typer window is still focused, it waits and shows "Click into the window you want to type in". Typing starts 0.6 s after the Typer window loses focus.
- F7. **Pause / Resume** and **Stop** buttons. A progress bar (strokes done out of total), with time remaining and live effective WPM.
- F8. Auto-pause: if the Typer window gains focus during a run, typing pauses at once. If that pause was automatic (not from the Pause button), it resumes 0.6 s after focus leaves again.
- F9. A footer hint always shows: "Esc or mouse in the top-left corner = emergency stop".
- F10. After each run a new seed is drawn, so the next run plays differently.
- F11. Settings save to `~/.human_typer.json` on Type and on quit, and load at launch. Corrupt or missing files fall back to defaults silently.

**CLI**

- F12. `python human_typer.py --dry-run file.txt [--wpm 70 --seed 1]` prints stroke count, typo count by type, ETA and effective WPM.
- F13. `python human_typer.py --preview file.txt` animates the plan in Terminal with real timing (typos appear and get backspaced) and posts no OS events.

## Human typing model

Each keystroke's timing is a base interval from the target WPM, scaled by multipliers for that letter pair, word and moment, then given log-normal noise. Pauses are added separately. One `random.Random(seed)` instance supplies all randomness. The global `random` module is never used.

**Flight time** (press to next press) for stroke *i*:

```latex
flight_i = \max\left(0.03,\; base \cdot scale \cdot drift \cdot word_{mult} \cdot \prod m_k \cdot \varepsilon_i\right) + pause_i
```

- base = 60 / (WPM × 5) seconds. scale comes from calibration (below).
- ε is drawn from a log-normal with μ = −σ²/2 (mean 1) and σ = 0.10 + 0.40 × variation, where variation runs 0 to 1.

**Per-keystroke multipliers** (prev = last character actually typed)

| Condition | Multiplier |
| --- | --- |
| Pair is a common bigram (th he in er an re on at en nd ti es or te of ed is it al ar st to nt ng se ha as ou io le ve co me de hi ri ro ic ne ea ra ce li ch ll be ma si om ur) | 0.75 |
| Same key repeated (double letter) | 0.92 |
| Same finger, different key | 1.30 |
| Same hand, different finger | 1.05 |
| Hand alternation | 0.88 |
| Space bar | 0.90 |
| Enter or Tab | 1.30 |
| Digit | 1.60 |
| Common punctuation `. , '` | 1.25 |
| Other symbols | 1.75 |
| Non-ASCII character (é, —, emoji) | 2.00 |
| Needs Shift and the previous key didn't | 1.25 |
| First letter of a word | 1.15 |
| Fix retyping after a correction | 1.08 |

Fingers on US QWERTY: left pinky `` ` 1 q a z ``; left ring `2 w s x`; left middle `3 e d c`; left index `4 5 r t f g v b`; right index `6 7 y u h j n m`; right middle `8 i k ,`; right ring `9 o l .`; right pinky `0 - = p [ ] ; ' / \`. Space uses a thumb and is neutral.

**Word-level effects** (applied at each word start; a word is a run of letters, digits and apostrophes)

- Word multiplier: 0.82 for the \~150 most common English words. 1.12 for words of 9 or more letters. Otherwise 1.0.
- Speed drift (if on): `drift += gauss(0, 0.035) + 0.08 × (1 − drift)`, clamped to 0.80–1.25. This is a mean-reverting random walk, so speed wanders slowly instead of jittering.

**Pauses** (added to the flight of the next non-space key and tagged `pause`; all scaled by pause\_scale = (60 / WPM)^0.3)

| Trigger | Duration | Notes |
| --- | --- | --- |
| After `, ; :` | uniform 0.08–0.30 s | Punctuation pauses on |
| After `. ! ?` | uniform 0.20–0.75 s; 15% chance of 0.8–1.8 s | Punctuation pauses on |
| After a new line | uniform 0.5–1.6 s, plus 0.5–1.5 s for a blank line (new paragraph) | Punctuation pauses on |
| Thinking pause before a word | log-normal, median 0.9 s, σ 0.55, clamped to 0.4–5 s | Chance = 0.05 × thinking (0–1); ×1.8 for words of 8+ letters; ×0.3 for common words; never before the first word |
| Mid-word hesitation | uniform 0.12–0.40 s | Chance per letter = 0.006 × (0.5 + thinking) |

**Key hold time (dwell)**

- Median = clamp(0.075 + 0.0007 × (80 − WPM), 0.045, 0.13) s, multiplied by a log-normal factor with σ 0.22, then clamped to 0.03–0.25 s.
- Space ×1.10, Backspace ×0.85.

**Rollover and release rules** (in `timeline.py`)

- release = press + dwell. With rollover on, a release may fall after the next key's press, which is how fast typists overlap keys.
- With rollover off, release = min(release, next press − 6 ms).
- Always: a key is released at least 8 ms before the same physical key is pressed again, and held for at least 12 ms.

**Speed calibration**

The WPM slider should mean what it says. After planning, the planner measures typing time, which is total flight time minus `pause`-tagged time. Corrections count as typing. Target time = (characters / 5) / WPM × 60. The planner then sets scale ×= target / measured and re-plans with the same seed, up to 4 times, until within 1%. Because the seed is the same, every typo and pause decision is identical between passes. Only the timing scales. The UI shows real effective WPM including pauses, so users see that thinking pauses add time.

## Mistake and correction model

Every typo goes through the same five steps: wrong keys, a few more letters typed before noticing, a reaction pause, backspaces, a careful retype. The final text must still match the input exactly.

**When a typo happens.** Only at ASCII letters, never during a correction. Chance per letter p = (typos per 100 words / 100) / 4.7, where 4.7 is the average number of letters per English word. If the chosen typo type can't apply at that spot, the planner picks another type. If none applies, no typo happens.

**Typo types** (all neighbour keys use the US QWERTY neighbour map, letters only, keeping the intended letter's case)

| Type | Weight | Intended → typed | Consumes | Allowed when |
| --- | --- | --- | --- | --- |
| Neighbour substitution | 45 | the → tge | 1 | Letter has neighbours |
| Transposition | 15 | the → teh | 2 | Current and next characters are both lowercase letters, and different |
| Neighbour insertion | 12 | the → thge or tghe (neighbour before or after, 50/50) | 1 | Letter has neighbours |
| Omission | 11 | the → te… | 1 | Next character is a letter, and at least 1 more letter is typed before noticing |
| Doubled letter | 8 | the → thhe | 1 | Next character is not the same letter |
| Shift held too long | 30 | The → THe | 2 | Current letter is uppercase and the next is a lowercase letter |

Neighbour map: build it from key coordinates. Row offsets are 0, 0.5, 0.75 and 1.25 key widths for the number, top, home and bottom rows. Two keys are neighbours if their centres are within 1.3 key widths. For letter typos, keep only neighbours that are letters.

**Noticing lag** (k = correct letters typed after the error before it's noticed). s = noticing setting on a 0–1 scale.

| k | Weight |
| --- | --- |
| 0 (caught immediately) | 0.15 + 0.6s |
| 1 | 0.30 |
| 2 | 0.05 + 0.2(1 − s) |
| 3–5 (uniform) | 0.02 + 0.25(1 − s) |

k is capped at the end of the current word plus one trailing space, so a typo can be caught just after pressing space. Lookahead never crosses a new line, Tab or punctuation other than apostrophes.

**Correction sequence**

1. Type the wrong keys at normal speed ×0.95. A slip is usually fast.
2. Type the next k correct letters normally.
3. Reaction pause: uniform 0.15–0.45 s + 0.06 × k, times pause\_scale. 10% chance of an extra 0.3–0.9 s re-read.
4. Press Backspace (len(wrong) + k) times. Gaps follow a log-normal with median 0.085 × (60 / WPM)^0.25 s and σ 0.18, getting faster as it goes (× max(0.8, 1 − 0.04 × n)).
5. Short pause, uniform 0.08–0.25 s, then retype the correct text from the error position through the k lookahead letters, tagged `fix`, at ×1.08 flight. No new typos while fixing.

**Worked example.** Input `the quick`, error at `h`, substitution to `g`, k = 2: types `t g e space`, pauses about 0.4 s, presses Backspace 3 times, retypes `h e space`, and continues with `quick`.

**Correctness invariant.** Simulate the plan (Backspace removes the last character, anything else appends). The result must equal the prepared input exactly. Assert this after every plan in debug and test builds.

## Keystroke output on macOS

Each character is sent as a real key-down and key-up pair with the correct US keycode, plus an explicit unicode string. Most apps get the right character regardless of the user's keyboard layout. Shift is pressed and released as its own key around shifted characters.

**Posting events** (`backends/mac_quartz.py`)

- Event source: `CGEventSourceCreate(kCGEventSourceStateHIDSystemState)`, created once.
- For each event: `CGEventCreateKeyboardEvent(src, keycode, is_down)`. For printable characters, also call `CGEventKeyboardSetUnicodeString(ev, utf16_len, ch)`, where utf16\_len = `len(ch.encode('utf-16-le')) // 2` so emoji work. Set flags explicitly with `CGEventSetFlags`: `kCGEventFlagMaskShift` while Shift is held, otherwise 0, always OR'd with `kCGEventFlagMaskNonCoalesced`. Post with `CGEventPost(kCGHIDEventTap, ev)`.
- Characters with no US keycode (é, —, emoji) use keycode 0 plus the unicode string and no Shift.

**US keycodes**

```csv
key,code,key,code,key,code,key,code
a,0,s,1,d,2,f,3
h,4,g,5,z,6,x,7
c,8,v,9,b,11,q,12
w,13,e,14,r,15,y,16
t,17,1,18,2,19,3,20
4,21,6,22,5,23,=,24
9,25,7,26,-,27,8,28
0,29,],30,o,31,u,32
[,33,i,34,p,35,return,36
l,37,j,38,',39,k,40
;,41,\,42,",",43,/,44
n,45,m,46,.,47,tab,48
space,49,`,50,delete (backspace),51,escape,53
shift (left),56,,,,,,
```

Shifted symbols use their base key: `! 1`, `@ 2`, `# 3`, `$ 4`, `% 5`, `^ 6`, `& 7`, `* 8`, `( 9`, `) 0`, `_ -`, `+ =`, `{ [`, `} ]`, `| \`, `: ;`, `" '`, `< ,`, `> .`, `? /`, and \~ uses the backtick key.

**Shift timing** (in `timeline.py`, grouping consecutive strokes that need Shift)

- Needs Shift: ASCII uppercase letters, the shifted symbols above, and `\n` when the new line key is Shift+Enter.
- Shift goes down 30–90 ms before the group's first press, but no earlier than 4 ms after the previous key's press. Shift stays held through the group, which is how `THe` happens naturally. Shift goes up 10–60 ms after the group's last release, and always at least 4 ms before the next press of an unshifted key.
- At equal timestamps, events are ordered: shift\_down, key down, key up, shift\_up.

**Special keys.** Backspace = 51, no unicode string. `\n` = Return (36), with the Shift flag in Shift+Enter mode. `\t` = Tab (48). Space = 49 with unicode " ".

**Player timing.** Use `time.perf_counter()` against an absolute schedule, never chained `sleep(gap)`, so drift doesn't add up. Sleep in slices of at most 15 ms, and check stop, pause and abort on every slice. If the player falls behind (for example after the machine sleeps), it catches up by sending late events right away. It never skips them.

## Safety, permissions and edge cases

The app must never leave the user's keyboard in a bad state. Every exit path, whether a stop, an error, a crash in the player thread or quitting the app, releases every key it has pressed, Shift included.

**Stop controls**

- S1. Esc: the player polls `CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, 53)` on every slice. The app never posts Esc, so any Esc press comes from the user. No global listener is used.
- S2. Mouse failsafe: the cursor in the top-left 3×3 px of the main display (`CGEventGetLocation(CGEventCreate(None))`) aborts the run.
- S3. Stop button, plus auto-pause on window focus (F8).
- S4. On stop, abort or pause: post key-up for every held key, then shift-up. On resume: if the plan is inside a Shift group, press Shift again before the next key. Skip any queued key-up for a key that was already released.
- S5. Wrap the player thread in try/finally so it always releases keys and reports any exception to the UI status line.

**Permissions (first run)**

- P1. At launch, call `AXIsProcessTrustedWithOptions({kAXTrustedCheckOptionPrompt: True})`. If not trusted, show a banner: "Allow Accessibility for Terminal (or the app that launched Python) in System Settings → Privacy & Security → Accessibility, then restart Human Typer." Include an **Open Settings** button that opens `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`.
- P2. Keep the Type button usable, but if a run starts while not trusted, show the banner again. Without Accessibility, macOS silently drops posted events.
- P3. If the Esc check never sees a press, the likely cause is Input Monitoring. The README explains how to grant it. Stop, the mouse corner and auto-pause still work without it.

**Edge cases**

| Case | Required behaviour |
| --- | --- |
| Empty or whitespace-only text | Type is disabled |
| Very long text (100k chars) | Planning finishes in under 2 s and the UI never freezes. Run planning on a worker thread if needed |
| Unicode: accents, em dashes, curly quotes, emoji, CJK | Typed through the unicode string. Never typo'd. Final text exact |
| Text starting or ending with spaces or new lines | Kept exactly |
| Tabs | Typed as Tab, unless strip indentation is on and the tab is leading |
| Editors that auto-close brackets or quotes, or autocorrect | Documented limitation. The README suggests turning those features off or using plain-text fields |
| Non-US keyboard layout | Text comes out right through the unicode string. Typo neighbours still use US QWERTY. Documented |
| User types on the keyboard during a run | No special handling. Documented: don't |
| Machine sleeps or the app loses focus mid-run | The player catches up; focus loss to another app doesn't pause |
| App quit during a run | Stop, release keys, save settings, exit |

## Testing, acceptance and delivery

The build is done when the automated tests pass, the realism checks hit their numbers, and the manual Mac checklist passes in TextEdit, Notes, a browser text area and Google Docs.

**Automated tests** (`tests/`, pytest, no macOS needed)

- T1. Correctness fuzz: 500 random seeds × a corpus (prose, code, a mixed-case paragraph, symbol-heavy text, unicode, a 20k-character essay, a single character, newlines only). Replaying the plan must equal the prepared text exactly.
- T2. Timeline sanity: events sorted by time; every key-down has exactly one key-up after it; the same physical key never goes down while already held; Shift down/up are balanced; no unshifted key goes down while Shift is held; nothing is held at the end.
- T3. Determinism: same text + profile + seed gives an identical plan.
- T4. Calibration: typing-only WPM lands within ±3% of target for 30, 60, 100 and 140 WPM on a 2,000-character sample.
- T5. Typo rate: realised typos per 100 words within ±25% of the setting over 20k characters. With typos at 0, the plan has no `error` or `backspace` strokes.
- T6. Player: with a recording backend and a fake clock, stop mid-Shift-group releases everything; pause/resume re-presses Shift; late events are sent, not dropped.
- T7. Performance: a 100k-character plan plus timeline builds in under 2 s.

**Realism checks** (`--dry-run --stats` prints these)

- Inter-key interval coefficient of variation between 0.3 and 0.7 at default settings.
- Common bigrams average at least 15% faster than same-finger pairs.
- Key overlap (rollover) on 5–25% of keystrokes at 80+ WPM with rollover on, and 0% with it off.
- At least 60% of typos are caught within 1 extra letter at noticing = 100. At noticing = 0, at least 30% are caught 2 or more letters late.

**Manual acceptance on a Mac**

- [ ] First launch shows the Accessibility prompt or banner. After granting it and restarting, typing works.
- [ ] A 300-word paragraph at Average typed into TextEdit matches the source exactly (check with a diff).
- [ ] Typos visibly happen and get fixed, including some caught a word late, and the rhythm looks uneven and human.
- [ ] Esc, the mouse corner and Stop each halt typing within 50 ms, with no stuck Shift (type in another app afterward to check).
- [ ] Clicking the Typer window mid-run pauses it, and nothing lands in its own text box.
- [ ] Shift+Enter mode puts line breaks in a Slack or Discord message box without sending.
- [ ] Unicode sample (café — “quotes” 😀) types correctly in Notes.

**Milestones** (Claude Code works through these in order, running tests at each step)

1. Keyboard model + planner (no typos) + calibration + dry-run CLI. T1, T3, T4 pass.
2. Mistake and correction model. T1 and T5 pass across all typo types.
3. Timeline with rollover and Shift grouping. T2 passes.
4. Player + recording and Terminal preview backends. T6 passes; `--preview` looks right.
5. Quartz backend + permission check. Manual test from the CLI on a Mac.
6. GUI, presets, estimate, countdown, focus guard, auto-pause, settings persistence.
7. README, `run.command` launcher, final pass on the manual checklist.

**File layout**

```
human-typer/
  human_typer.py            # entry point: GUI by default, --preview, --dry-run
  engine/
    __init__.py
    profile.py              # Profile dataclass, presets, load/save JSON
    keyboard_model.py       # QWERTY geometry, neighbours, fingers, bigrams, common words
    planner.py              # Stroke plan: timing, pauses, typos, calibration
    timeline.py             # Strokes -> Events (rollover, shift groups)
    player.py               # Plays events via a backend; pause/stop/abort
  backends/
    mac_quartz.py           # CGEvent output, Esc + mouse-corner abort, AX check
    terminal_preview.py     # ANSI animation in Terminal
    recording.py            # Test backend
  app/
    gui.py                  # tkinter UI
  tests/
    test_planner.py  test_timeline.py  test_player.py  test_calibration.py
  requirements.txt          # pyobjc-framework-Quartz, pyobjc-framework-ApplicationServices; pytest (dev)
  run.command               # double-click launcher: creates .venv, installs, runs
  README.md                 # setup, permissions, usage, limitations
```

**Open questions**

- Should there be a later option to leave a few typos uncorrected? It's out of v1 because exact output is the top requirement.
- Is it worth packaging a standalone .app with py2app in a later version, so permissions attach to "Human Typer" instead of Terminal?
