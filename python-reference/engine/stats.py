"""Plan statistics and the PRD realism checks (used by --dry-run [--stats])."""
from __future__ import annotations

import statistics
from dataclasses import replace

from .keyboard_model import BACKSPACE, BIGRAMS, finger_of
from .planner import Plan, plan as make_plan
from .profile import Profile
from .timeline import build_timeline, overlap_fraction


def fmt_duration(sec: float) -> str:
    sec = int(round(sec))
    m, s = divmod(sec, 60)
    h, m = divmod(m, 60)
    if h:
        return f"{h} h {m} min"
    return f"{m} min {s:02d} s" if m else f"{s} s"


def summarize(p: Plan) -> dict:
    kinds: dict[str, int] = {}
    for t in p.typos:
        kinds[t.kind] = kinds.get(t.kind, 0) + 1
    return {
        "chars": len(p.text),
        "strokes": len(p.strokes),
        "typos": len(p.typos),
        "typos_by_type": kinds,
        "total_time": p.total_time,
        "typing_wpm": p.typing_wpm(),
        "effective_wpm": p.effective_wpm(),
    }


def estimate_line(p: Plan) -> str:
    s = summarize(p)
    return (f"≈ {fmt_duration(s['total_time'])} · {s['typos']} typos planned · "
            f"{s['effective_wpm']:.0f} WPM effective incl. pauses")


def _intervals(p: Plan):
    ss = p.strokes
    for i in range(1, len(ss)):
        yield ss[i - 1], ss[i], ss[i].flight - ss[i].pause


def _repeat_to(text: str, n: int) -> str:
    return (text + "\n") * (n // max(1, len(text)) + 1)


def realism(text: str, profile: Profile, seed: int = 1) -> dict:
    """Compute the PRD realism numbers. Returns {check: (value, ok, description)}."""
    out: dict[str, tuple[float, bool, str]] = {}
    base = make_plan(text, profile, seed)
    iv = [d for a, b, d in _intervals(base) if b.tag != "backspace"]
    cv = statistics.pstdev(iv) / statistics.mean(iv) if len(iv) > 2 else 0.0
    out["interval_cv"] = (cv, 0.3 <= cv <= 0.7, "inter-key interval CV, want 0.3-0.7 (default settings)")

    big, same = [], []
    for a, b, d in _intervals(base):
        if a.tag in ("backspace", "error", "fix") or b.tag != "type":
            continue
        if not (a.key.isalpha() and b.key.isalpha()):
            continue
        if (a.key + b.key).lower() in BIGRAMS:
            big.append(d)
        fa, fb = finger_of(a.key), finger_of(b.key)
        if fa and fb and fa == fb and a.key.lower() != b.key.lower():
            same.append(d)
    if big and same:
        adv = 1 - statistics.mean(big) / statistics.mean(same)
        out["bigram_speedup"] = (adv, adv >= 0.15, "common bigrams faster than same-finger pairs, want >= 15%")

    fast = replace(profile, wpm=max(profile.wpm, 80), rollover=True)
    pf = make_plan(text, fast, seed)
    ov_on = overlap_fraction(build_timeline(pf, fast))
    out["overlap_on"] = (ov_on, 0.05 <= ov_on <= 0.25, f"key overlap, rollover on @{fast.wpm:.0f} WPM, want 5-25%")
    off = replace(fast, rollover=False)
    ov_off = overlap_fraction(build_timeline(make_plan(text, off, seed), off))
    out["overlap_off"] = (ov_off, ov_off == 0.0, "key overlap, rollover off, want 0%")

    big_text = _repeat_to(text, 20000)
    for label, notice in (("notice100", 100.0), ("notice0", 0.0)):
        pr = replace(profile, noticing=notice, typos=max(profile.typos, 6.0))
        ts = make_plan(big_text, pr, seed).typos
        if not ts:
            continue
        if notice == 100:
            frac = sum(t.k <= 1 for t in ts) / len(ts)
            out[label] = (frac, frac >= 0.60, "typos caught within 1 letter @ noticing=100, want >= 60%")
        else:
            frac = sum(t.k >= 2 for t in ts) / len(ts)
            out[label] = (frac, frac >= 0.30, "typos caught 2+ letters late @ noticing=0, want >= 30%")
    return out


def format_report(p: Plan, profile: Profile, text: str, seed: int, with_realism: bool) -> str:
    s = summarize(p)
    lines = [
        f"characters      : {s['chars']}",
        f"strokes         : {s['strokes']}",
        f"typos planned   : {s['typos']}  {s['typos_by_type']}",
        f"ETA             : {fmt_duration(s['total_time'])} ({s['total_time']:.1f} s)",
        f"typing WPM      : {s['typing_wpm']:.1f}  (target {profile.wpm:g})",
        f"effective WPM   : {s['effective_wpm']:.1f}  (incl. pauses)",
        f"seed / scale    : {seed} / {p.scale:.3f}",
    ]
    if with_realism:
        lines.append("")
        lines.append("Realism checks:")
        for name, (val, ok, desc) in realism(text, profile, seed).items():
            lines.append(f"  [{'PASS' if ok else 'FAIL'}] {name:15s} {val:7.3f}  {desc}")
    return "\n".join(lines)
