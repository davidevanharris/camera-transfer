"""Geography Animals, "Going further" for older learners (docs/geography-advanced-spec.md section 9; js/geo/advmath.js,
js/geo/advanced.js, css/geo-advanced.css). Data checks and the arithmetic run without a browser (node for the
arithmetic); the behaviour checks drive the real hub and the module in the browser.
Run through tests/run_all.py (picked up by its test_geo_*.py rule):  python3 tests/run_all.py geo_adv"""
import json, re, shutil, subprocess

from harness import test, Session, Skip, ROOT

GEO = ROOT / "data" / "geo"
APP = ROOT.parent / "WeatherFrog" / "Animals"
ADV_SECTIONS = ["tectonics", "climate", "biogeo", "population", "economy", "political", "envhistory", "methods"]
FAILED_LOAD = ("Failed to load resource",)
NEG = r"score|streak|points|correct|wrong|\d+\s*/\s*\d+"


def _load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def _adv_files():
    """(web path, app copy path) for the template and every countries/<iso2>.advanced.json."""
    out = [(GEO / "country-advanced-template.json", APP / "geo-country-advanced-template.json")]
    for f in sorted((GEO / "countries").glob("*.advanced.json")):
        out.append((f, APP / f"geo-{f.name.split('.')[0]}-advanced.json"))
    return out


def _base_for(iso2):
    own = GEO / "countries" / f"{iso2}.json"
    if own.exists():
        return _load(own)
    tpl = _load(GEO / "country-template.json")
    return tpl if str(tpl.get("iso2", "")).lower() == iso2 else None


def _strings(v):
    if isinstance(v, str):
        yield v
    elif isinstance(v, dict):
        for x in v.values():
            yield from _strings(x)
    elif isinstance(v, list):
        for x in v:
            yield from _strings(x)


def _node(js, module):
    node = shutil.which("node")
    if not node:
        raise Skip("node is not installed")
    out = subprocess.run([node, "--input-type=module", "-e", js, (ROOT / "js" / "geo" / module).as_uri()], capture_output=True, text=True, timeout=60)
    assert out.returncode == 0, out.stderr
    return json.loads(out.stdout)


# ---------------- data ----------------
@test
def geo_adv_copies_are_byte_identical(browser=None, base=None):
    for web, app in _adv_files():
        assert app.exists(), f"missing app copy: {app.relative_to(ROOT.parent)}"
        assert web.read_bytes() == app.read_bytes(), f"{app.relative_to(ROOT.parent)} differs from {web.relative_to(ROOT.parent)}"


@test
def geo_adv_data_shape_sources_and_no_links(browser=None, base=None):
    for web, _ in _adv_files():
        d = _load(web)
        name = web.name
        assert d.get("format") == 1 and isinstance(d.get("iso2"), str) and isinstance(d.get("sections"), dict), f"{name}: not a valid advanced file"
        iso2 = d["iso2"].lower()
        if name.endswith(".advanced.json"):
            assert name.split(".")[0] == iso2, f"{name}: iso2 {iso2} does not match the file name"
        assert list(d["sections"].keys()) == ADV_SECTIONS, f"{name}: section keys {list(d['sections'])}"
        base_doc = _base_for(iso2)
        places = {p.get("id") for p in ((base_doc or {}).get("map") or {}).get("places", []) if isinstance(p, dict)}
        regions = {r.get("id") for r in ((base_doc or {}).get("map") or {}).get("regions", []) if isinstance(r, dict)}

        def check_entry(kind, it, text_key="text"):
            where = f"{name} {kind} {it.get('id')}"
            assert isinstance(it.get("id"), str) and it["id"], f"{where}: no id"
            t = it.get(text_key)
            assert isinstance(t, dict) and isinstance(t.get("b5"), str) and t["b5"].strip(), f"{where}: no {text_key}.b5"
            assert isinstance(it.get("src"), str) and it["src"].strip(), f"{where}: no src"
            for r in it.get("refs") or []:
                assert isinstance(r, dict) and r.get("who") and r.get("year"), f"{where}: a ref without who and year: {r}"
            mb = it.get("minBand")
            assert mb is None or mb in (5, 6, 7), f"{where}: minBand {mb}"

        for key, sec in d["sections"].items():
            assert isinstance(sec, dict) and isinstance(sec.get("items"), list), f"{name}: section {key} has no items list"
            for it in sec["items"]:
                check_entry(f"section {key}", it)
        for key in ("glossary", "open", "seminar"):
            for it in d.get(key) or []:
                check_entry(key, it)
                if key == "glossary":
                    assert isinstance(it.get("term"), str) and it["term"], f"{name} glossary {it.get('id')}: no term"
        for p in d.get("problems") or []:
            check_entry("problem", p, "q")
            assert isinstance(p.get("answer"), dict) and p["answer"].get("b5"), f"{name} problem {p.get('id')}: no answer.b5"
            for s in p.get("steps") or []:
                assert isinstance(s, dict) and s.get("b5"), f"{name} problem {p.get('id')}: a step without b5"
            for u in p.get("uses") or []:
                if u.startswith("places:"):
                    assert base_doc is not None and u[7:] in places, f"{name} problem {p.get('id')}: {u} is not a place in the base country file"
        tools = d.get("tools") or {}
        for ds in ((tools.get("choropleth") or {}).get("datasets") or []):
            for rid in (ds.get("values") or {}):
                assert rid in regions, f"{name} choropleth {ds.get('id')}: {rid} is not a base region id"
        for k, v in (((tools.get("waterBudget") or {}).get("defaults")) or {}).items():
            if k.startswith("_"):
                continue
            assert v["min"] <= v["v"] <= v["max"], f"{name} water {k}: {v['min']} <= {v['v']} <= {v['max']} fails"
            assert v.get("is") in ("fact", "assumption"), f"{name} water {k}: is = {v.get('is')}"
        for s in _strings(d):
            assert "http" not in s.lower(), f"{name}: a link in the data: {s[:80]}"


@test
def geo_adv_code_asks_only_for_own_files_and_hooks_are_in(browser=None, base=None):
    js = (ROOT / "js" / "geo" / "advanced.js").read_text(encoding="utf-8")
    assert "http" not in re.sub(r"//[^\n]*", "", js).replace("http://www.w3.org", ""), "advanced.js must not reach any host"
    assert "advanced: \"./advanced.js\"" in (ROOT / "js" / "geo" / "registry.js").read_text(encoding="utf-8")
    assert "ageCardExtras" in (ROOT / "js" / "geo" / "hub.js").read_text(encoding="utf-8")
    assert "mountAdvanced" in (ROOT / "js" / "geo" / "country.js").read_text(encoding="utf-8")
    sw = (ROOT / "sw.js").read_text(encoding="utf-8")
    for f in ("js/geo/advmath.js", "js/geo/advanced.js", "css/geo-advanced.css"):
        assert f'"{f}"' in sw, f"sw.js offline list lacks {f}"
        assert (ROOT / f).exists(), f
    assert ".advanced.json" not in sw and "country-advanced-template" not in sw, "advanced data is fetched only when chosen, never precached"
    css = (ROOT / "css" / "geo-advanced.css").read_text(encoding="utf-8")
    assert "safe-area-inset-bottom" in css and "88px" in css, "room for the bottom navigation"
    assert "prefers-reduced-motion" in css


# ---------------- arithmetic (node) ----------------
@test
def geo_adv_arithmetic(browser=None, base=None):
    months = _load(GEO / "countries" / "pa.json")["parts"]["climate"]["months"]["rainMm"]
    js = r"""
      const M = await import(process.argv[1]);
      const pc = %s;
      console.log(JSON.stringify({
        sq: M.polyAreaKm2([[0, 0], [1, 0], [1, 1], [0, 1]]),
        flat: M.seasonalityIndex(Array(12).fill(100)), pc: M.seasonalityIndex(pc), none: M.seasonalityIndex(Array(12).fill(0)),
        q: M.classBreaks([5, 1, 9, 3, 7, 2, 8], 5, 'quantile'), e: M.classBreaks([0, 10], 5), cls: [M.classOf(0, [0, 2, 4]), M.classOf(4, [0, 2, 4]), M.classOf(null, [0, 2, 4])],
        wb: M.waterBudget({ basinKm2: 3300, basinRainMm: 2500, runoffFrac: 0.5, evapMm: 0, lakeKm2: 430, transitsPerDay: 0, townM3PerDay: 0, m3PerPanamax: 190000 }),
        sf: M.scaleFactorEW(9.7, { k: Math.cos(8.4 * Math.PI / 180) }),
        text: [M.advText({ b5: 'five', b7: 'seven' }, 6), M.advText({ b5: 'five', b7: 'seven' }, 7), M.advText('plain', 5), M.advText(null, 5)],
        shows: [M.advShows({ minBand: 6 }, 5), M.advShows({ minBand: 6 }, 6), M.advShows({}, 7)],
        cl: [M.seasonalityClass(0.1), M.seasonalityClass(0.5), M.seasonalityClass(1.3)],
        rate: M.deriveRate({ a: 10, b: 5, c: 1 }, { a: 2, b: 0 }), wd: M.wettestDriest(pc), tot: M.annualTotal(pc), bad: M.annualTotal([1, 2]),
      }));
    """ % json.dumps(months)
    r = _node(js, "advmath.js")
    assert abs(r["sq"] - 12364) / 12364 < 0.005, r["sq"]
    assert r["flat"] == 0 and r["none"] is None
    total = sum(months)
    expect = sum(abs(x - total / 12) for x in months) / total
    assert abs(r["pc"] - expect) < 1e-9, (r["pc"], expect)
    assert 0.5 < r["pc"] < 0.7, r["pc"]   # spec 9 gives about 0.598 from older figures; the base file now gives about 0.58
    assert len(r["q"]) == 6 and r["q"] == sorted(r["q"]) and r["q"][0] == 1 and r["q"][-1] == 9, r["q"]
    assert r["e"] == [0, 2, 4, 6, 8, 10], r["e"]
    assert r["cls"] == [0, 1, -1], r["cls"]
    assert r["wb"]["locksKm3"] == 0 and r["wb"]["balanceKm3"] > 0, r["wb"]
    assert abs(r["sf"] - 0.9964) < 0.0005, r["sf"]
    assert r["text"] == ["five", "seven", "plain", ""], r["text"]
    assert r["shows"] == [False, True, True], r["shows"]
    assert r["cl"] == ["very equable", "rather seasonal with a short drier season", "extreme, almost all rain in 1-2 months"], r["cl"]
    assert r["rate"] == {"a": 5}, r["rate"]
    assert r["wd"] == {"wet": months.index(max(months)) + 1, "dry": months.index(min(months)) + 1}, r["wd"]
    assert r["tot"] == total and r["bad"] is None


# ---------------- behaviour (browser) ----------------
def _session(browser, base, storage=None, libs=("advanced",)):
    s = Session(browser, base, demo=True, extra_storage=storage)
    s.ctx.add_init_script("window.__wfGeoOnly = { parts: [], acts: [], libs: %s };" % json.dumps(list(libs)))
    return s


def _open_geo(s):
    p = s.open()
    p.click("#openGeo")
    p.wait_for_selector("#tab-geo:not([hidden])")
    p.wait_for_function("document.getElementById('geoRoot').dataset.ready === '1'", timeout=30000)
    return p


@test
def geo_adv_age_card_buttons_choose_and_leave(browser, base):
    s = _session(browser, base)
    try:
        p = _open_geo(s)
        p.wait_for_selector("[data-geo-adv]", timeout=15000)
        labels = p.eval_on_selector_all("[data-geo-adv]", "els => els.map(e => e.textContent.trim())")
        assert labels == ["14 to 18", "University", "Graduate"], labels
        assert "For secondary school, university and graduate study." in p.inner_text("#geoRoot")
        assert p.locator("[data-geo-adv] img, [data-geo-adv] svg, [data-geo-adv] .geo-pic").count() == 0, "plain text only"
        p.click('[data-geo-adv="6"]')
        p.wait_for_function("document.querySelector('#geoRoot .geo-screen') && document.querySelector('#geoRoot .geo-screen').dataset.screen === 'world'", timeout=30000)
        saved = p.evaluate("JSON.parse(localStorage.getItem('wf-geo:v1'))")
        assert saved["pick"] == {"kind": "older", "value": None} and saved["band"] == 4, saved
        assert p.evaluate("JSON.parse(localStorage.getItem('wf-geo-adv:v1'))") == {"v": 1, "chosen": 6, "band": 6}
        r = p.evaluate("window.__wfGeoAdv()")
        assert r["band"] == 6 and r["chosen"] == 6, r
        # Choosing an age later switches the layer off by itself.
        p.click("#geoChangeAge")
        p.wait_for_selector("[data-geo-age]")
        p.click('[data-geo-age="9"]')
        p.wait_for_function("document.querySelector('#geoRoot .geo-screen').dataset.screen === 'world'", timeout=30000)
        r = p.evaluate("window.__wfGeoAdv()")
        assert r["active"] is False and r["band"] is None, r
        # Plain "Older" does not bring it back.
        p.click("#geoChangeAge")
        p.wait_for_selector("[data-geo-older]")
        p.click("[data-geo-older]")
        p.wait_for_function("document.querySelector('#geoRoot .geo-screen').dataset.screen === 'world'", timeout=30000)
        assert p.evaluate("window.__wfGeoAdv()")["active"] is False
        s.assert_no_console_errors(allow=FAILED_LOAD)
    finally:
        s.close()


MOUNT = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/geo/store.js'));
  const A = await import(u('js/geo/advanced.js'));
  const country = await (await fetch(u('data/geo/countries/pa.json'))).json();
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const until = async (fn, ms = 6000) => { const t0 = performance.now(); while (performance.now() - t0 < ms) { const v = fn(); if (v) return v; await wait(40); } return fn(); };
  // Counted by the test's own request listener: the harness's fixed clock fakes window.performance, whose entry lists are then always empty.
  const advAsked = () => window.__wfAdvAsked();
  const host = document.createElement('div');
  host.style.cssText = 'position:fixed;left:0;top:0;width:390px;height:100vh;overflow:auto;z-index:9999;background:#fff';
  document.body.appendChild(host);
  const ctx = { country, band: 4, units: 'metric', use: async () => null };
  St.resetGeo(); A.advReset();
  const out = { young: [] };
  for (const pick of [{ kind: 'age', value: 5 }, { kind: 'age', value: 14 }, { kind: 'grade', value: 'K' }, { kind: 'grade', value: 8 }, { kind: 'older', value: null }]) {
    St.setPick(pick);
    const stop = A.mountAdvanced(host, ctx);
    await wait(150);
    out.young.push({ pick, text: host.innerText.trim(), active: window.__wfGeoAdv().active });
    stop();
  }
  out.askedBefore = await advAsked();
  St.setPick({ kind: 'older', value: null });
  A.advChoose(5);
  const stop = A.mountAdvanced(host, ctx);
  await until(() => host.querySelector('.ga-card'));
  out.state5 = window.__wfGeoAdv();
  out.askedAfter = await advAsked();
  out.text5 = host.innerText;
  out.closed = [...host.querySelectorAll('.ga-head')].every((b) => b.getAttribute('aria-expanded') === 'false');
  out.inputs = host.querySelectorAll('input[type=text], textarea').length;
  out.links = host.querySelectorAll('a[href]').length;
  // A problem at b5: steps one at a time, no input box.
  const pc = [...host.querySelectorAll('.ga-card')].find((c) => c.dataset.section === 'problems');
  if (pc) {
    pc.querySelector('.ga-head').click();
    const btn = [...pc.querySelectorAll('.ga-problem .ga-btn')].find((b) => /first step/.test(b.textContent));
    if (btn) { btn.click(); out.stepsAfterOne = pc.querySelector('.ga-problem .ga-steps').children.length; }
  }
  // The water tool: b5 shows three sliders, the first line says it is a teaching model.
  const wb = host.querySelector('[data-ga-tool="water"]');
  if (wb) { wb.click(); await wait(50); out.sliders5 = host.querySelectorAll('.ga-tool input[type=range]').length; out.waterText = host.querySelector('.ga-tool').innerText; host.querySelector('.ga-back').click(); }
  // Graduate chip: refs appear, all sliders.
  const chip = [...host.querySelectorAll('.ga-chip')].find((b) => b.textContent === 'Graduate');
  chip.click();
  await until(() => window.__wfGeoAdv().band === 7 && host.querySelector('.ga-card'));
  out.state7 = window.__wfGeoAdv();
  out.saved7 = JSON.parse(localStorage.getItem('wf-geo-adv:v1'));
  host.querySelectorAll('.ga-head').forEach((b) => b.click());
  out.refs7 = host.querySelectorAll('.ga-refs').length;
  const wb7 = host.querySelector('[data-ga-tool="water"]');
  if (wb7) { wb7.click(); await wait(50); out.sliders7 = host.querySelectorAll('.ga-tool input[type=range]').length; out.leftout = !!host.querySelector('.ga-leftout'); host.querySelector('.ga-back').click(); }
  const ch = host.querySelector('[data-ga-tool="choropleth"]');
  if (ch) { ch.click(); await wait(50); out.choroText = host.querySelector('.ga-tool').innerText; host.querySelector('.ga-back').click(); }
  const cl = host.querySelector('[data-ga-tool="climate"]');
  if (cl) { cl.click(); await wait(50); out.climateText = host.querySelector('.ga-tool').innerText; host.querySelector('.ga-back').click(); }
  stop();
  // Start again clears the record.
  St.resetGeo();
  out.afterReset = localStorage.getItem('wf-geo-adv:v1');
  return out;
"""


@test
def geo_adv_panel_only_when_chosen_and_no_counts(browser, base):
    s = _session(browser, base, libs=())
    asked = []
    s.ctx.on("request", lambda req: re.search(r"advanced(-template)?\.json", req.url) and asked.append(req.url))
    try:
        p = s.open()
        p.expose_function("__wfAdvAsked", lambda: len(asked))
        r = p.evaluate("async () => {" + MOUNT + "}")
        for y in r["young"]:
            assert y["text"] == "" and y["active"] is False, f"advanced UI shown for {y['pick']}: {y['text'][:80]}"
        assert r["askedBefore"] == 0, "an advanced file was fetched before it was chosen"
        assert r["askedAfter"] >= 1
        assert r["state5"]["active"] is True and r["state5"]["band"] == 5 and r["state5"]["iso2"] == "pa", r["state5"]
        assert r["state5"]["sections"][:8] == [k for k in ADV_SECTIONS if k in r["state5"]["sections"]], r["state5"]
        assert set(r["state5"]["tools"]) >= {"climate", "choropleth", "water"}, r["state5"]["tools"]
        assert "layers" not in r["state5"]["tools"], "no map module: no layer tool"
        assert "Going further" in r["text5"] and r["closed"]
        assert r["inputs"] == 0 and r["links"] == 0
        # Visible chrome only (cards closed): content may legitimately divide numbers in its worked steps.
        assert not re.search(NEG, r["text5"], re.I), re.search(NEG, r["text5"], re.I).group(0)
        assert r.get("stepsAfterOne") in (None, 1), r.get("stepsAfterOne")
        assert r["sliders5"] == 3, r["sliders5"]
        assert r["waterText"].find("A simplified teaching model, not the canal's real accounts.") >= 0
        assert r["state7"]["band"] == 7 and r["saved7"] == {"v": 1, "chosen": 5, "band": 7}, (r["state7"], r["saved7"])
        assert r["refs7"] > 0
        assert r["sliders7"] >= 10 and r["leftout"] is True
        # No figures yet, a numeric set (with its warning about totals), or the first set being names only (the drawn map and its note).
        assert "still to come" in r["choroText"] or "Shading totals" in r["choroText"] or "soft circle" in r["choroText"], r["choroText"][:200]
        assert "Panama City" in r["climateText"]
        assert r["afterReset"] is None
        s.assert_no_console_errors(allow=FAILED_LOAD)
    finally:
        s.close()
