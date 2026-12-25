"""Language Animals study levels 3 to 6 (js/langplus/advanced.js and js/langplus/adv/; docs/language-advanced-spec.md 6).
The pure functions are imported inside the app's own page and checked against tests/fixtures/langplus-advanced.json
(the same fixture the iPhone tests decode). The screens are opened through the plus hub with an older band set.
Run through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_advanced"""
import json
import re

from harness import test, Session, ROOT

FIXTURE = json.loads((ROOT / "tests" / "fixtures" / "langplus-advanced.json").read_text(encoding="utf-8"))
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const A = await import(u('js/langplus/adv/core.js'));
  const F = arg.fixture, L = F.level, U = L.units[0];
  const drill = (id) => U.drills.find((d) => d.id === id);
"""


def _run(browser, base, body, arg=None, init=None, routes=None):
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")
    if init:
        s.ctx.add_init_script(init)
    try:
        p = s.open()
        for pattern, handler in (routes or []):
            p.route(pattern, handler)
        return p.evaluate("async (arg) => {" + PRELUDE + body + "}", {"fixture": FIXTURE, **(arg or {})}), s
    finally:
        s.close()


@test
def langplus_advanced_band_rules(browser, base):
    """u11 (and anything unknown) never lists a level above 2; Kriol never above 4; the framework's lists win."""
    r, _ = _run(browser, base, r"""
      const out = F.expect.offered.map((c) => ({ ...c, got: A.offeredLevels(c.band, c.code, F.framework) }));
      const bare = ['en','es','fr','pt','ru','it','he','bzj'].flatMap((code) => ['u11', null, undefined, 'x'].map((b) => A.offeredLevels(b, code, null)));
      const kriol = ['s1','s2','ug','gr'].map((b) => A.offeredLevels(b, 'bzj', null));
      const present = A.offeredLevels('ug', 'es', F.framework, [3]);
      return { out, bare, kriol, present, grOrder: A.trackOrder('gr', [1,2,3,4,5,6]), ugOrder: A.trackOrder('ug', [1,2,3,4,5,6]) };
    """)
    for c in r["out"]:
        assert c["got"] == c["levels"], c
    assert all(lv == [1, 2] for lv in r["bare"]), r["bare"]
    assert all(max(lv) <= 4 for lv in r["kriol"]), r["kriol"]
    assert r["present"] == [1, 2, 3], r["present"]
    assert r["grOrder"] == [6, 5, 4, 3] and r["ugOrder"] == [3, 4, 5, 6], (r["grOrder"], r["ugOrder"])


@test
def langplus_advanced_answers(browser, base):
    """Normalising per language; an accent slip is helped; a near miss is helped with its note; an unknown translation
    goes to "judge" (the app never calls an answer it does not know wrong)."""
    r, _ = _run(browser, base, r"""
      return { norm: F.expect.normalise.map((c) => ({ ...c, got: A.normalise(c.in, c.code) })),
        check: F.expect.check.map((c) => ({ ...c, got: A.checkAnswer(drill(c.drill), c.given, 'es') })),
        near: A.checkAnswer(drill('d2'), 'camino al río', 'es').note,
        dict: A.checkAnswer(drill('d7'), 'Ayer camine por el camino', 'es'),
        ruYo: A.checkAnswer({ type: 'cloze', t: '___', answers: [['ёж']] }, 'еж', 'ru').result,
        ruShort: A.checkAnswer({ type: 'cloze', t: '___', answers: [['мой']] }, 'мои', 'ru').result };
    """)
    for c in r["norm"]:
        assert c["got"] == c["out"], c
    for c in r["check"]:
        assert c["got"]["result"] == c["result"], c
    assert "present" in r["near"], r["near"]
    assert r["dict"]["result"] == "wrong" and r["dict"]["diff"] and r["dict"]["diff"]["at"] > 0, r["dict"]
    assert r["ruYo"] == "right", "ё and е count as the same"
    assert r["ruShort"] == "wrong", "й is a letter of its own, not an accent"


@test
def langplus_advanced_generated_and_voice(browser, base):
    """Table and form drills come from the fixture's table and forms; with no voice, dictation becomes look-cover-write,
    listening is shown as text and sound pairs are left out; translate is never used for English."""
    r, _ = _run(browser, base, r"""
      const rng = A.seeded(5);
      const tab = A.tableDrills(U.grammar[0], 3, rng, 2);
      const forms = A.formDrills(U.words[1], 'es', F.framework, 3);
      const quiet = A.buildSet(U, { size: 20, hasVoice: false, rng: A.seeded(2), code: 'es', framework: F.framework, level: 3 });
      const loud = A.buildSet(U, { size: 20, hasVoice: true, rng: A.seeded(2), code: 'es', framework: F.framework, level: 3 });
      const kriol = A.buildSet(U, { size: 20, hasVoice: true, rng: A.seeded(2), code: 'bzj', level: 3 });
      const english = A.buildSet(U, { size: 20, hasVoice: true, rng: A.seeded(2), code: 'en', level: 3 });
      const cell = tab[0];
      return { tab: tab.map((d) => ({ hide: d.hide, answers: d.answers })), right: A.checkAnswer(cell, cell.answers.map((a) => a[0]), 'es').result,
        forms: forms.map((d) => [d.key, d.answers[0][0]]),
        quiet: quiet.map((d) => d.type), loud: loud.map((d) => d.type), kriol: kriol.map((d) => d.type), english: english.map((d) => d.type),
        listenAsText: quiet.find((d) => d.type === 'listen')?.asText === true };
    """)
    assert len(r["tab"]) == 3 and all(len(d["hide"]) == 2 for d in r["tab"]), r["tab"]
    assert r["right"] == "right"
    assert ["pret.1s", "caminé"] in r["forms"] and ["pres.1s", "camino"] in r["forms"], r["forms"]
    assert "dictation" not in r["quiet"] and "lookcover" in r["quiet"] and "minpair" not in r["quiet"] and r["listenAsText"], r["quiet"]
    assert "dictation" in r["loud"] and "minpair" in r["loud"], r["loud"]
    assert not {"dictation", "minpair", "spell"} & set(r["kriol"]), r["kriol"]
    assert "translate" not in r["english"], r["english"]


@test
def langplus_advanced_gloss_search_mirror_placement(browser, base):
    """Tap-to-gloss takes the longest gloss entry, then the word index (Hebrew prefixes too); grammar search ignores
    accents; the writing mirror counts; the level check steps up after two right and down after two misses."""
    r, _ = _run(browser, base, r"""
      const T = U.texts[0], idx = A.wordIndex([L]);
      const at = (p, w) => T.body[p].indexOf(w) + 1;
      const gloss = F.expect.gloss.map((c) => { const g = A.glossAt(T, c.paragraph, at(c.paragraph, c.word), idx, 'es');
        return { ...c, got: g ? { from: g.from, a: g.a || null, id: g.word ? g.word.id : null } : { from: 'none' } }; });
      const hidx = A.wordIndex([F.heWords]);
      const heGloss = F.expect.heGloss.map((c) => { const g = A.glossAt(F.heText, 0, F.heText.body[0].indexOf(c.word) + 1, hidx, 'he'); return { ...c, got: g && g.word ? g.word.id : null }; });
      const search = F.expect.search.map((c) => { const res = A.searchGrammar([L], F.framework, c.q, 'es'); return { ...c, n: res.length, top: res[0] ? res[0].id : null }; });
      const W = U.writing[0], m = A.mirror(F.expect.mirror.draft, W, 'es');
      const place = F.expect.placement.map((c) => { const st = A.newPlacement(c.start, c.levels); for (const a of c.answers) A.stepPlacement(st, a); return { ...c, got: st.level, done: st.done, line: A.placementResult(st).line }; });
      return { gloss, heGloss, search, m, place };
    """)
    for c in r["gloss"]:
        g = c["got"]
        assert g["from"] == c["from"], c
        if c["from"] == "gloss":
            assert g["a"] == c["a"], c
        if c["from"] == "words":
            assert g["id"] == c["id"], c
    for c in r["heGloss"]:
        assert c["got"] == c["id"], c
    for c in r["search"]:
        if "first" in c:
            assert c["top"] == c["first"], c
        if "count" in c:
            assert c["n"] == c["count"], c
    e = FIXTURE["expect"]["mirror"]
    assert r["m"]["count"] == e["count"] and r["m"]["place"] == e["place"] and r["m"]["used"] == e["used"], r["m"]
    for c in r["place"]:
        assert c["got"] == c["level"], c
        if c.get("done"):
            assert c["done"] is True, c
        assert re.search(r"\d", c["line"]) and "score" not in c["line"].lower(), c["line"]


@test
def langplus_advanced_loader_refuses_bad_files(browser, base):
    """A level file that fails the checks (wrong level, nine units, a voice drill in Kriol) is refused: the loader
    gives null and the level shows "This level is not ready yet". A level not listed in index.json is never asked for."""
    asked = []

    def bad(route):
        url = route.request.url
        asked.append(url)
        if url.endswith("es.level3.json"):
            route.fulfill(status=200, content_type="application/json", body=json.dumps({**FIXTURE["level"]}))  # two units only
        elif url.endswith("fr.level4.json"):
            doc = json.loads((ROOT / "data" / "lang" / "fr.level4.json").read_text(encoding="utf-8"))
            doc["level"] = 5
            route.fulfill(status=200, content_type="application/json", body=json.dumps(doc))
        else:
            route.continue_()
    r, _ = _run(browser, base, r"""
      const Ld = await import(u('js/langplus/adv/load.js'));
      Ld._forget();
      return { es3: await Ld.loadLevel('es', 3), fr4: await Ld.loadLevel('fr', 4), bzj5: await Ld.loadLevel('bzj', 5), en9: await Ld.loadLevel('en', 9),
        good: !!(await Ld.loadLevel('it', 3)), fw: !!(await Ld.loadFramework()),
        kriolVoice: A.checkLevelFile({ version: 1, level: 3, code: 'bzj', units: Array.from({ length: 10 }, (_, i) => ({ id: 'l3u' + String(i + 1).padStart(2, '0'), drills: i === 4 ? [{ type: 'dictation', t: 'x' }] : [] })) }, 'bzj', 3, null) };
    """, routes=[("**/data/lang/*.level*.json", bad)])
    assert r["es3"] is None and r["fr4"] is None, "bad files must be refused"
    assert r["bzj5"] is None and r["en9"] is None
    assert r["good"] and r["fw"], "a good file and the framework load"
    assert r["kriolVoice"]["ok"] is False
    assert not any("bzj.level5" in a or "en.level9" in a for a in asked), f"a level not in index.json was asked for: {asked}"


@test
def langplus_advanced_data_lists(browser=None, base=None):
    """index.json "levels" names exactly the level files on disk (and its app copy matches); the feature is registered;
    the service worker keeps the code, the style sheet and the framework, and gives level files their own cache."""
    lang = ROOT / "data" / "lang"
    idx = json.loads((lang / "index.json").read_text(encoding="utf-8"))
    levels = idx.get("levels")
    assert isinstance(levels, dict), 'index.json needs "levels"'
    on_disk = {}
    for f in lang.glob("*.level[3-6].json"):
        code, n = f.name.split(".level")
        on_disk.setdefault(code, []).append(int(n[0]))
    assert {k: sorted(v) for k, v in levels.items()} == {k: sorted(v) for k, v in on_disk.items()}, (levels, on_disk)
    assert all(max(v) <= 4 for k, v in levels.items() if k in ("bzj", "pcm", "arz"))
    assert set(levels) <= set(idx.get("languages", [])), "a language with study levels is missing from index.json languages"
    # Every level file has a byte-identical app copy (the iPhone app reads WeatherFrog/Animals/lang-<code>-level<N>.json).
    differ = []
    for code, ns in levels.items():
        for n in ns:
            web, app_copy = lang / f"{code}.level{n}.json", ROOT.parent / "WeatherFrog" / "Animals" / f"lang-{code}-level{n}.json"
            if not app_copy.exists() or app_copy.read_bytes() != web.read_bytes():
                differ.append(f"copy web/data/lang/{web.name} to WeatherFrog/Animals/{app_copy.name}")
    assert not differ, differ
    app = ROOT.parent / "WeatherFrog" / "Animals" / "lang-index.json"
    if app.exists():
        assert json.loads(app.read_text(encoding="utf-8")) == idx, "copy web/data/lang/index.json to WeatherFrog/Animals/lang-index.json"
    reg = (ROOT / "js" / "langplus" / "registry.js").read_text(encoding="utf-8")
    assert '"advanced"' in re.search(r"^export const FEATURE_FILES = \[(.*?)\];", reg, re.M).group(1)
    sw = (ROOT / "sw.js").read_text(encoding="utf-8")
    for f in ["js/langplus/advanced.js", "js/langplus/adv/core.js", "js/langplus/adv/older.js", "css/langplus-advanced.css", "data/lang/advanced-framework.json"]:
        assert f'"{f}"' in sw, f"sw.js shell is missing {f}"
    for f in (ROOT / "js" / "langplus" / "adv").glob("*.js"):
        assert f'"js/langplus/adv/{f.name}"' in sw, f"sw.js shell is missing js/langplus/adv/{f.name}"
    assert "wf-lang-levels-1" in sw and "wf-lang-levels-1" in (ROOT / "js" / "langplus" / "adv" / "load.js").read_text(encoding="utf-8")
    assert not re.search(r'"data/lang/[a-z]+\.level[3-6]\.json"', sw), "level files are not part of the shell"


INIT_OLDER = """
  localStorage.setItem('wf-lang-settings:v1', JSON.stringify({ lang: 'es', level: { es: 'lots' }, said: { es: 'lots' }, learner: { band: 'ug', by: 'card' } }));
  window.__wfLangLevelCard = false;
  window.__wfLangPlusOnly = ['advanced'];
"""


def _open_study(browser, base, init=INIT_OLDER):
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script(init)
    requests = []
    s.ctx.on("request", lambda req: requests.append(req.url))
    p = s.open()
    p.click("#openLanguage")
    p.wait_for_function("document.getElementById('laRoot').dataset.ready === '1' && window.__wfLangPlus && window.__wfLangPlus().ready", timeout=30000)
    return s, p, requests


@test
def langplus_advanced_young_children_never_see_it(browser, base):
    """With no band (under 11) the tile is not drawn and no study file is asked for."""
    s, p, requests = _open_study(browser, base, init="window.__wfLangLevelCard = false; window.__wfLangPlusOnly = ['advanced'];")
    try:
        p.wait_for_timeout(600)
        assert p.locator('[data-lp-feature="advanced"]').count() == 0
        assert not any(re.search(r"\.level[3-6]\.json|advanced-framework\.json", u) for u in requests), [u for u in requests if "lang" in u]
    finally:
        s.close()


@test
def langplus_advanced_screens(browser, base):
    """An older learner opens the track, a level, a unit, the reader (tap a word), a set of drills and the writing desk.
    Every request stays inside the app; no screen says score, grade or per cent."""
    s, p, requests = _open_study(browser, base)
    try:
        p.wait_for_selector('[data-lp-feature="advanced"]', timeout=10000)
        p.click('[data-lp-feature="advanced"]')
        p.wait_for_selector('[data-lpa-open-level="3"]', timeout=15000)
        texts = [p.inner_text(".lpa-root")]
        assert p.locator('[data-lpa-open-level="6"]').count() == 1, "University lists level 6"
        p.click('[data-lpa-open-level="3"]')
        p.wait_for_selector('[data-lpa-unit="l3u01"]', timeout=30000)
        texts.append(p.inner_text(".lpa-root"))
        p.click('[data-lpa-unit="l3u01"]')
        p.wait_for_selector("[data-lpa-open-text]", timeout=10000)
        p.locator("[data-lpa-open-text]").first.click()
        p.wait_for_selector(".lpa-reader .lpa-w", timeout=10000)
        p.locator(".lpa-reader .lpa-w").nth(3).click()
        p.wait_for_selector(".lpa-gloss:not([hidden])", timeout=5000)
        texts.append(p.inner_text(".lpa-root"))
        p.click("#lpaBack")
        p.click("#lpaTab-practise")
        p.click("#lpaStartSet")
        p.wait_for_selector("#lpaCheck", timeout=10000)
        for _ in range(12):
            if p.locator("#lpaSetDone").count():
                break
            p.click("#lpaIdk")
            p.click("#lpaNext")
        texts.append(p.inner_text(".lpa-root"))
        p.click("#lpaBack")
        p.click("#lpaTab-write")
        p.locator("[data-lpa-open-writing]").first.click()
        p.wait_for_selector("#lpaDraft", timeout=10000)
        p.fill("#lpaDraft", "Hola. Me llamo Ana y vivo en un pueblo. Me llamo Ana. Me llamo Ana. Me llamo Ana.")
        p.click("#lpaMirror")
        p.click("#lpaModel")
        texts.append(p.inner_text(".lpa-root"))
        p.wait_for_timeout(400)
        stored = p.evaluate("JSON.parse(localStorage.getItem('wf-lang-adv:v1:es'))")
        assert stored and stored["drafts"], stored
        assert "One way to write it. Yours can be different." in texts[-1]
        assert p.locator("[data-lpa-count]").get_attribute("data-lpa-count") == "18"
        for t in texts:
            assert not re.search(r"\bscores?\b|\bgrades?\b|\bper ?cent\b|percentage", t, re.I), t[:400]
        outside = [u for u in requests if not u.startswith(base) and not u.startswith("data:") and not u.startswith("blob:")]
        assert not any("lang" in u or "advanced" in u for u in outside), outside
        s.assert_no_console_errors()
    finally:
        s.close()


@test
def langplus_advanced_level_card_line(browser, base):
    """The children's level card has one plain line, "I am 11 or older"; it opens the older-learner card. A grown-up
    setting hides it."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("localStorage.removeItem('wf-lang-settings:v1'); window.__wfLangPlusOnly = []; window.__wfLangLevelCard = true;")  # the card is on (the harness turns it off)
    try:
        p = s.open()
        p.click("#openLanguage")
        p.wait_for_selector("#lvCard", timeout=30000)
        line = p.locator("#lvOlder")
        assert line.count() == 1 and line.inner_text().strip() == "I am 11 or older"
        assert line.locator("svg, img").count() == 0, "no picture and no speaker on the line"
        line.click()
        p.wait_for_selector('[data-lpa-band="ug"]', timeout=10000)
        p.click('[data-lpa-band="ug"]')
        p.wait_for_selector('[data-lpa-know="2"]', timeout=10000)
        assert p.locator('[data-lpa-know="6"]').count() == 1
        p.click('[data-lpa-know="2"]')
        p.wait_for_selector("#lpaStartHere", timeout=10000)
        p.click("#lpaStartHere")
        p.wait_for_timeout(300)
        st = p.evaluate("JSON.parse(localStorage.getItem('wf-lang-settings:v1'))")
        assert st["learner"]["band"] == "ug" and st["adv"]["es"]["level"] == 2, st
    finally:
        s.close()
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("localStorage.setItem('wf-lang-settings:v1', JSON.stringify({ learnerLine: false })); window.__wfLangPlusOnly = []; window.__wfLangLevelCard = true;")
    try:
        p = s.open()
        p.click("#openLanguage")
        p.wait_for_selector("#lvCard", timeout=30000)
        assert p.locator("#lvOlder").count() == 0
    finally:
        s.close()
