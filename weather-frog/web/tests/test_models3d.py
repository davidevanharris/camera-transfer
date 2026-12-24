"""The 3D animal models of the Lifelike art style (js/scene3d.js, js/mesh3d.js, js/data/models3d.js, models3d/).
Every listed animal has its model files, each file is accepted by the loader and gives sound poses that keep the
feet on the ground, and where the browser has no WebGL the scene shows the flat Lifelike puppet with no error.
Registered with the harness like the other test files; it can also be run on its own:
    python3 tests/run_all.py models3d"""
import base64, json, re

from harness import test, Session, ROOT

MODELS = ROOT / "models3d"
APP = ROOT.parent / "WeatherFrog" / "Animals"
PLANS = {"walker", "hopper", "frog", "bat"}
REBUILD = "Run tools/build_ios_scene.sh from weather-frog/web."


def _listed():
    """The model list as written in js/data/models3d.js: {id: plan}."""
    text = (ROOT / "js" / "data" / "models3d.js").read_text(encoding="utf-8")
    body = text[text.index("export const MODELS3D = {"):]
    return dict(re.findall(r'^\s*"([^"]+)":\s*\{\s*plan:\s*"([^"]+)"', body, re.M))


@test
def models3d_list_has_its_files(browser=None, base=None):
    listed = _listed()
    assert listed, "js/data/models3d.js lists no models"
    rigs = (ROOT / "js" / "data" / "photorigs.js").read_text(encoding="utf-8")
    for mid, plan in listed.items():
        assert plan in PLANS, (mid, plan)
        # Only a Lifelike puppet can be drawn from a model, and the puppet is what shows when the model cannot.
        assert f'"{mid}":' in rigs, f"{mid} has a 3D model but no Lifelike puppet (js/data/photorigs.js) to fall back on"
        meta_path, bin_path = MODELS / f"{mid}.w3d.json", MODELS / f"{mid}.w3d.bin"
        assert meta_path.exists() and bin_path.exists(), f"models3d/{mid}.w3d.json or .bin is missing"
        meta, data = json.loads(meta_path.read_text(encoding="utf-8")), bin_path.read_bytes()
        assert meta["format"] == "w3d" and meta["version"] in (1, 2) and meta["id"] == mid, (mid, meta.get("format"), meta.get("version"), meta.get("id"))
        # A version 2 model may name a skin picture: the file is there, is the size the model says, and every corner has a place in it.
        skin = meta.get("texture") if meta["version"] >= 2 else None
        skin_bytes = None
        if skin:
            assert re.fullmatch(r"[A-Za-z0-9.-]+\.(webp|jpg|png)", skin["file"]), (mid, skin["file"])
            skin_path = MODELS / skin["file"]
            assert skin_path.exists(), f"models3d/{skin['file']} (the skin picture of {mid}) is missing"
            skin_bytes = skin_path.read_bytes()
            assert len(skin_bytes) == skin["bytes"], (mid, len(skin_bytes), skin["bytes"])
            uvs = [part for part in meta["layout"] if part["name"] == "uvs"]
            assert len(uvs) == 1 and uvs[0]["type"] == "uint16" and uvs[0]["components"] == 2 and uvs[0]["count"] == meta["counts"]["vertices"], (mid, uvs)
            total = len(data) + len(skin_bytes) + meta_path.stat().st_size
            assert total <= 700 * 1024, f"{mid}: model, description and skin picture take {total} bytes together (wanted: about 600 KB)"
        assert meta["plan"] == plan, f'{mid}: the list says "{plan}", the model file says "{meta["plan"]}"'
        assert meta["binBytes"] == len(data), (mid, meta["binBytes"], len(data))
        # The iPhone app's packed copy holds the same model.
        packed = APP / f"{mid}.w3d.js"
        assert packed.exists(), f"WeatherFrog/Animals/{mid}.w3d.js is missing. {REBUILD}"
        m = re.fullmatch(r'window\.__wfModel3D&&window\.__wfModel3D\((\{.*\}),"([A-Za-z0-9+/=]*)"(?:,"data:image/(?:webp|jpeg|png);base64,([A-Za-z0-9+/=]*)")?\);\n',
                         packed.read_text(encoding="utf-8"), re.S)
        assert m, f"WeatherFrog/Animals/{mid}.w3d.js is not a packed model. {REBUILD}"
        app_meta = json.loads(m.group(1))
        assert base64.b64decode(m.group(2)) == data, f"WeatherFrog/Animals/{mid}.w3d.js differs from models3d/{mid}.w3d.bin. {REBUILD}"
        assert all(app_meta[k] == meta[k] for k in ("id", "plan", "version", "counts", "layout", "bones", "legs", "binBytes", "texture") if k in meta), f"{mid}: packed description differs. {REBUILD}"
        # The packed copy carries the skin picture exactly when the model has one.
        if skin_bytes is None:
            assert m.group(3) is None, f"WeatherFrog/Animals/{mid}.w3d.js carries a skin picture the model does not name. {REBUILD}"
        else:
            assert m.group(3) is not None and base64.b64decode(m.group(3)) == skin_bytes, f"WeatherFrog/Animals/{mid}.w3d.js does not carry models3d/{skin['file']}. {REBUILD}"
    # No model file is left out of the list, and the app has no packed model the web does not know.
    on_disk = {p.name[:-len(".w3d.json")] for p in MODELS.glob("*.w3d.json")}
    assert on_disk == set(listed), f"models3d/ and js/data/models3d.js disagree: {sorted(on_disk ^ set(listed))}"
    packed_ids = {p.name[:-len(".w3d.js")] for p in APP.glob("*.w3d.js")}
    assert packed_ids == set(listed), f"WeatherFrog/Animals/*.w3d.js and js/data/models3d.js disagree: {sorted(packed_ids ^ set(listed))}. {REBUILD}"
    # The app's copy of the scene knows the same list.
    bundle = (APP / "scene.bundle.js").read_text(encoding="utf-8")
    assert "MODELS3D" in bundle, f"WeatherFrog/Animals/scene.bundle.js was built before the 3D models were added. {REBUILD}"
    tail = bundle[bundle.index("MODELS3D"):][:4000]
    for mid, plan in listed.items():
        assert re.search(r'"%s":\s*\{\s*plan:\s*"%s"' % (re.escape(mid), plan), tail), f"scene.bundle.js does not list the 3D model {mid}. {REBUILD}"


POSES = """async () => {
  const M = await import('./js/mesh3d.js'), S = await import('./js/scene3d.js'), L = (await import('./js/data/models3d.js')).MODELS3D;
  const flat = (pose) => pose.flatMap((p) => [...p.q, ...p.t]);
  const base = { side: 1, speed: 0, go: 0, phase: 0.3, hind: 1, front: 1, pitch: 0, up: 0, head: 0, look: 0, launch: 0, pause: 0, air: 0, rise: 0, flap: 0, hang: 0 };
  const states = {
    stand: {}, walk0: { speed: 0.5, go: 1, phase: 0 }, walk1: { speed: 0.5, go: 1, phase: 0.25 }, walk2: { speed: 0.5, go: 1, phase: 0.5 }, walk3: { speed: 0.5, go: 1, phase: 0.75 },
    sit: { hind: 0.4, front: 0.88, pitch: 0.5 }, sleep: { hind: 0.35, front: 0.35, head: 0.4 }, graze: { front: 0.8, pitch: -0.2, head: 0.6 },
    situp: { hind: 0.35, front: 1.3, pitch: 0.9, up: 1 }, look: { look: 0.9, side: -1 },
    push: { launch: 0.6 }, leap: { air: 1, rise: 0.4 }, land: { pause: 0.3 }, beat: { air: 1, flap: 0.3 }, roost: { hang: 1 },
  };
  const out = {};
  for (const id of Object.keys(L)) {
    const meta = await (await fetch('models3d/' + id + '.w3d.json')).json(), bin = await (await fetch('models3d/' + id + '.w3d.bin')).arrayBuffer();
    const model = M.parseW3D(meta, bin), again = await M.loadW3D('models3d/', id);
    // A model that names a skin picture has a place in it for every corner, and loadW3D brings the picture along.
    const named = meta.version >= 2 && !!meta.texture;
    const skin = named ? { uvs: !!again.uvs && again.uvs.length === (model.positions.length / 3) * 2, loaded: !!again.picture && again.picture.width === meta.texture.width && again.picture.height === meta.texture.height }
      : { uvs: !again.uvs, loaded: !again.picture };
    const geo = S.measure(model), r = { plan: model.meta.plan, corners: model.positions.length / 3, same: again.positions.length === model.positions.length, skin, geo, poses: {} };
    for (const [name, change] of Object.entries(states)) {
      const st = Object.assign({}, base, change), pose = S.solidPose(model, st), twice = S.solidPose(model, Object.assign({}, base, change));
      const b = S.posedBounds(model, pose), nums = flat(pose);
      r.poses[name] = { finite: nums.every(Number.isFinite) && [...b.min, ...b.max].every(Number.isFinite), steady: JSON.stringify(nums) === JSON.stringify(flat(twice)),
        bones: pose.length === model.bones.length, low: b.min[1], high: b.max[1] };
    }
    // What the engine hands over, read from a stand-in animal: plain numbers, and a camera angle for each way of facing.
    const st = S.engineState({ facing: -1, vx: 30, pace: 60, look: 0.2, nod: 0.1, body: { ph: 0.4, H: 100, span: 120, hb: 90, hf: 100, head: { x: 0.2 } } }, 150);
    r.state = st;
    r.yaw = [S.yawOf({ facing: 1, turn: 1 }), S.yawOf({ facing: 1, turn: 0.16 }), S.yawOf({ facing: -1, turn: 0.16 }), S.yawOf({ facing: -1, turn: 1 })];
    out[id] = r;
  }
  let bad = null, future = null;
  try { M.parseW3D({ format: 'w3d', version: 1, counts: { vertices: 1, triangles: 1, bones: 1 }, binBytes: 5, layout: [], bones: [] }, new ArrayBuffer(4)); } catch (e) { bad = String(e.message); }
  try { M.parseW3D({ format: 'w3d', version: 3, counts: { vertices: 1, triangles: 1, bones: 1 }, binBytes: 4, layout: [], bones: [] }, new ArrayBuffer(4)); } catch (e) { future = String(e.message); }
  return { out, bad, future };
}"""


@test
def models3d_files_parse_and_pose(browser, base):
    """parseW3D takes every model file; each gives finite, repeatable poses with its feet on the ground."""
    listed = _listed()
    s = Session(browser, base, demo=True, manual_clock=True)
    p = s.open()
    got = p.evaluate(POSES)
    assert got["bad"] and "bytes" in got["bad"], f"a model file of the wrong size must be refused, got {got['bad']!r}"
    assert got["future"] and "version" in got["future"], f"a model file of an unknown version must be refused, got {got['future']!r}"
    assert set(got["out"]) == set(listed), sorted(got["out"])
    for mid, r in got["out"].items():
        assert r["plan"] == listed[mid] and r["corners"] > 500 and r["same"], (mid, r["plan"], r["corners"])
        assert r["skin"]["uvs"] and r["skin"]["loaded"], f"{mid}: the skin picture and the model do not go together: {r['skin']}"
        g = r["geo"]
        assert g["halfW"] > 0.5 and g["up"] > 0.3 and g["down"] > 0 and g["span"] >= 2 * g["halfW"] - 1e-9 and g["head"] >= 0, (mid, g)
        for name, q in r["poses"].items():
            assert q["finite"] and q["steady"] and q["bones"], (mid, name, q)
        if listed[mid] in ("walker", "hopper"):
            stand = r["poses"]["stand"]
            # One model unit is the animal's length. Standing and walking, the lowest point is on the ground line.
            for name in ("stand", "walk0", "walk1", "walk2", "walk3", "look"):
                q = r["poses"][name]
                assert -0.12 <= q["low"] <= 0.12 and 0.3 < q["high"] < 1.6, (mid, name, q)
            # Sitting, sleeping and grazing lower the body; the feet neither sink into the ground nor float.
            for name in ("sit", "sleep", "graze"):
                q = r["poses"][name]
                assert -0.15 <= q["low"] <= 0.12, (mid, name, q)
            assert r["poses"]["sleep"]["high"] < stand["high"] - 0.02, (mid, "sleep is no lower than standing", r["poses"]["sleep"], stand)
        st = r["state"]
        assert st["side"] == -1 and abs(st["speed"] - 0.2) < 1e-9 and st["go"] == 1 and abs(st["hind"] - 0.9) < 1e-9 and st["pitch"] > 0, st
        y = r["yaw"]
        # Facing right is near 0, facing left near half a turn, and the turn between them passes through face on with no jump.
        assert 0 <= y[0] < 0.4 and abs(y[1] - y[2]) < 1e-9 and abs(y[1] - 1.5708) < 1e-3 and 2.7 < y[3] <= 3.1416, y
    s.assert_no_console_errors()
    s.close()


# A day whose animals include one with a 3D model, shown in Lifelike; answers that animal's id.
SHOW_MODEL_DAY = """async () => {
  const A = await import('./js/animals.js'), L = (await import('./js/data/models3d.js')).MODELS3D;
  let day = 20800, id = null;
  for (; day < 21200 && !id; day++) id = (A.dayPlan(day).animals.find((a) => L[a.id]) || {}).id || null;
  if (!id) return null;
  window.__wfDay = day - 1;
  const f = await import('./js/forecast.js'), st = await import('./js/state.js'), sc = await import('./js/scene.js');
  sc.setArtStyle('photo'); f.renderScene(st.currentWeather());
  return id;
}"""
# How much is drawn on the animals' canvas inside one animal's box (the count of pixels that are not see-through).
INK = """(id) => { const s = window.__wfScene(), a = s.animals.find((x) => x.id === id), c = document.getElementById('critterCanvas');
  const k = c.width / c.getBoundingClientRect().width, x0 = Math.max(0, Math.round((a.x * a.W - a.size * 0.6) * k)), y0 = Math.max(0, Math.round((a.top - a.size * 0.2) * k));
  const w = Math.min(c.width - x0, Math.round(a.size * 1.2 * k)), h = Math.min(c.height - y0, Math.round((a.bottom - a.top + a.size * 0.3) * k));
  const d = c.getContext('2d').getImageData(x0, y0, Math.max(1, w), Math.max(1, h)).data; let n = 0; for (let i = 3; i < d.length; i += 4) if (d[i] > 40) n++;
  return { ink: n, top: a.top, bottom: a.bottom, size: a.size, state: a.state }; }"""
NO_WEBGL = """(() => { const real = HTMLCanvasElement.prototype.getContext;
  HTMLCanvasElement.prototype.getContext = function (kind, ...rest) { return /webgl/i.test(String(kind)) ? null : real.call(this, kind, ...rest); }; })();"""
PARTS_LOADED = "(id) => { const s = window.__wfScene(); return !!s && s.set === 'photo' && s.puppets.includes(id); }"


def _on_canvas(p, mid):
    """Steps the scene until the animal is on the canvas (its pictures load in the background); answers what was found."""
    got = None
    for _ in range(40):
        p.evaluate("window.__wfClock.step(0.1)")
        got = p.evaluate(INK, mid)
        if got["ink"] > 400:
            break
        p.wait_for_timeout(150)
    return got


@test
def models3d_fallback_without_webgl(browser, base):
    """No WebGL: the Lifelike puppet is drawn as before, no model is fetched, and nothing is reported as an error."""
    s = Session(browser, base, demo=True, manual_clock=True)
    s.ctx.add_init_script(NO_WEBGL)
    asked = []
    s.page.on("request", lambda r: "/models3d/" in r.url and asked.append(r.url))
    p = s.open()
    mid = p.evaluate(SHOW_MODEL_DAY)
    assert mid, "no day in the next year shows an animal that has a 3D model"
    p.wait_for_function(PARTS_LOADED, arg=mid)
    p.wait_for_function("document.getElementById('land').classList.contains('haspic')")
    got = _on_canvas(p, mid)
    status, scene = p.evaluate("window.__wf3d()"), p.evaluate("window.__wfScene()")
    assert status == {"webgl": False, "models": {}}, status
    assert scene["solid"] == [] and mid in scene["puppets"], (scene["solid"], scene["puppets"])
    assert not asked, f"a device that cannot draw models should not fetch them: {asked}"
    assert got["ink"] > 400 and got["top"] < got["bottom"], f"the flat puppet of {mid} is not on the canvas: {got}"
    s.shot("models3d-fallback-flat")
    s.assert_no_console_errors()
    s.close()


@test
def models3d_scene_draws_model_or_puppet(browser, base):
    """With whatever this browser has: once the model has loaded (or failed) the animal is on the canvas, walking
    and resting, as its model where WebGL works and as its puppet where it does not, with no error either way."""
    s = Session(browser, base, demo=True, manual_clock=True)
    bad = []
    s.page.on("response", lambda r: "/models3d/" in r.url and r.status >= 400 and bad.append(r.url))
    p = s.open()
    mid = p.evaluate(SHOW_MODEL_DAY)
    assert mid, "no day in the next year shows an animal that has a 3D model"
    p.wait_for_function(PARTS_LOADED, arg=mid)
    p.wait_for_function("(id) => { const s = window.__wf3d(); return !s.webgl || s.models[id] === 'ready' || s.models[id] === 'failed'; }", arg=mid, timeout=30000)
    status = p.evaluate("window.__wf3d()")
    assert not bad, bad
    if status["webgl"]:
        assert status["models"].get(mid) == "ready", f"WebGL works here but the model of {mid} did not load: {status}"
    first = _on_canvas(p, mid)
    assert first["ink"] > 400, f"{mid} never appeared on the canvas: {first}"
    seen = []
    # Resting, then sent to a secret spot (a walk and a turn), then resting again.
    for step in range(60):
        if step == 10:
            p.evaluate("import('./js/scene.js').then(m => m.sendTo(0))")
        p.evaluate("window.__wfClock.step(0.1)")
        if step % 6 == 5:
            got = p.evaluate(INK, mid)
            got["solid"] = mid in p.evaluate("window.__wfScene().solid")
            seen.append(got)
    for got in seen:
        assert got["ink"] > 400, f"{mid} is missing from the canvas: {got}"
        assert got["bottom"] - got["top"] >= got["size"] * 0.25 and got["top"] < got["bottom"], got
    if status["webgl"] and p.evaluate("window.__wf3d().webgl"):
        assert all(g["solid"] for g in seen), f"the model of {mid} is ready but the puppet was drawn: {seen}"
    else:
        assert not any(g["solid"] for g in seen), seen
    # Another art style never uses a model.
    p.evaluate("import('./js/scene.js').then(m => m.setArtStyle('storybook'))")
    p.evaluate("window.__wfClock.step(0.1)")
    assert p.evaluate("window.__wfScene().solid") == [] and p.evaluate("window.__wfScene().set") == ""
    s.shot("models3d-scene")
    s.assert_no_console_errors()
    s.close()
