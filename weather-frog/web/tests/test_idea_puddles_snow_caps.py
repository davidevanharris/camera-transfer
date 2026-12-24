"""Puddles and snow caps: in rain a few faint puddles lie on the ground and a hop that lands in one splashes;
in snow a small white cap builds on a resting animal's head and flies off when it jumps."""
from harness import test
from test_batch4 import demo

GROUND = "window.__wfScene().ground"
# Steps the scene and keeps only what these tests read.
STEPS = """([n, dt]) => { const out = []; for (let i = 0; i < n; i++) { window.__wfClock.step(dt); const s = window.__wfScene();
  out.push({ g: s.ground, bits: s.bits, props: s.props, a: s.animals.map((a) => ({ state: a.state, airborne: a.airborne })) }); } return out; }"""
# Stands the first animal in the first puddle and makes it hop on the spot.
HOP_IN_PUDDLE = """async () => { const sc = (await import('./js/scene.js')).sceneNow(), m = await import('./js/puddles-snow-caps.js'), w = sc.world, c = w.chars[0];
  const q = m.puddlePlace(w, w.puddles[0]); c.plan = null; c.wait = 5; c.vx = 0; c.vy = 0; c.y = 0; c.airborne = false; c.hopping = false; c.x = q.x; c.jump(0.5); return c.airborne; }"""
# Gives the first animal a snow cap and makes it hop on the spot.
HOP_WITH_CAP = """async () => { const sc = (await import('./js/scene.js')).sceneNow(), c = sc.world.chars[0]; c.plan = null; c.wait = 5; c.vx = 0; c.vy = 0; c.y = 0; c.airborne = false; c.hopping = false; c.cap = 0.8; c.jump(0.5); return c.airborne; }"""
INFO = "import('./js/scene.js').then((m) => m.sceneNow().world.info())"


@test
def idea_puddles_lie_in_the_rain(browser, base):
    s, p = demo(browser, base, 20800, "rainy")   # one glass frog, a hopper
    g = p.evaluate(GROUND)
    assert 3 <= g["puddles"] <= 4 and g["drawn"], g
    a = p.evaluate("window.__wfScene().animals[0]")
    lo, hi = min(a["low"], a["high"]), max(a["low"], a["high"])
    assert all(q and lo - 1e-6 <= q["x"] <= hi + 1e-6 and 0 < q["half"] < 0.5 for q in g["places"]), (g["places"], lo, hi)
    info = p.evaluate(INFO)
    assert all(f["puddles"] == g["puddles"] and f["cap"] == 0 for f in info), info
    # The same day lays the same puddles again (seeded, no clock and no dice of its own).
    s2, p2 = demo(browser, base, 20800, "rainy")
    assert p2.evaluate(GROUND)["places"] == g["places"]
    s2.close()
    # Storms have them too; dry weather has none.
    p.click("[data-mood=stormy]"); p.wait_for_function("window.__wfScene().mood === 'stormy'")
    assert 3 <= p.evaluate(GROUND)["puddles"] <= 4
    for mood in ("sunny", "snowy"):
        p.click(f"[data-mood={mood}]"); p.wait_for_function(f"window.__wfScene().mood === '{mood}'")
        g0 = p.evaluate(GROUND)
        assert g0["puddles"] == 0 and not g0["drawn"], (mood, g0)
    s.assert_no_console_errors()
    s.close()


@test
def idea_puddle_splashes_when_a_hop_lands_in_it(browser, base):
    s, p = demo(browser, base, 20800, "rainy")
    r = p.evaluate("""async () => { const m = await import('./js/puddles-snow-caps.js'), q = { x: 100, y: 300, rx: 20, ry: 3, size: 80 };
      return [m.inPuddle(q, 100, 300, 80), m.inPuddle(q, 119, 300, 80), m.inPuddle(q, 121, 300, 80), m.inPuddle(q, 100, 340, 80), m.inPuddle(null, 100, 300, 80)]; }""")
    assert r == [True, True, False, False, False], r
    before = p.evaluate(GROUND)["splashes"]
    assert p.evaluate(HOP_IN_PUDDLE), "the frog should be in the air"
    tr = p.evaluate(STEPS, [40, 0.05])
    assert tr[-1]["g"]["splashes"] > before, (before, tr[-1]["g"])
    assert any("water" in x["bits"] for x in tr), "landing in a puddle throws up water"
    s.assert_no_console_errors()
    s.close()


@test
def idea_puddles_are_calm_with_reduced_motion_and_hidden_in_lifelike(browser, base):
    # Reduced motion: the puddles lie there, and landing in one makes no splash.
    s, p = demo(browser, base, 20800, "rainy", reduced=True)
    g = p.evaluate(GROUND)
    assert 3 <= g["puddles"] <= 4 and g["quiet"], g
    p.evaluate(HOP_IN_PUDDLE)
    tr = p.evaluate(STEPS, [40, 0.05])
    assert all(x["g"]["splashes"] == 0 for x in tr), "no splash with reduced motion"
    s.close()
    # Lifelike: the landscape is a photograph, so no puddle is painted on it.
    s, p = demo(browser, base, 20800, "rainy", extra_storage={"wf-art": "photo"})
    assert p.evaluate("window.__wfScene().set") == "photo"
    g = p.evaluate(GROUND)
    assert 3 <= g["puddles"] <= 4 and not g["drawn"], g
    s.close()


@test
def idea_snow_cap_builds_on_a_resting_head_and_flies_off(browser, base):
    s, p = demo(browser, base, 20800, "snowy")
    assert p.evaluate(GROUND)["caps"] == [0]
    tr = p.evaluate(STEPS, [600, 0.05])   # half a minute of snow
    caps = [x["g"]["caps"][0] for x in tr]
    assert all(0 <= c <= 1 for c in caps), (min(caps), max(caps))
    assert max(caps) > 0.1, f"a resting animal grows a snow cap (largest was {max(caps)})"
    # It only ever grows while the animal rests on the ground, and slowly.
    for i in range(1, len(tr)):
        if caps[i] > caps[i - 1] + 1e-9:
            was, now = tr[i - 1]["a"][0], tr[i]["a"][0]   # (a step is three ticks: it rested at one end of it)
            assert was["state"] in ("rest", "sleep") or now["state"] in ("rest", "sleep"), (i, was, now)
            assert not (was["airborne"] and now["airborne"]), (i, was, now)
            assert caps[i] - caps[i - 1] <= 0.05 / 8 + 1e-6, (i, caps[i - 1], caps[i])
    # A jump sends it flying: the cap is gone, white lumps fly, and they are soon gone too.
    thrown = p.evaluate(GROUND)["capsThrown"]
    assert p.evaluate(HOP_WITH_CAP)
    one = p.evaluate(STEPS, [1, 0.05])[0]["g"]
    assert one["caps"][0] == 0 and one["capsThrown"] == thrown + 1 and one["snowBits"] >= 4, one
    assert p.evaluate(INFO)[0]["cap"] == 0
    later = p.evaluate(STEPS, [30, 0.05])[-1]["g"]
    assert later["snowBits"] == 0, later
    # When the snow stops, a cap melts away.
    p.evaluate("import('./js/scene.js').then((m) => { m.sceneNow().world.chars[0].cap = 0.6; })")
    assert p.evaluate(INFO)[0]["cap"] == 0.6
    p.click("[data-mood=sunny]"); p.wait_for_function("window.__wfScene().mood === 'sunny'")
    melted = p.evaluate(STEPS, [40, 0.05])[-1]["g"]
    assert melted["caps"][0] == 0, melted
    s.assert_no_console_errors()
    s.close()


@test
def idea_snow_cap_melts_quietly_with_reduced_motion(browser, base):
    s, p = demo(browser, base, 20800, "snowy", reduced=True)
    p.evaluate(HOP_WITH_CAP)
    tr = p.evaluate(STEPS, [40, 0.05])
    assert all(x["g"]["capsThrown"] == 0 and x["g"]["snowBits"] == 0 for x in tr), "nothing flies with reduced motion"
    assert tr[-1]["g"]["caps"][0] < 0.8
    s.close()
