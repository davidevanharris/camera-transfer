"""Four-spot celebration: finding the fourth secret spot for the first time that day makes every animal jump in
turn with stars and petals, and the caption says all four were found. With the scene kept still, on a device set
to reduce motion, or when the animals are settling down for a nap, there are only the words.
Scene time is stepped with window.__wfClock (no sleeping)."""
import re
from harness import test
from test_batch4 import demo, LANDS, SNAP, TRACE

ALL = "You found all four secret spots!"
PARTY = ALL + " The animals jump for joy."
SEND = "(n) => import('./js/scene.js').then(m => m.sendTo(n))"
TOAST = "document.getElementById('spotToast').textContent"


def spots_of(p):
    land = p.evaluate("window.__wfScene().land")
    return next(l for l in LANDS if l["id"] == land)["spots"]


def by_the(name):
    return "The animals are by " + re.sub(r"^(a|an) ", "the ", name, flags=re.I) + "."


def find_three(p):
    """Finds spots 0, 1 and 2, letting each show finish. None of them is a party."""
    for n in range(3):
        p.evaluate(SEND, n)
        assert not p.evaluate(SNAP)["party"] and ALL not in p.evaluate(TOAST), n
        tr = p.evaluate(TRACE, [700, 0.05])
        assert all(a["trick"] != "party" for x in tr for a in x["animals"]) and not any(x["party"] for x in tr), n


@test
def idea_four_spots_make_a_party(browser, base):
    """The fourth spot found today: everyone gathers, then each animal in turn jumps twice in stars and petals."""
    for day in (20803, 20820):   # two koalas (slow climbers); three glass frogs
        s, p = demo(browser, base, day)
        spots = spots_of(p)
        find_three(p)
        p.evaluate(SEND, 3)
        a0 = p.evaluate(SNAP)
        assert a0["found"] == [0, 1, 2, 3] and a0["party"], (day, a0["found"], a0["party"])
        assert p.evaluate(TOAST) == PARTY and p.inner_text("#spotsLine") == "Secret spots found: 4 of 4"
        p.wait_for_function("(t) => document.getElementById('spotsLive').textContent === t",
                            arg=f"You found a secret spot: {spots[3]['name']}. {PARTY} Secret spots found: 4 of 4.")
        tr = p.evaluate(TRACE, [1300, 0.05])
        ids = [a["id"] for a in a0["animals"]]
        assert len(ids) > 1, (day, "this day should have more than one animal")
        first = []
        for k, aid in enumerate(ids):
            fr = [x["animals"][k] for x in tr]
            on = [i for i, f in enumerate(fr) if f["trick"] == "party"]
            assert on, (day, aid, "never joined the party")
            first.append(on[0])
            assert {f["trick"] for f in fr} <= {None, "party"}, (day, aid, "the party takes the place of the spot's own show")
            if fr[0]["rig"] in ("quad", "frog"):   # these jump; birds, bats and snakes bob
                ground = fr[on[0] - 1]["lift"] if on[0] else 0
                assert max(fr[i]["lift"] for i in on) > ground + 0.05, (day, aid, "did not jump")
        # Nobody starts before everyone has arrived, and they take turns in the order they stand in.
        assert all(a["state"] != "move" for a in tr[first[0]]["animals"]), (day, "the party began while someone was still on the way")
        gaps = [tr[b]["t"] - tr[a]["t"] for a, b in zip(first, first[1:])]
        assert all(0.4 < g < 0.8 for g in gaps), (day, "not in turn", gaps)
        during = {b for x in tr[first[0]:] for b in x["bits"]}
        assert {"star", "petal"} <= during, (day, during)
        # It ends: no trick left, the world is done with the party, the jumpers are back on the ground.
        # (Looked at the moment the last trick ends: later on a frog may be hopping off on a walk of its own.)
        assert not tr[-1]["party"] and all(a["trick"] is None for a in tr[-1]["animals"]), day
        done = next((i for i in range(first[-1], len(tr)) if not tr[i]["party"] and all(a["trick"] is None for a in tr[i]["animals"])), None)
        assert done is not None and tr[done]["t"] - tr[first[-1]]["t"] < 3, (day, "the party did not end")
        end = tr[done]
        assert all(a["lift"] == 0 and not a["airborne"] for a in end["animals"] if a["rig"] in ("quad", "frog")), (day, end["animals"])
        # Only the first time: a later visit to the same spot is its usual show, and so it is after a reload.
        p.evaluate(SEND, 0); p.evaluate(TRACE, [700, 0.05])
        p.evaluate(SEND, 3)
        assert not p.evaluate(SNAP)["party"] and ALL not in p.evaluate(TOAST), day
        tr = p.evaluate(TRACE, [700, 0.05])
        assert all(a["trick"] != "party" for x in tr for a in x["animals"]), day
        p.reload(); p.wait_for_selector("#spots .spot")
        assert p.evaluate(SNAP)["found"] == [0, 1, 2, 3]
        p.evaluate(SEND, 1)
        assert not p.evaluate(SNAP)["party"] and ALL not in p.evaluate(TOAST), day
        s.assert_no_console_errors()
        s.close()


@test
def idea_four_spots_tapping_elsewhere_ends_the_party(browser, base):
    """A new place to go comes first: the gathering for the party is dropped and nobody is left mid-trick."""
    s, p = demo(browser, base, 20803)
    find_three(p)
    p.evaluate(SEND, 3)
    assert p.evaluate(SNAP)["party"]
    p.evaluate(TRACE, [10, 0.05])
    p.evaluate(SEND, 0)
    assert not p.evaluate(SNAP)["party"]
    tr = p.evaluate(TRACE, [700, 0.05])
    assert all(a["trick"] != "party" for x in tr for a in x["animals"])
    s.assert_no_console_errors()
    s.close()


@test
def idea_four_spots_words_only_when_still_or_gentle(browser, base):
    """Scene kept still, or Reduce Motion: the caption says all four were found; nothing jumps, nothing showers."""
    for kw in ({"extra_storage": {"wf-calm": True}}, {"reduced": True}):
        s, p = demo(browser, base, 20803, **kw)
        spots = spots_of(p)
        for n in range(3):
            p.evaluate(SEND, n)
            assert ALL not in p.evaluate(TOAST), (kw, n)
            p.evaluate(TRACE, [700, 0.05])
        p.evaluate(SEND, 3)
        want = f"{ALL} {by_the(spots[3]['name'])}"
        assert p.evaluate(TOAST) == want, (kw, p.evaluate(TOAST))
        assert p.inner_text("#spotsLine") == "Secret spots found: 4 of 4" and not p.evaluate(SNAP)["party"], kw
        p.wait_for_function("(t) => document.getElementById('spotsLive').textContent === t",
                            arg=f"You found a secret spot: {spots[3]['name']}. {want} Secret spots found: 4 of 4.")
        tr = p.evaluate(TRACE, [700, 0.05])
        assert all(a["trick"] is None for x in tr for a in x["animals"]) and not any(x["party"] for x in tr), kw
        assert not ({"star", "petal"} & {b for x in tr for b in x["bits"]}), kw
        s.assert_no_console_errors()
        s.close()


@test
def idea_four_spots_nap_at_night_is_not_a_party(browser, base):
    """At night the last spot means a nap. Found fourth, the words still say all four were found; nobody jumps."""
    s, p = demo(browser, base, 20803, mood="clearNight")
    find_three(p)
    p.evaluate(SEND, 3)
    assert p.evaluate(TOAST) == f"{ALL} Shh. The animals settle down for a nap." and not p.evaluate(SNAP)["party"]
    tr = p.evaluate(TRACE, [700, 0.05])
    assert all(a["trick"] != "party" for x in tr for a in x["animals"]) and not any(x["party"] for x in tr)
    s.assert_no_console_errors()
    s.close()


@test
def idea_four_spots_rules(browser, base):
    """The small rules behind it (js/four-spot-celebration.js), checked on their own."""
    s, p = demo(browser, base, 20803)
    r = p.evaluate("""import('./js/four-spot-celebration.js').then(m => ({
      last: [m.isLastSpot(true, new Set([0, 1, 2, 3])), m.isLastSpot(false, new Set([0, 1, 2, 3])), m.isLastSpot(true, new Set([0, 1, 2]))],
      trick: [m.celebrationTrick(true, false, 'rest', 'shake'), m.celebrationTrick(true, true, 'rest', null), m.celebrationTrick(true, false, 'sleep', 'shake'), m.celebrationTrick(false, false, 'rest', 'shake')],
      line: [m.celebrationLine(true, 'party', undefined), m.celebrationLine(true, null, 'The animals are by the creek.'), m.celebrationLine(false, 'shake', 'Rustle!')] }))""")
    assert r["last"] == [True, False, False], r
    assert r["trick"] == ["party", None, "shake", "shake"], r
    assert r["line"] == [PARTY, f"{ALL} The animals are by the creek.", "Rustle!"], r
    s.close()
