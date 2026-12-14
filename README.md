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
2. **Input Monitoring (for Esc).** System Settings → Privacy & Security → Input Monitoring → add Human Typer. Without it, Esc may not stop a run. The pointer corner, ⌘. and Stop always work.

## Using it

- Paste text (⌘V) or drop a .txt, .md or .rtf file on the window.
- Choose a preset or adjust the sliders in the inspector (⌥⌘I). The estimate updates live.
- Press Type (⌘↩), then click into the target app during the countdown. Typing starts 0.6 s after Human Typer loses focus.
- Use New Line Key → Shift-Return (Advanced) for chat apps that send on Return. Turn on Remove leading indentation for editors that auto-indent.
- Pause (⇧⌘P) and Stop (⌘.) are in the Typing menu, the toolbar, the floating capsule and the menu bar item. Clicking back into the Human Typer window pauses automatically and resumes 0.6 s after you leave.

**Emergency stop:** Esc, the pointer in the top-left corner of the screen, ⌘., or Stop. Every exit path releases every held key, Shift included.

## Limitations

- Editors that auto-close brackets or quotes, or autocorrect, will alter the output. Use plain-text fields.
- Non-US keyboard layouts: the text is still correct, but typo neighbours assume QWERTY.
- Don't touch the keyboard during a run.
- Some apps (remote desktops, secure password fields) ignore synthetic keystrokes.

## Layout

```
Package.swift                 SwiftPM package (no Xcode project needed)
Sources/HumanTyperEngine/     pure logic: profile, keyboard model, planner, timeline, player, stats
Sources/HumanTyper/           SwiftUI app, Quartz keyboard backend, session state
Tests/HumanTyperEngineTests/  Swift Testing ports of T1-T7
scripts/                      build_app.sh, test.sh, shot.sh and windowid.swift (design-review screenshots)
python-reference/             the original implementation, untouched
```
