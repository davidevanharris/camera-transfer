import re
"""Batch 4 tests: the 32 animals and 20 landscapes, who appears each day, the scene's behaviour loop, accessories,
travel styles, groups, hidden spots, the still settings, the grown-up gate, placeholder art and the retired wording.
Scene time is stepped with window.__wfClock (no sleeping)."""
import json, subprocess, sys
from pathlib import Path
from harness import test, Session, ROOT
from test_app import SCENE_CANVAS

ANIMALS = json.load(open(ROOT / "data" / "animals.json", encoding="utf-8"))
LANDS = json.load(open(ROOT / "data" / "landscapes.json", encoding="utf-8"))
BY_ID = {a["id"]: a for a in ANIMALS}
PERM = [0, 7, 13, 3, 16, 10, 5, 18, 1, 12, 8, 15, 2, 19, 6, 11, 4, 17, 9, 14]
M32 = 0xFFFFFFFF


def mulberry32_first(seed):
    """First draw of mulberry32(seed), written out separately in Python so the JS can be checked against it."""
    imul = lambda a, b: (a * b) & M32
    a = (seed + 0x6D2B79F5) & M32
    t = imul(a ^ (a >> 15), a | 1)
    t ^= (t + imul(t ^ (t >> 7), t | 61)) & M32
    return ((t ^ (t >> 14)) & M32) / 4294967296


def who(day):
    land = LANDS[PERM[day % 20]]
    m = land["animals"]
    count = min(len(m), 1 + int(mulberry32_first(day + 4242) * 3))
    start = (day // 20) % len(m)
    return land["id"], [m[(start + i) % len(m)] for i in range(count)]


# Pinned so the iPhone app can match them exactly (also in reports/web-batch4.md).
PINNED = {
    20800: ("choco", ["glass-manduriacu"]),
    20801: ("patagonia", ["capy-mara"]),
    20802: ("roundisland", ["snake-roundisland"]),
    20803: ("eucalypt", ["koala-nsw", "koala-qld"]),
    20804: ("costarica", ["bluesided"]),
    20805: ("thai", ["bat-painted", "snake-kingcobra"]),
    20820: ("choco", ["glass-balionotus", "glass-nouns", "glass-mashpi"]),
}
# The first mulberry32(day + 4242) draws as the iPhone computes them.
DRAWS = {20800: 0.028446013340726495, 20801: 0.08791722473688424, 20802: 0.10776534187607467, 20803: 0.5253172644879669,
         20804: 0.6744541029911488, 20805: 0.7130720166023821, 20820: 0.765625104540959}
SNAP = "window.__wfScene()"
TRACE = """([n, dt]) => { const out = []; for (let i = 0; i < n; i++) { window.__wfClock.step(dt); out.push(window.__wfScene()); } return out; }"""
SET_DAY = """async (d) => { window.__wfDay = d; const f = await import('./js/forecast.js'), st = await import('./js/state.js'); f.renderScene(st.currentWeather()); }"""
# Steps 0.1 s at a time until at least `least` seconds have passed (followers set off a moment after their leader)
# and nobody is travelling, or `limit` seconds run out. The first entry is from before the first step.
SETTLE = """([limit, least]) => { const out = [window.__wfScene()]; for (let i = 1; i <= limit * 10; i++) { window.__wfClock.step(0.1); const s = window.__wfScene(); out.push(s);
  if (i >= least * 10 && s.animals.every(a => a.state !== 'move')) return out; } return out; }"""
CANVAS = SCENE_CANVAS  # canvas fingerprint, shared with test_app
STATES = {"rest", "move", "eat", "special", "sleep", "hop"}
ACC_CELL = {"sunny": 6, "hot": 6, "rainy": 7, "stormy": 7, "snowy": 8, "cold": 8, "clearNight": 9, "cloudy": 0, "foggy": 0, "windy": 0}
ACC_WORDS = {0: "resting", 6: "tiny sun hat", 7: "leaf umbrella", 8: "scarf and bobble hat", 9: "nightcap"}


def frames(trace, aid):
    """One animal's entries from a trace, in order."""
    return [next(a for a in x["animals"] if a["id"] == aid) for x in trace]


def starts(trace, aid, state="move"):
    """Indexes of the trace entries where the animal enters `state`."""
    fr = frames(trace, aid)
    return [i for i in range(1, len(fr)) if fr[i]["state"] == state and fr[i - 1]["state"] != state]


def spot_target(a, sx):
    """Where an animal stops when sent to sx (0..1): the leader goes as near sx as its group's range allows (low..high),
    each follower stops in its slot, one spacing per place in line to the leader's right."""
    if a.get("roost") is not None:
        return a["roost"]  # a bat only visits the place, then flies home to the branch or leaf where it sleeps
    return min(1.0, max(0.0, min(max(sx, a["low"]), a["high"]) + a["spacing"] * a["index"]))


def engine_spot_target(a, sx):
    """Where critters.js World.sendAll actually sends an animal: the follower's lower bound ignores its slot."""
    return min(1.0, max(0.0, min(max(sx + a["spacing"] * a["index"], a["low"]), a["high"] + a["spacing"] * a["index"])))


def arrival(a, sx):
    """None if the animal stopped in its place for sx. A known engine fault is returned as text; anything else fails the test."""
    want = spot_target(a, sx)
    if near(a, want):
        return None
    assert near(a, engine_spot_target(a, sx)), (a["id"], "stopped somewhere else", a["x"], want)
    return (f"{a['id']} (slot {a['index']}) sent to x={sx:.3f} stops at {a['x']:.3f}, not in its slot at {want:.3f}: "
            f"World.sendAll clamps a follower to the leader's low ({a['low']:.3f}) instead of low + spacing x slot, so it ends up on top of its leader")


def near(a, x):
    """Close enough to x to have arrived (the engine stops within 2% of a body size)."""
    return abs(a["x"] - x) <= (max(1.5, a["size"] * 0.02) + 1.5) / a["W"]


def demo(browser, base, day, mood="sunny", **kw):
    s = Session(browser, base, demo=True, day=day, manual_clock=True, **kw)
    p = s.open()
    if mood != "sunny":
        p.click(f"[data-mood={mood}]")
        p.wait_for_function(f"window.__wfScene() && window.__wfScene().mood === '{mood}'")
    return s, p


def accessory_problems(trace, has):
    """Accessories follow the rest: on after a quiet moment of rest (for weather that has one), kept on while walking, eating or napping, never on hanging bats."""
    out = []
    for aid in [a["id"] for a in trace[0]["animals"]]:
        fr, streak, checked = frames(trace, aid), 0, 0
        for i, f in enumerate(fr):
            if f["rig"] == "bat":
                if f["accessory"]:
                    out.append(f"{aid} is a hanging bat but wears an accessory at frame {i}")
                continue
            streak = streak + 1 if f["state"] == "rest" and not f["airborne"] else 0
            if i and fr[i - 1]["accessory"] and not f["accessory"] and f["state"] == "rest" and fr[i - 1]["state"] == "rest" and f["x"] == fr[i - 1]["x"]:
                out.append(f"ENGINE: {aid} dropped its accessory while it sat still resting at t={trace[i]['t']:.2f} (props {trace[i]['props']})")
                streak = 0  # the engine restarts its rest timer here; do not count the missing accessory twice
            if not has and f["accessory"]:
                out.append(f"{aid} wears an accessory in weather that has none (frame {i})")
            # 2.5 s of rest: long enough that any trip planned in it would already have started (followers wait at most 1 s).
            if has and streak >= 25:
                checked += 1
                if not f["accessory"]:
                    out.append(f"{aid} has rested {streak / 10:.1f} s without its accessory (frame {i})")
        if has and fr[0]["rig"] != "bat" and not checked:
            out.append(f"{aid} never rested long enough to check")
    return out


# ---------------- Who appears ----------------
@test
def who_appears_rule(browser, base):
    s = Session(browser, base, demo=True)
    p = s.open()
    js = p.evaluate("""async () => { const m = await import('./js/animals.js'); const out = {};
      for (let d = 20000; d < 21000; d++) { const x = m.dayPlan(d); out[d] = [x.landscape.id, x.animals.map(a => a.id)]; }
      return {out, perm: m.PERM, n: m.LANDSCAPES.length, a: m.ANIMALS.length}; }""")
    assert js["perm"] == PERM and js["n"] == 20 and js["a"] == 32
    for d in range(20000, 21000):
        land, ids = js["out"][str(d)]
        assert (land, ids) == who(d), (d, land, ids, who(d))
        members = next(l for l in LANDS if l["id"] == land)["animals"]
        assert 1 <= len(ids) <= min(3, len(members)) and len(set(ids)) == len(ids) and all(i in members for i in ids), (d, ids)
    for d, want in PINNED.items():
        assert tuple(js["out"][str(d)]) == (want[0], want[1]), (d, js["out"][str(d)])
    draws = p.evaluate("async (days) => { const m = await import('./js/animals.js'); return days.map(d => m.rng(d + 4242)()); }", list(DRAWS))
    assert draws == list(DRAWS.values()), draws
    # Every 20 days visits all 20 landscapes once.
    assert len({js["out"][str(d)][0] for d in range(20800, 20820)}) == 20
    # The test clock's day (20802 in Los Angeles) shows Round Island.
    s.close()
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    assert p.evaluate("(async () => (await import('./js/animals.js')).todayNumber())()") == 20802
    assert p.evaluate(SNAP)["land"] == "roundisland"
    assert p.inner_text("#landTitle") == "Today's animals come from Round Island, Mauritius"
    # The old hourly roster, kinds rotation and guest are gone from the code.
    code = "".join((ROOT / "js" / f).read_text() for f in ("animals.js", "animalcard.js", "forecast.js", "app.js", "learn.js", "scene.js"))
    for gone in ("roster(", "rosterAt", "KINDS", "todaysGuest", "isFlipped", "Daily guests", "Today's guest"):
        assert gone not in code, gone
    s.close()


@test
def data_modules_match_json(browser, base):
    # The generated modules hold the JSON exactly; the script rebuilds them byte for byte and refuses broken data.
    before = {f: (ROOT / "js" / "data" / f).read_text() for f in ("animals.js", "landscapes.js")}
    r = subprocess.run([sys.executable, str(ROOT / "tools" / "build_data.py")], capture_output=True, text=True)
    assert r.returncode == 0, r.stdout + r.stderr
    after = {f: (ROOT / "js" / "data" / f).read_text() for f in before}
    assert before == after, "js/data is out of date: run tools/build_data.py"
    import tempfile
    with tempfile.TemporaryDirectory() as d:
        bad = [dict(ANIMALS[0], landscape="nowhere")] + ANIMALS[1:]
        Path(d, "a.json").write_text(json.dumps(bad)); Path(d, "l.json").write_text(json.dumps(LANDS))
        r = subprocess.run([sys.executable, str(ROOT / "tools" / "build_data.py"), str(Path(d, "a.json")), str(Path(d, "l.json"))], capture_output=True, text=True)
        assert r.returncode == 1 and "unknown landscape" in r.stdout, r.stdout
    assert (ROOT / "js" / "data" / "animals.js").read_text() == before["animals.js"]


NEEDS = {"quad": {"body", "head", "front", "back"}, "frog": {"body", "arm", "thigh", "shin", "foot"}, "bat": {"body", "wing"},
         "bird": {"body", "wing"}, "snake": {"head", "strip"}}


def load_rigs():
    text = (ROOT / "js" / "data" / "rigs.js").read_text(encoding="utf-8")
    start = text.index("export const RIGS = ") + len("export const RIGS = ")
    return json.loads(text[start:].strip().rstrip(";"))


@test
def placeholder_art(browser, base):
    from PIL import Image
    sprites = ROOT / "sprites"
    rigs = load_rigs()
    assert rigs and set(rigs) <= set(BY_ID), sorted(set(rigs) - set(BY_ID))
    want = {f"{a['id']}.webp" for a in ANIMALS} | {f"land-{l['id']}.webp" for l in LANDS} | {f"{r}-parts.webp" for r in rigs}
    # The "Lifelike" art set: one cut-out picture for each animal, and one picture for each landscape.
    text = (ROOT / "js" / "data" / "photos.js").read_text()
    photos = json.loads(text[text.index("export const PHOTOS = ") + len("export const PHOTOS = "):].strip().rstrip(";"))
    assert set(photos["animals"]) == set(BY_ID) and set(photos["lands"]) == {l["id"] for l in LANDS}, photos
    want |= {f"photo-{a}.webp" for a in photos["animals"]} | {f"photo-land-{l}.webp" for l in photos["lands"]}
    # Lifelike animals that have their own jointed parts (the rest stay one whole picture).
    text = (ROOT / "js" / "data" / "photorigs.js").read_text()
    life = set(json.loads(text[text.index("export const PHOTO_RIGS = ") + len("export const PHOTO_RIGS = "):].strip().rstrip(";")))
    assert life <= set(BY_ID), sorted(life - set(BY_ID))
    assert life, "no lifelike puppets"
    want |= {f"photo-{a}-parts.webp" for a in life}
    have = {f.name for f in sprites.glob("*.webp")}
    assert have == want, (sorted(have - want), sorted(want - have))
    for a in ANIMALS:
        im = Image.open(sprites / f"{a['id']}.webp").convert("RGBA")
        assert im.size in ((1280, 512), (1920, 768)), (a["id"], im.size)
        w = im.size[0]; im = im.resize((1280, 512)) if w != 1280 else im
        assert im.getpixel((2, 2))[3] == 0 and im.getpixel((1277, 509))[3] == 0, a["id"]
    for l in LANDS:
        im = Image.open(sprites / f"land-{l['id']}.webp").convert("RGBA")
        assert im.size == (1200, 800) and im.size[0] / im.size[1] == 1.5
        assert all(im.getpixel((x, y))[3] == 0 for x in range(0, 1200, 97) for y in (0, 60, 120, 170)), f"{l['id']}: top third must be see-through"
        assert im.getpixel((600, 760))[3] >= 240
    # Lifelike pictures, as tools/build_lifelike.py makes them: each animal is a cut-out on a see-through background,
    # each landscape is 1200 x 800 with a top edge that fades out (the app's own sky shows behind it) and solid ground.
    for a in photos["animals"]:
        im = Image.open(sprites / f"photo-{a}.webp").convert("RGBA")
        assert max(im.size) <= 560 and im.getchannel("A").getextrema()[0] < 16, (a, im.size, "a cut-out with a see-through background")
    for l in photos["lands"]:
        im = Image.open(sprites / f"photo-land-{l}.webp").convert("RGBA")
        assert im.size == (1200, 800), (l, im.size)
        assert all(im.getpixel((x, 0))[3] < 16 for x in range(0, 1200, 97)), f"{l}: the top edge must fade out"
        assert im.getpixel((600, 760))[3] >= 240, l
    # Puppet part sheets: every rig has one, every part lies inside it and each body plan has the parts it is built from.
    for rid, rig in rigs.items():
        assert rig["plan"] in NEEDS, (rid, rig["plan"])
        missing = NEEDS[rig["plan"]] - set(rig["parts"])
        assert not missing, (rid, rig["plan"], sorted(missing))
        im = Image.open(sprites / f"{rid}-parts.webp")
        W, H = im.size
        for name, (x, y, w, h) in rig["parts"].items():
            assert w > 0 and h > 0 and x >= 0 and y >= 0 and x + w <= W and y + h <= H, (rid, name, [x, y, w, h], im.size)
    # The app never asks for a drawing that isn't there (animal sheets, part sheets and landscapes).
    s = Session(browser, base, demo=True, manual_clock=True)
    missing, asked = [], set()
    s.page.on("response", lambda r: "/sprites/" in r.url and (asked.add(r.url.rsplit("/", 1)[-1]), r.status >= 400 and missing.append(r.url)))
    p = s.open()
    for d in range(20800, 20820):
        p.evaluate(SET_DAY, d)
    p.wait_for_timeout(300)
    assert not missing, missing
    assert any(n.endswith("-parts.webp") for n in asked), sorted(asked)
    # The same days again in Lifelike: its animal and landscape pictures are asked for, and every one is there.
    p.evaluate("import('./js/scene.js').then(m => m.setArtStyle('photo'))")
    for d in range(20800, 20820):
        p.evaluate(SET_DAY, d)
    p.wait_for_function("document.getElementById('land').classList.contains('haspic')")
    p.wait_for_timeout(300)
    assert not missing, missing
    assert any(n.startswith("photo-land-") for n in asked), sorted(asked)
    assert any(n.startswith("photo-") and not n.startswith("photo-land-") for n in asked), sorted(asked)
    s.close()


# ---------------- The scene ----------------
CRITTERS = """() => { const box = document.getElementById('animals').getBoundingClientRect();
  return [...document.querySelectorAll('#animals .critter')].map(c => { const r = c.getBoundingClientRect();
    return {id: c.dataset.id, label: c.getAttribute('aria-label'), w: r.width, h: r.height, cx: r.left + r.width / 2 - box.left, bottom: r.bottom}; }); }"""


@test
def scene_landscape_picture(browser, base):
    from test_app import TAG_CHECK
    for w in (390, 1180):
        s = Session(browser, base, places=["pdx"], day=20803, width=w, height=844 if w < 900 else 820, manual_clock=True)
        p = s.open()
        p.wait_for_function("document.getElementById('land').classList.contains('haspic')")
        r = p.evaluate("""() => { const land = document.getElementById('land').getBoundingClientRect(), pic = document.getElementById('landPic');
          const pr = pic.getBoundingClientRect();
          return {src: pic.getAttribute('src'), nw: pic.naturalWidth, lw: land.width, pw: pr.width, ph: pr.height, pb: pr.bottom, lb: land.bottom, pt: pr.top,
                  night: pic.classList.contains('night'), feet: [...document.querySelectorAll('#animals .critter')].map(c => c.getBoundingClientRect().bottom),
                  spots: [...document.querySelectorAll('#spots .spot')].map(b => { const q = b.getBoundingClientRect(); return [q.left - land.left, q.width, q.height, b.textContent]; })}; }""")
        assert r["src"] == "sprites/land-eucalypt.webp" and r["nw"] == 1200
        assert abs(r["pw"] - r["lw"]) < 1 and abs(r["ph"] - r["lw"] / 1.5) < 1 and abs(r["pb"] - r["lb"]) < 1, r
        assert not r["night"], "Portland is in daylight in the fixture"
        assert p.inner_text("#landTitle") == "Today's animals come from Gum tree forest, Australia"
        # Animals stand on the ground of the picture (its lower part), not in the sky.
        for f in r["feet"]:
            assert r["pt"] + r["ph"] * 0.45 <= f <= r["lb"], (f, r)
        # Four hidden spots, a quarter of the scene wide each, at the landscape's x positions.
        assert len(r["spots"]) == 4
        for (left, width, height, name), spot in zip(r["spots"], LANDS[3]["spots"]):
            assert abs(width - r["lw"] / 4) < 1 and height >= 44
            assert abs(left + width / 2 - spot["x"] * r["lw"]) < 1
        assert r["spots"][1][3] == "Secret spot: the small creek"
        # The animals are drawn on the canvas (it has ink), with one real button over each.
        assert p.evaluate(CANVAS)[1] > 500
        # Each button is named for its animal, big enough to tap, and stays over its animal as it moves; the name tags stay inside.
        xs = set()
        for k in range(40):
            snap = p.evaluate(SNAP)
            btns = {b["id"]: b for b in p.evaluate(CRITTERS)}
            assert set(btns) == {a["id"] for a in snap["animals"]}
            for a in snap["animals"]:
                b = btns[a["id"]]
                common = BY_ID[a["id"]]["common"]
                assert b["label"].startswith(common + ", ") and b["label"].endswith("Learn more"), b["label"]
                assert b["w"] >= 44 and b["h"] >= 44, b
                assert abs(b["cx"] - a["x"] * a["W"]) <= a["size"] / 2, (k, a["id"], b["cx"], a["x"] * a["W"], a["size"])
                xs.add(round(a["x"], 3))
            t = p.evaluate(TAG_CHECK)
            assert not t["issues"] and not t["over"], (w, k, t)
            p.evaluate("window.__wfClock.step(1.5)")
        assert len(xs) > 4, "the animals moved while the buttons were checked"
        # Keyboard and screen readers: activating an animal's button opens its Learn more screen.
        p.focus("#animals .critter >> nth=0"); p.keyboard.press("Enter")
        p.wait_for_selector("dialog#sheet[open]")
        assert p.inner_text("#sheetTitle") == BY_ID["koala-nsw"]["common"]
        p.keyboard.press("Escape")
        s.shot(f"70-scene-eucalypt-{w}")
        s.assert_no_console_errors()
        s.close()
    # Night: the picture is tinted darker and a resting ground animal puts on its nightcap (hanging bats wear nothing).
    s = Session(browser, base, places=["lisbon"], units="metric", day=20805)
    p = s.open()
    assert p.evaluate("document.getElementById('landPic').classList.contains('night')")
    assert "brightness" in p.evaluate("getComputedStyle(document.getElementById('landPic')).filter")
    assert p.evaluate(SNAP)["mood"] == "clearNight"
    p.wait_for_function("window.__wfScene().animals.some(a => a.id === 'snake-kingcobra' && a.accessory)", timeout=8000)
    assert not any(a["accessory"] for a in p.evaluate(SNAP)["animals"] if a["rig"] == "bat")
    assert all("nightcap" in l for l in p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.getAttribute('aria-label'))"))
    s.shot("71-scene-thai-night-390")
    s.close()


@test
def resting_accessory_by_mood(browser, base):
    s, p = demo(browser, base, 20805)  # a hanging bat and a king cobra on the ground
    problems = []
    for mood, cell in ACC_CELL.items():
        p.click(f"[data-mood={mood}]")
        p.wait_for_function(f"window.__wfScene().mood === '{mood}'")
        labels = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.getAttribute('aria-label'))")
        assert all(ACC_WORDS[cell] in l for l in labels), (mood, labels)
        tr = p.evaluate(TRACE, [300, 0.1])
        assert all(a["state"] in STATES for x in tr for a in x["animals"])
        problems += [f"{mood}: {m}" for m in accessory_problems(tr, cell != 0)]
        if cell:
            assert any(a["accessory"] for x in tr for a in x["animals"]), f"{mood}: nobody ever wore the accessory"
    assert not problems, problems[:8]
    s.close()


@test
def behaviour_loop_and_speed(browser, base):
    s, p = demo(browser, base, 20805)  # painted bat (fly) and king cobra (slither): different kinds, no group
    trace = p.evaluate(TRACE, [1800, 0.1])
    problems = []
    for a0 in trace[0]["animals"]:
        aid = a0["id"]
        fr = frames(trace, aid)
        seen = {f["state"] for f in fr}
        assert seen <= STATES, (aid, seen)
        assert "sleep" not in seen, f"{aid} sleeps in the daytime"
        if not ({"rest", "move"} <= seen and seen & {"eat", "special"}):
            problems.append(f"{aid}: in 180 s it only showed {sorted(seen)}")
        # A trip across the scene never takes half a minute, even for climbers.
        longest, run = 0, 0
        for f in fr:
            run = run + 1 if f["state"] == "move" else 0
            longest = max(longest, run)
        if longest * 0.1 > 30:
            last = fr[-1]
            problems.append(f"{aid}: stuck in 'move' for {longest * 0.1:.0f} s (end x {last['x']:.3f}, lift {last['lift']:.2f}, airborne {last['airborne']}, vx {last['vx']:.3f})")
        if a0["leader"] is None and "move" in seen:
            xs = [f["x"] for f in fr]
            assert max(xs) - min(xs) > 0.01, (aid, "moved without going anywhere")
    s.close()
    # The speed setting scales time: at 2 the same story plays four times as fast as at 0.5, step for step.
    runs = {}
    for speed in (0.5, 2):
        s, p = demo(browser, base, 20805, extra_storage={"wf-speed": speed})
        runs[speed] = p.evaluate(TRACE, [600, 0.1])
        s.close()
    slow, fast = runs[0.5], runs[2]
    assert abs(slow[-1]["t"] - 30) < 0.01 and abs(fast[-1]["t"] - 120) < 0.01, (slow[-1]["t"], fast[-1]["t"])
    for i in range(150):
        a, b = fast[i]["animals"], slow[4 * i + 3]["animals"]
        assert [x["state"] for x in a] == [x["state"] for x in b] and all(abs(x["x"] - y["x"]) < 1e-6 for x, y in zip(a, b)), (i, a, b)
    first = lambda tr: min(i for i, x in enumerate(tr) if any(a["state"] != "rest" for a in x["animals"]))
    assert abs(first(slow) - 4 * first(fast)) <= 4, (first(slow), first(fast))
    dist = lambda tr: sum(abs(a["x"] - b["x"]) for x, y in zip(tr, tr[1:]) for a, b in zip(x["animals"], y["animals"]))
    assert dist(fast) > 2 * dist(slow) > 0, (dist(fast), dist(slow))
    assert not problems, "ENGINE: " + " | ".join(problems)


@test
def accessory_stays_on_when_moving(browser, base):
    s, p = demo(browser, base, 20801)  # one mara
    for mood in ("sunny", "rainy", "snowy", "clearNight"):
        p.click(f"[data-mood={mood}]")
        p.wait_for_function(f"window.__wfScene().mood === '{mood}'")
        tr = p.evaluate(TRACE, [600, 0.1])
        bad = accessory_problems(tr, True)
        assert not bad, (mood, bad[:5])
        fr = frames(tr, "capy-mara")
        on = next((i for i, f in enumerate(fr) if f["accessory"]), None)
        assert on is not None, f"{mood}: it never put its accessory on"
        # Once on, it stays on while the mara walks, eats and naps: nothing falls unless someone taps the animal.
        assert all(f["accessory"] for f in fr[on:]), (mood, next(i for i, f in enumerate(fr[on:], on) if not f["accessory"]))
        assert all(x["props"] == 0 for x in tr), f"{mood}: an accessory fell"
        assert any(f["state"] == "move" for f in fr[on:]), f"{mood}: it never set off wearing its accessory"
    # Cloudy, foggy and windy weather has no accessory: nothing is worn and nothing falls, though the mara is busy.
    for mood in ("cloudy", "foggy", "windy"):
        p.click(f"[data-mood={mood}]")
        p.wait_for_function(f"window.__wfScene().mood === '{mood}'")
        p.evaluate("window.__wfClock.step(2)")
        tr = p.evaluate(TRACE, [600, 0.1])
        assert not any(a["accessory"] for x in tr for a in x["animals"]) and all(x["props"] == 0 for x in tr), mood
        assert any(a["state"] != "rest" for x in tr for a in x["animals"]), mood
    s.close()


@test
def animals_keep_apart(browser, base):
    """No two animals on the ground ever stand in each other: not on their own, and not when sent to a hidden spot."""
    measure = """([n, dt]) => { let worst = null;
      for (let k = 0; k < n; k++) { window.__wfClock.step(dt); const sc = window.__wfScene(), A = sc.animals;
        for (let i = 0; i < A.length; i++) for (let j = i + 1; j < A.length; j++) { const a = A[i], b = A[j];
          if (a.airborne || b.airborne || a.roost != null || b.roost != null) continue;
          const gap = Math.abs(a.x - b.x) * a.W - 0.36 * (a.size + b.size);
          if (!worst || gap < worst[0]) worst = [Math.round(gap), a.id, b.id, +sc.t.toFixed(1), a.state, b.state]; } }
      return worst; }"""
    # Two pandas of different sizes, three glass frogs, a cobra under a bat's roost, two koalas, three different frogs.
    for day in (20816, 20820, 20825, 20803, 20810, 20830):
        for width in (390, 1180):
            s = Session(browser, base, places=["pdx"], day=day, width=width, height=844 if width < 900 else 820, manual_clock=True)
            p = s.open()
            worst = [p.evaluate(measure, [240, 0.25])]
            for spot in range(4):
                p.evaluate(f"import('./js/scene.js').then(m => m.sendTo({spot}))")
                worst.append(p.evaluate(measure, [60, 0.25]))
            s.close()
            for w in worst:
                assert w is None or w[0] >= -6, (day, width, w)


@test
def birds_put_legs_down_before_landing(browser, base):
    """A bird lets its legs down on the way in, so it lands on them; it does not land and then grow legs."""
    step = """([n, dt]) => { const out = []; for (let k = 0; k < n; k++) { window.__wfClock.step(dt);
      const a = window.__wfScene().animals[0]; out.push([a.airborne, a.gear, a.lift]); } return out; }"""
    for day in (20807, 20813):   # the sihek, the 'alala
        s = Session(browser, base, places=["pdx"], day=day, width=390, height=844, manual_clock=True)
        p = s.open()
        p.evaluate(step, [60, 0.05])
        landings = 0
        for spot in (3, 0, 2):
            p.evaluate(f"import('./js/scene.js').then(m => m.sendTo({spot}))")
            fr = p.evaluate(step, [240, 0.05])
            for i in range(1, len(fr)):
                if fr[i - 1][0] and not fr[i][0]:
                    landings += 1
                    assert fr[i - 1][1] > 0.85, (day, spot, "legs still up at touchdown", fr[i - 1])
        s.close()
        assert landings >= 1, (day, "the bird never flew and landed")

@test
def night_rest_and_sleep(browser, base):
    problems = []
    for day in (20805, 20820):
        s, p = demo(browser, base, day, mood="clearNight")
        trace = p.evaluate(TRACE, [2400, 0.1])
        for a0 in trace[0]["animals"]:
            aid, fr = a0["id"], frames(trace, a0["id"])
            assert {f["state"] for f in fr} <= STATES
            naps = starts(trace, aid, "sleep")
            if not naps:
                problems.append(f"{day} {aid}: no sleep in 240 s of night (states {sorted({f['state'] for f in fr})})")
                continue
            for i in naps:
                end = next((k for k, f in enumerate(fr[i:]) if f["state"] != "sleep"), len(fr) - i)
                nap = fr[i:i + end]
                if len(nap) >= 40:  # a whole nap: it settles down, stays put, and wakes up again
                    assert max(f["asleep"] for f in nap) > 0.9, (aid, "eyes never closed")
                    assert max(f["x"] for f in nap) - min(f["x"] for f in nap) < 1e-9, (aid, "moved in its sleep")
                    assert all(f["lift"] == nap[0]["lift"] for f in nap), (aid, "left its bed")
                    if end < len(fr) - i:
                        assert fr[i + end]["state"] == "rest", (aid, fr[i + end]["state"])
        s.close()
    assert not problems, "ENGINE: " + " | ".join(problems)


def send(p, n):
    """Taps a hidden spot with the pointer, at a place where no animal or name tag covers it."""
    pt = p.evaluate("""(n) => { const b = document.querySelector(`#spots .spot[data-spot="${n}"]`), r = b.getBoundingClientRect();
      for (let y = r.top + 4; y < r.bottom - 2; y += 6) for (let x = r.left + 4; x < r.right - 2; x += 6) { const e = document.elementFromPoint(x, y); if (e && b.contains(e)) return [x, y]; }
      return null; }""", n)
    assert pt, f"spot {n} is covered everywhere"
    p.mouse.click(pt[0], pt[1])


def trip(p, limit=30):
    """Steps until everyone has got where they were going; returns the trace."""
    return p.evaluate(SETTLE, [limit, 1.2])


@test
def travel_styles(browser, base):
    def travel(day, spots, aid, mood="sunny"):
        s, p = demo(browser, base, day, mood=mood)
        p.evaluate("window.__wfClock.step(0.5)")
        x0 = next(a for a in p.evaluate(SNAP)["animals"] if a["id"] == aid)
        tr = []
        for spot in spots:
            send(p, spot)
            tr += trip(p)
        s.close()
        fr = frames(tr, aid)
        mv = [f for f in fr if f["state"] == "move"]
        assert mv and max(abs(f["x"] - x0["x"]) for f in mv) > 0.1, (aid, "did not travel", x0["x"], fr[-1]["x"])
        return x0, mv, fr
    problems = []
    # Hoppers: a row of real jumps, each leaving the ground and landing back on it exactly.
    _, hop, fr = travel(20800, (3, 0), "glass-manduriacu")
    assert hop[0]["rig"] == "frog" and hop[0]["move"] == "hop"
    assert max(f["lift"] for f in hop) > 0.05 and any(f["airborne"] for f in hop)
    landings = sum(1 for a, b in zip(hop, hop[1:]) if a["airborne"] and not b["airborne"])
    assert landings >= 2, ("more than one hop", landings)
    assert all(f["lift"] == 0 for f in hop if not f["airborne"]) and min(f["lift"] for f in hop) >= 0
    assert fr[-1]["lift"] == 0 and not fr[-1]["airborne"], fr[-1]
    # Walkers, runners, climbers and slitherers keep to the ground the whole way.
    peak = {}
    for day, aid, style in ((20806, "panda-qinling", "walk"), (20804, "bluesided", "walk"), (20801, "capy-mara", "run"),
                            (20803, "koala-nsw", "climb"), (20802, "snake-roundisland", "slither")):
        _, mv, fr = travel(day, (3,), aid)
        assert mv[0]["move"] == style, (aid, mv[0]["move"])
        assert all(f["lift"] == 0 and not f["airborne"] for f in mv), (aid, max(f["lift"] for f in mv))
        peak.setdefault(style, []).append(max(abs(f["vx"]) for f in mv))
    # Runners are faster than walkers, and climbers are the slowest (peak speed in body sizes a second).
    assert min(peak["run"]) > 1.5 * max(peak["walk"]), peak
    assert max(peak["climb"]) < min(peak["walk"] + peak["slither"]), peak
    # Anything with legs jumps when poked, and comes back down to exactly the ground (a snake only raises its head).
    for day, aid in ((20801, "capy-mara"), (20804, "bluesided"), (20803, "koala-nsw")):
        s, p = demo(browser, base, day)
        p.evaluate("window.__wfClock.step(0.3)")
        p.locator(f'#animals .critter[data-id="{aid}"]').dispatch_event("pointerdown")
        fr = frames(p.evaluate(TRACE, [40, 0.05]), aid)
        assert max(f["lift"] for f in fr) > 0.05 and any(f["airborne"] for f in fr), (aid, "poke did not make it jump")
        assert fr[-1]["lift"] == 0 and not fr[-1]["airborne"], (aid, fr[-1]["lift"])
        s.close()
    # Flyers take off, fly at a real height (birds climb above half a body size; bats let go of their twig and swoop) and land again.
    for day, aid in ((20807, "sihek"), (20815, "bat-spectacled")):
        s, p = demo(browser, base, day)
        p.evaluate("window.__wfClock.step(0.5)")
        x0 = next(a for a in p.evaluate(SNAP)["animals"] if a["id"] == aid)
        send(p, 3)
        tr = trip(p)
        tap = p.evaluate(SNAP)["cmd"]["x"]
        s.close()
        fr = frames(tr, aid)
        mv = [f for f in fr if f["state"] == "move"]
        assert mv and any(f["airborne"] for f in mv), (aid, "never took off")
        if x0["rig"] == "bird":
            assert max(f["lift"] for f in mv) > 0.5, (aid, max(f["lift"] for f in mv))
        else:
            # A bat whose roost is low over the ground has no room to swoop under it: it must at least leave and come back.
            assert min(f["lift"] for f in mv) < x0["lift"] - 0.2 or x0["lift"] < 0.6, (aid, "a bat swoops below its perch", x0["lift"])
        end = fr[-1]
        if end["state"] == "move" or end["airborne"] or abs(end["lift"] - x0["lift"]) > 1e-6:
            problems.append(f"{aid} ({x0['rig']}) never lands: after {tr[-1]['t'] - tr[0]['t']:.0f} s it is still '{end['state']}', airborne={end['airborne']}, "
                            f"x={end['x']:.3f} (target {spot_target(end, tap):.3f}), lift={end['lift']:.3f} (perch {x0['lift']:.3f})")
    assert not problems, "ENGINE: " + " | ".join(problems)


@test
def groups_move_together(browser, base):
    problems = []
    for day, n in ((20803, 2), (20820, 3)):
        s, p = demo(browser, base, day)  # two koalas; three glass frogs
        snap = p.evaluate(SNAP)
        ids = [a["id"] for a in snap["animals"]]
        assert [a["index"] for a in snap["animals"]] == list(range(n)) and [a["leader"] for a in snap["animals"]] == [None] + [ids[0]] * (n - 1)
        p.evaluate("window.__wfClock.step(2)")
        for spot in (3, 0, 1):
            send(p, spot)
            tr = trip(p)
            tap = tr[-1]["cmd"]["x"]
            # They set off one after another within a second: the leader first when going left, the friend at the far
            # end first when going right (followers stand to the leader's right), so nobody walks through a friend.
            # An animal that was already walking when the spot was tapped simply changes course: that counts as starting at once.
            first = [0 if frames(tr, aid)[0]["state"] == "move" else (starts(tr, aid)[0] if starts(tr, aid) else None) for aid in ids]
            assert all(f is not None for f in first), (day, spot, first)
            assert max(first) <= min(first) + 10 and (first == sorted(first) or first == sorted(first, reverse=True) or max(first) == 0), (day, spot, first)
            # They end the trip side by side in slot order, a spacing apart, each at its place by the spot.
            end = tr[-1]["animals"]
            bad = [m for m in (arrival(a, tap) for a in end) if m]
            problems += [f"ENGINE: {day} spot {spot}: {m}" for m in bad]
            if not bad:
                for a, b in zip(end, end[1:]):
                    assert abs(b["x"] - a["x"] - a["spacing"]) < 0.01, (day, spot, a["x"], b["x"], a["spacing"])
            assert end[0]["spacing"] * end[0]["W"] >= 0.8 * end[0]["size"] * 0.99
        # On their own, too: whenever the leader sets off, the others travel within a moment of it and stop in their slots beside it.
        tr = p.evaluate(TRACE, [1800, 0.1])
        trips = starts(tr, ids[0])
        assert trips, "the leader travels at least once"
        for i in trips:
            if i + 12 >= len(tr):
                continue  # the recording ends before the followers' moment to set off
            for aid in ids[1:]:
                # A follower still finishing its last hop when the leader sets off again is already travelling: that counts.
                # Going right, the friends at the far end set off a moment before the leader: that counts too.
                travelling = any(a["state"] == "move" for k in range(max(0, i - 12), min(len(tr), i + 13)) for a in tr[k]["animals"] if a["id"] == aid)
                if not travelling and not [j for j in starts(tr, aid) if i - 12 <= j <= i + 12]:
                    seen = [(round(x["t"], 1), [(q["state"], round(q["x"], 3), q["airborne"], round(q["asleep"], 2)) for q in x["animals"]]) for x in tr[max(0, i - 3):i + 16:3]]
                    problems.append(f"ENGINE: {day}: {aid} did not follow the trip at {tr[i]['t']:.1f} s; W={tr[i]['animals'][0]['W']} seen={seen}")
            done = next((k for k in range(i + 12, len(tr)) if all(a["state"] != "move" for a in tr[k]["animals"])), None)
            if done is None:
                continue
            xs = [a["x"] for a in tr[done]["animals"]]
            want = [xs[0] + snap["animals"][0]["spacing"] * k for k in range(n)]
            if any(abs(x - w) > 0.01 for x, w in zip(xs, want)):
                problems.append(f"ENGINE: {day}: trip at {tr[i]['t']:.1f} s ended at x {[round(x, 3) for x in xs]}, slots want {[round(w, 3) for w in want]}")
        s.close()
    # Different kinds (here two different species) each decide for themselves.
    for day in (20811, 20805):
        s, p = demo(browser, base, day)
        snap = p.evaluate(SNAP)
        assert len(snap["animals"]) == 2 and all(a["leader"] is None for a in snap["animals"]), snap["animals"]
        tr = p.evaluate(TRACE, [900, 0.1])
        a, b = (frames(tr, x["id"]) for x in snap["animals"])
        assert [f["state"] for f in a] != [f["state"] for f in b], day
        assert set(starts(tr, snap["animals"][0]["id"], "move") + starts(tr, snap["animals"][0]["id"], "eat")) != set(starts(tr, snap["animals"][1]["id"], "move") + starts(tr, snap["animals"][1]["id"], "eat")), day
        s.close()
    assert not problems, " | ".join(problems[:6]) + f" ({len(problems)} in all)"


@test
def hidden_spots(browser, base):
    s, p = demo(browser, base, 20803)
    problems = []
    assert p.inner_text("#spotsLine") == "Secret spots found: 0 of 4"
    names = p.eval_on_selector_all("#spots .spot", "els => els.map(e => e.textContent)")
    assert names == ["Secret spot: the tall flowering eucalyptus (gum) tree", "Secret spot: the small creek",
                     "Secret spot: the banksia shrub with cone-shaped flowers", "Secret spot: the paperbark tree with a wide fork"], names
    then = {0: "special", 1: "eat", 2: "hop", 3: "rest"}
    # Visit them so that every trip is a real journey (the spots are spread across the scene).
    for n in (3, 0, 2, 1):
        send(p, n)
        assert p.locator(f"#spots .spot[data-spot='{n}'] .sparkle").count() == 1, "a sparkle the first time"
        found, cmd = p.evaluate(SNAP)["found"], p.evaluate(SNAP)["cmd"]
        assert n in found and p.inner_text("#spotsLine") == f"Secret spots found: {len(found)} of 4"
        assert cmd["spot"] == n and abs(cmd["x"] - LANDS[3]["spots"][n]["x"]) <= 0.125 + 1e-9, (n, cmd)  # a place inside the spot that was tapped
        tr = trip(p)
        assert tr[-1]["t"] - tr[0]["t"] < 25, "they get there in reasonable time"
        for a in tr[-1]["animals"]:
            fr = frames(tr, a["id"])
            assert any(f["state"] == "move" for f in fr), (n, a["id"], "did not set off")
            bad = arrival(a, cmd["x"])
            if bad:
                problems.append(f"ENGINE: spot {n}: {bad}")
            elif a.get("roost") is None:
                tol = (max(1.5, a["size"] * 0.02) + 1.5) / a["W"]  # the same stopping tolerance as near()
                assert a["low"] - tol <= a["x"] - a["spacing"] * a["index"] <= a["high"] + tol, (a["id"], a["x"], a["low"], a["high"], a["spacing"], a["index"], cmd)
            last = max(i for i, f in enumerate(fr) if f["state"] == "move")
            assert fr[last + 1]["state"] == then[n], (n, a["id"], fr[last + 1]["state"])
        if n == 2:
            # A hop: up off the ground and back down, then rest.
            more = tr + p.evaluate(TRACE, [90, 0.1])   # the spot's show plays first, so the hop lasts a little longer
            for a in tr[-1]["animals"]:
                fr = frames(more, a["id"])
                hop = [i for i, f in enumerate(fr) if f["state"] == "hop"]
                assert hop and max(fr[i]["lift"] for i in hop) > 0.05, (a["id"], [fr[i]["lift"] for i in hop])
                after = fr[hop[-1] + 1]
                assert after["state"] == "rest" and after["lift"] == 0 and not after["airborne"], after
    p.wait_for_function("document.getElementById('spotsLive').textContent.startsWith('You found a secret spot: a small creek.')")
    # Again: no new sparkle, no new count.
    p.wait_for_timeout(1900)
    send(p, 1)
    assert p.locator("#spots .sparkle").count() == 0 and p.inner_text("#spotsLine") == "Secret spots found: 4 of 4"
    # Kept for the rest of the day (per landscape per day); a new day starts again.
    p.reload(); p.wait_for_selector("#spots .spot")
    assert p.inner_text("#spotsLine") == "Secret spots found: 4 of 4" and p.evaluate(SNAP)["found"] == [0, 1, 2, 3]
    p.evaluate(SET_DAY, 20804)
    assert p.inner_text("#spotsLine") == "Secret spots found: 0 of 4"
    s.shot("72-spots-found")
    s.close()
    # At night the last spot means a nap.
    s, p = demo(browser, base, 20803, mood="clearNight")
    send(p, 3)
    tr = trip(p)
    for a in tr[-1]["animals"]:
        fr = frames(tr, a["id"])
        last = max(i for i, f in enumerate(fr) if f["state"] == "move")
        assert fr[last + 1]["state"] == "sleep", (a["id"], fr[last + 1]["state"])
    s.close()
    # Keyboard and screen readers: real buttons, hidden until focused, Enter sends the animals.
    s, p = demo(browser, base, 20803)
    sizes = p.eval_on_selector_all("#spots .spot", "els => els.map(e => [e.getBoundingClientRect().width, e.getBoundingClientRect().height])")
    assert all(w >= 44 and h >= 44 for w, h in sizes)
    assert p.evaluate("document.querySelector('#spots .spot .spotname').getBoundingClientRect().width") <= 1
    p.focus("#spots .spot[data-spot='1']"); p.keyboard.press("Tab")
    assert p.evaluate("document.activeElement.dataset.spot") == "2"
    lab = p.evaluate("(() => { const r = document.activeElement.querySelector('.spotname').getBoundingClientRect(); return [r.width, r.height]; })()")
    assert lab[0] > 60 and lab[1] > 14, lab
    assert p.evaluate("getComputedStyle(document.activeElement).outlineStyle") != "none"
    s.shot("73-spot-focused")
    p.keyboard.press("Enter")
    cmd = p.evaluate(SNAP)["cmd"]
    assert cmd["spot"] == 2 and cmd["x"] == LANDS[3]["spots"][2]["x"] and p.inner_text("#spotsLine") == "Secret spots found: 1 of 4"
    tr = trip(p)
    assert all(any(f["state"] == "move" for f in frames(tr, a["id"])) for a in tr[0]["animals"])
    assert all(near(a, spot_target(a, cmd["x"])) for a in tr[-1]["animals"]), tr[-1]["animals"]
    s.assert_no_console_errors()
    s.close()
    assert not problems, " | ".join(problems)


@test
def still_scene_and_reduced_motion(browser, base):
    problems = []
    for kw in ({"extra_storage": {"wf-calm": True}},):  # only the app's own switch stills the scene; Reduce Motion does not
        s, p = demo(browser, base, 20803, **kw)
        p.wait_for_timeout(400)  # the part pictures load
        a0, c0 = p.evaluate(SNAP), p.evaluate(CANVAS)
        assert c0[1] > 500, "the animals are drawn"
        tr = p.evaluate(TRACE, [300, 0.1])
        for x in tr:
            assert x["t"] == a0["t"] and [(a["x"], a["state"], a["lift"], a["facing"]) for a in x["animals"]] == [(a["x"], a["state"], a["lift"], a["facing"]) for a in a0["animals"]], (kw, x)
        assert p.evaluate(CANVAS) == c0, "the picture does not change"
        # Touching an animal does not make it jump.
        p.locator("#animals .critter >> nth=0").dispatch_event("pointerdown")
        p.evaluate("window.__wfClock.step(0.5)")
        assert all(a["lift"] == 0 and not a["airborne"] for a in p.evaluate(SNAP)["animals"])
        # A spot still works: the animals are simply there at once, still resting, and the spot counts.
        send(p, 3)
        b = p.evaluate(SNAP)
        assert abs(b["cmd"]["x"] - LANDS[3]["spots"][3]["x"]) <= 0.125 + 1e-9 and b["cmd"]["instant"], b["cmd"]
        for a in b["animals"]:
            assert a["state"] == "rest", (kw, a)
            if abs(a["x"] - spot_target(a, b["cmd"]["x"])) > 1e-9:
                assert abs(a["x"] - engine_spot_target(a, b["cmd"]["x"])) < 1e-9, (kw, a, "placed somewhere else")
                problems.append("ENGINE: " + arrival(a, b["cmd"]["x"]))
        assert p.inner_text("#spotsLine") == "Secret spots found: 1 of 4"
        assert p.locator("#spots .spot[data-spot='3'] .sparkle").count() == 1
        c1 = p.evaluate(CANVAS)
        tr = p.evaluate(TRACE, [50, 0.1])
        assert all([a["x"] for a in x["animals"]] == [a["x"] for a in b["animals"]] for x in tr) and p.evaluate(CANVAS) == c1
        s.close()
    assert not problems, " | ".join(problems)


@test
def engine_is_deterministic(browser, base):
    """Same day, same steps: the same story, frame for frame (the engine has no clock or randomness of its own)."""
    for day in (20820, 20805):
        runs = []
        for _ in range(2):
            s, p = demo(browser, base, day)
            tr = p.evaluate(TRACE, [300, 0.1])
            runs.append([[(a["id"], a["x"], a["state"], a["lift"], a["facing"], a["accessory"]) for a in x["animals"]] for x in tr])
            s.close()
        assert runs[0] == runs[1], next((i, a, b) for i, (a, b) in enumerate(zip(*runs)) if a != b)
        assert len({tuple(a[1] for a in f) for f in runs[0]}) > 3, ("nothing much moved", day, sorted({(a[0], a[2]) for f in runs[0] for a in f}), runs[0][0], runs[0][-1])


@test
def clock_pauses_when_hidden(browser, base):
    s = Session(browser, base, places=["pdx"], day=20805)
    p = s.open()
    p.wait_for_function("window.__wfClock.t > 0.3")
    p.evaluate("Object.defineProperty(document, 'hidden', {configurable: true, get: () => true}); document.dispatchEvent(new Event('visibilitychange'))")
    t0 = p.evaluate("window.__wfClock.t"); p.wait_for_timeout(500)
    assert p.evaluate("window.__wfClock.t") == t0
    p.evaluate("Object.defineProperty(document, 'hidden', {configurable: true, get: () => false}); document.dispatchEvent(new Event('visibilitychange'))")
    p.wait_for_function(f"window.__wfClock.t > {t0} + 0.2")
    # Another tab pauses it too.
    p.click("#t-plan"); t1 = p.evaluate("window.__wfClock.t"); p.wait_for_timeout(400)
    assert p.evaluate("window.__wfClock.t") - t1 < 0.05
    s.close()


@test
def hour_preview_changes_weather_not_animals(browser, base):
    s = Session(browser, base, places=["pdx"], day=20803, manual_clock=True)
    p = s.open()
    a = p.evaluate(SNAP)
    p.click("#strip .hour[data-i='5']")  # 7 PM: dark
    b = p.evaluate(SNAP)
    assert [x["id"] for x in a["animals"]] == [x["id"] for x in b["animals"]] and a["key"] == b["key"]
    assert [x["x"] for x in a["animals"]] == [x["x"] for x in b["animals"]], "they stay where they are"
    assert p.evaluate("document.getElementById('landPic').classList.contains('night')")
    p.click("#previewBack")
    assert not p.evaluate("document.getElementById('landPic').classList.contains('night')")
    s.close()


@test
def tags_follow_and_stay_inside(browser, base):
    from test_app import TAG_CHECK
    for w in (390, 1180):
        s = Session(browser, base, places=["pdx"], width=w, height=844 if w < 900 else 820, manual_clock=True)
        p = s.open()
        for d in range(20800, 20820):
            p.evaluate(SET_DAY, d)
            for k in range(6):
                r = p.evaluate(TAG_CHECK)
                assert not r["issues"] and not r["over"], (w, d, k, r)
                inside = p.evaluate("""() => { const l = document.getElementById('land').getBoundingClientRect();
                  return [...document.querySelectorAll('#animals .critter')].every(c => { const r = c.getBoundingClientRect(); return r.left >= l.left - 1 && r.right <= l.right + 1; }); }""")
                assert inside, (w, d, k)
                p.evaluate("window.__wfClock.step(7)")
            if w == 390 and d in (20800, 20805, 20813):
                s.shot(f"74-day-{d}-{w}")
        s.close()


# ---------------- Ask a grown-up ----------------
# The question is written in words ("twenty-three times seven"), so a child cannot just copy digits; read it back as numbers.
GATE_Q = """(async () => { const G = await import('./js/gate.js'), m = {}; for (let n = 0; n < 100; n++) m[G.words(n)] = n;
  return document.querySelector('#gateQ').textContent.trim().split(' times ').map((w) => m[w]); })()"""


@test
def grown_up_gate(browser, base):
    s = Session(browser, base, places=["pdx"], day=20803)
    s.ctx.add_init_script("window.__opened = []; window.open = (...a) => { window.__opened.push(a); return null; };")
    p = s.open()
    url0 = p.url
    link = p.locator("#meetList .msrc a").first
    href = link.get_attribute("href")
    assert href == BY_ID["koala-nsw"]["quoteUrl"]
    link.click()
    p.wait_for_selector("dialog#gate[open]")
    assert p.url == url0 and len(s.ctx.pages) == 1
    assert p.inner_text("#gateTitle").endswith("Ask a grown-up")
    assert p.evaluate("document.activeElement.id") == "gateAnswer"
    a, b = p.evaluate(GATE_Q)
    assert 12 <= a <= 29 and a % 10 != 0 and 3 <= b <= 9, (a, b)
    assert not any(ch.isdigit() for ch in p.inner_text("#gateQ")), "the question is in words"
    s.shot("75-gate-390")
    # Wrong: a kind message, a new question, nothing opens.
    p.fill("#gateAnswer", str(a * b + 1)); p.keyboard.press("Enter")
    assert p.inner_text("#gateMsg") == "Not quite. Ask a grown-up to help."
    assert p.get_attribute("#gateMsg", "role") == "alert" and p.get_attribute("#gateAnswer", "aria-invalid") == "true"
    assert p.input_value("#gateAnswer") == "" and p.evaluate("document.activeElement.id") == "gateAnswer"
    assert p.evaluate("window.__opened.length") == 0 and p.locator("dialog#gate[open]").count() == 1
    s.shot("76-gate-wrong-390")
    # Right: the page opens in a new tab and focus comes back to the link.
    a, b = p.evaluate(GATE_Q)
    p.fill("#gateAnswer", str(a * b)); p.click("#gateGo")
    assert p.locator("dialog#gate[open]").count() == 0
    assert p.evaluate("window.__opened") == [[href, "_blank", "noopener"]]
    assert p.evaluate("document.activeElement.getAttribute('href')") == href
    # Escape and "Not now" close it without opening anything.
    link.click(); p.wait_for_selector("dialog#gate[open]"); p.keyboard.press("Escape")
    assert p.locator("dialog#gate[open]").count() == 0
    link.focus(); p.keyboard.press("Enter"); p.wait_for_selector("dialog#gate[open]"); p.click("#gateCancel")
    assert p.evaluate("window.__opened.length") == 1
    # Every external link goes through it: Learn more sources, the forecast credit, Settings credits and the map attribution.
    p.click("#meetList [data-learn] >> nth=0"); p.wait_for_selector("dialog#sheet[open]")
    p.click("#sheetBody .srclist a >> nth=0"); p.wait_for_selector("dialog#gate[open]")
    assert p.locator("dialog#sheet[open]").count() == 1, "the Learn more screen stays open behind it"
    from test_app import A11Y
    issues = p.evaluate(A11Y.replace("document.querySelectorAll('button, [role=tab], a[href], input, select')", "document.querySelectorAll('#gate button, #gate input')"))
    assert not issues, issues
    p.keyboard.press("Escape"); p.keyboard.press("Escape")
    p.click("#credit a >> nth=0"); p.wait_for_selector("dialog#gate[open]"); p.click("#gateCancel")
    p.click("#t-places"); p.click("#openSettings")
    p.click("#tab-settings a >> nth=0"); p.wait_for_selector("dialog#gate[open]"); p.click("#gateCancel")
    p.click("#t-radar"); p.wait_for_selector(".leaflet-control-attribution a")
    p.click(".leaflet-control-attribution a >> nth=0"); p.wait_for_selector("dialog#gate[open]"); p.click("#gateCancel")
    assert p.evaluate("window.__opened.length") == 1 and len(s.ctx.pages) == 1
    # Questions always use a two-digit number (never a round ten) times a one-digit number.
    seen = set()
    for _ in range(25):
        p.evaluate("(async () => (await import('./js/gate.js')).openGate('https://example.org/'))()")
        seen.add(tuple(p.evaluate(GATE_Q))); p.click("#gateCancel")
    assert all(12 <= x <= 29 and x % 10 != 0 and 3 <= y <= 9 for x, y in seen) and len(seen) > 3, seen
    s.assert_no_console_errors()
    s.close()


# ---------------- Words ----------------
@test
def retired_wording(browser, base):
    s = Session(browser, base, places=["pdx"], day=20805)
    p = s.open()
    texts = [p.evaluate("document.body.innerText")]
    p.click("#meetList [data-learn] >> nth=0"); p.wait_for_selector("dialog#sheet[open]")
    texts.append(p.inner_text("#sheetBody")); p.keyboard.press("Escape")
    p.click("#t-places"); p.click("#openSettings")
    texts.append(p.inner_text("#tab-settings"))
    whole = "\n".join(texts).lower()
    for gone in ("outfit", "today's guest", "daily guest", "dressed for", "kinds take turns", "seven kinds", "sample text", "pajamas"):
        assert gone not in whole, gone
    html = (ROOT / "index.html").read_text().lower()
    assert "outfit" not in html and "guest" not in html
    s.close()
    s = Session(browser, base, width=390, height=844)
    p = s.open(wait_forecast=False)
    p.wait_for_selector("#welcome .welcome.first")
    assert "outfit" not in p.inner_text("#welcome").lower() and "dressed" not in p.inner_text("#welcome").lower()
    s.close()


@test
def batch4_screenshots(browser, base):
    """Pictures to check by eye: three days and landscapes, day and night, at 390 and 1180."""
    for w, h in ((390, 844), (1180, 820)):
        for day, place, units in ((20803, "pdx", None), (20805, "lisbon", "metric"), (20811, "denver", None)):
            s = Session(browser, base, places=[place], units=units, day=day, width=w, height=h, manual_clock=True)
            p = s.open()
            p.wait_for_function("document.getElementById('land').classList.contains('haspic')")
            p.evaluate("window.__wfClock.step(14)")
            s.shot(f"77-forecast-{day}-{place}-{w}")
            if day == 20803:
                p.locator("#meetCard").scroll_into_view_if_needed(); s.shot(f"78-meet-{w}")
                p.click("#meetList [data-learn] >> nth=0"); p.wait_for_selector("dialog#sheet[open]"); p.wait_for_timeout(200)
                s.shot(f"79-learn-{w}")
                p.locator("#h-behave").scroll_into_view_if_needed(); s.shot(f"79b-learn-behaviours-{w}")
                p.click("#sheetBody .srclist a >> nth=0"); p.wait_for_selector("dialog#gate[open]")
                s.shot(f"80-gate-{w}")
            s.assert_no_console_errors()
            s.close()


@test
def bring_for_later(browser, base):
    """What to wear now, and under it what to take for the rest of the day (layers, umbrella, rain boots)."""
    s, p = demo(browser, base, 20803)
    got = p.evaluate("""async () => {
      const { bringLater } = await import('./js/planner.js');
      const H = (t, o) => Object.assign({ time: t * 3600e3, temp: 75, feels: 75, pop: 5, code: 1, wind: 4, gusts: 6, uv: 1, isDay: true }, o);
      const when = (h) => h.time / 3600e3 + ":00";
      return {
        same: bringLater(H(9), [H(10), H(11), H(12)], 'imperial', when),
        cold: bringLater(H(15), [H(16), H(19, { feels: 52, temp: 54 })], 'imperial', when),
        rain: bringLater(H(9), [H(12, { code: 63, pop: 85 }), H(13, { code: 63, pop: 90 })], 'imperial', when),
        drizzle: bringLater(H(9), [H(12, { code: 51, pop: 45 })], 'imperial', when),
        raining: bringLater(H(9, { code: 63, pop: 90 }), [H(12, { code: 63, pop: 85 })], 'imperial', when),
        snow: bringLater(H(9, { feels: 30, temp: 33 }), [H(14, { feels: 28, temp: 30, code: 73 })], 'imperial', when),
        sun: bringLater(H(8), [H(12, { uv: 8 })], 'imperial', when),
        none: bringLater(H(9), [], 'imperial', when),
      }; }""")
    assert got["same"] == [] and got["none"] == [], got
    assert any("light layer" in x and "52°" in x and "19:00" in x for x in got["cold"]), got["cold"]
    assert any("umbrella" in x.lower() and "12:00" in x for x in got["rain"]) and any("Rain boots" in x for x in got["rain"]), got["rain"]
    assert any("umbrella" in x.lower() for x in got["drizzle"]) and not any("boots" in x for x in got["drizzle"]), got["drizzle"]
    assert not any("umbrella" in x.lower() for x in got["raining"]), got["raining"]  # already dressed for rain now
    assert any("snow around 14:00" in x for x in got["snow"]), got["snow"]
    assert any("Sunscreen" in x for x in got["sun"]), got["sun"]
    # On the page: the card shows "now" on top and the bring list under it; previewing another hour hides the bring list.
    card = p.locator("#wearCard")
    assert card.locator("#h-wear").inner_text() == "What to wear now"
    assert p.locator("#bringBox").is_visible() and p.locator("#h-bring").inner_text() in ("Bring for later today", "Bring for tonight")
    assert p.locator("#bring li").count() >= 1
    s.assert_no_console_errors()
    s.close()


@test
def secret_spots_put_on_a_show(browser, base):
    """Each secret spot makes the animals do something that fits the place, not just walk there."""
    from scene_tricks import expected_trick
    seen = set()
    for day in (20806, 20801, 20803, 20814):
        s, p = demo(browser, base, day)
        land = p.evaluate("window.__wfScene().land")
        spots = next(l for l in LANDS if l["id"] == land)["spots"]
        for n in range(4):
            want = expected_trick(spots[n]["name"])
            if n == 3:   # the fourth spot found today is a party first (test_idea_four_spot_celebration); go away and come back for its own show
                for m in (3, 0):
                    p.evaluate(f"import('./js/scene.js').then(m => m.sendTo({m}))")
                    p.evaluate(TRACE, [900, 0.05])
            p.evaluate(f"import('./js/scene.js').then(m => m.sendTo({n}))")
            tr = p.evaluate(TRACE, [700, 0.05])   # slow climbers (koalas, sloths) need time to get there
            tricks = {a["trick"] for x in tr for a in x["animals"] if a["trick"]}
            bits = {b for x in tr for b in x["bits"]}
            assert tricks == {want}, (day, n, spots[n]["name"], tricks)
            assert {"splash": "water", "shake": "leaf", "peek": "petal", "twirl": "star"}[want] in bits, (day, n, want, bits)
            assert p.inner_text("#spotToast") == p.evaluate(f"import('./js/scene.js').then(m => m.TRICK_LINES['{want}'])")
            seen.add(want)
            # The show ends and everyone is back on the ground.
            assert all(a["trick"] is None and a["lift"] == 0 for a in tr[-1]["animals"] if a["rig"] not in ("bat",)), (day, n)
        s.assert_no_console_errors()
        s.close()
    assert seen == {"splash", "shake", "peek", "twirl"}, seen


@test
def art_styles_can_be_chosen(browser, base):
    """Settings offers eight art styles; choosing one restyles the scene, changes its pace and is remembered."""
    s, p = demo(browser, base, 20806)
    assert p.evaluate("document.getElementById('land').dataset.art") == "storybook"
    assert p.evaluate("document.getElementById('critterCanvas').style.filter") == ""
    p.click("[data-tab=places]") if p.query_selector("[data-tab=places]") else None
    names = p.evaluate("import('./js/artstyles.js').then(m => m.ART_STYLES.map(s => [s.id, s.name, s.fps]))")
    assert [n[1] for n in names] == ["Storybook", "Watercolor", "Paper cut-outs", "Claymation", "Crayon", "Lifelike", "Ink wash", "Shadow puppets"], names
    for sid, name, fps in names[1:]:
        p.evaluate(f"import('./js/scene.js').then(m => m.setArtStyle('{sid}'))")
        got = p.evaluate("({ art: document.getElementById('land').dataset.art, f: document.getElementById('critterCanvas').style.filter, defs: !!document.getElementById('wfArtDefs') })")
        assert got["art"] == sid and got["f"] and got["defs"], (sid, got)
        # Every filter the style names exists in the page.
        for ref in p.evaluate("[document.getElementById('critterCanvas').style.filter, document.getElementById('landPic').style.filter].join(' ').match(/#wf-[a-z0-9]+/g) || []"):
            assert p.evaluate(f"!!document.querySelector('{ref}')"), (sid, ref)
        assert fps in (8, 12, 60), (sid, fps)
    # "Lifelike" has its own pictures: the scene is built again with the cut-out picture of each animal.
    p.evaluate("import('./js/scene.js').then(m => m.setArtStyle('photo'))")
    got = p.evaluate("({ set: window.__wfScene().set, photos: window.__wfScene().photos })")
    assert got == {"set": "photo", "photos": ["panda-qinling"]}, got
    assert p.evaluate("import('./js/data/photos.js').then(m => [m.PHOTOS.animals.length, m.PHOTOS.lands.length])") == [32, 20]
    # A lifelike animal wears no hat, so its button does not name one (the demo day is sunny: Storybook says "tiny sun hat").
    labels = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.getAttribute('aria-label'))")
    assert labels and all(", resting. Learn more" in l for l in labels), labels
    # The landscape is the lifelike picture of the same place.
    assert p.get_attribute("#landPic", "src") == "sprites/photo-land-qinling.webp"
    p.wait_for_function("document.getElementById('land').classList.contains('haspic')")
    # Back to a drawn style: the drawn landscape and the puppets return, and the hat is named again.
    p.evaluate("import('./js/scene.js').then(m => m.setArtStyle('storybook'))")
    assert p.get_attribute("#landPic", "src") == "sprites/land-qinling.webp" and p.evaluate("window.__wfScene().photos") == []
    labels = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.getAttribute('aria-label'))")
    assert labels and all("tiny sun hat. Learn more" in l for l in labels), labels
    # A saved choice of the removed "Nature film" style shows the Lifelike pictures.
    p.evaluate("import('./js/scene.js').then(m => m.setArtStyle('nature'))")
    assert p.evaluate("document.getElementById('land').dataset.art") == "photo" and p.evaluate("window.__wfScene().set") == "photo"
    # An unknown style falls back to Storybook.
    p.evaluate("import('./js/scene.js').then(m => m.setArtStyle('nope'))")
    assert p.evaluate("document.getElementById('land').dataset.art") == "storybook"
    assert p.evaluate("document.getElementById('critterCanvas').style.filter") == ""
    # The setting in Settings works and is kept.
    p.evaluate("(() => { const el = document.getElementById('artStyle'); el.value = 'paper'; el.dispatchEvent(new Event('change', { bubbles: true })); })()")
    assert p.evaluate("document.getElementById('land').dataset.art") == "paper"
    assert p.inner_text("#artAbout") == "Cut paper shapes, moved by hand."
    assert "paper" in p.evaluate("localStorage.getItem('wf-art')")
    s.assert_no_console_errors()
    s.close()
    # Someone who had chosen "Nature film" before it was removed opens the app in Lifelike, and Settings says so.
    s2 = Session(browser, base, demo=True, day=20806, extra_storage={"wf-art": "nature"}); p2 = s2.open()
    assert p2.evaluate("document.getElementById('land').dataset.art") == "photo"
    assert p2.evaluate("document.getElementById('artStyle').value") == "photo"
    assert p2.evaluate("window.__wfScene().set") == "photo"
    s2.close()


@test
def lifelike_animals_stay_put_and_landscape_falls_back(browser, base):
    """In Lifelike a change of weather leaves the animals where they are, and a landscape picture that cannot be
    loaded gives way to the drawn landscape of the same place."""
    s, p = demo(browser, base, 20806)
    p.evaluate("import('./js/scene.js').then(m => m.setArtStyle('photo'))")
    assert p.evaluate("window.__wfScene().photos") == ["panda-qinling"]
    # Send the panda walking, then change the weather while it is on its way.
    x0 = p.evaluate("window.__wfScene().animals[0].x")
    p.evaluate("import('./js/scene.js').then(m => m.sendTo(3))")
    p.evaluate("(x0) => { for (let i = 0; i < 80 && Math.abs(window.__wfScene().animals[0].x - x0) < 0.03; i++) window.__wfClock.step(0.1); }", x0)
    before = p.evaluate("(() => { const a = window.__wfScene().animals[0]; return [a.id, a.x, a.state]; })()")
    assert abs(before[1] - x0) >= 0.03, (x0, before)
    p.click("[data-mood=cloudy]")
    p.wait_for_function("window.__wfScene().mood === 'cloudy'")
    after = p.evaluate("(() => { const a = window.__wfScene().animals[0]; return [a.id, a.x, a.state]; })()")
    assert after[0] == before[0] and after[2] == before[2] and abs(after[1] - before[1]) < 1e-6, (before, after)
    assert p.evaluate("window.__wfScene().photos") == ["panda-qinling"]
    s.close()
    # The lifelike landscape cannot be loaded (after one more try): the drawn landscape of the same place is shown.
    s = Session(browser, base, demo=True, day=20806, manual_clock=True)
    s.ctx.route("**/sprites/photo-land-*", lambda r: r.abort("failed"))
    p = s.open()
    p.evaluate("import('./js/scene.js').then(m => m.setArtStyle('photo'))")
    assert p.get_attribute("#landPic", "src") == "sprites/photo-land-qinling.webp"
    p.wait_for_function("document.getElementById('landPic').getAttribute('src') === 'sprites/land-qinling.webp' && document.getElementById('land').classList.contains('haspic') && !document.getElementById('landPic').hidden", timeout=20000)
    # Still Lifelike (the animals keep their pictures), and that place is not tried again.
    assert p.evaluate("({ set: window.__wfScene().set, photos: window.__wfScene().photos })") == {"set": "photo", "photos": ["panda-qinling"]}
    p.evaluate("import('./js/scene.js').then(m => { m.setArtStyle('storybook'); m.setArtStyle('photo'); })")
    assert p.get_attribute("#landPic", "src") == "sprites/land-qinling.webp"
    s.close()
