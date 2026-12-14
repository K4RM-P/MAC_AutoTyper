"""Strokes -> sorted key/shift Events (rollover, shift grouping). Pure Python."""
from __future__ import annotations

import random
from dataclasses import dataclass

from .keyboard_model import KC_SHIFT, key_spec
from .planner import Plan, Stroke
from .profile import Profile

# ---- timing constants (PRD "Rollover and release rules" / "Shift timing") ----
MIN_HOLD = 0.012           # key held at least 12 ms
RELEASE_BEFORE_REPRESS = 0.008  # same physical key released >= 8 ms before it is pressed again
NO_ROLLOVER_GAP = 0.006    # rollover off: release <= next press - 6 ms
SHIFT_LEAD = (0.030, 0.090)   # shift down this long before the group's first press
SHIFT_AFTER_PREV_PRESS = 0.004  # ...but >= 4 ms after the previous key's press
SHIFT_LAG = (0.010, 0.060)    # shift up this long after the group's last release
SHIFT_BEFORE_UNSHIFTED = 0.004  # shift up >= 4 ms before the next unshifted press
GROUP_RELEASE_MARGIN = 0.008  # last shifted key released this long before next unshifted press
START_LEAD = 0.09          # offset so the first shift-down is at t >= 0

KINDS = ("shift_down", "down", "up", "shift_up")
_RANK = {"shift_down": 0, "down": 1, "up": 2, "shift_up": 3}


@dataclass(slots=True)
class Event:
    t: float
    kind: str      # shift_down | down | up | shift_up
    idx: int       # stroke index (-1 for shift events)
    key: str       # char / BACKSPACE ('' for shift)
    code: int
    uni: str | None
    tag: str


def build_timeline(plan: Plan, profile: Profile) -> list[Event]:
    return build_events(plan.strokes, profile, plan.rng_state)


def build_events(strokes: list[Stroke], profile: Profile, rng_state: object = None) -> list[Event]:
    rng = random.Random(0)
    if rng_state is not None:
        rng.setstate(rng_state)  # continue the plan's single random stream
    n = len(strokes)
    if n == 0:
        return []
    nl = profile.newline_shift
    specs = [key_spec(s.key, nl) for s in strokes]
    press = [0.0] * n
    t = START_LEAD
    for i, s in enumerate(strokes):
        t += s.flight
        press[i] = t
    # next press of the same physical key
    next_same = [None] * n
    seen: dict[object, int] = {}
    for i in range(n - 1, -1, -1):
        next_same[i] = press[seen[specs[i].phys]] if specs[i].phys in seen else None
        seen[specs[i].phys] = i
    release = [press[i] + strokes[i].dwell for i in range(n)]
    for i in range(n):
        r = release[i]
        if not profile.rollover and i + 1 < n:
            r = min(r, press[i + 1] - NO_ROLLOVER_GAP)
        ns = next_same[i]
        if ns is not None:
            r = min(r, ns - RELEASE_BEFORE_REPRESS)
        release[i] = max(r, press[i] + MIN_HOLD)

    events: list[Event] = []
    # shift groups
    i = 0
    while i < n:
        if not specs[i].shift:
            i += 1
            continue
        j = i
        while j + 1 < n and specs[j + 1].shift:
            j += 1
        nxt = press[j + 1] if j + 1 < n else None
        if nxt is not None:  # keep every shifted key up before the next unshifted press
            for q in range(i, j + 1):
                release[q] = max(min(release[q], nxt - GROUP_RELEASE_MARGIN), press[q] + MIN_HOLD)
        last_rel = max(release[i:j + 1])
        sd = press[i] - rng.uniform(*SHIFT_LEAD)
        if i > 0:
            sd = max(sd, press[i - 1] + SHIFT_AFTER_PREV_PRESS)
        su = last_rel + rng.uniform(*SHIFT_LAG)
        if nxt is not None:
            su = min(su, nxt - SHIFT_BEFORE_UNSHIFTED)
        events.append(Event(sd, "shift_down", -1, "", KC_SHIFT, None, "shift"))
        events.append(Event(su, "shift_up", -1, "", KC_SHIFT, None, "shift"))
        i = j + 1

    for i, s in enumerate(strokes):
        sp = specs[i]
        events.append(Event(press[i], "down", i, s.key, sp.code, sp.uni, s.tag))
        events.append(Event(release[i], "up", i, s.key, sp.code, sp.uni, s.tag))
    events.sort(key=lambda e: (e.t, _RANK[e.kind], e.idx))
    return events


def overlap_fraction(events: list[Event]) -> float:
    """Fraction of key presses that happen while another key is still down."""
    held = 0
    over = downs = 0
    for e in events:
        if e.kind == "down":
            downs += 1
            if held:
                over += 1
            held += 1
        elif e.kind == "up":
            held -= 1
    return over / downs if downs else 0.0
