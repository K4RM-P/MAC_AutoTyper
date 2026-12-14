"""Animate the plan in Terminal with real timing. Posts no OS events."""
from __future__ import annotations

import sys

from engine.keyboard_model import BACKSPACE
from engine.player import Player
from engine.timeline import build_timeline

RED, DIM, RESET = "\033[31m", "\033[2m", "\033[0m"


class TerminalBackend:
    """Prints typed characters; typos show red and are visibly backspaced."""

    def __init__(self, out=sys.stdout, color: bool | None = None):
        self.out = out
        self.color = out.isatty() if color is None else color
        self.line: list[bool] = []  # per char on the current line: was it a wrong key

    def _w(self, s: str) -> None:
        self.out.write(s)
        self.out.flush()

    def key_down(self, ev, shift):
        if ev.key == BACKSPACE:
            if self.line:
                self.line.pop()
                self._w("\b \b")
            return
        if ev.key == "\n":
            self.line.clear()
            self._w("\n")
            return
        bad = ev.tag == "error"
        self.line.append(bad)
        self._w(f"{RED}{ev.key}{RESET}" if (bad and self.color) else ev.key)

    def key_up(self, ev, shift): pass
    def shift_down(self): pass
    def shift_up(self): pass
    def abort_reason(self): return None


def run_preview(plan, profile, speed: float = 1.0) -> int:
    player = Player(build_timeline(plan, profile), TerminalBackend(), time_scale=speed)
    try:
        status = player.run()
    except KeyboardInterrupt:
        player.stop()
        status = "stopped"
    print(f"\n\n[{status}]")
    return 0 if status == "done" else 1
