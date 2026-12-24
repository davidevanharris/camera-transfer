"""Hide and seek: once all four secret spots are found, one more tap on the spot the animals are at makes each
group run to a secret spot in its own stretch of ground and duck out of sight; tapping that spot makes them pop up
in petals. Bats at a roost do not play. Scene time is stepped with window.__wfClock (no sleeping)."""
from harness import test
from test_batch4 import demo, frames, spot_target, LANDS, SNAP, TRACE, CANVAS

START = "Hide and seek! The animals run and hide. Tap the secret spots to find them."
FOUND = "Peekaboo! Here they are. Someone is still hiding."
ALL = "Peekaboo! You found everyone. Tap this spot again to play once more."
EMPTY = "Nobody is hiding here. Try another spot."
SEND = "(n) => import('./js/scene.js').then(m => { m.sendTo(n); })"
TOAST = "document.getElementById('spotToast') ? document.getElementById('spotToast').textContent : ''"
# Steps 0.1 s at a time until every animal that is playing is out of sight (or `limit` seconds run out).
HIDE = """([limit]) => { for (let i = 0; i < limit * 10; i++) { window.__wfClock.step(0.1); const s = window.__wfScene();
  if (s.animals.every(a => a.hiding == null || a.hidden)) return s; } return window.__wfScene(); }"""
# What a child can see and touch of each animal: its button and its name tag.
VEILS = """() => [...document.querySelectorAll('#animals .critter')].map(e => [e.dataset.id, getComputedStyle(e).visibility,
  getComputedStyle(document.querySelector(`#tags .tag[data-card="${e.dataset.id}"]`)).visibility])"""


def all_found(day, **more):
    """Storage for a day whose four spots were all found earlier (so no test here has to find them first)."""
    land = LANDS[[0, 7, 13, 3, 16, 10, 5, 18, 1, 12, 8, 15, 2, 19, 6, 11, 4, 17, 9, 14][day % 20]]["id"]
    return {"extra_storage": {"wf-spots": {"key": f"{day}:{land}", "found": [0, 1, 2, 3]}, **more}}


def spots_of(p):
    land = p.evaluate("window.__wfScene().land")
    return next(l for l in LANDS if l["id"] == land)["spots"]


def start_game(p, n):
    """An ordinary visit to spot n (letting its show finish), then one more tap on it: the game starts."""
    p.evaluate(SEND, n)
    a = p.evaluate(SNAP)
    assert a["seek"] is None and a["cmd"]["spot"] == n and not a["cmd"].get("seek"), ("the first tap is an ordinary visit", a["seek"], a["cmd"])
    p.evaluate(TRACE, [700, 0.05])
    assert p.evaluate(SNAP)["seek"] is None, "nobody hides until the spot is tapped again"
    p.evaluate(SEND, n)
    return p.evaluate(SNAP)


def by_the_spot(a, sx):
    """Close to its place by the spot at sx (a hopper or a walker may stop a part of a body short or past)."""
    return abs(a["x"] - spot_target(a, sx)) <= 0.3 * a["size"] / a["W"]


@test
def idea_hide_and_seek_game(browser, base):
    """Two koalas, then three glass frogs: they run and hide, stay hidden, and pop up in petals when their spot is tapped."""
    for day in (20803, 20820):
        s, p = demo(browser, base, day, **all_found(day))
        spots = spots_of(p)
        a0 = p.evaluate(SNAP)
        assert a0["found"] == [0, 1, 2, 3] and a0["seek"] is None, (day, a0["found"], a0["seek"])
        assert all(not a["hidden"] and a["hiding"] is None for a in a0["animals"]), (day, a0["animals"])
        p.wait_for_timeout(400)  # the part pictures load
        p.evaluate("window.__wfClock.step(0.1)")
        ink0 = p.evaluate(CANVAS)[1]
        assert ink0 > 500, (day, "the animals are drawn", ink0)
        b = start_game(p, 1)
        assert b["seek"] and b["cmd"]["seek"] == "start" and b["cmd"]["spot"] == 1, (day, b["seek"], b["cmd"])
        assert p.evaluate(TOAST) == START and p.inner_text("#spotsLine") == "Secret spots found: 4 of 4"
        p.wait_for_function("(t) => document.getElementById('spotsLive').textContent === t", arg=START)
        ids = [a["id"] for a in b["animals"]]
        assert set(b["seek"]["hiding"]) == set(ids) and b["seek"]["left"] == len(ids), (day, b["seek"])
        where = {}
        for a in b["animals"]:
            n = a["hiding"]
            assert n in (0, 1, 2, 3) and b["seek"]["hiding"][a["id"]] == n and not a["hidden"], (day, a)
            # A spot inside the group's own stretch of ground, and not the one they were standing at when there is another.
            inside = [k for k in range(4) if a["low"] <= spots[k]["x"] <= a["high"]]
            if inside:
                assert n in inside, (day, a["id"], n, inside)
                if len(inside) > 1:
                    assert n != 1, (day, a["id"], "hid where it already stood")
            if a["leader"]:
                assert n == where[a["leader"]], (day, a["id"], "a group hides together")
            where[a["id"]] = n
        # They run there and duck out of sight.
        h = p.evaluate(HIDE, [150])
        for a in h["animals"]:
            assert a["hidden"] and a["hiding"] == where[a["id"]] and a["state"] != "move" and not a["airborne"], (day, a)
            assert by_the_spot(a, spots[where[a["id"]]]["x"]), (day, a["id"], a["x"], spot_target(a, spots[where[a["id"]]]["x"]))
        # Out of sight: no button to tap, no name tag to give them away, and (once the leaves have settled) nothing drawn.
        tr = p.evaluate(TRACE, [60, 0.1])
        for aid in ids:
            fr = frames(tr, aid)
            assert all(f["hidden"] and f["state"] != "move" for f in fr), (day, aid, "came out by itself")
            assert max(f["x"] for f in fr) - min(f["x"] for f in fr) < 1e-9, (day, aid, "moved while hiding")
        assert all(v == "hidden" and t == "hidden" for _, v, t in p.evaluate(VEILS)), (day, p.evaluate(VEILS))
        assert p.evaluate(CANVAS)[1] < ink0 * 0.2, (day, "hidden animals are still drawn", p.evaluate(CANVAS)[1], ink0)
        # A spot where nobody hides: calm words, and nothing else changes.
        used = sorted(set(where.values()))
        empty = [k for k in range(4) if k not in used]
        assert empty, (day, used)
        p.evaluate(SEND, empty[0])
        c = p.evaluate(SNAP)
        assert p.evaluate(TOAST) == EMPTY and c["seek"]["left"] == len(ids) and c["cmd"]["seek"] == "start", (day, c["seek"], c["cmd"])
        assert all(a["hidden"] and a["state"] != "move" for a in c["animals"]), (day, c["animals"])
        # The right spots: peekaboo, in petals, one group at a time.
        for i, n in enumerate(used):
            here = [aid for aid in ids if where[aid] == n]
            p.evaluate(SEND, n)
            d = p.evaluate(SNAP)
            assert p.evaluate(TOAST) == (ALL if i == len(used) - 1 else FOUND), (day, n, p.evaluate(TOAST))
            assert all(next(a for a in d["animals"] if a["id"] == aid)["hiding"] is None for aid in here), (day, n)
            tr = p.evaluate(TRACE, [80, 0.05])
            assert "petal" in {k for x in tr for k in x["bits"]}, (day, n, "no petals")
            for aid in ids:
                fr = frames(tr, aid)
                if aid in here:
                    assert any(f["trick"] == "peek" for f in fr), (day, aid, "no peekaboo")
                    assert not fr[-1]["hidden"] and fr[-1]["trick"] is None, (day, aid, fr[-1])
                    if fr[0]["rig"] in ("quad", "frog"):   # these jump up; birds, bats and snakes bob
                        assert max(f["lift"] for f in fr) > 0.05, (day, aid, "did not pop up")
                elif where[aid] in used[i + 1:]:
                    assert all(f["hidden"] for f in fr), (day, aid, "came out at the wrong spot")
        e = p.evaluate(SNAP)
        assert e["seek"] is None and e["cmd"]["spot"] == used[-1] and e["cmd"]["seek"] == "found", (day, e["seek"], e["cmd"])
        assert all(not a["hidden"] and a["hiding"] is None for a in e["animals"]), (day, e["animals"])
        assert all(v == "visible" and t == "visible" for _, v, t in p.evaluate(VEILS)), (day, p.evaluate(VEILS))
        # One more tap on that spot plays again. Left alone this time, they pop up by themselves: nobody is lost.
        p.evaluate(SEND, used[-1])
        g = p.evaluate(SNAP)
        assert g["seek"] and g["seek"]["left"] == len(ids) and p.evaluate(TOAST) == START, (day, g["seek"])
        assert all(a["hidden"] for a in p.evaluate(HIDE, [150])["animals"]), day
        tr = p.evaluate(TRACE, [520, 0.1])
        assert tr[-1]["seek"] is None and all(not a["hidden"] for a in tr[-1]["animals"]), (day, tr[-1]["seek"])
        for aid in ids:
            assert any(f["trick"] == "peek" for f in frames(tr, aid)), (day, aid, "no peekaboo of its own")
        s.assert_no_console_errors()
        s.close()


@test
def idea_hide_and_seek_same_taps_same_game(browser, base):
    """The engine has no clock or chance of its own: the same taps give the same hiding places and the same moves."""
    runs = []
    for _ in range(2):
        s, p = demo(browser, base, 20820, **all_found(20820))
        b = start_game(p, 2)
        tr = p.evaluate(TRACE, [300, 0.1])
        runs.append((b["seek"], [[(a["id"], a["x"], a["state"], a["hidden"], a["hiding"]) for a in x["animals"]] for x in tr]))
        s.close()
    assert runs[0] == runs[1]


@test
def idea_hide_and_seek_leaves_out_bats_at_a_roost(browser, base):
    """A painted bat on its branch and a king cobra: the cobra hides, the bat stays where it sleeps."""
    s, p = demo(browser, base, 20805, **all_found(20805))
    a0 = p.evaluate(SNAP)
    bats = [a["id"] for a in a0["animals"] if a["roost"] is not None]
    others = [a["id"] for a in a0["animals"] if a["roost"] is None]
    assert bats and others, a0["animals"]
    b = start_game(p, 0)
    assert b["seek"] and set(b["seek"]["hiding"]) == set(others), b["seek"]
    tr = [p.evaluate(HIDE, [150])] + p.evaluate(TRACE, [50, 0.1])
    for aid in bats:
        assert all(not f["hidden"] and f["hiding"] is None for f in frames(tr, aid)), (aid, "a bat at its roost does not play")
    for aid in others:
        assert all(f["hidden"] for f in frames(tr, aid)), (aid, "did not hide")
    veils = {i: (v, t) for i, v, t in p.evaluate(VEILS)}
    assert all(veils[aid][0] == "visible" for aid in bats) and all(veils[aid] == ("hidden", "hidden") for aid in others), veils
    s.assert_no_console_errors()
    s.close()


@test
def idea_hide_and_seek_only_when_it_may_move(browser, base):
    """Not before all four spots are found; and with the scene kept still, or on a device set to reduce motion,
    a second tap is an ordinary visit: nobody runs off and nobody goes out of sight."""
    # Three spots found: tapping one twice is just two visits.
    s, p = demo(browser, base, 20803)
    for n in (0, 1, 2):
        p.evaluate(SEND, n)
        p.evaluate(TRACE, [700, 0.05])
    p.evaluate(SEND, 2)
    tr = [p.evaluate(SNAP)] + p.evaluate(TRACE, [100, 0.1])
    assert tr[0]["found"] == [0, 1, 2] and all(x["seek"] is None and not any(a["hidden"] or a["hiding"] is not None for a in x["animals"]) for x in tr)
    s.close()
    # All four found, but the scene is still, or the device asks for less motion.
    for kw in ({"extra_storage": {"wf-calm": True}}, {"reduced": True}):
        more = all_found(20803, **kw.get("extra_storage", {}))
        s, p = demo(browser, base, 20803, **more, **{k: v for k, v in kw.items() if k != "extra_storage"})
        for _ in range(3):
            p.evaluate(SEND, 1)
            tr = [p.evaluate(SNAP)] + p.evaluate(TRACE, [100, 0.1])
            assert all(x["seek"] is None and not any(a["hidden"] or a["hiding"] is not None for a in x["animals"]) for x in tr), kw
            assert p.evaluate(TOAST) not in (START, FOUND, ALL, EMPTY), (kw, p.evaluate(TOAST))
            assert not tr[-1]["cmd"].get("seek"), (kw, tr[-1]["cmd"])
        assert all(v == "visible" for _, v, _t in p.evaluate(VEILS)), kw
        s.assert_no_console_errors()
        s.close()
