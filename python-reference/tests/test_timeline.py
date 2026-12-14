import random

from engine.keyboard_model import KC_SHIFT
from engine.planner import plan
from engine.profile import Profile
from engine.timeline import build_timeline, overlap_fraction
from tests.corpus import SMALL, SAMPLE, essay


def check_events(events, n_strokes, rollover=True):
    assert [e.t for e in events] == sorted(e.t for e in events)
    held, shift = {}, False
    downs = ups = 0
    last_up = {}
    for e in events:
        if e.kind == "shift_down":
            assert not shift; shift = True
        elif e.kind == "shift_up":
            assert shift; shift = False
        elif e.kind == "down":
            assert e.idx not in held
            held[e.idx] = e
            downs += 1
        else:
            assert e.idx in held, "up before down / twice"
            d = held.pop(e.idx)
            assert e.t >= d.t + 0.012 - 1e-9
            ups += 1
    assert not held and not shift
    assert downs == ups == n_strokes


def test_T2_timeline_sanity():
    rng = random.Random(3)
    for seed in range(120):
        prof = Profile(wpm=rng.choice([30, 80, 160]), rollover=rng.random() < .6,
                       newline_key=rng.choice(["Enter", "Shift+Enter"]), typos=rng.uniform(0, 20))
        text = SMALL[seed % len(SMALL)]
        p = plan(text, prof, seed)
        ev = build_timeline(p, prof)
        check_events(ev, len(p.strokes))
        # same physical key never down while held; no unshifted key down under Shift
        held_phys, shift = {}, False
        from engine.keyboard_model import key_spec
        for e in ev:
            if e.kind == "shift_down": shift = True
            elif e.kind == "shift_up": shift = False
            elif e.kind == "down":
                sp = key_spec(e.key, prof.newline_shift)
                assert sp.phys not in held_phys
                held_phys[sp.phys] = e.t
                assert sp.shift == shift, (e, shift)
            elif e.kind == "up":
                held_phys.pop(key_spec(e.key, prof.newline_shift).phys)
                
    assert True


def test_release_gaps():
    prof = Profile(wpm=160)
    p = plan("aaaa bbbb AAAA ", prof, 1)
    ev = build_timeline(p, prof)
    last_up = {}
    for e in ev:
        if e.kind == "up": last_up[(e.code, e.uni)] = e.t
        if e.kind == "down" and (e.code, e.uni) in last_up:
            assert e.t - last_up[(e.code, e.uni)] >= 0.008 - 1e-9


def test_rollover_off_zero_overlap():
    prof = Profile(wpm=120, rollover=False)
    ev = build_timeline(plan(SAMPLE, prof, 1), prof)
    assert overlap_fraction(ev) == 0.0


def test_rollover_on_overlap_range():
    prof = Profile(wpm=90, rollover=True)
    f = overlap_fraction(build_timeline(plan(SAMPLE, prof, 1), prof))
    assert 0.05 <= f <= 0.25, f


def test_shift_enter_uses_shift():
    prof = Profile(newline_key="Shift+Enter")
    ev = build_timeline(plan("a\nb", prof, 1), prof)
    assert any(e.kind == "shift_down" for e in ev)
    prof2 = Profile()
    assert not any(e.kind == "shift_down" for e in build_timeline(plan("a\nb", prof2, 1), prof2))
