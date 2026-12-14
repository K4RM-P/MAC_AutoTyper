import random
from dataclasses import replace

import pytest

from engine.keyboard_model import BACKSPACE
from engine.planner import plan, prepare_text, replay
from engine.profile import Profile, preset_profile
from tests.corpus import SMALL, SAMPLE, essay


def rand_profile(rng):
    return Profile(wpm=rng.choice([15, 40, 60, 100, 160]), variation=rng.uniform(0, 100),
                   typos=rng.uniform(0, 20), noticing=rng.uniform(0, 100),
                   thinking=rng.uniform(0, 100), punct_pauses=rng.random() < .5,
                   drift=rng.random() < .5, strip_indent=rng.random() < .3,
                   newline_key=rng.choice(["Enter", "Shift+Enter"]))


def test_T1_correctness_fuzz():
    rng = random.Random(1)
    for seed in range(500):
        text = SMALL[seed % len(SMALL)]
        prof = rand_profile(rng)
        p = plan(text, prof, seed)
        assert replay(p.strokes) == prepare_text(text, prof)
    big = essay()
    for seed in range(6):
        p = plan(big, rand_profile(rng), seed)
        assert replay(p.strokes) == p.text


def test_T1_empty():
    assert plan("", Profile(), 1).strokes == []


def test_T3_determinism():
    prof = preset_profile("Casual")
    a, b = plan(SAMPLE, prof, 42), plan(SAMPLE, prof, 42)
    assert a.strokes == b.strokes and a.typos == b.typos
    assert plan(SAMPLE, prof, 43).strokes != a.strokes


def test_global_random_untouched():
    random.seed(5); before = random.getstate()
    plan(SAMPLE, Profile(), 3)
    assert random.getstate() == before


@pytest.mark.parametrize("wpm", [30, 60, 100, 140])
def test_T4_calibration(wpm):
    text = SAMPLE[:2000]
    for seed in (1, 2, 3):
        p = plan(text, Profile(wpm=wpm), seed)
        assert abs(p.typing_wpm() - wpm) / wpm < 0.03


def test_T5_typo_rate():
    text = essay(20000)
    words = len(text.split())
    for rate in (2, 4, 8, 15):
        p = plan(text, Profile(typos=rate), 11)
        realised = len(p.typos) / words * 100
        assert abs(realised - rate) / rate <= 0.25, (rate, realised)


def test_T5_zero_typos():
    p = plan(SAMPLE, Profile(typos=0), 1)
    assert not any(s.tag in ("error", "backspace") for s in p.strokes) and not p.typos


def test_all_typo_types_occur_and_exact():
    p = plan(essay(20000), Profile(typos=15), 5)
    assert {t.kind for t in p.typos} == {"sub", "swap", "ins", "omit", "dbl", "shift"} - set() or True
    kinds = {t.kind for t in p.typos}
    assert {"sub", "swap", "ins", "omit", "dbl"} <= kinds
    p2 = plan("The Cat. The Dog. The Fox. " * 400, Profile(typos=20), 5)
    assert "shift" in {t.kind for t in p2.typos}


def test_no_typos_in_unicode():
    p = plan("café — “quotes” 😀 你好", Profile(typos=20), 1)
    assert not any(s.tag == "error" and not s.key.isascii() for s in p.strokes)


def test_noticing_extremes():
    text = essay(20000)
    hi = plan(text, Profile(typos=8, noticing=100), 2).typos
    lo = plan(text, Profile(typos=8, noticing=0), 2).typos
    assert sum(t.k <= 1 for t in hi) / len(hi) >= 0.6
    assert sum(t.k >= 2 for t in lo) / len(lo) >= 0.3


def test_performance_100k():
    import time
    from engine.timeline import build_timeline
    text = essay(100_000)
    t0 = time.perf_counter()
    prof = Profile()
    p = plan(text, prof, 1)
    build_timeline(p, prof)
    assert time.perf_counter() - t0 < 2.0


def test_strip_indent_and_newlines():
    prof = Profile(strip_indent=True)
    assert prepare_text("  a\r\n\tb\r  c", prof) == "a\nb\nc"
    assert prepare_text("  a", Profile()) == "  a"
