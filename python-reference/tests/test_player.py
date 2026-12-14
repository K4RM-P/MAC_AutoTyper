from engine.planner import plan
from engine.player import Player
from engine.profile import Profile
from engine.timeline import build_timeline
from backends.recording import RecordingBackend
from tests.corpus import SAMPLE


class FakeClock:
    def __init__(self): self.t = 0.0
    def __call__(self): return self.t
    def sleep(self, d): self.t += d


def make(text="Hello World ABC def", prof=None, seed=1, **kw):
    prof = prof or Profile(typos=0)
    p = plan(text, prof, seed)
    ev = build_timeline(p, prof)
    clk = FakeClock()
    be = RecordingBackend(clock=clk, **kw)
    return p, ev, clk, be, Player(ev, be, clock=clk, sleep=clk.sleep)


def test_T6_full_run_exact():
    p, ev, clk, be, pl = make(SAMPLE[:400], Profile(typos=8))
    assert pl.run() == "done"
    assert be.output == p.text and not be.held and not be.shift


def test_T6_stop_mid_shift_group_releases_all():
    p, ev, clk, be, pl = make("abc DEFGH ijk", abort_after=None)
    # stop when 'E' (index 5) is down => shift is held
    orig = be.key_down
    def kd(e, s):
        orig(e, s)
        if e.idx == 5:
            pl.stop()
    be.key_down = kd
    assert pl.run() == "stopped"
    assert not be.held and not be.shift
    assert be.log[-1][1] in ("shift_up",)


def test_T6_esc_abort_releases():
    p, ev, clk, be, pl = make("ABCDEF ghij", abort_after=3)
    assert pl.run().startswith("aborted")
    assert not be.held and not be.shift


def test_T6_pause_resume_repress_shift():
    p, ev, clk, be, pl = make("abc DEFGH ijk")
    orig = be.key_down
    state = {"paused": False}
    def kd(e, s):
        orig(e, s)
        if e.idx == 5 and not state["paused"]:
            state["paused"] = True
            pl.pause()
            # resume after some fake time passes
            orig_sleep = clk.sleep
            cnt = {"n": 0}
            def sl(d):
                orig_sleep(d); cnt["n"] += 1
                if cnt["n"] == 40:
                    pl.resume()
            pl.sleep = sl
    be.key_down = kd
    assert pl.run() == "done"
    assert be.output == p.text
    kinds = [k for _, k, _, _ in be.log]
    # shift released at pause, pressed again at resume => more shift_downs than the 2 groups
    assert kinds.count("shift_down") == kinds.count("shift_up") == 2
    assert not be.held and not be.shift
    # no key-down while shift state mismatched: every shifted letter posted with shift flag
    for t, k, idx, flag in be.log:
        if k == "down" and p.strokes[idx].key.isupper():
            assert flag


def test_T6_late_events_sent_not_dropped():
    p, ev, clk, be, pl = make(SAMPLE[:200])
    jumped = {"done": False}
    def sl(d):
        clk.t += d
        if not jumped["done"] and be.downs > 20:
            jumped["done"] = True
            clk.t += 3600  # machine slept for an hour
    pl.sleep = sl
    assert pl.run() == "done"
    assert be.output == p.text
