"""Geography Animals, W3: the country page (js/geo/country.js), its parts (js/geo/parts/*.js except map), flags drawn in
code (js/geo/flag.js), live weather (js/geo/weather.js), the flag painter, Bigger or smaller and the climate graph
(js/geo/act/flagpaint.js, compare.js, climategraph.js).
The modules are mounted straight into the page with a small stand-in for the hub's ctx, against the country template
(data/geo/country-template.json), so these tests do not depend on the hub or the map engine being finished.
    python3 tests/run_all.py geo_country"""
from harness import test, Session

PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const Reg = await import(u('js/geo/registry.js'));
  const St = await import(u('js/geo/store.js'));
  const C = await import(u('js/geo/country.js'));
  const F = await import(u('js/geo/flag.js'));
  const Wx = await import(u('js/geo/weather.js'));
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const template = await (await fetch(u('data/geo/country-template.json'))).json();
  const world = await (await fetch(u('data/geo/world.json'))).json();
  const shapes = await (await fetch(u('data/geo/world-shapes.json'))).json();
  // A stand-in for W2's Map part, so "ten parts in order" does not depend on the map engine.
  Reg.register('part', { id: 'map', kind: 'part', title: 'Map', icon: 'emoji:🗺️', minBand: 1, available: () => true,
    mount(el) { const p = document.createElement('p'); p.textContent = 'map stand-in'; el.appendChild(p); return () => p.remove(); } });
  const host = document.createElement('div');
  host.id = 'geoCountryHost'; host.style.cssText = 'position:fixed;left:0;top:0;width:390px;height:100vh;overflow:auto;z-index:9999;background:#fff';
  document.body.appendChild(host);
  const log = [], said = [];
  const mkCtx = (band, extra = {}) => ({
    world, shapes, country: template, band, units: 'metric', home: null, hereWeather: () => null,
    t: (x) => St.bandText(x, band), shows: (it) => St.shows(it, band),
    quizFor: (pid) => ((template.quiz || {})[pid] || []).filter((it) => St.shows(it, band)),
    use: async () => null, go: (r) => log.push(['go', r]), back: () => log.push('back'),
    openPart: (id) => log.push(['part', id]), openAct: (id, arg) => log.push(['act', id, arg]),
    seen: (pid) => { log.push(['seen', pid]); return St.markSeen(template.iso2, pid); }, done: () => log.push('done'),
    announce: (t) => said.push(t), reducedMotion: false, openLanguage: (c) => log.push(['lang', c]), ...extra,
  });
  const NEG = /\b(wrong|incorrect|oops|score|points?|streak|lives|failed)\b|\b\d+\s*(of|\/)\s*\d+\b/i;
  const until = async (fn, ms = 4000) => { const t0 = performance.now(); while (performance.now() - t0 < ms) { const v = fn(); if (v) return v; await wait(40); } return fn(); };
  St.resetGeo();
"""

PART_ORDER = ["where", "map", "land", "climate", "animals", "people", "landuse", "history", "flag", "words"]


def _run(browser, base, body, fail=(), reduced=False):
    s = Session(browser, base, demo=True, manual_clock=True, day=20801, reduced=reduced)
    s.ctx.add_init_script("window.__wfGeoOnly = { parts: %s, acts: ['compare', 'flagpaint', 'climategraph'], libs: ['flag', 'weather', 'country'] };"
                          % repr(PART_ORDER).replace("'", '"'))
    s.api.fail.update(fail)
    try:
        p = s.open()
        before = len(s.api.requests)
        out = p.evaluate("async () => {" + PRELUDE + body + "}") or {}
        # A request the test makes fail on purpose is reported by the browser itself (not by the app's code) as
        # "Failed to load resource ... status of 500"; that one line is expected, anything else is still an error.
        s.assert_no_console_errors(allow=("Failed to load resource: the server responded with a status of 500",) if fail else ())
        out["_requests"] = s.api.requests[before:]
        return out
    finally:
        s.close()


@test
def geo_country_ten_parts_in_order(browser, base):
    """b3 shows every part, in the spec's order, with a contents strip; b1 shows one part at a time with a Next card."""
    r = _run(browser, base, r"""
      const un = C.mountCountry(host, mkCtx(3));
      await until(() => host.querySelector('.gc-contents'));
      const out = { parts: C.countryState().parts, cards: [...host.querySelectorAll('.gc-part')].map((x) => x.dataset.part),
        contents: host.querySelectorAll('.gc-contents .gc-chip').length, title: host.querySelector('#gc-name').textContent,
        local: host.querySelector('.gc-local span[lang]') && host.querySelector('.gc-local span[lang]').getAttribute('lang'),
        acts: C.countryState().acts };
      un();
      const un1 = C.mountCountry(host, mkCtx(1));
      await until(() => host.querySelector('.gc-next'));
      out.one = [...host.querySelectorAll('.gc-part')].map((x) => x.dataset.part);
      out.nextTo = host.querySelector('.gc-next').dataset.next;
      host.querySelector('.gc-next').click(); await wait(50);
      out.after = [...host.querySelectorAll('.gc-part')].map((x) => x.dataset.part);
      out.seen = log.filter((x) => x[0] === 'seen').map((x) => x[1]);
      out.text = host.textContent;
      un1();
      return out;
    """)
    assert r["parts"] == PART_ORDER, r["parts"]
    assert r["cards"] == PART_ORDER and r["contents"] == 10, r
    assert r["title"] == "Panama" and r["local"] == "es", r
    assert "climategraph" in r["acts"].get("climate", []) and "flagpaint" in r["acts"].get("flag", []), r["acts"]
    assert r["one"] == ["where"] and r["nextTo"] == "map" and r["after"] == ["map"], r
    assert "where" in r["seen"], r["seen"]
    # The only request allowed is the climate part's live weather (one small Open-Meteo request at b3).
    assert all(q.startswith("https://api.open-meteo.com/") for q in r["_requests"]), r["_requests"]
    assert len(r["_requests"]) <= 1, r["_requests"]


@test
def geo_country_band_text_changes(browser, base):
    """"More detail" moves the band up and the same fact shows its longer text; "Easier words" moves it down."""
    r = _run(browser, base, r"""
      St.setPick({ kind: 'age', value: 6 });
      const un = C.mountCountry(host, mkCtx(1));
      await until(() => host.querySelector('.gc-part[data-part="where"] .geo-fact, .gc-part[data-part="where"] .gc-fact'));
      const factText = () => { const f = host.querySelector('.gc-part[data-part="where"] [data-id="w1"], .gc-part[data-part="where"] .geo-fact, .gc-part[data-part="where"] .gc-fact'); return f ? f.textContent : ''; };
      const b1 = factText(), easierOff = host.querySelector('.gc-band[data-band="-1"]').disabled;
      for (let i = 0; i < 3; i++) { host.querySelector('.gc-band[data-band="1"]').click(); await wait(150); }
      await until(() => host.querySelector('.gc-contents'));
      const b4 = factText(), band4 = C.countryState().band, stored = St.getBand(), moreOff = host.querySelector('.gc-band[data-band="1"]').disabled;
      host.querySelector('.gc-band[data-band="-1"]').click(); await wait(150);
      const band3 = C.countryState().band;
      un();
      return { b1, b4, band4, stored, band3, easierOff, moreOff, said };
    """)
    assert r["b1"] and r["b4"] and r["b1"] != r["b4"], r
    assert "Isthmus of Panama" in r["b4"] and "thin bridge" in r["b1"], r
    assert r["band4"] == 4 and r["stored"] == 4 and r["band3"] == 3, r
    assert r["easierOff"] and r["moreOff"], r


@test
def geo_country_flag_six_shapes(browser, base):
    """flagSVG draws the template's six shapes for Panama; painting mode leaves paint:true shapes empty."""
    r = _run(browser, base, r"""
      const flag = template.parts.flag;
      const s = F.flagSVG(flag, { width: 120 }), p = F.flagSVG(flag, { paint: {}, width: 120 }), q = F.flagSVG(flag, { paint: { q1: 'white' }, marks: true });
      return { n: s.querySelectorAll('[data-shape]').length, fills: [...s.querySelectorAll('[data-shape]')].map((e) => e.getAttribute('data-fill')),
        empty: p.querySelectorAll('.gc-flag-empty').length, q1: q.querySelector('[data-shape="q1"]').getAttribute('data-fill'),
        marks: q.querySelectorAll('.gc-flag-mark').length, star: F.starPoints(0, 0, 1, 5), h: s.getAttribute('height') };
    """)
    assert r["n"] == 6, r
    assert r["fills"] == ["white", "red", "blue", "white", "blue", "red"], r["fills"]
    assert r["empty"] == 6 and r["q1"] == "white" and r["marks"] == 1, r
    assert len(r["star"]) == 10 and abs(r["star"][0][0]) < 1e-6 and abs(r["star"][0][1] + 1) < 1e-6, r["star"][:2]
    assert r["h"] == "80", r


@test
def geo_country_live_weather_cached(browser, base):
    """Live weather uses the fixture answer, is kept one hour (no second request), and an answer from the future is not used."""
    r = _run(browser, base, r"""
      const pt = template.parts.climate.liveAt, now = Date.now();
      const a = await Wx.liveAt('pa', pt, 'metric', { now });
      const n1 = performance.getEntriesByType('resource').length;
      const b = await Wx.liveAt('pa', pt, 'metric', { now: now + 30 * 60e3 });
      const noAsk = await Wx.liveAt('pa', pt, 'metric', { now: now + 2 * 3600e3, ask: false });
      const past = await Wx.liveAt('pa', pt, 'metric', { now: now - 60e3, ask: false });
      const saved = JSON.parse(localStorage.getItem('wf-geo-wx:pa-metric'));
      const sentence = Wx.liveSentence('Panama City', a, { temp: 4, code: 3, isDay: true });
      const un = C.mountCountry(host, mkCtx(3));
      await until(() => Wx.liveState().shown);
      const card = host.querySelector('.gc-live');
      const out = { a, b, noAsk, past, saved: !!saved && saved.at === now, sentence, shown: Wx.liveState().shown, cardHidden: card ? card.hidden : null,
        src: card ? card.querySelector('.gc-live-src').textContent : '', ttl: Wx.GEO_WX_TTL };
      un();
      return out;
    """)
    assert r["a"] and isinstance(r["a"]["temp"], (int, float)), r
    assert r["b"] == r["a"], r
    assert r["noAsk"] is None and r["past"] is None, r
    assert r["saved"] and r["ttl"] == 3600000, r
    assert r["sentence"].startswith("Right now in Panama City it is ") and "Where you are it is 4° and cloudy." in r["sentence"], r["sentence"]
    assert r["shown"] and r["cardHidden"] is False and r["src"] == "Weather: Open-Meteo.", r
    asked = [q for q in r["_requests"] if "api.open-meteo.com" in q]
    assert len(asked) == 1, asked


@test
def geo_country_live_weather_absent_on_failure(browser, base):
    """When the request fails the live card is simply not shown, and the rest of the climate part works."""
    r = _run(browser, base, r"""
      const un = C.mountCountry(host, mkCtx(3));
      await until(() => host.querySelector('.gc-part[data-part="climate"] .gc-year'));
      await wait(600);
      const card = host.querySelector('.gc-live');
      const out = { hidden: !card || card.hidden, state: Wx.liveState(), chart: !!host.querySelector('.gc-climate-svg'),
        check: host.querySelector('.gc-part[data-part="climate"]').textContent.includes('These numbers are still being checked.') };
      un();
      return out;
    """, fail={"home"})
    assert r["hidden"] and not r["state"]["shown"], r
    assert r["chart"] and r["check"], r


@test
def geo_country_compare_without_place(browser, base):
    """With no saved place, "How far" says how to add one, shows no distance, and nothing is requested."""
    r = _run(browser, base, r"""
      const Cmp = (await import(u('js/geo/act/compare.js'))).default;
      const ctx = mkCtx(3);
      const el = document.createElement('div'); host.appendChild(el);
      const un = Cmp.mount(el, ctx);
      const far = el.querySelector('[data-card="far"]').textContent;
      const out = { avail: Cmp.available(ctx), far, chips: [...el.querySelectorAll('.gc-chip')].map((b) => b.dataset.a2),
        area: el.querySelector('[data-card="area"] .gc-cmp-say').textContent, figs: el.querySelector('[data-card="area"] .gc-cmp-figs').textContent,
        dots: el.querySelectorAll('[data-card="people"] .gc-dot').length };
      un();
      // With a place in Lisbon: a distance, a direction, and Portugal first in the chips.
      const pt = world.countries.find((e) => e.a2 === 'PT');
      const el2 = document.createElement('div'); host.appendChild(el2);
      const un2 = Cmp.mount(el2, mkCtx(3, { home: { name: 'Lisbon', lat: 38.72, lon: -9.13, entry: pt } }));
      out.far2 = el2.querySelector('.gc-far').textContent; out.first = el2.querySelector('.gc-chip').dataset.a2;
      un2();
      const el3 = document.createElement('div'); host.appendChild(el3);
      const un3 = Cmp.mount(el3, mkCtx(1, { home: { name: 'Lisbon', lat: 38.72, lon: -9.13, entry: pt } }));
      out.far1 = el3.querySelector('.gc-far').textContent; out.area1 = el3.querySelector('[data-card="area"] .gc-cmp-say').textContent;
      out.figs1 = !!el3.querySelector('.gc-cmp-figs');
      un3();
      return out;
    """)
    assert r["avail"], r
    assert r["far"].endswith("Add your place on the Forecast screen to see how far Panama is from you.") and "km" not in r["far"], r["far"]
    assert r["chips"][0] == "CR" and "PA" not in r["chips"], r["chips"]
    assert r["area"] == "Panama is a little bigger than Costa Rica.", r["area"]
    assert "km²" in r["figs"], r["figs"]
    assert 1 <= r["dots"] <= 80, r
    assert "km" in r["far2"] and "of you" in r["far2"] and ("west" in r["far2"]), r["far2"]
    assert r["first"] == "PT", r
    assert "km" not in r["far1"] and r["area1"].startswith("Panama is"), r
    assert not r["figs1"], r
    assert not r["_requests"], r["_requests"]


@test
def geo_country_climate_graph(browser, base):
    """b3: every month is a button with words; "Tap the wettest month" glows the right one after another tap; no score."""
    r = _run(browser, base, r"""
      const G = (await import(u('js/geo/act/climategraph.js'))).default;
      const el = document.createElement('div'); host.appendChild(el);
      const un = G.mount(el, mkCtx(3));
      const out = { avail2: G.available(mkCtx(2)), avail3: G.available(mkCtx(3)), months: el.querySelectorAll('.gc-monthbtn').length,
        svgMonths: el.querySelectorAll('.gc-month[role="button"]').length, oct: el.querySelector('.gc-month[data-m="10"]').getAttribute('aria-label'),
        ask: el.querySelector('.gc-ask').textContent };
      el.querySelector('.gc-monthbtn[data-m="2"]').click();
      out.afterOther = el.querySelector('.gc-answer').textContent; out.glow = [...el.querySelectorAll('.gc-monthbtn.gc-glow')].map((b) => b.dataset.m);
      el.querySelector('.gc-monthbtn[data-m="10"]').click();
      out.afterRight = el.querySelector('.gc-answer').textContent;
      out.text = el.textContent;
      un();
      return out;
    """)
    assert not r["avail2"] and r["avail3"], r
    assert r["months"] == 12 and r["svgMonths"] == 12, r
    assert r["oct"] == "October: 330 millimetres of rain, 27 degrees", r["oct"]
    assert r["ask"] == "Tap the wettest month.", r
    assert r["glow"] == ["10"] and "October" in r["afterOther"], r
    assert r["afterRight"].startswith("Yes."), r
    import re
    assert not re.search(r"\b(wrong|incorrect|score|points?|streak)\b", r["text"], re.I), r["text"]


@test
def geo_country_flag_painter_and_stamp(browser, base):
    """The painter keeps any colour (it is the child's painting), finishes when all match, and never says "wrong".
    A stamp collected while exploring shows the stamp moment with the stamp drawn in code."""
    r = _run(browser, base, r"""
      const P = (await import(u('js/geo/act/flagpaint.js'))).default;
      const el = document.createElement('div'); host.appendChild(el);
      const ctx = mkCtx(2);
      const un = P.mount(el, ctx);
      const pots = [...el.querySelectorAll('.gc-pot')].map((b) => b.dataset.colour);
      const potBy = (c) => el.querySelector(`.gc-pot[data-colour="${c}"]`);
      const shape = (id) => el.querySelector(`.gc-paint-mine [data-shape="${id}"]`);
      // The flag's parts are SVG shapes, which have no .click(): send them a real click event.
      const tapShape = (id) => shape(id).dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
      potBy('red').click(); tapShape('q1');
      const kept = shape('q1').getAttribute('data-fill');
      for (const s of template.parts.flag.shapes) { potBy(s.fill).click(); tapShape(s.id); }
      const out = { pots, kept, after: !el.querySelector('.gc-paint-after').hidden, done: log.includes('done'), text: el.textContent };
      un();
      // The stamp: need 1, so opening the first part and pressing Next collects it.
      const c2 = JSON.parse(JSON.stringify(template)); c2.stamp.need = 1;
      St.resetGeo();
      const un2 = C.mountCountry(host, mkCtx(1, { country: c2 }));
      await until(() => host.querySelector('.gc-next'));
      host.querySelector('.gc-next').click();
      await until(() => host.querySelector('.gc-moment'));
      const m = host.querySelector('.gc-moment');
      out.moment = !!m; out.line = m ? m.querySelector('.gc-moment-line').textContent : '';
      out.stampLabel = m ? m.querySelector('.gc-stamp').getAttribute('aria-label') : '';
      out.has = St.hasStamp('pa');
      un2();
      return out;
    """)
    assert r["pots"] == ["white", "blue", "red"], r["pots"]
    assert r["kept"] == "red", r
    assert r["after"] and r["done"], r
    import re
    assert not re.search(r"\b(wrong|incorrect|oops|score|points?|streak)\b", r["text"], re.I), r["text"]
    assert r["moment"] and r["line"] == "You explored Panama!" and r["has"], r
    assert r["stampLabel"].startswith("Stamp: Panama, collected "), r["stampLabel"]
