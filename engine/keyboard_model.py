"""US QWERTY model: geometry, neighbours, fingers, bigrams, common words, keycodes."""
from __future__ import annotations

import math
from dataclasses import dataclass

# ---- geometry -------------------------------------------------------------
ROWS = [
    ("`1234567890-=", 0.0),
    ("qwertyuiop[]\\", 0.5),
    ("asdfghjkl;'", 0.75),
    ("zxcvbnm,./", 1.25),
]
NEIGHBOUR_DISTANCE = 1.3  # key widths

POS: dict[str, tuple[float, float]] = {}
for _r, (_keys, _off) in enumerate(ROWS):
    for _c, _k in enumerate(_keys):
        POS[_k] = (_off + _c, float(_r))


def _build_neighbours() -> dict[str, list[str]]:
    out: dict[str, list[str]] = {}
    for a, (ax, ay) in POS.items():
        out[a] = [
            b for b, (bx, by) in POS.items()
            if b != a and math.hypot(ax - bx, ay - by) <= NEIGHBOUR_DISTANCE
        ]
    return out


NEIGHBOURS = _build_neighbours()
# Letters only, in a fixed (sorted) order so rng.choice is deterministic.
LETTER_NEIGHBOURS: dict[str, list[str]] = {
    k: sorted(n for n in v if n.isalpha())
    for k, v in NEIGHBOURS.items() if k.isalpha()
}

# ---- fingers --------------------------------------------------------------
_FINGER_KEYS = {
    ("L", 0): "`1qaz", ("L", 1): "2wsx", ("L", 2): "3edc", ("L", 3): "45rtfgvb",
    ("R", 3): "67yuhjnm", ("R", 2): "8ik,", ("R", 1): "9ol.", ("R", 0): "0-=p[];'/\\",
}
FINGER: dict[str, tuple[str, int]] = {
    k: hf for hf, keys in _FINGER_KEYS.items() for k in keys
}

SHIFTED = {
    "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8",
    "(": "9", ")": "0", "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";",
    '"': "'", "<": ",", ">": ".", "?": "/", "~": "`",
}


def base_key(ch: str) -> str:
    """Physical unshifted key for an ASCII char ('' if it has none)."""
    if ch in SHIFTED:
        return SHIFTED[ch]
    c = ch.lower()
    return c if c in POS else ""


def finger_of(ch: str) -> tuple[str, int] | None:
    return FINGER.get(base_key(ch))


# ---- bigrams / words ------------------------------------------------------
BIGRAMS = frozenset(
    "th he in er an re on at en nd ti es or te of ed is it al ar st to nt ng se ha as ou "
    "io le ve co me de hi ri ro ic ne ea ra ce li ch ll be ma si om ur".split()
)

COMMON_WORDS = frozenset(
    """the be to of and a in that have i it for not on with he as you do at this but his by
    from they we say her she or an will my one all would there their what so up out if about
    who get which go me when make can like time no just him know take people into year your good
    some could them see other than then now look only come its over think also back after use two
    how our work first well way even new want because any these give day most us is are was were
    been has had did said am more very much many where here should still such those through
    while down both each own same too does off before great little right too must may""".split()
)
# (set removes duplicates; ~150 entries)

# ---- keycodes (US layout) -------------------------------------------------
KEYCODES: dict[str, int] = {
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
    "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
    "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
    "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
    "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
    "`": 50,
}
KC_RETURN, KC_TAB, KC_SPACE, KC_DELETE, KC_ESCAPE, KC_SHIFT = 36, 48, 49, 51, 53, 56

BACKSPACE = "<BS>"  # sentinel stroke key for Backspace


@dataclass(frozen=True, slots=True)
class KeySpec:
    code: int
    shift: bool
    uni: str | None  # unicode string to attach (None for special keys)
    phys: object  # identity of the physical key (for same-key rules)


def key_spec(ch: str, newline_shift: bool = False) -> KeySpec:
    if ch == BACKSPACE:
        return KeySpec(KC_DELETE, False, None, KC_DELETE)
    if ch == "\n":
        return KeySpec(KC_RETURN, newline_shift, None, KC_RETURN)
    if ch == "\t":
        return KeySpec(KC_TAB, False, None, KC_TAB)
    if ch == " ":
        return KeySpec(KC_SPACE, False, " ", KC_SPACE)
    if ch.isascii():
        if ch in SHIFTED:
            return KeySpec(KEYCODES[SHIFTED[ch]], True, ch, KEYCODES[SHIFTED[ch]])
        if ch.isalpha() and ch.isupper():
            c = KEYCODES[ch.lower()]
            return KeySpec(c, True, ch, c)
        if ch in KEYCODES:
            return KeySpec(KEYCODES[ch], False, ch, KEYCODES[ch])
    # No US keycode (é, —, emoji, odd control chars): keycode 0 + unicode string.
    return KeySpec(0, False, ch, ("u", ch))


def needs_shift(ch: str, newline_shift: bool = False) -> bool:
    if ch == BACKSPACE:
        return False
    return key_spec(ch, newline_shift).shift
