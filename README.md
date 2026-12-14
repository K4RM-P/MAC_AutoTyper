# Human Typer

A native macOS 26 (Tahoe) app, written in SwiftUI with Liquid Glass. Paste text, press Type, click into any other app, and Human Typer types it there with real keystrokes at a human pace, making and fixing realistic typos. The final text is exactly what you pasted.

The behaviour spec is [PRD.md](PRD.md). The original Python/tkinter prototype lives untouched in [python-reference/](python-reference/) as the behavioural reference.

## Build and install

Requires macOS 26 or later and the Swift 6.2+ toolchain (Xcode or just the Command Line Tools).

```bash
scripts/build_app.sh --install     # builds, signs, copies to /Applications/Human Typer.app
scripts/test.sh                    # engine tests (Swift Testing)
.build/debug/HumanTyper --stats    # plan statistics and realism checks, no UI, no keystrokes
```

### Signing and permissions

macOS ties the Accessibility permission to the app's code identity. An ad-hoc signature changes on every build, so the grant would be lost each time. `build_app.sh` signs with, in order: an Apple Development certificate, a self-signed "Human Typer Local Signing" certificate in your login keychain, or ad-hoc as a last resort. To create the local certificate, make a code-signing certificate with that common name and import it into the login keychain.

If macOS keeps asking after a rebuild: `tccutil reset Accessibility com.local.humantyper`, then allow the app again.

## First launch

1. **Accessibility (required).** System Settings → Privacy & Security → Accessibility → add Human Typer. The permission sheet closes by itself once access is granted.
2. **Input Monitoring (only if the Esc shortcuts don't respond).** System Settings → Privacy & Security → Input Monitoring → add Human Typer. Without the shortcuts, Esc stops a run at once instead; the pointer corner, ⌘. and Stop always work.

## Using it

- Paste text (⌘V) or drop a .txt, .md or .rtf file on the window.
- Choose a preset or adjust the sliders in the inspector (⌥⌘I). The estimate updates live.
- Press Type (⌘↩), then click into the target app during the countdown. Typing starts 0.6 s after Human Typer loses focus.
- Use New Line Key → Shift-Return (Advanced) for chat apps that send on Return. Turn on Remove leading indentation for editors that auto-indent.
- Pause (⇧⌘P) and Stop (⌘.) are in the Typing menu, the toolbar, the floating capsule and the menu bar item. Clicking back into the Human Typer window pauses automatically and resumes 0.6 s after you leave.

**Keys, from any app:** ⌘Esc starts a run, or resumes a paused one. Esc pauses a run, or cancels the countdown. The key is swallowed only when it acts, so Esc works normally in other apps the rest of the time (and during a pause). Turn this off in Settings → Esc Shortcuts if you need Esc elsewhere while it types.

**Stopping:** the Stop button, ⌘., or the pointer in the top-left corner of the screen, all immediate. Every exit path releases every held key, Shift included.

## Formatted text

Paste formatted text (from Docs, Word, Pages, Notes, a web page) and the editor keeps it: **bold**, numbered lists and bullet lists, shown as pasted. Human Typer then types it with formatting:

- **Bold** is ⌘B pressed at the start and the end of each bold run, with its own short hesitation and Command-key timing.
- **Lists** type the marker a person would type (`1. `, `- `). By default the app is trusted to continue the list on Return and to end it on a second Return, as Docs, Word, Notes and Slack do. For plain-text fields use Settings → Formatting → Type Every Marker.
- Settings → Formatting also turns bold off. Italic, underline, nested lists and text sizes are not typed yet.

Formatting never changes how the text is typed. The shortcut and marker strokes are extra; the timing, typos and pauses of the characters are exactly the same, and a test pins plain text to the exact strokes the original engine produced. A typo is never made across a formatting boundary, so a correction can't scramble the bold state.

**Bold and background typing.** Apps only accept menu shortcuts like ⌘B while they are in front, so with Keep Typing in the Target App the text keeps flowing in the background but typing waits at each bold run until the target app is in front, then carries on. The capsule and menu bar say so. Lists and plain text are unaffected.

## Command line (no UI)

```bash
HumanTyper --stats [file]                    plan statistics and realism checks
HumanTyper --parse-rich file.html|rtf        how a pasted document is understood (bold runs, list items)
HumanTyper --type-into "App" file [--every-marker] [--no-bold]
                                             types a file (.html/.rtf keep formatting) into one running app
```

`--type-into` posts real keystrokes, but only to the named app.

## Limitations

- Editors that auto-close brackets or quotes, or autocorrect, will alter the output. Use plain-text fields.
- Non-US keyboard layouts: the text is still correct, but typo neighbours assume QWERTY.
- Don't touch the keyboard during a run.
- Some apps (remote desktops, secure password fields) ignore synthetic keystrokes.
- Browser and Electron apps (Docs, Slack, Notion) handle shortcuts and list auto-format themselves; bold and lists are verified in TextEdit only.

## Layout

```
Package.swift                 SwiftPM package (no Xcode project needed)
Sources/HumanTyperEngine/     pure logic: profile, keyboard model, planner, timeline, player, stats
Sources/HumanTyper/           SwiftUI app, Quartz keyboard backend, session state
Tests/HumanTyperEngineTests/  Swift Testing ports of T1-T7
scripts/                      build_app.sh, test.sh, shot.sh and windowid.swift (design-review screenshots)
python-reference/             the original implementation, untouched
```
