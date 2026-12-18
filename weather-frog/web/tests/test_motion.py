"""Animal movement: each animal moves in its own way for the weather, slowly by default, with a speed slider."""
import json
from harness import test, Session
from test_app import SCENE_CANVAS, SCENE_NOW

MOODS = ["sunny", "clearNight", "cloudy", "foggy", "rainy", "stormy", "snowy", "windy", "hot", "cold"]


@test
def motion_model(browser, base):
    """The numbers: subtle, different for every kind and every weather, steady per animal."""
    s = Session(browser, base, demo=True)
    p = s.open()
    r = p.evaluate("""async () => {
      const m = await import('./js/motion.js'), a = await import('./js/animals.js');
      const moods = %s, kinds = Object.keys(m.MANNER), max = {dx: 0, dy: 0, rot: 0, sx: 0, sy: 0};
      for (const k of kinds) for (const mood of moods) for (let i = 0; i < 400; i++) {
        const q = m.pose(k, k + '-1', mood, i * 0.173);
        max.dx = Math.max(max.dx, Math.abs(q.dx)); max.dy = Math.max(max.dy, Math.abs(q.dy)); max.rot = Math.max(max.rot, Math.abs(q.rotation));
        max.sx = Math.max(max.sx, Math.abs(q.scaleX - 1)); max.sy = Math.max(max.sy, Math.abs(q.scaleY - 1));
      }
      const key = (q) => JSON.stringify(q);
      const perMood = new Set(moods.map((mood) => key(m.pose('Panda', 'panda-giant', mood, 3.3)))).size;
      const perAnimal = new Set(a.SPECIES.map((sp) => key(m.pose(sp.kind, sp.id, 'rainy', 12.5)))).size;
      return {max, perMood, perAnimal, animals: a.SPECIES.length, kinds: new Set(kinds.map((k) => m.MANNER[k].join())).size,
              weathers: new Set(moods.map((x) => JSON.stringify(m.WEATHER[x]))).size,
              same: key(m.pose('Sloth', 'sloth-brown', 'rainy', 12.5)) === key(m.pose('Sloth', 'sloth-brown', 'rainy', 12.5)),
              ref: m.pose('Sloth', 'sloth-brown', 'rainy', 12.5), names: [m.speedName(0.25), m.speedName(1), m.speedName(3)]};
    }""" % json.dumps(MOODS))
    assert r["max"]["dx"] <= 8 and r["max"]["dy"] <= 20 and r["max"]["rot"] <= 13, r["max"]
    assert r["max"]["sx"] <= 0.05 and r["max"]["sy"] <= 0.09, r["max"]
    assert r["perMood"] == 10, "one animal answers each weather differently"
    assert r["perAnimal"] == r["animals"] == 32, "every animal moves differently in the same weather"
    assert r["kinds"] == 8 and r["weathers"] == 10
    assert r["same"]
    # The same numbers as the iPhone app for one reference pose.
    assert abs(r["ref"]["dx"] - 0.6072) < 0.001 and abs(r["ref"]["rotation"] - 3.3618) < 0.001, r["ref"]
    assert r["names"] == ["Very slow", "Gentle (the usual speed)", "Fast"]
    s.close()


@test
def motion_in_the_scene(browser, base):
    s = Session(browser, base, demo=True, day=20805)  # two animals
    p = s.open()
    # The live clock runs at about real time and the picture changes.
    p.wait_for_function("window.__wfScene().t > 0.3")
    a, c = p.evaluate(SCENE_NOW), p.evaluate(SCENE_CANVAS)
    p.wait_for_timeout(700)
    b = p.evaluate(SCENE_NOW)
    assert 0.3 < b["t"] - a["t"] < 2, (a["t"], b["t"])
    assert p.evaluate(SCENE_CANVAS) != c, "the animals move"
    rate1 = (b["t"] - a["t"]) / 0.7
    # Stepped by hand, the animals do things and go places, each in its own way.
    p.evaluate("window.__wfClock.auto = false")
    tr = p.evaluate("([n, dt]) => { const out = []; for (let i = 0; i < n; i++) { window.__wfClock.step(dt); out.push(window.__wfScene()); } return out; }", [400, 0.1])
    for k in range(2):
        xs = [x["animals"][k]["x"] for x in tr]
        states = {x["animals"][k]["state"] for x in tr}
        assert max(xs) - min(xs) > 0.01 and len(states) >= 2, (k, min(xs), max(xs), states)
    assert [x["animals"][0]["x"] for x in tr] != [x["animals"][1]["x"] for x in tr], "no two animals move alike"
    p.evaluate("window.__wfClock.auto = true")
    # Slider: default is the gentle speed; it can be changed by keyboard, is remembered, and is off while the scene is kept still.
    p.click("#t-places"); p.click("#openSettings")
    p.wait_for_selector("#speed", state="visible")
    assert p.input_value("#speed") == "1" and p.inner_text("#speedName") == "Gentle (the usual speed)"
    box = p.locator("#speed").bounding_box()
    assert box["height"] >= 44, box
    p.focus("#speed"); p.keyboard.press("End")
    assert p.input_value("#speed") == "3" and p.inner_text("#speedName") == "Fast"
    assert p.get_attribute("#speed", "aria-valuetext") == "Fast"
    assert p.evaluate("JSON.parse(localStorage.getItem('wf-speed'))") == 3
    # At Fast the scene clock runs about three times as fast.
    p.click("#settingsBack"); p.click("#t-forecast")
    a = p.evaluate(SCENE_NOW); p.wait_for_timeout(700); b = p.evaluate(SCENE_NOW)
    assert (b["t"] - a["t"]) / 0.7 > 1.8 * rate1, (rate1, (b["t"] - a["t"]) / 0.7)
    p.click("#t-places"); p.click("#openSettings")
    p.check("#calm")
    assert p.is_disabled("#speed")
    p.click("#settingsBack"); p.click("#t-forecast")
    p.wait_for_timeout(200)
    a, c = p.evaluate(SCENE_NOW), p.evaluate(SCENE_CANVAS)
    p.wait_for_timeout(600)
    assert p.evaluate(SCENE_NOW) == a and p.evaluate(SCENE_CANVAS) == c, "kept still"
    s.close()


@test
def motion_respects_reduced_motion(browser, base):
    s = Session(browser, base, demo=True, reduced=True)
    p = s.open()
    p.wait_for_timeout(500)
    a, c = p.evaluate(SCENE_NOW), p.evaluate(SCENE_CANVAS)
    assert c and c[1] > 500, "the animals are drawn"
    # Reduce Motion no longer freezes the animals (the "Keep the scene still" switch does that): time passes and the picture changes.
    p.wait_for_timeout(1500)
    assert p.evaluate(SCENE_NOW)["t"] > a["t"] and p.evaluate(SCENE_CANVAS) != c
    s.close()
