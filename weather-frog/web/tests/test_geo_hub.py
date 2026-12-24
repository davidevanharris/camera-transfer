"""Geography Animals: the hub (js/geo/hub.js, store.js, loader.js, registry.js; docs/geography-animals-spec.md 1.1,
2.1, 5.7, W1). The age card comes first and one tap goes to the World; the choice survives a reload; "Change my
age" reopens the card; the continent list works with no map module; a country without a page opens its small fact
card with its note; the passport has no counts; "Start again" clears only Geography Animals; nothing is asked of
any host but the page's own. Other builders' files are kept out with window.__wfGeoOnly so these tests do not
depend on them. Run through tests/run_all.py (picked up by its test_geo_*.py rule):  python3 tests/run_all.py geo_"""
import json, re, shutil, subprocess

from harness import test, Session, Skip, ROOT

FAILED_LOAD = ("Failed to load resource",)   # countries/pa.json or a geo stylesheet that is not written yet
ONLY_NOTHING = "window.__wfGeoOnly = { parts: [], acts: [], libs: [] };"
WORLD = json.loads((ROOT / "data" / "geo" / "world.json").read_text(encoding="utf-8"))


def _session(browser, base, storage=None, only=ONLY_NOTHING, **kw):
    s = Session(browser, base, demo=True, extra_storage=storage, **kw)
    s.ctx.add_init_script(only)
    return s


def _open_geo(s):
    p = s.open()
    p.click("#openGeo")
    p.wait_for_selector("#tab-geo:not([hidden])")
    p.wait_for_function("document.getElementById('geoRoot').dataset.ready === '1'", timeout=30000)
    return p


def _screen(p):
    return p.evaluate("document.querySelector('#geoRoot .geo-screen').dataset.screen")


def _saved(p):
    return p.evaluate("JSON.parse(localStorage.getItem('wf-geo:v1') || 'null')")


def _wait_screen(p, name):
    p.wait_for_function(f"(() => {{ const s = document.querySelector('#geoRoot .geo-screen'); return s && s.dataset.screen === {json.dumps(name)} && document.getElementById('geoRoot').dataset.ready === '1'; }})()", timeout=30000)


@test
def geo_band_for_table(browser=None, base=None):
    node = shutil.which("node")
    if not node:
        raise Skip("node is not installed")
    js = r"""
      const St = await import(process.argv[1]);
      const ages = St.AGES.map((a) => St.bandFor({ kind: 'age', value: a }));
      const grades = St.GRADES.map((g) => St.bandFor({ kind: 'grade', value: g }));
      const odd = [St.bandFor({ kind: 'age', value: 4 }), St.bandFor({ kind: 'age', value: 15 }), St.bandFor({ kind: 'grade', value: 9 }),
                   St.bandFor({ kind: 'nonsense', value: 5 }), St.bandFor(null), St.bandFor({ kind: 'older' })];
      const text = [St.bandText({ b1: 'one', b3: 'three' }, 2), St.bandText({ b1: 'one', b3: 'three' }, 4), St.bandText('plain', 3), St.bandText(null, 1)];
      const shows = [St.shows({ minBand: 2 }, 1), St.shows({ minBand: 2 }, 2), St.shows({ maxBand: 2 }, 3), St.shows({}, 4)];
      console.log(JSON.stringify({ ages, grades, odd, text, shows }));
    """
    out = subprocess.run([node, "--input-type=module", "-e", js, (ROOT / "js" / "geo" / "store.js").as_uri()],
                         capture_output=True, text=True, timeout=60)
    assert out.returncode == 0, out.stderr
    r = json.loads(out.stdout)
    assert r["ages"] == [1, 1, 2, 2, 3, 3, 3, 4, 4, 4], r["ages"]
    assert r["grades"] == [1, 1, 2, 2, 3, 3, 4, 4, 4], r["grades"]
    assert r["odd"] == [None, None, None, None, None, 4], r["odd"]
    assert r["text"] == ["one", "three", "plain", ""], r["text"]
    assert r["shows"] == [False, True, False, True], r["shows"]


@test
def geo_geomath_basics(browser=None, base=None):
    node = shutil.which("node")
    if not node:
        raise Skip("node is not installed")
    js = r"""
      const G = await import(process.argv[1]);
      const P = G.makeProjection({ lon0: -80.1, lat0: 8.4, k: 0.9893 });
      const back = P.from(P.to([-79.5, 9.1]));
      const colon = [-79.90, 9.36], pc = [-79.52, 8.98];
      const sq = [[0, 0], [2, 0], [2, 2], [0, 2]];
      console.log(JSON.stringify({
        back, bearing: G.compass8(G.bearingDeg(colon, pc)), km: G.haversineKm([0, 0], [1, 0]),
        inside: [G.pointInPoly([1, 1], sq), G.pointInPoly([3, 1], sq)],
        c4: [0, 44, 46, 134, 181, 269, 316].map(G.compass4), c8: [0, 22, 23, 90, 200, 337, 338].map(G.compass8),
        round: [G.roundKm(5234).text, G.roundKm(5234, true).text], bounds: G.boundsOf([[[0, 0], [2, 4]]], 0.5), along: G.alongPath([[0, 0], [2, 0]], 0.25)
      }));
    """
    out = subprocess.run([node, "--input-type=module", "-e", js, (ROOT / "js" / "geo" / "geomath.js").as_uri()],
                         capture_output=True, text=True, timeout=60)
    assert out.returncode == 0, out.stderr
    r = json.loads(out.stdout)
    assert abs(r["back"][0] + 79.5) < 1e-9 and abs(r["back"][1] - 9.1) < 1e-9, r["back"]
    assert r["bearing"] == "SE", r["bearing"]
    assert abs(r["km"] - 111.19) < 0.1, r["km"]
    assert r["inside"] == [True, False]
    assert r["c4"] == ["N", "N", "E", "E", "S", "W", "N"], r["c4"]
    assert r["c8"] == ["N", "N", "NE", "E", "S", "NW", "N"], r["c8"]
    assert r["round"] == ["about 5,200 km", "about 3,300 miles"], r["round"]
    assert r["bounds"] == [-1, -2, 3, 6], r["bounds"]
    assert r["along"] == [0.5, 0], r["along"]


@test
def geo_age_card_first_then_world_and_kept(browser, base):
    s = _session(browser, base)
    try:
        p = _open_geo(s)
        assert _screen(p) == "age"
        text = p.inner_text("#geoRoot")
        assert "How old are you?" in text and "Or, what grade are you in?" in text
        assert "It stays on this device." in text
        assert p.locator("[data-geo-age]").count() == 10 and p.locator("[data-geo-grade]").count() == 9 and p.locator("[data-geo-older]").count() == 1
        assert p.locator("#geoRoot input, #geoRoot textarea").count() == 0, "nothing to type on the age card"
        assert not re.search(r"\bNext\b", text), "one tap chooses: there is no Next button"
        p.click('[data-geo-age="7"]')
        _wait_screen(p, "world")
        saved = _saved(p)
        assert saved["pick"] == {"kind": "age", "value": 7} and saved["band"] == 2, saved
        assert p.evaluate("window.__wfGeo().band") == 2
        # The choice survives a reload: straight to the World.
        p.reload()
        p.wait_for_function("document.getElementById('verdict') && !/Loading/.test(document.getElementById('verdict').textContent)", timeout=60000)
        p.click("#openGeo")
        _wait_screen(p, "world")
        # "Change my age" reopens the card with the choice marked; a grade then moves the band.
        p.click("#geoChangeAge")
        _wait_screen(p, "age")
        assert p.get_attribute('[data-geo-age="7"]', "aria-pressed") == "true"
        assert p.get_attribute('[data-geo-age="8"]', "aria-pressed") == "false"
        p.click('[data-geo-grade="6"]')
        _wait_screen(p, "world")
        assert _saved(p)["band"] == 4 and _saved(p)["pick"] == {"kind": "grade", "value": 6}
        p.click("#geoChangeAge")
        _wait_screen(p, "age")
        p.click('[data-geo-grade="K"]')
        _wait_screen(p, "world")
        assert _saved(p)["band"] == 1 and _saved(p)["pick"] == {"kind": "grade", "value": "K"}
        s.assert_no_console_errors(allow=FAILED_LOAD)
    finally:
        s.close()


@test
def geo_world_and_continent_lists_without_the_map(browser, base):
    s = _session(browser, base, storage={"wf-geo:v1": {"v": 1, "pick": {"kind": "age", "value": 9}, "band": 3, "seen": {}, "stamps": {}}})
    try:
        p = _open_geo(s)
        _wait_screen(p, "world")
        assert p.locator(".gm-map, #geoRoot svg.gm-svg").count() == 0, "no map module was allowed"
        conts = p.eval_on_selector_all("[data-geo-continent]", "els => els.map(e => e.dataset.geoContinent)")
        by_size = [c["id"] for c in sorted(WORLD["continents"], key=lambda c: -c["area"])]
        assert conts == by_size, conts
        assert p.locator("[data-geo-ocean]").count() == 5
        # Start here: Panama, while it is the only ready country.
        if WORLD["ready"] == ["pa"]:
            assert "Start here: Panama" in p.inner_text(".geo-start")
        # An ocean opens its one-line card (band 3: its area).
        p.click('[data-geo-ocean="pacific"]')
        assert p.get_attribute('[data-geo-ocean="pacific"]', "aria-expanded") == "true"
        assert "Pacific Ocean" in p.inner_text("#geoOcean-pacific") and "square" in p.inner_text("#geoOcean-pacific")
        p.click('[data-geo-continent="north-america"]')
        _wait_screen(p, "continent")
        text = p.inner_text("#geoRoot")
        assert "23 countries" in text, text[:300]
        for sub in ("Central America", "Caribbean", "Northern America", "Territories"):
            assert sub in text, sub
        p.wait_for_selector('[data-geo-country="pa"]', timeout=20000)
        # A row for every entry on the continent: nothing is hidden because it has no page.
        want = {e["a2"].lower() for e in WORLD["countries"] if e["continent"] == "north-america"}
        got = set(p.eval_on_selector_all("[data-geo-entry], [data-geo-country]", "els => els.map(e => e.dataset.geoEntry || e.dataset.geoCountry)"))
        assert got == want, sorted(want ^ got)
        assert p.evaluate("window.__wfGeo().route.screen") == "continent"
        s.assert_no_console_errors(allow=FAILED_LOAD)
    finally:
        s.close()


@test
def geo_not_ready_country_opens_its_fact_card_with_its_note(browser, base):
    s = _session(browser, base, storage={"wf-geo:v1": {"v": 1, "pick": {"kind": "age", "value": 10}, "band": 3, "seen": {}, "stamps": {}}})
    try:
        p = _open_geo(s)
        _wait_screen(p, "world")
        p.click('[data-geo-continent="europe"]')
        _wait_screen(p, "continent")
        xk = next(e for e in WORLD["countries"] if e["a2"] == "XK")
        p.click('[data-geo-entry="xk"]')
        assert p.get_attribute('[data-geo-entry="xk"]', "aria-expanded") == "true"
        card = p.inner_text("#geoEntry-xk")
        assert xk["note"] in card, card
        assert xk["capital"] in card and "More about this place is coming." in card
        assert "(2024)" in card and "about" in card, "population is rounded and has its year"
        # A territory says who it belongs with, in neutral words.
        ax = next(e for e in WORLD["countries"] if e["a2"] == "AX")
        p.click('[data-geo-entry="ax"]')
        assert "Belongs with" in p.inner_text("#geoEntry-ax") and "Finland" in p.inner_text("#geoEntry-ax"), ax
        s.assert_no_console_errors(allow=FAILED_LOAD)
    finally:
        s.close()


@test
def geo_back_and_escape_go_one_screen_back(browser, base):
    s = _session(browser, base, storage={"wf-geo:v1": {"v": 1, "pick": {"kind": "older", "value": None}, "band": 4, "seen": {}, "stamps": {}}})
    try:
        p = _open_geo(s)
        _wait_screen(p, "world")
        assert p.inner_text("#geoBack").strip() == "‹ Forecast"
        p.click('[data-geo-continent="africa"]')
        _wait_screen(p, "continent")
        assert p.inner_text("#geoBack").strip() == "‹ Back"
        p.keyboard.press("Escape")
        _wait_screen(p, "world")
        p.click("#geoBack")
        p.wait_for_selector("#tab-geo", state="hidden")
        assert p.evaluate("!document.getElementById('tab-forecast').hidden")
    finally:
        s.close()


@test
def geo_parts_stamp_and_passport(browser, base):
    """A part added by hand opens from the plain country page (no country.js); exploring parts collects the stamp,
    shown as one plain line; the passport has the stamp and no counts; Start again clears only wf-geo:v1."""
    s = _session(browser, base, storage={"wf-geo:v1": {"v": 1, "pick": {"kind": "age", "value": 8}, "band": 2, "seen": {}, "stamps": {}}})
    try:
        p = _open_geo(s)
        _wait_screen(p, "world")
        p.evaluate("""async () => {
          const R = await import(new URL('js/geo/registry.js', document.baseURI).href);
          R.register('part', { id: 'where', kind: 'part', title: 'Where is it?', icon: 'emoji:🧭', minBand: 1, available: () => true,
            mount(el, ctx) { el.textContent = 'fake part ' + ctx.band; window.__fakeCtx = ctx; return () => { window.__fakeUnmounted = true; }; } });
        }""")
        p.click('[data-geo-country="pa"]')
        _wait_screen(p, "country")
        assert p.locator("#geoEasier").count() == 1 and p.locator("#geoMore").count() == 1
        p.click('[data-geo-part="where"]')
        _wait_screen(p, "part")
        assert "fake part 2" in p.inner_text("#geoRoot")
        ctx_ok = p.evaluate("""() => { const c = window.__fakeCtx; return [typeof c.t, typeof c.shows, typeof c.seen, typeof c.done, typeof c.use,
            typeof c.go, typeof c.back, typeof c.openPart, typeof c.openAct, typeof c.quizFor, typeof c.announce, typeof c.hereWeather,
            typeof c.openLanguage, c.units, c.country && c.country.iso2, c.t({ b1: 'a', b2: 'b' })]; }""")
        assert ctx_ok[:13] == ["function"] * 13 and ctx_ok[13] in ("metric", "imperial") and ctx_ok[14].lower() == "pa" and ctx_ok[15] == "b", ctx_ok
        # Exploring enough parts collects the stamp: one plain line on this screen.
        need = p.evaluate("(window.__fakeCtx.country.stamp && window.__fakeCtx.country.stamp.need) || 5")
        fresh = p.evaluate(f"""() => ['where','map','land','climate','animals','people','landuse','history','flag','words'].slice(0, {need})
            .map((id) => window.__fakeCtx.seen(id))""")
        assert fresh.count(True) == 1 and fresh[-1] is True, fresh
        p.wait_for_selector(".geo-stampline")
        assert "pa" in p.evaluate("window.__wfGeo().stamps")
        p.click(".geo-stampline button")
        _wait_screen(p, "passport")
        assert p.evaluate("window.__fakeUnmounted") is True, "leaving a part unmounts it"
        assert p.locator('.geo-stamp[data-iso2="pa"]').count() == 1
        text = p.inner_text("#geoRoot")
        assert not re.search(r"\d+\s*(of|/)\s*\d+", text), "the passport counts nothing"
        assert "Collected" in text
        # Start again: two taps, and only the Geography Animals entry goes.
        p.evaluate("localStorage.setItem('wf-lang', JSON.stringify('fr'))")
        p.keyboard.press("Escape")
        _wait_screen(p, "part")
        while _screen(p) != "world":
            p.click("#geoBack")
            p.wait_for_timeout(200)
        p.click("#geoStartAgain")
        assert _saved(p) is not None
        p.click("#geoStartAgain")
        _wait_screen(p, "age")
        assert _saved(p) is None and p.evaluate("localStorage.getItem('wf-lang')") == '"fr"'
        s.assert_no_console_errors(allow=FAILED_LOAD)
    finally:
        s.close()


@test
def geo_asks_no_host_but_its_own(browser, base):
    s = _session(browser, base, storage={"wf-geo:v1": {"v": 1, "pick": {"kind": "age", "value": 12}, "band": 4, "seen": {}, "stamps": {}}})
    try:
        p = s.open()
        before = len(s.api.requests)
        p.click("#openGeo")
        _wait_screen(p, "world")
        for c in ("north-america", "asia", "oceania"):
            p.click(f'[data-geo-continent="{c}"]')
            _wait_screen(p, "continent")
            p.click("#geoBack")
            _wait_screen(p, "world")
        p.click("#geoPassportBtn")
        _wait_screen(p, "passport")
        assert s.api.requests[before:] == [], f"Geography Animals asked another host: {s.api.requests[before:][:3]}"
        cookies = p.evaluate("document.cookie")
        assert cookies == "", cookies
        keys = p.evaluate("Object.keys(localStorage).filter(k => k.startsWith('wf-geo'))")
        assert keys == ["wf-geo:v1"], keys
    finally:
        s.close()
