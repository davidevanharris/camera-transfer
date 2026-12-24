"""Geography Animals: the map engine, the map explorer, Find it and the compass (js/geo/map.js, parts/map.js,
act/findit.js, act/compass.js; docs/geography-animals-spec.md 3.1 to 3.3). The modules are imported inside the
app's own page and driven there with a hand-built ctx and the template country (a small, true Panama), so nothing
depends on the hub or on countries/pa.json existing. Run through tests/run_all.py (its test_geo_*.py rule):
    python3 tests/run_all.py geo_map"""
from harness import test, Session

PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const Gm = await import(u('js/geo/geomath.js'));
  const St = await import(u('js/geo/store.js'));
  const Mp = await import(u('js/geo/map.js'));
  const Part = (await import(u('js/geo/parts/map.js'))).default;
  const Fi = await import(u('js/geo/act/findit.js'));
  const Co = await import(u('js/geo/act/compass.js'));
  const country = await (await fetch(u('data/geo/country-template.json'))).json();
  const shapes = await (await fetch(u('data/geo/world-shapes.json'))).json();
  const world = await (await fetch(u('data/geo/world.json'))).json();
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  let seed = 11; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const log = { seen: [], done: 0, back: 0, said: [] };
  const makeCtx = (band, extra = {}) => ({
    world, shapes, country, band, rand,
    t: (x) => St.bandText(x, band), shows: (it) => St.shows(it, band),
    units: 'metric', home: null, hereWeather: () => null, use: async () => null,
    go() {}, back() { log.back++; }, openPart() {}, openAct() {}, seen(id) { log.seen.push(id); }, done() { log.done++; },
    quizFor: () => [], announce(t) { log.said.push(t); }, reducedMotion: true, openLanguage() {}, ...extra });
  const box = () => { const d = document.createElement('div'); d.style.cssText = 'position:fixed;left:0;top:0;width:390px;z-index:99999;background:#fff'; document.body.appendChild(d); return d; };
  // No counting anywhere: no "3 of 5", "2/5", score, points, streak, "wrong".
  const SCORE = /\d+\s*(\/|of)\s*\d+|score|points|streak|wrong|correct:/i;
"""


def _run(browser, base, body, width=390):
    s = Session(browser, base, demo=True, width=width, reduced=True)
    try:
        p = s.open()
        out = p.evaluate("async () => {" + PRELUDE + body + "}")
        s.assert_no_console_errors(allow=("favicon",))
        return out
    finally:
        s.close()


@test
def geo_map_arithmetic(browser, base):
    r = _run(browser, base, r"""
      const P = Gm.makeProjection(country.map.projection);
      const pts = [[-79.52, 8.98], [-82.43, 8.43], [-77.5, 7.6]];
      const trip = pts.map((p) => { const q = P.from(P.to(p)); return Math.abs(q[0] - p[0]) < 1e-9 && Math.abs(q[1] - p[1]) < 1e-9; });
      const sq = [[0, 0], [2, 0], [2, 2], [0, 2]];
      const pip = [Gm.pointInPoly([1, 1], sq), Gm.pointInPoly([3, 1], sq), Gm.pointInPoly([-80.5, 8.5], country.map.outline[0])];
      const nearDavid = (Gm.nearestRegion(country, [-82.43, 8.45]) || {}).id;
      const colon = country.map.places.find((p) => p.id === 'colon-city'), city = country.map.places.find((p) => p.id === 'panama-city');
      const deg = Gm.bearingDeg([colon.lon, colon.lat], [city.lon, city.lat]);
      const j8 = Co.judge(colon, city, 'SE', 8), j8c = Co.judge(colon, city, 'S', 8), j8o = Co.judge(colon, city, 'N', 8);
      const j4 = Co.judge(colon, city, Gm.compass4(deg), 4);
      return { trip, pip, nearDavid, c8: Gm.compass8(deg), deg, v: [j8.verdict, j8c.verdict, j8o.verdict, j4.verdict], gap: [Co.angleGap(350, 10), Co.angleGap(90, 270)] };""")
    assert all(r["trip"]), r
    assert r["pip"] == [True, False, True], r
    assert r["nearDavid"] == "chiriqui", r
    assert r["c8"] == "SE" and 90 < r["deg"] < 180, r
    assert r["v"] == ["right", "close", "other", "right"], r
    assert r["gap"] == [20, 180], r


@test
def geo_map_layers_follow_band(browser, base):
    r = _run(browser, base, r"""
      const out = {};
      for (const band of [1, 2, 3, 4]) {
        const d = box(); const m = Mp.createMap(d, { kind: 'country', ctx: makeCtx(band), country });
        await wait(30);
        const ids = (k) => [...m.svg.querySelectorAll(`[data-kind="${k}"]`)].map((n) => n.getAttribute('data-id'));
        const vis = (cls) => getComputedStyle(m.svg.querySelector('.gm-g-' + cls)).display !== 'none';
        out['b' + band] = { places: ids('place'), lines: ids('line'), regions: vis('regions'), seas: vis('seaLabels'), grid: vis('grid'),
          zoomBtns: m.el.querySelectorAll('.gm-zbtn').length, text: m.svg.textContent };
        m.destroy(); d.remove();
      }
      const w1 = box(); const mw1 = Mp.createMap(w1, { kind: 'world', ctx: makeCtx(1) }); out.w1 = mw1.svg.textContent; out.w1cont = mw1.svg.querySelectorAll('[data-kind="continent"]').length; mw1.destroy(); w1.remove();
      const w4 = box(); const mw4 = Mp.createMap(w4, { kind: 'world', ctx: makeCtx(4) }); out.w4 = mw4.svg.textContent; mw4.destroy(); w4.remove();
      out.outline = Mp.outlinePath(country, 200, 100).slice(0, 1);
      out.rose8 = Mp.compassRose(80, 8).querySelectorAll('.gm-rose-spike').length;
      out.rose4 = Mp.compassRose(80, 4).querySelectorAll('.gm-rose-spike').length;
      return out;""")
    b1, b2, b3, b4 = r["b1"], r["b2"], r["b3"], r["b4"]
    assert "panama-city" in b1["places"] and "volcan-baru" in b1["places"], b1["places"]
    assert "david" not in b1["places"] and "coiba" not in b1["places"], b1["places"]
    assert not b1["regions"] and not b1["seas"] and b1["zoomBtns"] == 3, b1
    assert b2["regions"] and b2["seas"] and "david" in b2["places"], b2
    assert "chagres" not in b2["lines"] and "chagres" in b3["lines"] and "canal" in b1["lines"], (b2["lines"], b3["lines"])
    assert not b3["grid"] and b4["grid"], (b3["grid"], b4["grid"])
    assert "The warm middle line" in r["w1"] and "Tropic" not in r["w1"] and r["w1cont"] == 7, r["w1"][:200]
    assert "Prime Meridian" in r["w4"] and "Tropic of Cancer" in r["w4"] and "North Pole" in r["w4"], r["w4"][:300]
    assert r["outline"] == "M" and r["rose8"] == 16 and r["rose4"] == 8, r


@test
def geo_map_explorer_tap_and_keyboard_open_region_card(browser, base):
    s = Session(browser, base, demo=True, reduced=True)
    try:
        p = s.open()
        p.evaluate("async () => {" + PRELUDE + r"""
          const d = box(); d.id = 'gmTest';
          window.__gmStop = Part.mount(d, makeCtx(2));
          window.__gmLog = log;
          await wait(60);
        }""")
        # Keyboard: focus Chiriquí's region and press Enter.
        p.focus('#gmTest [data-kind="region"][data-id="chiriqui"]')
        p.keyboard.press("Enter")
        p.wait_for_function("() => /Chiriquí/.test(document.querySelector('#gmTest .gm-card')?.textContent || '')", timeout=5000)
        card = p.evaluate("() => document.querySelector('#gmTest .gm-card').textContent")
        assert "Province" in card and "Capital: David" in card, card
        # Tap: the middle of Veraguas's soft circle.
        box = p.evaluate("() => { const r = document.querySelector('#gmTest [data-kind=\"region\"][data-id=\"veraguas\"]').getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; }")
        p.mouse.click(box[0], box[1])
        p.wait_for_function("() => /Veraguas/.test(document.querySelector('#gmTest .gm-card')?.textContent || '')", timeout=5000)
        lit = p.evaluate("() => document.querySelector('#gmTest [data-id=\"veraguas\"]').classList.contains('gm-lit')")
        assert lit
        # The list under the map does the same as a tap.
        p.evaluate("() => [...document.querySelectorAll('#gmTest .gm-row')].find((b) => /Darién/.test(b.textContent)).click()")
        card = p.evaluate("() => document.querySelector('#gmTest .gm-card').textContent")
        assert "Darién" in card, card
        groups = p.evaluate("() => [...document.querySelectorAll('#gmTest .gm-list-title')].map((h) => h.textContent)")
        assert groups == ["Regions", "Places", "Rivers and mountains"], groups
        assert p.evaluate("() => window.__gmLog.seen.includes('map')"), "explorer should mark the part explored"
        p.evaluate("() => window.__gmStop()")
        assert p.evaluate("() => !document.querySelector('#gmTest .gm-map')")
        s.assert_no_console_errors(allow=("favicon",))
    finally:
        s.close()


@test
def geo_findit_never_counts_and_finishes(browser, base):
    r = _run(browser, base, r"""
      const out = { texts: [] };
      const all1 = Fi.candidates(country, 1, (it) => St.shows(it, 1));
      out.b1 = Fi.chooseTargets(all1, 1, [], rand).map((c) => c.item.id);
      const d = box(); const ctx = makeCtx(3);
      const stop = Fi.default.mount(d, ctx);
      await wait(40);
      const snap = () => out.texts.push(d.textContent);
      // First target: "Show me", then pick it from the list.
      for (let i = 0; i < 8; i++) {
        const q = d.querySelector('.gm-prompt').textContent;
        if (/You found them all/.test(q)) break;
        const name = q.replace(/^Can you find /, '').replace(/\?$/, '');
        if (i === 0) { d.querySelector('.gm-show').click(); snap(); out.shown = d.querySelector('.gm-say').textContent; out.pulse = !!d.querySelector('.gm-pulse'); }
        if (i === 1) { // a tap on something else names it, then shows the right one
          const other = [...d.querySelectorAll('.gm-pick-list .gm-row')].find((b) => b.textContent !== name);
          other.click(); snap(); out.other = d.querySelector('.gm-say').textContent;
        }
        [...d.querySelectorAll('.gm-pick-list .gm-row')].find((b) => b.textContent === name).click();
        snap();
        if (!/^Yes, that is/.test(d.querySelector('.gm-say').textContent)) { out.bad = d.querySelector('.gm-say').textContent; break; }
        d.querySelector('.gm-next').click();
        out.asked = (out.asked || 0) + 1;
      }
      snap();
      out.end = d.querySelector('.gm-prompt').textContent;
      out.buttons = [...d.querySelectorAll('.gm-end-row button')].map((b) => b.textContent);
      out.done = log.done;
      out.score = out.texts.some((t) => SCORE.test(t));
      stop();
      out.gone = !d.querySelector('.gm-findit');
      return out;""")
    assert len(r["b1"]) == 2 and r["b1"][0] == "panama-city", r["b1"]
    assert not r.get("bad"), r
    assert r["asked"] == 5, r
    assert r["shown"] == "Here it is." and r["pulse"], r
    assert r["other"].startswith("That is ") and r["other"].endswith("Here it is."), r["other"]
    assert r["end"] == "You found them all." and r["buttons"] == ["More places", "Back"], r
    assert r["done"] == 1 and not r["score"] and r["gone"], r


@test
def geo_compass_points_by_band_and_gentle_answers(browser, base):
    r = _run(browser, base, r"""
      const out = {};
      for (const band of [1, 3]) {
        const d = box(); const stop = Co.default.mount(d, makeCtx(band));
        await wait(30);
        const dirs = [...d.querySelectorAll('.gm-dir')].map((b) => b.dataset.dir);
        const q = d.querySelector('.gm-prompt').textContent;
        const m = /^We are at (.+)\. Which way is (.+)\?$/.exec(q);
        const P = country.map.places;
        const a = P.find((p) => p.name === m[1]), b = P.find((p) => p.name === m[2]);
        const deg = Gm.bearingDeg([a.lon, a.lat], [b.lon, b.lat]);
        const right = band >= 3 ? Gm.compass8(deg) : Gm.compass4(deg);
        const wrong = dirs.find((x) => Co.angleGap(Co.POINT_DEG[x], Co.POINT_DEG[right]) === 180);
        d.querySelector(`.gm-dir[data-dir="${wrong}"]`).click();
        const afterWrong = d.querySelector('.gm-say').textContent;
        const glow = d.querySelector(`.gm-dir[data-dir="${right}"]`).classList.contains('gm-glow');
        d.querySelector(`.gm-dir[data-dir="${right}"]`).click();
        const afterRight = d.querySelector('.gm-say').textContent;
        // Go that way: the animal walks to a place in the chosen sector, or says there is none.
        [...d.querySelectorAll('.gm-chip')].find((c) => c.textContent === 'Go that way').click();
        const walks = [];
        for (const x of dirs) { d.querySelector(`.gm-dir[data-dir="${x}"]`).click(); walks.push(d.querySelector('.gm-say').textContent); }
        out['b' + band] = { dirs, afterWrong, glow, afterRight, walks, text: d.textContent };
        stop(); d.remove();
      }
      out.score = [out.b1.text, out.b3.text].some((t) => SCORE.test(t));
      out.done = log.done;
      return out;""")
    assert r["b1"]["dirs"] == ["N", "E", "S", "W"], r["b1"]["dirs"]
    assert r["b3"]["dirs"] == ["N", "NE", "E", "SE", "S", "SW", "W", "NW"], r["b3"]["dirs"]
    for b in ("b1", "b3"):
        x = r[b]
        assert x["afterWrong"].startswith("It is ") and "Here it is." in x["afterWrong"] and x["glow"], x
        assert x["afterRight"].startswith("Yes! "), x
        assert any(w.startswith("We went ") for w in x["walks"]), x["walks"]
    assert "Bearing" not in r["b3"]["afterRight"], "bearings in degrees are for b4 only"
    assert not r["score"] and r["done"] >= 1, r
