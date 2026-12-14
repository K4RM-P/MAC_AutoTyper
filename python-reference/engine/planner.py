"""Text + Profile + seed  ->  full keystroke plan (pure Python, no OS imports).

All randomness comes from one ``random.Random(seed)``. Decisions (typos, pauses,
word effects) never depend on the speed scale, so speed calibration can rescale
timing analytically and give exactly what re-planning with the same seed would.
"""
from __future__ import annotations

import math
import random
import re
from dataclasses import dataclass, field

from .keyboard_model import (
    BACKSPACE, BIGRAMS, COMMON_WORDS, LETTER_NEIGHBOURS, finger_of, needs_shift,
)
from .profile import Profile

# ---- tunables not fixed by the PRD (named constants, see DECISIONS.md) ------
MIN_FLIGHT = 0.03            # PRD: max(0.03, ...)
CALIBRATION_TOLERANCE = 0.01  # PRD: within 1%
CALIBRATION_MAX_ITERS = 8    # PRD says 4; analytic rescale is cheap, extra passes cost nothing
LETTERS_PER_WORD = 4.7
WRONG_KEY_SPEED = 0.95
FIX_SPEED = 1.08
TYPO_WEIGHTS = {"sub": 45, "swap": 15, "ins": 12, "omit": 11, "dbl": 8, "shift": 30}
SEQ_END = " \n\t"  # keys that never absorb a pending pause

TAGS = ("type", "error", "backspace", "fix", "pause")


@dataclass(slots=True)
class Stroke:
    key: str          # a single character, or BACKSPACE
    flight: float     # seconds since previous key press (includes pause)
    dwell: float      # seconds key is held
    tag: str          # type | error | backspace | fix | pause
    pause: float = 0.0  # portion of flight that is a pause (thinking/punctuation)


@dataclass(slots=True)
class Typo:
    kind: str
    k: int      # correct letters typed before noticing
    pos: int    # index in prepared text


@dataclass
class Plan:
    text: str
    strokes: list[Stroke]
    typos: list[Typo]
    seed: int
    scale: float
    rng_state: object = field(repr=False, default=None)

    @property
    def total_time(self) -> float:
        return sum(s.flight for s in self.strokes)

    @property
    def pause_time(self) -> float:
        return sum(s.pause for s in self.strokes)

    @property
    def typing_time(self) -> float:
        return self.total_time - self.pause_time

    def typing_wpm(self) -> float:
        t = self.typing_time
        return (len(self.text) / 5) / (t / 60) if t > 0 else 0.0

    def effective_wpm(self) -> float:
        t = self.total_time
        return (len(self.text) / 5) / (t / 60) if t > 0 else 0.0


def prepare_text(text: str, profile: Profile) -> str:
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    if profile.strip_indent:
        text = re.sub(r"(?m)^[ \t]+", "", text)
    return text


def replay(strokes: list[Stroke]) -> str:
    out: list[str] = []
    for s in strokes:
        if s.key == BACKSPACE:
            if not out:
                raise AssertionError("Backspace on empty output")
            out.pop()
        else:
            out.append(s.key)
    return "".join(out)


def _isword(c: str) -> bool:
    return c.isalnum() or c == "'"


def _clamp(x: float, lo: float, hi: float) -> float:
    return lo if x < lo else hi if x > hi else x


class _Builder:
    def __init__(self, text: str, p: Profile, seed: int):
        self.text, self.p = text, p
        self.rng = random.Random(seed)
        self.base = 60.0 / (p.wpm * 5)
        self.sigma = 0.10 + 0.40 * (p.variation / 100)
        self.think = p.thinking / 100
        self.notice = p.noticing / 100
        self.pscale = (60.0 / p.wpm) ** 0.3
        self.typo_p = (p.typos / 100) / LETTERS_PER_WORD
        self.dwell_med = _clamp(0.075 + 0.0007 * (80 - p.wpm), 0.045, 0.13)
        self.bs_med = 0.085 * (60.0 / p.wpm) ** 0.25
        self.nl_shift = p.newline_shift
        # outputs (parallel arrays, finalised after calibration)
        self.keys: list[str] = []
        self.raw: list[float] = []     # scalable part of flight (multiplied by scale)
        self.fixed: list[float] = []   # unscalable additive part (corrections)
        self.pauses: list[float] = []
        self.dwells: list[float] = []
        self.tags: list[str] = []
        self.typos: list[Typo] = []
        # state
        self.prev: str | None = None
        self.drift = 1.0
        self.word_mult = 1.0
        self.pending = 0.0
        self._pair_cache: dict[tuple[str | None, str], float] = {}

    # -- multipliers --------------------------------------------------------
    def _pair_mult(self, prev: str | None, ch: str) -> float:
        key = (prev, ch)
        m = self._pair_cache.get(key)
        if m is not None:
            return m
        m = 1.0
        if ch in "\n\t":
            m *= 1.30
        elif ch == " ":
            m *= 0.90
        elif not ch.isascii():
            m *= 2.00
        elif ch.isdigit():
            m *= 1.60
        elif ch.isalpha():
            pass
        elif ch in ".,'":
            m *= 1.25
        else:
            m *= 1.75
        if prev is not None and prev != BACKSPACE:
            if prev.isalpha() and ch.isalpha() and (prev + ch).lower() in BIGRAMS:
                m *= 0.75
            fa, fb = finger_of(prev), finger_of(ch)
            if fa and fb:
                if prev.lower() == ch.lower():
                    m *= 0.92
                elif fa[0] == fb[0]:
                    m *= 1.30 if fa[1] == fb[1] else 1.05
                else:
                    m *= 0.88
        ns = needs_shift(ch, self.nl_shift)
        if ns and not (prev is not None and needs_shift(prev, self.nl_shift)):
            m *= 1.25
        self._pair_cache[key] = m
        return m

    # -- emit ---------------------------------------------------------------
    def emit(self, ch: str, tag: str, *, speed: float = 1.0, fix: bool = False,
             first: bool = False, extra_fixed: float = 0.0) -> None:
        rng = self.rng
        m = self._pair_mult(self.prev, ch)
        if first:
            m *= 1.15
        if fix:
            m *= 1.08
        wm = self.word_mult if _isword(ch) else 1.0
        eps = math.exp(rng.gauss(-self.sigma * self.sigma / 2, self.sigma))
        raw = self.base * self.drift * wm * m * eps * speed
        pause = 0.0
        if self.pending and ch not in SEQ_END:
            pause, self.pending = self.pending, 0.0
        med = self.dwell_med * (1.10 if ch == " " else 1.0)
        dwell = _clamp(med * math.exp(rng.gauss(0, 0.22)), 0.03, 0.25)
        self._push(ch, raw, extra_fixed, pause, dwell, "pause" if (pause and tag == "type") else tag)
        self.prev = ch

    def backspace(self, n: int, extra_fixed: float) -> None:
        rng = self.rng
        gap = self.bs_med * math.exp(rng.gauss(0, 0.18)) * max(0.8, 1 - 0.04 * n)
        gap = max(MIN_FLIGHT, gap)
        dwell = _clamp(self.dwell_med * 0.85 * math.exp(rng.gauss(0, 0.22)), 0.03, 0.25)
        self._push(BACKSPACE, 0.0, gap + extra_fixed, 0.0, dwell, "backspace")
        self.prev = BACKSPACE

    def _push(self, key, raw, fixed, pause, dwell, tag):
        self.keys.append(key); self.raw.append(raw); self.fixed.append(fixed)
        self.pauses.append(pause); self.dwells.append(dwell); self.tags.append(tag)

    # -- helpers ------------------------------------------------------------
    def _word_start(self, i: int) -> bool:
        t = self.text
        return _isword(t[i]) and (i == 0 or not _isword(t[i - 1]))

    def _on_word_start(self, i: int, seen_word: bool) -> None:
        t, rng, p = self.text, self.rng, self.p
        j = i
        while j < len(t) and _isword(t[j]):
            j += 1
        word = t[i:j]
        letters = sum(c.isalpha() for c in word)
        if p.drift:
            self.drift = _clamp(
                self.drift + rng.gauss(0, 0.035) + 0.08 * (1 - self.drift), 0.80, 1.25)
        common = word.lower() in COMMON_WORDS
        self.word_mult = 0.82 if common else (1.12 if letters >= 9 else 1.0)
        if seen_word:
            chance = 0.05 * self.think
            if letters >= 8:
                chance *= 1.8
            if common:
                chance *= 0.3
            if rng.random() < chance:
                d = _clamp(0.9 * math.exp(rng.gauss(0, 0.55)), 0.4, 5.0)
                self.pending += d * self.pscale

    def _punct_pause(self, i: int, ch: str) -> None:
        if not self.p.punct_pauses:
            return
        rng, ps = self.rng, self.pscale
        if ch in ",;:":
            self.pending += rng.uniform(0.08, 0.30) * ps
        elif ch in ".!?":
            d = rng.uniform(0.20, 0.75)
            if rng.random() < 0.15:
                d = rng.uniform(0.8, 1.8)
            self.pending += d * ps
        elif ch == "\n":
            d = rng.uniform(0.5, 1.6)
            if i > 0 and self.text[i - 1] == "\n":
                d += rng.uniform(0.5, 1.5)
            self.pending += d * ps

    # -- typos --------------------------------------------------------------
    def _choose_typo(self, i: int):
        t, rng = self.text, self.rng
        ch = t[i]
        nxt = t[i + 1] if i + 1 < len(t) else ""
        cands: list[str] = []
        if LETTER_NEIGHBOURS.get(ch.lower()):
            cands += ["sub", "ins"]
        if nxt and ch.islower() and nxt.islower() and nxt.isascii() and ch != nxt:
            cands.append("swap")
        if nxt and nxt.isalpha():
            cands.append("omit")
        if nxt.lower() != ch.lower():
            cands.append("dbl")
        if nxt and ch.isupper() and nxt.islower() and nxt.isascii():
            cands.append("shift")
        if not cands:
            return None
        total = sum(TYPO_WEIGHTS[c] for c in cands)
        r = rng.random() * total
        kind = cands[-1]
        for c in cands:
            r -= TYPO_WEIGHTS[c]
            if r < 0:
                kind = c
                break
        up = ch.isupper()

        def neigh() -> str:
            g = rng.choice(LETTER_NEIGHBOURS[ch.lower()])
            return g.upper() if up else g

        if kind == "sub":
            return kind, [neigh()], 1
        if kind == "swap":
            return kind, [nxt, ch], 2
        if kind == "ins":
            g = neigh()
            return kind, ([g, ch] if rng.random() < 0.5 else [ch, g]), 1
        if kind == "omit":
            return kind, [], 1
        if kind == "dbl":
            return kind, [ch, ch], 1
        return kind, [ch, nxt.upper()], 2  # shift held too long

    def _sample_k(self, kmax: int) -> int:
        s, rng = self.notice, self.rng
        w = [0.15 + 0.6 * s, 0.30, 0.05 + 0.2 * (1 - s), 0.02 + 0.25 * (1 - s)]
        r = rng.random() * sum(w)
        if r < w[0]:
            k = 0
        elif r < w[0] + w[1]:
            k = 1
        elif r < w[0] + w[1] + w[2]:
            k = 2
        else:
            k = rng.randint(3, 5)
        return min(k, kmax)

    def do_typo(self, i: int, first: bool) -> int | None:
        """Plan a typo + correction at i. Returns number of text chars consumed."""
        t, rng = self.text, self.rng
        choice = self._choose_typo(i)
        if choice is None:
            return None
        kind, wrong, n = choice
        j = i + n
        kmax = 0
        while j + kmax < len(t):
            c = t[j + kmax]
            if _isword(c):
                kmax += 1
            elif c == " ":
                kmax += 1
                break
            else:
                break
        k = self._sample_k(kmax)
        if kind == "omit":
            k = max(k, 1)
        # 1-2. wrong keys, then k correct lookahead keys
        for idx, w in enumerate(wrong):
            self.emit(w, "error", speed=WRONG_KEY_SPEED, first=first and idx == 0)
        for q in range(k):
            self.emit(t[j + q], "type", first=self._word_start(j + q))
        # 3. reaction pause
        react = (rng.uniform(0.15, 0.45) + 0.06 * k) * self.pscale
        if rng.random() < 0.10:
            react += rng.uniform(0.3, 0.9)
        # 4. backspaces
        nb = len(wrong) + k
        for b in range(nb):
            self.backspace(b, react if b == 0 else 0.0)
        # 5. short pause then careful retype
        short = rng.uniform(0.08, 0.25)
        for q, c in enumerate(t[i:j + k]):
            self.emit(c, "fix", fix=True, first=self._word_start(i + q),
                      extra_fixed=short if q == 0 else 0.0)
        self.typos.append(Typo(kind, k, i))
        return n + k

    # -- main ---------------------------------------------------------------
    def run(self) -> None:
        t, n = self.text, len(self.text)
        think, rng = self.think, self.rng
        i = 0
        seen_word = False
        while i < n:
            ch = t[i]
            first = False
            if _isword(ch):
                if self._word_start(i):
                    first = True
                    self._on_word_start(i, seen_word)
                    seen_word = True
                elif ch.isalpha() and rng.random() < 0.006 * (0.5 + think):
                    self.pending += rng.uniform(0.12, 0.40) * self.pscale
            else:
                self.word_mult = 1.0
            if self.typo_p > 0 and ch.isascii() and ch.isalpha() and rng.random() < self.typo_p:
                used = self.do_typo(i, first)
                if used:
                    i += used
                    continue
            self.emit(ch, "type", first=first)
            self._punct_pause(i, ch)
            i += 1

    # -- calibration & finalise ----------------------------------------------
    def finalise(self) -> tuple[list[Stroke], float]:
        raw, fixed, pauses = self.raw, self.fixed, self.pauses
        if raw:  # first key has no preceding flight
            raw[0] = fixed[0] = pauses[0] = 0.0
            if self.tags[0] == "pause":
                self.tags[0] = "type"
        scale = 1.0
        target = (len(self.text) / 5) / self.p.wpm * 60
        fixed_total = sum(fixed)
        if sum(raw) > 0:
            for _ in range(CALIBRATION_MAX_ITERS):
                scalable = sum(max(MIN_FLIGHT, scale * r) for r in raw if r > 0)
                measured = scalable + fixed_total
                if abs(measured - target) <= CALIBRATION_TOLERANCE * target:
                    break
                want = max(target - fixed_total, 0.05 * target)
                scale *= want / scalable
        strokes = [
            Stroke(k, (max(MIN_FLIGHT, scale * r) if r > 0 else 0.0) + f + ps, d, tg, ps)
            for k, r, f, ps, d, tg in zip(self.keys, raw, fixed, pauses, self.dwells, self.tags)
        ]
        return strokes, scale


def plan(text: str, profile: Profile, seed: int = 0, *, check: bool = True) -> Plan:
    """Build the full stroke plan. ``text`` may have any line endings."""
    prepared = prepare_text(text, profile)
    b = _Builder(prepared, profile, seed)
    b.run()
    strokes, scale = b.finalise()
    if check and replay(strokes) != prepared:
        raise AssertionError("plan does not reproduce the input text")
    return Plan(prepared, strokes, b.typos, seed, scale, b.rng.getstate())
