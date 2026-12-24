"""Fetch the hat: a hat that is knocked off stays on the ground where it lands (it no longer fades after 1.6 s);
the animal walks over, dips its head and puts it back on. Scene time is stepped with window.__wfClock (no sleeping)."""
from harness import test
from test_batch4 import demo, frames, SNAP, TRACE, STATES

MARA = "capy-mara"   # day 20801: one Patagonian mara, a walker that jumps when it is touched
KIND = {"sunny": "hat", "rainy": "leaf", "snowy": "scarf", "clearNight": "nightcap"}
# The hats on the ground just now, read from the engine itself.
HATS = """async () => { const sc = (await import('./js/scene.js')).sceneNow();
  return sc.world.props.map((p) => ({ kind: p.kind, x: p.x, y: p.y, rot: p.rot, t: p.t, held: !!p.held, owner: p.owner ? p.owner.id : null, ground: p.ground, s: p.s })); }"""
# Steps 0.1 s at a time until the animal wears its accessory while resting, or `limit` seconds run out.
WEAR = """([id, limit]) => { for (let i = 0; i < limit * 10; i++) { window.__wfClock.step(0.1);
  const a = window.__wfScene().animals.find((k) => k.id === id); if (a.accessory && a.state === 'rest' && !a.airborne) return true; } return false; }"""


def knock_off(p, aid=MARA):
    """Lets the animal put its accessory on, then touches it: it jumps and the accessory falls."""
    assert p.evaluate(WEAR, [aid, 30]), "it never put its accessory on"
    p.locator(f'#animals .critter[data-id="{aid}"]').dispatch_event("pointerdown")
    p.evaluate("window.__wfClock.step(0.05)")


@test
def hat_waits_on_the_ground_and_is_fetched(browser, base):
    s, p = demo(browser, base, 20801)
    knock_off(p)
    a = next(k for k in p.evaluate(SNAP)["animals"] if k["id"] == MARA)
    hats = p.evaluate(HATS)
    assert not a["accessory"] and a["fetched"] == 0, a
    assert len(hats) == 1 and hats[0]["kind"] == "hat" and hats[0]["held"] and hats[0]["owner"] == MARA, hats
    # Step until it is back on (30 s is far longer than the walk), keeping the hat's place at every step.
    tr, where = [], []
    for _ in range(300):
        tr += p.evaluate(TRACE, [1, 0.1])
        where.append(p.evaluate(HATS))
        if frames(tr[-1:], MARA)[0]["fetched"]:
            break
    fr = frames(tr, MARA)
    assert fr[-1]["fetched"] == 1 and fr[-1]["accessory"], ("the mara never fetched its hat", fr[-1])
    assert all(f["state"] in STATES for f in fr)
    # There is always exactly one hat: on the ground or on the head, never neither and never both.
    for i, (f, x) in enumerate(zip(fr, tr)):
        assert f["accessory"] != (x["props"] == 1) and x["props"] <= 1, (i, f["accessory"], x["props"])
    # It did not simply pop back: the animal took the steps of a fetch, and the dip came last.
    seen = [f["fetch"] for f in fr if f["fetch"]]
    assert "dip" in seen, seen
    assert "walk" not in seen[seen.index("dip"):], seen
    dip = next(i for i, f in enumerate(fr) if f["fetch"] == "dip")
    assert fr[dip]["state"] == "eat" and not fr[dip]["airborne"], fr[dip]   # head down, feet on the ground
    # Once it has landed, the hat lies still, flat-ish and fully on the ground until it is picked up.
    lying = [h[0] for h in where[:-1] if h and h[0]["t"] > 1.5]
    for h in lying:
        assert h["held"] and abs(h["y"] - (h["ground"] - h["s"] * 0.2)) < 1e-6 and abs(h["x"] - lying[0]["x"]) < 1e-6, h
    # The animal is at the hat when it dips (within the reach the engine allows, plus the step it stops short).
    hx = where[dip][0]["x"] if where[dip] else where[dip - 1][0]["x"]
    W, size = fr[dip]["W"], fr[dip]["size"]
    assert abs(fr[dip]["x"] * W - hx) <= size * 0.7, (fr[dip]["x"] * W, hx, size)
    if abs(fr[0]["x"] * W - hx) > size * 0.75:
        assert any(f["state"] == "move" for f in fr[:dip]), "the hat was a walk away, but the mara did not walk"
    # Picking up a hat is not a meal: the name tag never says "eating" for it.
    assert all(not f["caption"] for f in fr if f["fetch"] == "dip"), [f["caption"] for f in fr if f["fetch"] == "dip"]
    # Afterwards life goes on as before: the hat stays on and nothing is left on the ground.
    after = p.evaluate(TRACE, [50, 0.1])
    assert all(f["accessory"] and f["fetch"] is None and f["fetched"] == 1 for f in frames(after, MARA))
    assert all(x["props"] == 0 for x in after)
    s.assert_no_console_errors()
    s.close()


# Slides the fallen hat along the ground to two body sizes from its animal, on the side with more room.
FAR = """async (id) => { const sc = (await import('./js/scene.js')).sceneNow(), w = sc.world, c = w.chars.find((k) => k.id === id), h = w.props[0];
  h.x = c.x + (c.x < w.W / 2 ? 1 : -1) * c.size * 2; h.vx = 0; return h.x; }"""


@test
def a_hat_far_away_is_walked_to(browser, base):
    s, p = demo(browser, base, 20801)
    knock_off(p)
    p.evaluate(FAR, MARA)
    x0 = next(k for k in p.evaluate(SNAP)["animals"] if k["id"] == MARA)["x"]
    p.evaluate("window.__wfClock.step(1.2)")   # the hat has landed and lies still (kept inside the picture)
    hx = p.evaluate(HATS)[0]["x"]
    tr = []
    for _ in range(300):
        tr += p.evaluate(TRACE, [1, 0.1])
        if frames(tr[-1:], MARA)[0]["fetched"]:
            break
    fr = frames(tr, MARA)
    assert fr[-1]["fetched"] == 1 and fr[-1]["accessory"] and tr[-1]["props"] == 0, ("the mara never fetched its hat", fr[-1])
    dip = next(i for i, f in enumerate(fr) if f["fetch"] == "dip")
    W, size = fr[dip]["W"], fr[dip]["size"]
    assert abs(x0 * W - hx) > size * 0.75, "the hat was not moved away"
    assert any(f["state"] == "move" for f in fr[:dip]), "the mara did not walk to its hat"
    assert abs(fr[dip]["x"] * W - hx) <= size * 0.7 and not fr[dip]["airborne"], (fr[dip]["x"] * W, hx, size)
    assert all(f["state"] in STATES for f in fr)
    s.assert_no_console_errors()
    s.close()


@test
def every_kind_of_accessory_is_fetched(browser, base):
    s, p = demo(browser, base, 20801)
    for mood, kind in KIND.items():
        p.click(f"[data-mood={mood}]")
        p.wait_for_function(f"window.__wfScene().mood === '{mood}'")
        before = next(k for k in p.evaluate(SNAP)["animals"] if k["id"] == MARA)["fetched"]
        knock_off(p)
        hats = p.evaluate(HATS)
        assert [h["kind"] for h in hats] == [kind] and hats[0]["held"], (mood, hats)
        # Well past the old 1.6 s: the accessory is still there, on the ground or already back on the head.
        tr = p.evaluate(TRACE, [300, 0.1])
        fr = frames(tr, MARA)
        assert all(f["accessory"] != (x["props"] == 1) for f, x in zip(fr, tr)), (mood, "an accessory vanished or doubled")
        assert fr[-1]["accessory"] and fr[-1]["fetched"] == before + 1 and tr[-1]["props"] == 0, (mood, fr[-1])
    # New weather tidies up: a hat left lying is cleared away, nobody goes looking for it, and the new accessory goes on at the next rest.
    p.click("[data-mood=sunny]")
    p.wait_for_function("window.__wfScene().mood === 'sunny'")
    knock_off(p)
    p.evaluate("window.__wfClock.step(0.5)")
    assert p.evaluate(SNAP)["props"] == 1
    p.click("[data-mood=rainy]")
    p.wait_for_function("window.__wfScene().mood === 'rainy'")
    assert p.evaluate(SNAP)["props"] == 0
    count = next(k for k in p.evaluate(SNAP)["animals"] if k["id"] == MARA)["fetched"]
    tr = p.evaluate(TRACE, [150, 0.1])
    fr = frames(tr, MARA)
    assert all(f["fetch"] is None and f["fetched"] == count for f in fr) and all(x["props"] == 0 for x in tr)
    assert any(f["accessory"] for f in fr), "the leaf umbrella never went on after the weather changed"
    s.assert_no_console_errors()
    s.close()


@test
def hat_rules(browser, base):
    """The small rules in js/fetch-the-hat.js, tried on their own."""
    s, p = demo(browser, base, 20801)
    r = p.evaluate("""async () => {
      const m = await import('./js/fetch-the-hat.js');
      const world = { props: [], chars: [] };
      const mara = { world, flyer: false, hung: false, shape: 'quad', restCell: 6, accessoryOn: false };
      world.chars.push(mara);
      const hat = m.keepHat(mara, { t: 0, x: 50, y: 20, vx: 30, vy: 5, vr: 2, rot: 1, s: 10, ground: 100 });
      const bird = m.keepHat({ world, flyer: true, shape: 'bird' }, { t: 0 }), snake = m.keepHat({ world, flyer: false, shape: 'snake' }, { t: 0 });
      world.props.push(hat);
      const out = { held: !!hat.held, mine: m.hatOf(mara) === hat, bird: !!bird.held, snake: !!snake.held };
      // Nobody's prop fades as it always did; a held hat does not.
      out.loose = [m.hatAlpha({ t: 0.2 }), m.hatAlpha({ t: 1.1 }), m.hatStays({ t: 1.59 }), m.hatStays({ t: 1.61 })];
      hat.t = 0.5; m.hatsStep(world, 1 / 60); out.falling = [hat.vx, hat.y];           // still in the air: left alone
      hat.t = 8; for (let i = 0; i < 120; i++) m.hatsStep(world, 1 / 60);
      out.lying = { y: hat.y, vx: hat.vx, vy: hat.vy, vr: hat.vr, rot: hat.rot, stays: m.hatStays(hat), alpha: m.hatAlpha(hat) };
      // Left for a very long time it fades after all, over its last second.
      hat.t = m.FETCH.giveUp + 0.1; m.hatsStep(world, 1 / 60);
      out.gaveUp = { held: !!hat.held, t: hat.t, stays: m.hatStays(hat), mine: m.hatOf(mara) };
      // A hat whose animal has left the scene is not kept either.
      const lost = m.keepHat(mara, { t: 3, x: 0, y: 0, vx: 0, vy: 0, vr: 0, rot: 0, s: 10, ground: 100 });
      world.props.push(lost); world.chars.length = 0; m.hatsStep(world, 1 / 60);
      out.lost = !!lost.held;
      out.times = m.FETCH;
      return out;
    }""")
    assert r["held"] and r["mine"] and not r["bird"] and not r["snake"], r
    assert r["loose"][0] == 1 and abs(r["loose"][1] - 0.5) < 1e-9 and r["loose"][2] is True and r["loose"][3] is False, r["loose"]
    assert r["falling"] == [30, 20], r["falling"]
    ly = r["lying"]
    assert ly["y"] == 98 and ly["vx"] == 0 and ly["vy"] == 0 and ly["vr"] == 0 and abs(ly["rot"]) < 0.01 and ly["stays"] and ly["alpha"] == 1, ly
    g = r["gaveUp"]
    assert not g["held"] and g["mine"] is None and g["stays"] and abs(g["t"] - 0.6) < 1e-9, g
    assert not r["lost"]
    t = r["times"]
    assert t["fade"] == 1.6 and t["dip"] < t["hold"] and t["giveUp"] > 10 and t["stand"] < t["reach"], t
    s.close()
