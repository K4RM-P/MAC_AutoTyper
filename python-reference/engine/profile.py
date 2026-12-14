"""Typing profile (all user-tunable settings), presets and JSON persistence."""
from __future__ import annotations

import json
import os
from dataclasses import asdict, dataclass, fields

SETTINGS_PATH = os.path.expanduser("~/.human_typer.json")

# Slider ranges (min, max) straight from the PRD.
RANGES = {
    "wpm": (15, 160),
    "variation": (0, 100),
    "typos": (0, 20),
    "noticing": (0, 100),
    "thinking": (0, 100),
    "start_delay": (1, 30),
}


@dataclass
class Profile:
    preset: str = "Average"
    wpm: float = 60.0
    variation: float = 50.0
    typos: float = 4.0  # per 100 words
    noticing: float = 55.0
    thinking: float = 40.0
    punct_pauses: bool = True
    drift: bool = True
    rollover: bool = True
    newline_key: str = "Enter"  # "Enter" or "Shift+Enter"
    strip_indent: bool = False
    start_delay: int = 5

    @property
    def newline_shift(self) -> bool:
        return self.newline_key == "Shift+Enter"

    def clamped(self) -> "Profile":
        """Return a copy with every numeric field forced into its legal range."""
        d = asdict(self)
        for k, (lo, hi) in RANGES.items():
            d[k] = min(hi, max(lo, d[k]))
        d["start_delay"] = int(d["start_delay"])
        if d["newline_key"] not in ("Enter", "Shift+Enter"):
            d["newline_key"] = "Enter"
        return Profile(**d)


# name -> (wpm, variation, typos/100w, noticing, thinking)
PRESETS: dict[str, tuple[float, float, float, float, float]] = {
    "Hunt and peck": (28, 75, 7, 70, 70),
    "Casual": (45, 60, 5, 50, 50),
    "Average": (60, 50, 4, 55, 40),
    "Proficient": (80, 40, 3, 60, 30),
    "Fast": (105, 35, 2.5, 70, 20),
    "Pro": (135, 30, 1.5, 80, 10),
}


def apply_preset(profile: Profile, name: str) -> Profile:
    wpm, var, typos, notice, think = PRESETS[name]
    profile.preset = name
    profile.wpm, profile.variation, profile.typos = wpm, var, typos
    profile.noticing, profile.thinking = notice, think
    return profile


def preset_profile(name: str = "Average") -> Profile:
    return apply_preset(Profile(), name)


def load_profile(path: str = SETTINGS_PATH) -> Profile:
    """Load settings; missing or corrupt files silently give defaults."""
    try:
        with open(path, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        known = {f.name: f for f in fields(Profile)}
        kwargs = {}
        for k, v in data.items():
            if k in known and isinstance(v, (int, float, str, bool)):
                kwargs[k] = v
        return Profile(**kwargs).clamped()
    except Exception:
        return Profile()


def save_profile(profile: Profile, path: str = SETTINGS_PATH) -> None:
    try:
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(asdict(profile), fh, indent=2)
    except OSError:
        pass
