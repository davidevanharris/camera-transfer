"""Copycat wave: tapping one animal makes the friends in its group jump after it, one by one."""
from harness import test
from test_batch4 import demo, frames, SNAP, TRACE

# The animals' own speed setting is slow by default; these tests count in real engine seconds.
REAL = {"extra_storage": {"wf-speed": 1}}
GAP = 0.3   # seconds between one copycat and the next (the same slot delay World.sendAll uses)


def tap(p, aid):
    p.locator(f'#animals .critter[data-id="{aid}"]').dispatch_event("pointerdown")


def animal(snap, aid):
    return next(a for a in snap["animals"] if a["id"] == aid)


def first_jump(trace, aid):
    """The scene time at which the animal first leaves the ground in a trace, or None."""
    return next((x["t"] for x in trace if animal(x, aid)["airborne"]), None)


def lands(trace, aid):
    """True when the animal's first jump in the trace comes back down to exactly the ground."""
    fr = frames(trace, aid)
    up = next((i for i, f in enumerate(fr) if f["airborne"]), None)
    return up is not None and any(not f["airborne"] and f["lift"] == 0 for f in fr[up:])


@test
def copycat_wave_goes_through_the_group_one_by_one(browser, base):
    """Three glass frogs: tap the leader and the other two jump after it in turn, 0.3 s apart."""
    ids = ["glass-balionotus", "glass-nouns", "glass-mashpi"]
    s, p = demo(browser, base, 20820, **REAL)
    p.evaluate("window.__wfClock.step(0.1)")   # nobody has had an idea of its own yet
    before = p.evaluate(SNAP)
    assert [a["id"] for a in before["animals"]] == ids and [a["index"] for a in before["animals"]] == [0, 1, 2]
    assert all(a["copy"] is None and not a["airborne"] for a in before["animals"]), before["animals"]
    tap(p, ids[0])
    now = p.evaluate(SNAP)
    # The tapped frog is already off the ground; the others are still down, each with its turn booked.
    assert animal(now, ids[0])["airborne"] and animal(now, ids[0])["copy"] is None
    assert [animal(now, i)["copy"] for i in ids[1:]] == [GAP, 2 * GAP], now["animals"]
    assert not any(animal(now, i)["airborne"] for i in ids[1:])
    tr = p.evaluate(TRACE, [14, 0.05])   # 0.7 s: the wave is over before anyone thinks of something else to do
    t0 = now["t"]
    for n, aid in enumerate(ids[1:], 1):
        t = first_jump(tr, aid)
        assert t is not None, (aid, "never copied the jump")
        assert n * GAP - 0.02 <= t - t0 <= n * GAP + 0.07, (aid, t - t0)
        # Until its turn it stays on the ground; its countdown only runs down.
        waiting = [f for x, f in zip(tr, frames(tr, aid)) if x["t"] < t]
        assert all(not f["airborne"] and f["lift"] == 0 and f["copy"] is not None for f in waiting), aid
        assert [f["copy"] for f in waiting] == sorted((f["copy"] for f in waiting), reverse=True), aid
    assert all(a["copy"] is None for a in tr[-1]["animals"]), "the wave is finished"
    more = p.evaluate(TRACE, [40, 0.05])
    for aid in ids:
        assert lands([now] + tr + more, aid), (aid, "did not come back down to the ground")
    s.close()


@test
def copycat_wave_starts_from_whoever_is_tapped(browser, base):
    """Tap the middle frog: its neighbours copy it, nearest first, never two at once. A new tap starts the wave again."""
    ids = ["glass-balionotus", "glass-nouns", "glass-mashpi"]
    s, p = demo(browser, base, 20820, **REAL)
    p.evaluate("window.__wfClock.step(0.1)")
    tap(p, ids[1])
    now = p.evaluate(SNAP)
    assert animal(now, ids[1])["copy"] is None and animal(now, ids[1])["airborne"]
    assert (animal(now, ids[0])["copy"], animal(now, ids[2])["copy"]) == (GAP, 2 * GAP), now["animals"]
    # Tap the last frog while the wave is still on its way: that frog jumps now, and the wave starts again from it.
    p.evaluate("window.__wfClock.step(0.1)")
    tap(p, ids[2])
    again = p.evaluate(SNAP)
    assert animal(again, ids[2])["copy"] is None and animal(again, ids[2])["airborne"]
    assert (animal(again, ids[1])["copy"], animal(again, ids[0])["copy"]) == (GAP, 2 * GAP), again["animals"]
    tr = p.evaluate(TRACE, [14, 0.05])
    assert abs(first_jump(tr, ids[0]) - again["t"] - 2 * GAP) <= 0.07, first_jump(tr, ids[0]) - again["t"]
    assert all(a["copy"] is None for a in tr[-1]["animals"])
    s.close()
    # The same taps at the same moments always play out the same way.
    runs = []
    for _ in range(2):
        s, p = demo(browser, base, 20820, **REAL)
        p.evaluate("window.__wfClock.step(0.1)")
        tap(p, ids[1])
        runs.append([[(a["x"], a["lift"], a["state"], a["copy"]) for a in x["animals"]] for x in p.evaluate(TRACE, [30, 0.05])])
        s.close()
    assert runs[0] == runs[1], "the wave is not the same twice"


@test
def copycat_wave_keeps_to_its_own_group(browser, base):
    """An animal on its own has nobody to copy it, and a tap never reaches another group."""
    s, p = demo(browser, base, 20801, **REAL)   # one mara
    p.evaluate("window.__wfClock.step(0.1)")
    tap(p, "capy-mara")
    now = p.evaluate(SNAP)
    assert animal(now, "capy-mara")["airborne"] and all(a["copy"] is None for a in now["animals"])
    s.close()
    s, p = demo(browser, base, 20805, **REAL)   # a painted bat and a king cobra: two groups of one
    p.evaluate("window.__wfClock.step(0.1)")
    before = p.evaluate(SNAP)
    assert all(a["leader"] is None for a in before["animals"]), before["animals"]
    tap(p, "snake-kingcobra")
    tr = [p.evaluate(SNAP)] + p.evaluate(TRACE, [14, 0.05])
    assert all(a["copy"] is None for x in tr for a in x["animals"]), "a tap reached another group"
    bat0 = animal(before, "bat-painted")
    assert all(f["airborne"] == bat0["airborne"] and f["state"] == bat0["state"] for f in frames(tr, "bat-painted")), "the bat reacted"
    s.close()


@test
def copycat_wave_shakes_hats_off_in_turn(browser, base):
    """A hat falls only when its wearer jumps: the tapped koala's at once, its friend's when the friend copies."""
    s, p = demo(browser, base, 20803, **REAL)   # two koalas, sunny: tiny sun hats
    ids = ["koala-nsw", "koala-qld"]
    worn = p.evaluate("""() => { for (let i = 0; i < 900; i++) { window.__wfClock.step(0.1); const s = window.__wfScene();
      if (s.animals.every(a => a.accessory && !a.airborne && a.state !== 'sleep')) return true; } return false; }""")
    assert worn, "the koalas never both wore their hats"
    assert p.evaluate(SNAP)["props"] == 0, "a hat fell before anyone was tapped"
    tap(p, ids[0])
    now = p.evaluate(SNAP)
    assert not animal(now, ids[0])["accessory"] and animal(now, ids[1])["accessory"], now["animals"]
    assert now["props"] == 1 and animal(now, ids[1])["copy"] == GAP, (now["props"], animal(now, ids[1])["copy"])
    tr = p.evaluate(TRACE, [10, 0.05])
    # The friend keeps its hat for as long as it is still waiting for its turn, and loses it when it jumps.
    for f in frames(tr, ids[1]):
        assert f["accessory"] == (f["copy"] is not None), f
    assert not tr[-1]["animals"][1]["accessory"] and tr[-1]["props"] == 2, (tr[-1]["props"], tr[-1]["animals"][1])
    s.close()


@test
def copycat_wave_is_quiet_when_motion_is_reduced_or_still(browser, base):
    """Reduce Motion: only the animal that was touched reacts. A still scene: nobody does."""
    ids = ["glass-balionotus", "glass-nouns", "glass-mashpi"]
    s, p = demo(browser, base, 20820, reduced=True, **REAL)
    p.evaluate("window.__wfClock.step(0.1)")
    before = p.evaluate(SNAP)
    tap(p, ids[0])
    tr = [p.evaluate(SNAP)] + p.evaluate(TRACE, [14, 0.05])
    assert all(a["copy"] is None for x in tr for a in x["animals"]), "a wave was booked with Reduce Motion on"
    for aid in ids[1:]:
        a0 = animal(before, aid)
        assert all(not f["airborne"] and f["lift"] == 0 and f["x"] == a0["x"] for f in frames(tr, aid)), (aid, "moved with Reduce Motion on")
    s.close()
    s, p = demo(browser, base, 20820, extra_storage={"wf-calm": True, "wf-speed": 1})
    tap(p, ids[0])
    p.evaluate("window.__wfClock.step(1)")
    after = p.evaluate(SNAP)
    assert all(a["copy"] is None and a["lift"] == 0 and not a["airborne"] for a in after["animals"]), after["animals"]
    s.close()
