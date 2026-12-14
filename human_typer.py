#!/usr/bin/env python3
"""Human Typer for macOS: entry point (GUI by default, --preview, --dry-run)."""
from __future__ import annotations

import argparse
import random
import sys
from dataclasses import replace

from engine.planner import plan
from engine.profile import PRESETS, Profile, apply_preset, load_profile
from engine.stats import estimate_line, format_report


def _read(path: str) -> str:
    if path == "-":
        return sys.stdin.read()
    with open(path, "r", encoding="utf-8") as fh:
        return fh.read()


def _profile_from_args(a: argparse.Namespace) -> Profile:
    p = Profile()
    if a.preset:
        apply_preset(p, a.preset)
    for attr in ("wpm", "variation", "typos", "noticing", "thinking"):
        v = getattr(a, attr)
        if v is not None:
            setattr(p, attr, v)
            p.preset = "Custom"
    if a.newline_key:
        p.newline_key = a.newline_key
    if a.strip_indent:
        p.strip_indent = True
    if a.no_rollover:
        p.rollover = False
    if a.no_drift:
        p.drift = False
    if a.no_punct_pauses:
        p.punct_pauses = False
    return p.clamped()


def _type_cli(a: argparse.Namespace) -> int:
    import time
    from backends.mac_quartz import QuartzBackend, accessibility_trusted, is_macos
    from engine.player import Player
    from engine.timeline import build_timeline
    if not is_macos():
        print("--type only works on macOS (use --preview elsewhere).")
        return 2
    if not accessibility_trusted(prompt=True):
        print("Accessibility permission missing: allow your Terminal in System Settings -> "
              "Privacy & Security -> Accessibility, then re-run.")
        return 2
    profile = _profile_from_args(a)
    seed = a.seed if a.seed is not None else random.randrange(1 << 31)
    p = plan(_read(a.type), profile, seed)
    print(estimate_line(p))
    for n in range(a.delay, 0, -1):
        print(f"Click into the target window... typing in {n}", end="\r", flush=True)
        time.sleep(1)
    print(" " * 60, end="\r")
    player = Player(build_timeline(p, profile), QuartzBackend())
    status = player.run()
    print(f"[{status}]  (Esc / mouse in top-left corner = emergency stop)")
    return 0 if status == "done" else 1


def build_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(description="Human Typer: types text with human rhythm and typos.")
    ap.add_argument("--dry-run", metavar="FILE", help="print plan stats for FILE ('-' = stdin)")
    ap.add_argument("--preview", metavar="FILE", help="animate typing in Terminal (no OS events)")
    ap.add_argument("--type", metavar="FILE", help="REAL typing from the CLI (macOS): counts down, then types into the focused app")
    ap.add_argument("--delay", type=int, default=5, help="--type countdown seconds")
    ap.add_argument("--stats", action="store_true", help="with --dry-run: also print realism checks")
    ap.add_argument("--preset", choices=list(PRESETS))
    ap.add_argument("--wpm", type=float)
    ap.add_argument("--variation", type=float)
    ap.add_argument("--typos", type=float, help="typos per 100 words")
    ap.add_argument("--noticing", type=float)
    ap.add_argument("--thinking", type=float)
    ap.add_argument("--newline-key", choices=["Enter", "Shift+Enter"])
    ap.add_argument("--strip-indent", action="store_true")
    ap.add_argument("--no-rollover", action="store_true")
    ap.add_argument("--no-drift", action="store_true")
    ap.add_argument("--no-punct-pauses", action="store_true")
    ap.add_argument("--seed", type=int)
    ap.add_argument("--speed", type=float, default=1.0, help="--preview playback speed multiplier")
    return ap


def main(argv: list[str] | None = None) -> int:
    a = build_parser().parse_args(argv)
    if a.type:
        return _type_cli(a)
    if a.dry_run or a.preview:
        profile = _profile_from_args(a)
        text = _read(a.dry_run or a.preview)
        seed = a.seed if a.seed is not None else random.randrange(1 << 31)
        p = plan(text, profile, seed)
        if a.dry_run:
            print(format_report(p, profile, text, seed, a.stats))
            return 0
        from backends.terminal_preview import run_preview
        print(estimate_line(p), "\n")
        return run_preview(p, profile, a.speed)
    from app.gui import run_gui
    return run_gui()


if __name__ == "__main__":
    sys.exit(main())
