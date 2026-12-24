"""Follow my finger: a sideways drag along the ground makes the animals trail after it like a parade.
It never counts a secret spot as found, leaves up-and-down drags to the page, and is off while the scene is kept still."""
from harness import test, Session

SNAP = "window.__wfScene()"
# Steps 0.1 s at a time until at least `least` seconds have passed and nobody is travelling, or `limit` seconds run out.
SETTLE = """([limit, least]) => { const out = [window.__wfScene()]; for (let i = 1; i <= limit * 10; i++) { window.__wfClock.step(0.1); const s = window.__wfScene(); out.push(s);
  if (i >= least * 10 && s.animals.every(a => a.state !== 'move')) return out; } return out; }"""
# A place on a secret spot that no animal or name tag covers: [x, y], or null.
FREE_POINT = """(n) => { const b = document.querySelector(`#spots .spot[data-spot="${n}"]`), r = b.getBoundingClientRect();
  for (let y = r.top + 4; y < r.bottom - 2; y += 6) for (let x = r.left + 4; x < r.right - 2; x += 6) { const e = document.elementFromPoint(x, y); if (e && b.contains(e)) return [x, y]; }
  return null; }"""
# Touch events sent straight to a secret spot: [[type, dx, dy], ...] measured from the middle of the spot.
TOUCH = """([n, steps]) => { const b = document.querySelector(`#spots .spot[data-spot="${n}"]`), r = b.getBoundingClientRect(), x0 = r.left + r.width / 2, y0 = r.top + r.height / 2;
  for (const [type, dx, dy] of steps) b.dispatchEvent(new PointerEvent(type, {clientX: x0 + dx, clientY: y0 + dy, pointerType: 'touch', pointerId: 7, isPrimary: true, bubbles: true, cancelable: true})); }"""


def clamp(v, a, b):
    return max(a, min(b, v))


def drag(p, a, b, steps=14):
    """Presses at a, slides to b's x along the same height, and lets go. Returns the scene just before letting go."""
    p.mouse.move(a[0], a[1])
    p.mouse.down()
    p.mouse.move(b[0], a[1], steps=steps)
    during = p.evaluate(SNAP)
    p.mouse.up()
    return during


def check_parade(tr, fx):
    """Everyone ends at its own place nearest the finger (fx is 0 to 1), resting."""
    for a in tr[-1]["animals"]:
        assert a["state"] != "move", (a["id"], "still travelling")
        if a.get("roost") is not None:
            continue  # a bat with a roost only visits, then goes home to hang up again
        want = clamp(fx, a["low"], a["high"]) + a["spacing"] * a["index"]
        assert abs(a["x"] - want) <= 0.3 * a["size"] / a["W"], (a["id"], a["x"], want)


@test
def follow_finger_rules(browser, base):
    """Which drags count: clearly sideways starts the parade, up-and-down is left to the page."""
    s = Session(browser, base, demo=True)
    p = s.open()
    r = p.evaluate("""async () => { const m = await import('./js/follow-finger.js');
      return {k: [m.dragKind(20, 3), m.dragKind(-40, 5), m.dragKind(8, 2), m.dragKind(3, 20), m.dragKind(20, 12), m.dragKind(12, 14)], line: m.FOLLOW_LINE,
              touch: getComputedStyle(document.getElementById('spots')).touchAction}; }""")
    assert r["k"] == ["follow", "follow", "wait", "scroll", "wait", "scroll"], r["k"]
    assert r["line"] == "The animals are following you."
    assert r["touch"] == "pan-y", "sliding up and down on the ground still scrolls the page"
    s.assert_no_console_errors()
    s.close()


@test
def follow_finger_parade(browser, base):
    s = Session(browser, base, demo=True, day=20803, manual_clock=True)
    p = s.open()
    p.wait_for_selector("#spots .spot")
    f0 = p.evaluate(SNAP)["follow"]
    assert f0 == {"active": False, "x": None, "sends": 0, "drags": 0}, f0
    a, b = p.evaluate(FREE_POINT, 0), p.evaluate(FREE_POINT, 3)
    assert a and b, "a secret spot is covered everywhere"
    land = p.evaluate("(() => { const r = document.getElementById('critterCanvas').getBoundingClientRect(); return [r.left, r.width]; })()")
    moved = False
    sends = 0
    for n, (start, stop) in enumerate(((a, b), (b, a)), 1):
        during = drag(p, start, stop)
        f = during["follow"]
        assert f["active"] and f["drags"] == n, f
        # Not on every tiny move of the finger, but often enough to keep up with it.
        assert 2 <= f["sends"] - sends <= 14, (f, sends)
        after = p.evaluate(SNAP)
        sends = after["follow"]["sends"]
        assert not after["follow"]["active"] and after["follow"]["drags"] == n
        want = (stop[0] - land[0]) / land[1]
        assert abs(after["follow"]["x"] - want) < 0.01, (after["follow"], want)
        # A parade is not a secret spot.
        assert after["found"] == [] and after["cmd"] is None, (after["found"], after["cmd"])
        assert p.inner_text("#spotsLine") == "Secret spots found: 0 of 4"
        assert p.inner_text("#spotToast") == "The animals are following you."
        tr = p.evaluate(SETTLE, [40, 1.5])
        moved = moved or any(x["state"] == "move" for t in tr for x in t["animals"])
        check_parade(tr, after["follow"]["x"])
        assert all(x["trick"] is None for t in tr for x in t["animals"]), "no show at the end of a parade"
        p.wait_for_timeout(450)
    assert moved, "nobody followed the finger"
    assert p.evaluate(SNAP)["found"] == []
    # A plain tap on a secret spot afterwards still counts.
    pt = p.evaluate(FREE_POINT, 1)
    assert pt
    p.mouse.click(pt[0], pt[1])
    assert p.evaluate(SNAP)["found"] == [1]
    assert p.inner_text("#spotsLine") == "Secret spots found: 1 of 4"
    s.assert_no_console_errors()
    s.close()


@test
def follow_finger_off_when_still(browser, base):
    s = Session(browser, base, demo=True, day=20803, manual_clock=True)
    p = s.open()
    p.wait_for_selector("#spots .spot")
    p.evaluate("import('./js/state.js').then(m => { m.S.calm = true; })")
    a, b = p.evaluate(FREE_POINT, 0), p.evaluate(FREE_POINT, 3)
    assert a and b
    before = p.evaluate(SNAP)
    during = drag(p, a, b)
    assert during["follow"] == before["follow"] == {"active": False, "x": None, "sends": 0, "drags": 0}, during["follow"]
    after = p.evaluate(SNAP)
    assert [(x["id"], x["x"], x["state"]) for x in after["animals"]] == [(x["id"], x["x"], x["state"]) for x in before["animals"]], "kept still"
    assert after["found"] == []
    s.assert_no_console_errors()
    s.close()


@test
def follow_finger_touch_scroll_and_places(browser, base):
    """With a finger: up-and-down is not a parade, and a parade is not a swipe to the next place."""
    s = Session(browser, base, places=["pdx", "lisbon"], touch=True)
    p = s.open()
    p.wait_for_selector("#spots .spot")
    # Mostly up and down: the try ends there, even if the finger then wanders sideways.
    p.evaluate(TOUCH, [1, [["pointerdown", 0, 0], ["pointermove", 2, 40], ["pointermove", 90, 60], ["pointerup", 90, 60]]])
    f = p.evaluate(SNAP)["follow"]
    assert f["drags"] == 0 and f["sends"] == 0 and not f["active"], f
    # The page taking the touch for a scroll ends it too.
    p.evaluate(TOUCH, [1, [["pointerdown", 0, 0], ["pointercancel", 0, 30], ["pointermove", 90, 0], ["pointerup", 40, 0]]])
    assert p.evaluate(SNAP)["follow"]["drags"] == 0
    assert p.inner_text("#placeName") == "Portland"  # (neither try above is far enough sideways to be a swipe to the next place)
    # Clearly sideways: one parade. The tiny move in the middle is skipped.
    p.evaluate(TOUCH, [1, [["pointerdown", 0, 0], ["pointermove", 10, 1], ["pointermove", 30, 2], ["pointermove", 34, 2], ["pointermove", 120, 3], ["pointerup", 120, 3]]])
    f = p.evaluate(SNAP)
    assert f["follow"]["drags"] == 1 and f["follow"]["sends"] == 2 and not f["follow"]["active"], f["follow"]
    assert f["found"] == []
    p.wait_for_timeout(400)
    assert p.inner_text("#placeName") == "Portland", "a parade does not change the place"
    s.assert_no_console_errors()
    s.close()
