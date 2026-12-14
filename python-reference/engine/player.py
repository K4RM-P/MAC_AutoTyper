"""Plays an Event list through a backend with pause / resume / stop / abort.

Backend protocol (duck-typed):
    key_down(ev, shift: bool) / key_up(ev, shift: bool)
    shift_down() / shift_up()
    abort_reason() -> str | None      # Esc / mouse corner etc.
"""
from __future__ import annotations

import threading
import time
from typing import Callable

from .timeline import Event

SLICE = 0.015  # max sleep slice (s); stop/pause/abort are checked every slice


class Player:
    def __init__(self, events: list[Event], backend, *, clock: Callable[[], float] = time.perf_counter,
                 sleep: Callable[[float], None] = time.sleep, on_progress: Callable | None = None,
                 time_scale: float = 1.0):
        self.events, self.backend = events, backend
        self.clock, self.sleep = clock, sleep
        self.on_progress = on_progress
        self.time_scale = max(time_scale, 1e-6)
        self.total = sum(1 for e in events if e.kind == "down")
        self._stop = threading.Event()
        self._pause = threading.Event()
        self.auto_paused = False
        self.status = "idle"
        self.error: BaseException | None = None
        self.done = 0
        self.t_now = 0.0  # timeline position of the last event sent
        self._held: dict[int, Event] = {}
        self._want_shift = False   # plan says Shift should be down
        self._phys_shift = False   # Shift is physically down

    # ---- controls (thread-safe) ----
    def stop(self) -> None:
        self._stop.set()

    def pause(self, auto: bool = False) -> None:
        if not self._pause.is_set():
            self.auto_paused = auto
        elif not auto:
            self.auto_paused = False  # user takes over an automatic pause
        self._pause.set()

    def resume(self) -> None:
        self.auto_paused = False
        self._pause.clear()

    @property
    def paused(self) -> bool:
        return self._pause.is_set()

    # ---- run ----
    def run(self) -> str:
        self.status = "running"
        try:
            self.status = self._run()
        except BaseException as e:  # report to UI, never propagate out of the thread
            self.error = e
            self.status = f"error: {e}"
        finally:
            self._release_all()
        return self.status

    def _run(self) -> str:
        start = self.clock()
        offset = 0.0
        for ev in self.events:
            target = start + offset + ev.t / self.time_scale
            while True:
                if self._stop.is_set():
                    return "stopped"
                reason = self.backend.abort_reason()
                if reason:
                    return f"aborted: {reason}"
                if self._pause.is_set():
                    t0 = self.clock()
                    self._release_all()
                    while self._pause.is_set():
                        if self._stop.is_set():
                            return "stopped"
                        reason = self.backend.abort_reason()
                        if reason:
                            return f"aborted: {reason}"
                        self.sleep(SLICE)
                    offset += self.clock() - t0
                    target += self.clock() - t0
                    if self._want_shift and not self._phys_shift:
                        self.backend.shift_down()
                        self._phys_shift = True
                    continue
                now = self.clock()
                if now >= target:
                    break  # late events are sent immediately, never skipped
                self.sleep(min(SLICE, target - now))
            self._dispatch(ev)
        return "done"

    def _dispatch(self, ev: Event) -> None:
        b = self.backend
        self.t_now = ev.t
        if ev.kind == "shift_down":
            self._want_shift = True
            if not self._phys_shift:
                b.shift_down()
                self._phys_shift = True
        elif ev.kind == "down":
            self._held[ev.idx] = ev
            b.key_down(ev, self._phys_shift)
            self.done += 1
            if self.on_progress:
                self.on_progress(self.done, self.total, ev.t)
        elif ev.kind == "up":
            if ev.idx in self._held:  # skip key-ups for keys already released
                del self._held[ev.idx]
                b.key_up(ev, self._phys_shift)
        elif ev.kind == "shift_up":
            self._want_shift = False
            if self._phys_shift:
                b.shift_up()
                self._phys_shift = False

    def _release_all(self) -> None:
        """Key-up for every held key, then Shift-up. Never raises."""
        for idx in sorted(self._held, reverse=True):
            ev = self._held.pop(idx)
            try:
                self.backend.key_up(ev, self._phys_shift)
            except Exception:
                pass
        if self._phys_shift:
            try:
                self.backend.shift_up()
            except Exception:
                pass
            self._phys_shift = False
