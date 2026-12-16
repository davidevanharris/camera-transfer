"""Animal movement: each animal moves in its own way for the weather, slowly by default, with a speed slider."""
import json
from harness import test, Session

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
    assert r["perAnimal"] == r["animals"] == 35, "every animal moves differently in the same weather"
    assert r["kinds"] == 8 and r["weathers"] == 10
    assert r["same"]
    # The same numbers as the iPhone app for one reference pose.
    assert abs(r["ref"]["dx"] - 0.6072) < 0.001 and abs(r["ref"]["rotation"] - 3.3618) < 0.001, r["ref"]
    assert r["names"] == ["Very slow", "Gentle (the usual speed)", "Fast"]
    s.close()


@test
def motion_in_the_scene(browser, base):
    s = Session(browser, base, demo=True)
    p = s.open()
    p.wait_for_function("[...document.querySelectorAll('#animals .critter .sprite')].some(e => e.style.transform)")
    grab = "() => [...document.querySelectorAll('#animals .critter .sprite')].map(e => e.style.transform)"
    a = p.evaluate(grab); p.wait_for_timeout(700); b = p.evaluate(grab)
    assert len(a) >= 2 and all(a) and a != b, "the animals move"
    assert len(set(b)) == len(b), "no two animals move alike"
    # The haze over a far animal moves with it.
    pairs = p.evaluate("() => [...document.querySelectorAll('#animals .critter')].filter(e => e.querySelector('.haze')).map(e => [e.querySelector('.sprite').style.transform === e.querySelector('.haze').style.transform])")
    assert all(x[0] for x in pairs)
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
    p.check("#calm")
    assert p.is_disabled("#speed")
    p.wait_for_function("[...document.querySelectorAll('#animals .critter .sprite')].every(e => !e.style.transform)")
    s.close()


@test
def motion_respects_reduced_motion(browser, base):
    s = Session(browser, base, demo=True, reduced=True)
    p = s.open()
    p.wait_for_timeout(500)
    assert p.evaluate("[...document.querySelectorAll('#animals .critter .sprite')].every(e => !e.style.transform)")
    s.close()


@test
def every_kind_has_its_own_outfit(browser, base):
    """No two kinds of animal wear or do the same thing in the same weather, and the scene says what each one is doing."""
    s = Session(browser, base, demo=True)
    p = s.open()
    r = p.evaluate("""async () => { const b = await import('./js/brain.js'); const kinds = Object.keys(b.OUTFITS);
      return {kinds: kinds.length, tens: kinds.every(k => b.OUTFITS[k].length === 10),
              distinct: %s.every(m => new Set(kinds.map(k => b.poseFor(k, m))).size === kinds.length)}; }""" % json.dumps(MOODS))
    assert r == {"kinds": 8, "tens": True, "distinct": True}, r
    labels = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.getAttribute('aria-label'))")
    assert len(set(l.split(',', 1)[1] for l in labels)) == len(labels) or len(labels) < 2, labels
    s.close()
