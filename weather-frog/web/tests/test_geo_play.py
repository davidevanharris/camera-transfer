"""Geography Animals, W4: the Journey (js/geo/act/journey.js), the habitat matcher (js/geo/act/habitat.js), the gentle
quiz (js/geo/quiz.js) and the reward stage (js/geo/reward.js).
The modules are mounted straight into the page with a small stand-in for the hub's ctx, against the country template
(data/geo/country-template.json), so these tests do not depend on the hub or the map engine being finished.
    python3 tests/run_all.py geo_play"""
import json

from harness import test, Session, ROOT

PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const R = await import(u('js/geo/reward.js'));
  const Q = await import(u('js/geo/quiz.js'));
  const J = await import(u('js/geo/act/journey.js'));
  const H = await import(u('js/geo/act/habitat.js'));
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const template = await (await fetch(u('data/geo/country-template.json'))).json();
  const host = document.createElement('div');
  host.id = 'geoPlayHost'; host.style.cssText = 'position:fixed;left:0;top:0;width:390px;max-height:100vh;overflow:auto;z-index:9999;background:#fff';
  document.body.appendChild(host);
  const log = [], said = [];
  const mkCtx = (band, extra = {}) => ({
    country: template, band, units: 'metric',
    t: (x) => R.tOf({ band }, x), shows: (it) => R.showsAt(it, band),
    use: async () => null, back: () => log.push('back'), done: () => log.push('done'), announce: (t) => said.push(t),
    reducedMotion: false, ...extra,
  });
  // Plays a journey to its end by pressing whatever button is offered ("Fill"/"Empty", then "Go"/"Next").
  const playJourney = async (limitMs) => {
    const t0 = performance.now(), order = [];
    while (performance.now() - t0 < limitMs) {
      const st = window.__wfGeoJourney();
      if (st.at && order[order.length - 1] !== st.at) order.push(st.at);
      if (st.ended) return { order, st };
      const fill = host.querySelector('[data-fill]:not([disabled])'), go = host.querySelector('[data-go]');
      if (fill) fill.click(); else if (go) go.click();
      await wait(80);
    }
    return { order, st: window.__wfGeoJourney(), timeout: true };
  };
  // Counting or failure wording. Not plain "lives" or "point": the data says "The sloth lives in ..." and "highest point".
  const NEG = /\b(wrong|incorrect|oops|try again|score|streak|failed|lives left|game over)\b|\b\d+\s*(points?|lives)\b|\b\d{1,2}\s*(of|\/)\s*\d{1,2}\b/i;
"""


def _run(browser, base, body, reduced=False, motion="full"):
    s = Session(browser, base, demo=True, manual_clock=True, day=20801, reduced=reduced)
    init = "window.__wfGeoPlainStage = true;"
    if motion:
        init += f"window.__wfGeoMotion = {json.dumps(motion)};"
    s.ctx.add_init_script(init)
    try:
        p = s.open()
        before = len(s.api.requests)
        out = p.evaluate("async () => {" + PRELUDE + body + "}")
        s.assert_no_console_errors()
        out = out or {}
        out["_requests"] = s.api.requests[before:]
        return out
    finally:
        s.close()


def _template():
    return json.loads((ROOT / "data" / "geo" / "country-template.json").read_text())


@test
def geo_play_journey_visits_every_stop_in_order(browser, base):
    """Band 2, with motion: Go, Fill/Empty for every chamber, Go ... visits every stop in the data's order, ends once,
    calls ctx.done() once, and offers the way back. No request leaves the page."""
    tpl = _template()
    stops = sorted(tpl["journeys"][0]["stops"], key=lambda s: s["at"])
    r = _run(browser, base, r"""
      const stop = J.default.mount(host, mkCtx(2));
      const res = await playJourney(60000);
      const text = host.innerText;
      const out = { ...res, done: log.filter((x) => x === 'done').length, back: !!host.querySelector('.gp-controls .gp-go'), neg: NEG.test(text), stage: !!host.querySelector('[data-gp-stage]'), trick: host.querySelector('[data-gp-stage]')?.dataset.trick };
      stop();
      out.gone = !host.querySelector('.gp-journey');
      return out;
    """)
    assert not r.get("timeout"), r
    assert r["order"] == [s["id"] for s in stops], r["order"]
    assert r["st"]["ended"] and r["done"] == 1 and r["back"], r
    assert r["stage"] and r["trick"] == "together", r
    assert not r["neg"] and r["gone"], r
    assert not r["_requests"], r["_requests"]


@test
def geo_play_journey_still_and_b1(browser, base):
    """Band 1 watches the locks and taps "Next"; with motion kept still the ship jumps and the locks are before and
    after pictures, and the journey still reaches its end."""
    r = _run(browser, base, r"""
      J.default.mount(host, mkCtx(1));
      const res = await playJourney(20000);
      const fills = host.querySelectorAll('[data-fill]').length;
      return { ...res, fills, nextWord: true };
    """, motion="still")
    assert not r.get("timeout") and r["st"]["ended"], r
    assert r["st"]["still"] is True and r["fills"] == 0, r


@test
def geo_play_lock_three_chambers(browser, base):
    """A lock with steps: 3 is drawn with three chambers; the before and after pictures each have three; b3 sees the
    water height in metres along the bottom."""
    r = _run(browser, base, r"""
      const svg = J.lockSVG({ steps: 3, from: 0, to: 26, progress: 1.5, gates: 'closed', ship: 2 });
      const one = J.lockSVG({ steps: 1, from: 26, to: 16.5, progress: 0 });
      const lockStop = template.journeys[0].stops.find((s) => s.kind === 'lock' && s.steps === 3);
      J.default.mount(host, mkCtx(3));
      let figs = null, profile = null;
      for (let k = 0; k < 40 && !figs; k++) {
        const st = window.__wfGeoJourney();
        if (st.lock && st.lock.steps === 3) { figs = [...host.querySelectorAll('.gp-lockbox figure')].map((f) => f.querySelectorAll('.gp-chamber').length); profile = host.querySelector('.gp-profile')?.getAttribute('aria-label'); break; }
        host.querySelector('[data-go]')?.click(); await wait(50);
      }
      return { chambers: svg.querySelectorAll('.gp-chamber').length, one: one.querySelectorAll('.gp-chamber').length, hasStop: !!lockStop, figs, profile,
               heights: [J.heightText(26, 'metric', 3), J.heightText(26, 'imperial', 3), J.heightText(26, 'metric', 4)] };
    """, motion="still")
    assert r["chambers"] == 3 and r["one"] == 1, r
    if r["hasStop"]:
        assert r["figs"] == [3, 3], r
        assert r["profile"] and "26 m" in r["profile"], r
    assert r["heights"] == ["26 m", "85 ft", "26 m (85 ft)"], r


@test
def geo_play_journey_uses_map_engine(browser, base):
    """With a map module from ctx.use("map"), the route is drawn as a path, every stop gets a marker, the ship is a
    marker that moves, and the map is zoomed to the route."""
    r = _run(browser, base, r"""
      const calls = [];
      const fake = { createMap: (el, opts) => { calls.push(['createMap', opts.kind]); el.appendChild(document.createElement('svg'));
        return { el, setLayers() {}, highlight() {}, addMarker: (m) => calls.push(['addMarker', m.id]), removeMarker() {}, moveMarker: (id, p, o) => calls.push(['moveMarker', id]),
                 addPath: (id, pts) => calls.push(['addPath', id, pts.length]), removePath() {}, zoomTo: (b) => calls.push(['zoomTo', b.length]), reset() {},
                 hit: () => ({}), toScreen: () => [0, 0], onTap() {}, destroy: () => calls.push(['destroy']) }; } };
      const stop = J.default.mount(host, mkCtx(2, { use: async (n) => (n === 'map' ? fake : null) }));
      await wait(100);
      host.querySelector('[data-go]').click(); await wait(100);
      stop();
      return { calls, n: template.journeys[0].stops.length, pathLen: template.journeys[0].path.length };
    """, motion="still")
    names = [c[0] for c in r["calls"]]
    assert names[0] == "createMap" and ["addPath", "journey", r["pathLen"]] in r["calls"], r["calls"]
    assert sum(1 for c in r["calls"] if c[0] == "addMarker" and c[1].startswith("stop-")) == r["n"], r["calls"]
    assert ["addMarker", "ship"] in r["calls"] and ["moveMarker", "ship"] in r["calls"] and ["zoomTo", 4] in r["calls"], r["calls"]
    assert names[-1] == "destroy", r["calls"]


@test
def geo_play_habitat_never_marks_wrong(browser, base):
    """A tap on another home: the animal peeks and comes back, its real home glows with "The ... lives in the ...",
    nothing says wrong. The right home takes it in with its special cell. All home: a group cheer and ctx.done()."""
    r = _run(browser, base, r"""
      const ctx = mkCtx(1);
      const { habitats, pairs } = H.habitatPairs(template);
      const stop = H.default.mount(host, ctx);
      const first = pairs[0], other = habitats.find((h) => h.id !== first.habitat);
      host.querySelector(`.gp-animal[data-id="${first.animal}"]`).click();
      host.querySelector(`.gp-home[data-id="${other.id}"]`).click();
      const afterWrong = { st: window.__wfGeoHabitat(), line: host.querySelector('.gp-line').textContent, neg: NEG.test(host.innerText) };
      host.querySelector(`.gp-home[data-id="${first.habitat}"]`).click();
      const tile = host.querySelector(`.gp-animal-tile[data-id="${first.animal}"]`);
      const afterRight = { st: window.__wfGeoHabitat(), inHome: tile.closest('.gp-home-wrap')?.querySelector('.gp-home')?.dataset.id, cell: tile.querySelector('.gp-sprite').dataset.cell };
      for (const p of pairs.slice(1)) { host.querySelector(`.gp-animal[data-id="${p.animal}"]`).click(); host.querySelector(`.gp-home[data-id="${p.habitat}"]`).click(); }
      await wait(1200);
      const end = { text: host.querySelector('.gp-end')?.innerText || '', stage: host.querySelector('[data-gp-stage]')?.dataset.trick, done: log.filter((x) => x === 'done').length, learn: host.querySelectorAll('[data-learn]').length, neg: NEG.test(host.innerText) };
      stop();
      return { first, other: other.id, homeLine: H.homeLine(first.animal, habitats.find((h) => h.id === first.habitat)), afterWrong, afterRight, end, pairs: pairs.length };
    """)
    aw = r["afterWrong"]
    assert aw["st"]["home"] == [] and aw["st"]["glow"] == [r["first"]["habitat"]], aw
    assert aw["line"].startswith(r["homeLine"]) and aw["line"].startswith("The ") and " lives in the " in aw["line"], aw
    assert not aw["neg"], aw
    ar = r["afterRight"]
    assert ar["st"]["home"] == [r["first"]["animal"]] and ar["inHome"] == r["first"]["habitat"] and ar["cell"] == "4", ar
    e = r["end"]
    assert "Every animal is home." in e["text"] and e["stage"] == "together" and e["done"] == 1, e
    assert e["learn"] == r["pairs"] and not e["neg"], e
    assert not r["_requests"], r["_requests"]


@test
def geo_play_quiz_has_no_count(browser, base):
    """Every quiz in the template, at bands 1 to 4, answered first with another choice and then the right one: the text
    never counts or says wrong; the right one glows with "Here it is."; the end card and onDone come last."""
    r = _run(browser, base, r"""
      const out = [];
      for (const band of [1, 2, 3, 4]) for (const part of Object.keys(template.quiz || {})) {
        const items = Q.pickItems(template.quiz[part], band, 4, template);
        if (!items.length) continue;
        let doneCalls = 0; const texts = [];
        const stop = Q.runQuiz(host, mkCtx(band), template.quiz[part], { title: 'Test part', onDone: () => doneCalls++ });
        for (let k = 0; k < 12; k++) {
          const root = host.querySelector('[data-gp-quiz]'); texts.push(root.innerText);
          if (root.querySelector('[data-gp-end]')) break;
          const item = items.find((x) => x.id === root.dataset.item);
          const rightId = item.kind === 'find' ? item.target.id : String(item.answer);
          const btns = [...root.querySelectorAll('.gp-choice, .gp-month')];
          const other = btns.find((b) => b.dataset.id !== rightId), right = btns.find((b) => b.dataset.id === rightId);
          if (other && k % 2 === 0) { other.click(); texts.push(root.innerText); out.push({ band, part, here: /Here it is\./.test(root.innerText), glow: right.classList.contains('gp-glow'), dim: other.classList.contains('gp-dim') }); right.click(); }
          else { right.click(); texts.push(root.innerText); root.querySelector('.gp-next')?.click(); }
        }
        const ended = !!host.querySelector('[data-gp-end]');
        const endText = host.querySelector('[data-gp-end]')?.innerText || '';
        host.querySelector('[data-gp-end] button')?.click();
        out.push({ band, part, ended, endText, doneCalls, neg: texts.some((t) => NEG.test(t)), left: !host.querySelector('[data-gp-quiz]') });
        stop();
      }
      return { out };
    """)
    runs = [x for x in r["out"] if "ended" in x]
    wrongs = [x for x in r["out"] if "here" in x]
    assert runs, r
    for x in runs:
        assert x["ended"] and "You finished. The animals loved it." in x["endText"] and x["doneCalls"] == 1 and x["left"], x
        assert not x["neg"], x
    for x in wrongs:
        assert x["here"] and x["glow"] and x["dim"], x


@test
def geo_play_pick_items_by_band(browser, base):
    """pickItems: band filters, month only from b3, at most four, choices capped by band with the answer kept."""
    r = _run(browser, base, r"""
      const ch = (id, mb) => ({ id, text: { b1: 'choice ' + id }, ...(mb ? { minBand: mb } : {}) });
      const items = [
        { id: 'c1', kind: 'choice', q: { b1: 'Q1' }, choices: [ch('a'), ch('b'), ch('c'), ch('d')], answer: 'd', why: { b1: 'Why' } },
        { id: 'm1', kind: 'month', q: { b1: 'Wettest?' }, answer: 10, why: { b1: 'Why' } },
        { id: 'c2', kind: 'choice', minBand: 3, q: { b1: 'Q2' }, choices: [ch('a'), ch('b')], answer: 'a' },
        { id: 'bad', kind: 'choice', q: { b1: 'Q3' }, choices: [ch('a')], answer: 'a' },
        { id: 'odd', kind: 'riddle', q: { b1: 'Q4' } },
        { id: 'c3', kind: 'choice', q: { b1: 'Q5' }, choices: [ch('a'), ch('b')], answer: 'b' },
        { id: 'c4', kind: 'choice', q: { b1: 'Q6' }, choices: [ch('a'), ch('b')], answer: 'b' },
        { id: 'c5', kind: 'choice', q: { b1: 'Q7' }, choices: [ch('a'), ch('b')], answer: 'b' },
      ];
      const ids = (b) => Q.pickItems(items, b).map((x) => x.id);
      return { b1: ids(1), b3: ids(3), b4: ids(4), cap1: Q.choicesFor(items[0], 1).map((c) => c.id), cap2: Q.choicesFor(items[0], 2).map((c) => c.id), cap4: Q.choicesFor(items[0], 4).map((c) => c.id),
               none: Q.pickItems(null, 2), tricks: [0, 1, 2, 3, 4, 7, -1].map(R.trickFor), names: R.TRICKS };
    """)
    assert r["b1"] == ["c1", "c3", "c4", "c5"], r
    assert r["b3"] == ["c1", "m1", "c2", "c3"] and r["b4"] == r["b3"], r
    assert r["cap1"] == ["a", "d"] and r["cap2"] == ["a", "b", "d"] and r["cap4"] == ["a", "b", "c", "d"], r
    assert r["none"] == [], r
    assert r["names"] == ["hop", "special", "spin", "together"], r
    assert r["tricks"] == ["hop", "special", "spin", "together", "hop", "together", "together"], r


@test
def geo_play_reduced_motion_swaps_pictures(browser, base):
    """With the device set to reduce motion: a cheer shows the special cell with no movement class and says the trick in
    words; the lock is a before and an after picture; a peek into another home does not move the animal."""
    r = _run(browser, base, r"""
      const box = document.createElement('div'); host.appendChild(box);
      const ids = (template.parts.animals.list || []).map((e) => e.animal).slice(0, 3);
      const st = R.makeStage(box, mkCtx(2), ids);
      const trick = st.cheer(0);
      const info = st.info();
      await wait(80);
      const live = box.querySelector('.gp-live')?.textContent || '';
      st.destroy();
      J.default.mount(host, mkCtx(2));
      let lockPics = null;
      for (let k = 0; k < 40 && !lockPics; k++) { if (window.__wfGeoJourney().lock) { lockPics = [!!host.querySelector('.gp-lock-before'), !!host.querySelector('.gp-lock-after'), !!host.querySelector('.gp-lock-view')]; break; } host.querySelector('[data-go]')?.click(); await wait(50); }
      host.textContent = '';
      H.default.mount(host, mkCtx(2));
      const { habitats, pairs } = H.habitatPairs(template);
      const other = habitats.find((h) => h.id !== pairs[0].habitat);
      host.querySelector(`.gp-animal[data-id="${pairs[0].animal}"]`).click();
      host.querySelector(`.gp-home[data-id="${other.id}"]`).click();
      const peek = host.querySelector(`.gp-animal-tile[data-id="${pairs[0].animal}"]`).classList.contains('gp-peek');
      return { trick, info, live, lockPics, peek, still: window.__wfGeoHabitat().still };
    """, reduced=True, motion=None)
    assert r["trick"] == "hop" and r["info"]["still"] is True, r
    assert all(c == 4 for c in r["info"]["cells"]) and r["info"]["cells"], r
    assert not any("gp-hop" in c or "gp-spin" in c for c in r["info"]["classes"]), r
    assert r["live"].endswith("hops."), r
    assert r["lockPics"] == [True, True, False], r
    assert r["peek"] is False and r["still"] is True, r


@test
def geo_play_copes_with_missing_sections(browser, base):
    """A country with no journeys, no habitats, no animals and no quiz: nothing is available, every mount draws a kind
    line instead of failing, and a quiz with nothing to ask still offers the way back. The real Panama file, when it
    exists, mounts without errors too."""
    r = _run(browser, base, r"""
      const bare = { format: 1, iso2: 'xx', name: 'Nowhere', map: { outline: [] }, parts: {} };
      const ctx = mkCtx(3, { country: bare });
      const av = [J.default.available(ctx), H.default.available(ctx), J.default.available(mkCtx(1, { country: null }))];
      const a = J.default.mount(host, ctx), b = H.default.mount(host, ctx);
      let backs = 0; const c = Q.runQuiz(host, ctx, undefined, { title: 'Map', onDone: () => backs++ });
      const text = host.innerText;
      host.querySelector('[data-gp-quiz] .gp-go')?.click();
      a(); b(); c();
      let pa = null;
      try { const res = await fetch(u('data/geo/countries/pa.json')); if (res.ok) pa = await res.json(); } catch (e) { pa = null; }
      let paOk = null;
      if (pa) {
        for (const band of [1, 2, 3, 4]) {
          const cx = mkCtx(band, { country: pa });
          const stops = [J.default.available(cx) ? J.default.mount(host, cx) : null, H.default.available(cx) ? H.default.mount(host, cx) : null];
          for (const part of Object.keys(pa.quiz || {})) stops.push(Q.runQuiz(host, cx, pa.quiz[part], { title: part }));
          await wait(30);
          stops.forEach((s) => s && s());
        }
        paOk = !host.children.length;
      }
      return { av, text, backs, left: host.children.length, paOk };
    """, motion="still")
    assert r["av"] == [False, False, False], r
    assert "There is no journey here yet." in r["text"] and "There are no animals to match here yet." in r["text"], r
    assert "There are no questions here yet." in r["text"] and r["backs"] == 1 and r["left"] == 0, r
    assert r["paOk"] in (None, True), r
