# Human Typer for macOS

Paste text, click **Type**, click into any app, and Human Typer types it with real OS keystrokes at a human pace,
making and fixing realistic typos. When it finishes the target contains your text exactly.

## Setup

```bash
./run.command          # or double-click it in Finder
```

It creates `.venv`, installs `pyobjc-framework-Quartz` and `pyobjc-framework-ApplicationServices`, and launches the GUI.
Needs Python 3.10+ with tkinter: the python.org installer includes it; with Homebrew run `brew install python-tk`.

The first time you run it from Finder, macOS may block it: right-click → Open, or `chmod +x run.command`.

### Permissions (important)

1. **Accessibility** (required): System Settings → Privacy & Security → Accessibility → enable **Terminal** (or whichever
   app launched Python). **Restart Human Typer afterwards.** The window shows a banner with an *Open Settings* button
   until it's granted. Without it macOS silently drops the keystrokes.
2. **Input Monitoring** (for the Esc emergency stop): System Settings → Privacy & Security → Input Monitoring → enable
   the same app. If Esc doesn't stop typing, this is the cause. Stop, the mouse-corner failsafe and auto-pause work without it.

## Usage

1. Paste text (or *Paste from clipboard*), pick a preset or tune the sliders. The estimate line updates live.
2. Click **Type**. During the countdown, click into the target window. Typing starts 0.6 s after Human Typer loses focus.
3. **Pause/Resume**, **Stop**, **Esc**, or the **mouse in the top-left corner** halt typing immediately. All keys, Shift included, are released.
4. Clicking back into the Human Typer window pauses typing automatically; it resumes 0.6 s after you leave.

Options: **New line key** (Enter or Shift+Enter, use Shift+Enter in Slack/Discord/ChatGPT so Enter doesn't send);
**Strip leading indentation** (for editors that auto-indent); **Key rollover**, **Speed drift**, **Punctuation pauses**.
Settings persist in `~/.human_typer.json`.

### CLI

```bash
python human_typer.py --dry-run samples/prose.txt --stats        # plan stats + realism checks
python human_typer.py --preview samples/prose.txt --speed 5      # Terminal animation, no keystrokes posted
python human_typer.py --type samples/prose.txt --delay 5         # REAL typing from the CLI (macOS)
```
Extra flags: `--preset --wpm --variation --typos --noticing --thinking --newline-key --strip-indent --no-rollover --seed`.

## Tests

```bash
pip install -r requirements-dev.txt && pytest
```
The engine is pure Python; tests run on any OS.

## Limitations

- **Auto-closing brackets/quotes and autocorrect** in some editors will alter the output. Turn them off or type into a plain-text field.
- **Non-US keyboard layouts:** text comes out right (unicode string is sent), but typo neighbours assume US QWERTY.
- **Don't type on the keyboard (or move the mouse to the corner) during a run.**
- Some apps (remote desktops, games, secure password fields) ignore synthetic events.
- Typos are always corrected; v1 never leaves mistakes in.
