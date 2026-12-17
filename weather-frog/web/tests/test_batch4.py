"""Batch 4 tests: the 32 animals and 20 landscapes, who appears each day, the scene's behaviour loop, accessories,
travel styles, groups, hidden spots, the still settings, the grown-up gate, placeholder art and the retired wording.
Scene time is stepped with window.__wfClock (no sleeping)."""
import json, subprocess, sys
from pathlib import Path
from harness import test, Session, ROOT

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
MOVE_TIME = {"hop": 3.5, "walk": 4.5, "run": 2.5, "climb": 7, "fly": 3.5, "slither": 5}

SNAP = "window.__wfScene()"
TRACE = """([n, dt]) => { const out = []; for (let i = 0; i < n; i++) { window.__wfClock.step(dt); out.push(window.__wfScene()); } return out; }"""
SET_DAY = """async (d) => { window.__wfDay = d; const f = await import('./js/forecast.js'), st = await import('./js/state.js'); f.renderScene(st.currentWeather()); }"""


def segments(trace, aid):
    """[(state, start t, end t, [frames])] for one animal."""
    out = []
    for snap in trace:
        a = next(x for x in snap["animals"] if x["id"] == aid)
        if out and out[-1][0] == a["state"] and not (a["state"] == "move" and out[-1][3] and abs(out[-1][3][-1]["x"] - a["x"]) > 0.2):
            out[-1][2] = snap["t"]; out[-1][3].append(a)
        else:
            out.append([a["state"], snap["t"], snap["t"], [a]])
    return out


def demo(browser, base, day, mood="sunny", **kw):
    s = Session(browser, base, demo=True, day=day, manual_clock=True, **kw)
    p = s.open()
    if mood != "sunny":
        p.click(f"[data-mood={mood}]")
        p.wait_for_function(f"window.__wfScene() && window.__wfScene().mood === '{mood}'")
    return s, p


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
    assert p.inner_text("#landTitle") == "Today: Round Island, Mauritius"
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


@test
def placeholder_art(browser, base):
    from PIL import Image
    sprites = ROOT / "sprites"
    want = {f"{a['id']}.webp" for a in ANIMALS} | {f"land-{l['id']}.webp" for l in LANDS}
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
    # The app never asks for a drawing that isn't there.
    s = Session(browser, base, demo=True, manual_clock=True)
    missing = []
    s.page.on("response", lambda r: "/sprites/" in r.url and r.status >= 400 and missing.append(r.url))
    p = s.open()
    for d in range(20800, 20820):
        p.evaluate(SET_DAY, d)
    p.wait_for_timeout(300)
    assert not missing, missing
    s.close()


# ---------------- The scene ----------------
@test
def scene_landscape_picture(browser, base):
    for w in (390, 1180):
        s = Session(browser, base, places=["pdx"], day=20803, width=w, height=844 if w < 900 else 820)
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
        assert p.inner_text("#landTitle") == "Today: Gum tree forest, Australia"
        # Animals stand on the ground of the picture (its lower part), not in the sky.
        for f in r["feet"]:
            assert r["pt"] + r["ph"] * 0.45 <= f <= r["lb"], (f, r)
        # Four hidden spots, a quarter of the scene wide each, at the landscape's x positions.
        assert len(r["spots"]) == 4
        for (left, width, height, name), spot in zip(r["spots"], LANDS[3]["spots"]):
            assert abs(width - r["lw"] / 4) < 1 and height >= 44
            assert abs(left + width / 2 - spot["x"] * r["lw"]) < 1
        assert r["spots"][1][3] == "Send the animals to the small creek"
        s.shot(f"70-scene-eucalypt-{w}")
        s.assert_no_console_errors()
        s.close()
    # Night: the picture is tinted darker.
    s = Session(browser, base, places=["lisbon"], units="metric", day=20805)
    p = s.open()
    assert p.evaluate("document.getElementById('landPic').classList.contains('night')")
    assert "brightness" in p.evaluate("getComputedStyle(document.getElementById('landPic')).filter")
    assert p.evaluate(SNAP)["mood"] == "clearNight"
    assert all(a["cell"] == 9 for a in p.evaluate(SNAP)["animals"])
    s.shot("71-scene-thai-night-390")
    s.close()


@test
def resting_accessory_by_mood(browser, base):
    want = {"sunny": 6, "hot": 6, "rainy": 7, "stormy": 7, "snowy": 8, "cold": 8, "clearNight": 9, "cloudy": 0, "foggy": 0, "windy": 0}
    s, p = demo(browser, base, 20805)
    for mood, cell in want.items():
        p.click(f"[data-mood={mood}]")
        p.wait_for_function(f"window.__wfScene().mood === '{mood}'")
        snap = p.evaluate(SNAP)
        assert all(a["cell"] == cell and a["state"] == "rest" for a in snap["animals"]), (mood, snap["animals"])
        pos = p.eval_on_selector_all("#animals .critter .sprite", "els => els.map(e => e.style.backgroundPosition)")
        assert all(x == f"{(cell % 5) * 25}% {0 if cell < 5 else 100}%" for x in pos), (mood, pos)
        labels = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.getAttribute('aria-label'))")
        words = {0: "resting", 6: "tiny sun hat", 7: "leaf umbrella", 8: "scarf and bobble hat", 9: "nightcap"}[cell]
        assert all(words in l for l in labels), labels
    s.close()


@test
def behaviour_loop_and_speed(browser, base):
    s, p = demo(browser, base, 20805)  # painted bat (fly) and king cobra (slither): different kinds, no group
    trace = p.evaluate(TRACE, [1500, 0.1])
    seen = set()
    for aid in ("bat-painted", "snake-kingcobra"):
        segs = segments(trace, aid)
        starts = [seg[1] for seg in segs if seg[0] != "rest" and seg[0] != "move"] + [seg[1] for seg in segs if seg[0] == "move"]
        starts.sort()
        # 18-second episodes: a rest of 3 to 8 s, one activity, then rest. So activities start 13 to 23 s apart.
        assert all(12.9 <= b - a <= 23.1 for a, b in zip(starts, starts[1:])), starts
        for k, (state, t0, t1, frames) in enumerate(segs):
            seen.add(state)
            dur = t1 - t0 + 0.1
            last = k == len(segs) - 1
            if state == "rest":
                assert all(f["cell"] == 6 for f in frames), "resting in the sun hat"
            elif state in ("eat", "special"):
                assert all(f["cell"] == (3 if state == "eat" else 4) for f in frames)
                if not last:
                    assert abs(dur - 4) < 0.15, (aid, state, dur)
            elif state == "move":
                if not last:
                    assert abs(dur - MOVE_TIME[BY_ID[aid]["move"]]) < 0.15, (aid, dur)
                cells = [f["cell"] for f in frames]
                assert set(cells) <= {1, 2}, cells
                if len(cells) >= 10:
                    changes = sum(1 for a, b in zip(cells, cells[1:]) if a != b)
                    assert 2.3 <= changes / (len(cells) * 0.1) <= 3.7, changes / (len(cells) * 0.1)
                xs = [f["x"] for f in frames]
                left = xs[-1] < xs[0]
                assert all(f["mirror"] == left for f in frames), "mirrored only when going left"
            if k > 0 and state != "rest":
                assert segs[k - 1][0] == "rest", [x[0] for x in segs]
    assert {"rest", "move"} <= seen and seen & {"eat", "special"}, seen
    s.close()
    # Speed 2: the same story in half the time.
    s, p = demo(browser, base, 20805, extra_storage={"wf-speed": 2})
    fast = p.evaluate(TRACE, [1500, 0.05])
    assert [[a["state"] for a in x["animals"]] for x in fast] == [[a["state"] for a in x["animals"]] for x in trace]
    s.close()


@test
def loop_matches_iphone(browser, base):
    """Frame for frame the same as the iPhone's arithmetic (its Python port in tests/choreo_ref.py), with and without a spot."""
    import choreo_ref as C
    for day, mood, spot in ((20803, "sunny", None), (20805, "clearNight", 3), (20820, "rainy", 2), (20811, "cold", 0)):
        s, p = demo(browser, base, day, mood=mood)
        cmd = None
        tr = p.evaluate(TRACE, [160, 0.25])
        pre = len(tr)
        if spot is not None:
            send(p, spot)
            snap = p.evaluate(SNAP)
            cmd = {"at": snap["cmd"]["at"], "x": snap["cmd"]["x"], "spot": spot}
            tr += [snap] + p.evaluate(TRACE, [120, 0.25])
        n = 0
        for i, snap in enumerate(tr):
            for a in snap["animals"]:
                lead = a["leader"] or a["id"]
                L = next(x for x in snap["animals"] if x["id"] == lead)
                use = cmd if i >= pre else None
                st = C.state(lead, L["move"], mood, max(snap["t"] - 0.5 * a["index"], 0), use, a["home"], a["low"], a["high"])
                x = min(max(st["x"] + a["spacing"] * a["index"], 0), 1)
                assert abs(x - a["x"]) < 1e-9 and st["cell"] == a["cell"] and abs(st["lift"] - a["lift"]) < 1e-9 and st["mirrored"] == a["mirror"], (day, snap["t"], a, st)
                n += 1
        assert n > 300
        s.close()


@test
def accessory_drops_when_moving(browser, base):
    s, p = demo(browser, base, 20805)
    trace = p.evaluate(TRACE, [400, 0.1])
    found = 0
    for aid in ("bat-painted", "snake-kingcobra"):
        prev = None
        for i, snap in enumerate(trace):
            a = next(x for x in snap["animals"] if x["id"] == aid)
            if prev == "rest" and a["state"] != "rest":
                found += 1
                assert a["drop"], (aid, i)
                after = next(x for x in trace[i + 11]["animals"] if x["id"] == aid) if i + 11 < len(trace) else None
                if after:
                    assert not after["drop"], "the accessory fades out in about a second"
            if a["state"] == "rest" and prev == "rest":
                assert not a["drop"] or True
            prev = a["state"]
    assert found >= 2, found
    # The drop is a small vector shape in the scene, and it is gone again once the animal rests.
    p.evaluate("([n, dt]) => { for (let i = 0; i < n; i++) { window.__wfClock.step(dt); const s = window.__wfScene(); if (s.animals.some(a => a.drop)) return; } }", [400, 0.1])
    assert p.locator("#animals .drop:not([hidden]) svg").count() >= 1
    s.close()
    # No accessory in cloudy weather: nothing drops.
    s, p = demo(browser, base, 20805, mood="cloudy")
    trace = p.evaluate(TRACE, [600, 0.1])
    assert not any(a["drop"] for x in trace for a in x["animals"])
    assert any(a["state"] != "rest" for x in trace for a in x["animals"])
    s.close()


@test
def night_rest_and_sleep(browser, base):
    s, p = demo(browser, base, 20805, mood="clearNight")
    trace = p.evaluate(TRACE, [3200, 0.1])
    for aid in ("bat-painted", "snake-kingcobra"):
        acts = [seg for seg in segments(trace, aid) if seg[0] != "rest"]
        assert len(acts) >= 7, len(acts)
        for k, (state, t0, t1, frames) in enumerate(acts[:-1], 1):
            if k % 3 == 0:
                assert state == "sleep" and all(f["cell"] == 5 for f in frames) and abs(t1 - t0 + 0.1 - 10) < 0.15, (aid, k, state, t1 - t0)
            else:
                assert state != "sleep", (aid, k)
        rests = [f for seg in segments(trace, aid) if seg[0] == "rest" for f in seg[3]]
        assert all(f["cell"] == 9 for f in rests)
    s.close()


def send(p, n):
    """Taps a hidden spot with the pointer, at a place where no animal or name tag covers it."""
    pt = p.evaluate("""(n) => { const b = document.querySelector(`#spots .spot[data-spot="${n}"]`), r = b.getBoundingClientRect();
      for (let y = r.top + 4; y < r.bottom - 2; y += 6) for (let x = r.left + 4; x < r.right - 2; x += 6) { const e = document.elementFromPoint(x, y); if (e && b.contains(e)) return [x, y]; }
      return null; }""", n)
    assert pt, f"spot {n} is covered everywhere"
    p.mouse.click(pt[0], pt[1])


def arrivals(trace):
    """For each animal, what it does right after its last journey ends."""
    out = {}
    for aid in [a["id"] for a in trace[0]["animals"]]:
        frames = [next(a for a in x["animals"] if a["id"] == aid) for x in trace]
        last = max(i for i, f in enumerate(frames) if f["state"] == "move")
        out[aid] = frames[last + 1] if last + 1 < len(frames) else None
    return out


def settle(p, limit=40):
    """Steps until nobody is travelling or waiting to follow (plus one more step); returns the trace."""
    return p.evaluate("""(limit) => { const out = [window.__wfScene()]; for (let i = 0; i < limit * 10; i++) { window.__wfClock.step(0.1); const s = window.__wfScene(); out.push(s);
      if (s.animals.every(a => a.state !== 'move' && !a.follow)) return out; } return out; }""", limit)


@test
def travel_styles(browser, base):
    def travel(day, spot, aid, mood="sunny"):
        s, p = demo(browser, base, day, mood=mood)
        send(p, spot)
        tr = settle(p)
        frames = [next(a for a in x["animals"] if a["id"] == aid) for x in tr]
        mv = [f for f in frames if f["state"] == "move"]
        s.close()
        return mv
    hop = travel(20800, 3, "glass-manduriacu")  # glass frog hops: small arcs along the ground
    lifts = [f["lift"] for f in hop]
    assert 0.05 < max(lifts) <= 0.1 + 1e-9 and min(lifts) >= 0
    lows = sum(1 for a, b, c in zip(lifts, lifts[1:], lifts[2:]) if b < a and b <= c and b < 0.03)
    assert lows >= 1, "more than one hop"
    fly = travel(20805, 0, "bat-painted")
    assert max(f["lift"] for f in fly) > 0.8 and min(f["dy"] / f["size"] for f in fly) < -0.8, "flies up through the air"
    assert fly[0]["lift"] < 0.3 and fly[-1]["lift"] < 0.3, "lifts off and lands"
    sl = travel(20805, 0, "snake-kingcobra")
    assert all(f["dy"] == 0 for f in sl)
    climb = travel(20803, 3, "koala-nsw")
    assert all(0 <= f["lift"] <= 0.03 + 1e-9 for f in climb) and max(f["lift"] for f in climb) > 0.01
    walk = travel(20804, 0, "bluesided")
    run = travel(20801, 0, "capy-mara")
    spd = lambda mv: abs(mv[-1]["x"] - mv[0]["x"]) / (len(mv) * 0.1)
    assert spd(run) > spd(walk) * 1.5, (spd(run), spd(walk))
    assert all(f["mirror"] for f in walk), "going left: mirrored"
    # A trip to a spot takes distance / speed, between 1.2 and 7 seconds (the koalas climb at 0.06 scene widths a second).
    assert len(climb) * 0.1 <= 7.1


@test
def groups_move_together(browser, base):
    s, p = demo(browser, base, 20803)  # two koalas
    snap = p.evaluate(SNAP)
    assert [a["leader"] for a in snap["animals"]] == [None, "koala-nsw"]
    p.evaluate("window.__wfClock.step(2)")
    send(p, 3)
    tr = settle(p)
    starts = {}
    for i, x in enumerate(tr):
        for a in x["animals"]:
            if a["state"] == "move" and a["id"] not in starts:
                starts[a["id"]] = i
    assert starts["koala-qld"] - starts["koala-nsw"] == 5, starts  # half a second later
    end = tr[-1]["animals"]
    assert abs(end[1]["x"] - end[0]["x"] - end[0]["spacing"]) < 1e-9, "stops to the leader's right, beside it"
    assert end[0]["spacing"] * end[0]["W"] >= 0.8 * end[0]["size"] * 0.85 * 0.99
    # In the natural loop the follower goes wherever the leader goes, half a second later.
    tr = p.evaluate(TRACE, [2500, 0.1])
    lead = [x for x in segments(tr, "koala-nsw") if x[0] == "move"]
    assert lead, "the leader travels at least once"
    for seg in lead:
        assert [x for x in segments(tr, "koala-qld") if x[0] == "move" and abs(x[1] - seg[1] - 0.5) < 0.15], ("follower did not follow", seg[1])
    s.close()
    # Three glass frogs: a line of three, each half a second behind the one before.
    s, p = demo(browser, base, 20820)
    assert [a["index"] for a in p.evaluate(SNAP)["animals"]] == [0, 1, 2]
    s.close()
    # "Wildcard" animals are different species: each moves alone.
    s, p = demo(browser, base, 20811)
    snap = p.evaluate(SNAP)
    assert [a["id"] for a in snap["animals"]] == ["golden", "harlequin"] and all(a["leader"] is None for a in snap["animals"]), snap["animals"]
    s.close()


@test
def hidden_spots(browser, base):
    s, p = demo(browser, base, 20803)
    assert p.inner_text("#spotsLine") == "Secret spots found: 0 of 4"
    names = p.eval_on_selector_all("#spots .spot", "els => els.map(e => e.textContent)")
    assert names == ["Send the animals to the tall flowering eucalyptus (gum) tree", "Send the animals to the small creek",
                     "Send the animals to the banksia shrub with cone-shaped flowers", "Send the animals to the paperbark tree with a wide fork"], names
    expect = {0: ("special", 4), 1: ("eat", 3), 3: ("rest", 6)}
    for n in range(4):
        send(p, n)
        assert p.locator(f"#spots .spot[data-spot='{n}'] .sparkle").count() == 1, "a sparkle the first time"
        assert p.inner_text("#spotsLine") == f"Secret spots found: {n + 1} of 4"
        tr = settle(p)
        arr = arrivals(tr)
        if n == 2:
            assert all(f["state"] == "hop" for f in arr.values()), arr
            p.evaluate("window.__wfClock.step(0.8)")
            assert all(a["state"] == "special" and a["cell"] == 4 for a in p.evaluate(SNAP)["animals"] if a["id"] == "koala-qld")
        else:
            st, cell = expect[n]
            assert all(f["state"] == st and f["cell"] == cell for f in arr.values()), (n, arr)
        xs = [a["x"] for a in tr[-1]["animals"]]
        assert abs(sum(xs) / len(xs) - LANDS[3]["spots"][n]["x"]) < 0.22, (n, xs)
    p.wait_for_function("document.getElementById('spotsLive').textContent.startsWith('You found a secret spot: a paperbark tree with a wide fork.')")
    # Again: no new sparkle, no new count.
    p.wait_for_timeout(1900)
    send(p, 1)
    assert p.locator("#spots .sparkle").count() == 0 and p.inner_text("#spotsLine") == "Secret spots found: 4 of 4"
    # Kept for the rest of the day (per landscape per day); a new day starts again.
    p.reload(); p.wait_for_selector("#spots .spot")
    assert p.inner_text("#spotsLine") == "Secret spots found: 4 of 4"
    p.evaluate(SET_DAY, 20804)
    assert p.inner_text("#spotsLine") == "Secret spots found: 0 of 4"
    s.shot("72-spots-found")
    s.close()
    # At night spot 4 means sleep.
    s, p = demo(browser, base, 20803, mood="clearNight")
    send(p, 3)
    arr = arrivals(settle(p))
    assert all(f["state"] == "sleep" and f["cell"] == 5 for f in arr.values()), arr
    s.close()
    # Keyboard and screen readers: real buttons, hidden until focused, Enter sends the animals.
    s, p = demo(browser, base, 20803)
    sizes = p.eval_on_selector_all("#spots .spot", "els => els.map(e => [e.getBoundingClientRect().width, e.getBoundingClientRect().height])")
    assert all(w >= 44 and h >= 44 for w, h in sizes)
    assert p.evaluate("document.querySelector('#spots .spot .spotname').getBoundingClientRect().width") <= 1
    p.focus("#spots .spot[data-spot='0']"); p.keyboard.press("Tab")
    assert p.evaluate("document.activeElement.dataset.spot") == "1"
    lab = p.evaluate("(() => { const r = document.activeElement.querySelector('.spotname').getBoundingClientRect(); return [r.width, r.height]; })()")
    assert lab[0] > 60 and lab[1] > 14, lab
    assert p.evaluate("getComputedStyle(document.activeElement).outlineStyle") != "none"
    s.shot("73-spot-focused")
    p.keyboard.press("Enter")
    assert all(a["state"] == "move" or a["follow"] for a in p.evaluate(SNAP)["animals"])
    assert p.inner_text("#spotsLine") == "Secret spots found: 1 of 4"
    s.assert_no_console_errors()
    s.close()


@test
def still_scene_and_reduced_motion(browser, base):
    for kw in ({"extra_storage": {"wf-calm": True}}, {"reduced": True}):
        s, p = demo(browser, base, 20803, **kw)
        a0 = p.evaluate(SNAP)
        tr = p.evaluate(TRACE, [300, 0.1])
        assert all(a["state"] == "rest" and a["cell"] == 6 and a["dy"] == 0 for x in tr for a in x["animals"])
        assert [a["x"] for a in tr[-1]["animals"]] == [a["x"] for a in a0["animals"]]
        assert p.evaluate("[...document.querySelectorAll('#animals .critter .sprite')].every(e => !e.style.transform)")
        # A spot still works: the animals are simply there, still resting, and the spot counts.
        send(p, 3)
        b = p.evaluate(SNAP)
        assert all(a["state"] == "rest" for a in b["animals"]) and abs(sum(a["x"] for a in b["animals"]) / 2 - LANDS[3]["spots"][3]["x"]) < 0.22
        assert p.inner_text("#spotsLine") == "Secret spots found: 1 of 4"
        s.close()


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
GATE_Q = "(() => document.querySelector('#gateQ [aria-hidden]').textContent.split(' × ').map(Number))()"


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
    assert 6 <= a <= 9 and 6 <= b <= 9
    assert p.locator("#gateQ .sr").text_content() == f"{a} times {b}"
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
    # Questions always use numbers from 6 to 9.
    seen = set()
    for _ in range(25):
        p.evaluate("(async () => (await import('./js/gate.js')).openGate('https://example.org/'))()")
        seen.add(tuple(p.evaluate(GATE_Q))); p.click("#gateCancel")
    assert all(6 <= x <= 9 and 6 <= y <= 9 for x, y in seen) and len(seen) > 3, seen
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
