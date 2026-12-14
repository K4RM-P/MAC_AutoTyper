"""Test backend: records every posted event and simulates the target text."""
from __future__ import annotations

from engine.keyboard_model import BACKSPACE


class RecordingBackend:
    def __init__(self, clock=None, abort_after: int | None = None):
        self.log: list[tuple] = []     # (time, kind, idx, shift_flag)
        self.text: list[str] = []
        self.held: set[int] = set()
        self.shift = False
        self.clock = clock or (lambda: 0.0)
        self.abort_after = abort_after  # abort once this many key-downs were posted
        self.downs = 0
        self.abort_value: str | None = None

    def key_down(self, ev, shift):
        self.log.append((self.clock(), "down", ev.idx, shift))
        self.held.add(ev.idx)
        self.downs += 1
        if ev.key == BACKSPACE:
            if self.text:
                self.text.pop()
        else:
            self.text.append(ev.key)

    def key_up(self, ev, shift):
        self.log.append((self.clock(), "up", ev.idx, shift))
        self.held.discard(ev.idx)

    def shift_down(self):
        self.log.append((self.clock(), "shift_down", -1, True))
        self.shift = True

    def shift_up(self):
        self.log.append((self.clock(), "shift_up", -1, False))
        self.shift = False

    def abort_reason(self):
        if self.abort_value:
            return self.abort_value
        if self.abort_after is not None and self.downs >= self.abort_after:
            return "test abort"
        return None

    @property
    def output(self) -> str:
        return "".join(self.text)
