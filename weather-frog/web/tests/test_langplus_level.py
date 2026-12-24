"""Language Animals: "How much do you know?" (js/langplus/level.js).
The card the first time a language is opened, the short game after it (never called a test, no score, no way to
fail), what is kept ("said" what the child chose, "level" what the game found), and levelPlan, the one function
everyone asks what a level changes. The rules are pure functions and are checked inside the app's own page; the
card and the game are then played through the real screen.
Every other test file goes straight to the words (harness.Session sets window.__wfLangLevelCard = false); the
screen tests here set it back to true. Run through tests/run_all.py:
    python3 tests/run_all.py langplus_level"""
import json

from harness import test, Session

SETTINGS = "JSON.parse(localStorage.getItem('wf-lang-settings:v1') || '{}')"
STATE = "window.__wfLangLevel()"
SPEECH_STUB = """(() => { window.__spoken = [];
  const voices = %s.map((lang) => ({ lang, name: 'Test ' + lang, default: false, localService: true, voiceURI: lang }));
  Object.defineProperty(window, 'speechSynthesis', { configurable: true, value: {
    getVoices: () => voices, speak: (u) => { window.__spoken.push({ text: u.text, lang: u.lang }); if (u.onend) setTimeout(() => u.onend({}), 0); },
    cancel() {}, addEventListener() {}, removeEventListener() {} } });
  window.SpeechSynthesisUtterance = function (text) { this.text = text; };
})()"""
NO_SPEECH = "(() => { try { delete window.speechSynthesis; } catch (e) {} Object.defineProperty(window, 'speechSynthesis', { configurable: true, value: undefined }); })()"

# For the checks inside the page: the modules, a clean slate, and a small made-up language with four groups.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const Lv = await import(u('js/langplus/level.js')); await Lv.ready;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const settings = () => JSON.parse(localStorage.getItem(St.SETTINGS_KEY) || '{}');
  const W = (id, group, t, icon) => ({ id, group, t, en: 'en ' + id, say: 'say ' + id, icon });
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { golden: { t: 'la rana', en: 'the frog' }, 'panda-red': { t: 'el panda', en: 'the panda' }, 'koala-nsw': { t: 'el koala', en: 'the koala' } },
    groups: [{ id: 'weather', t: 'Tiempo', en: 'Weather' }, { id: 'colours', t: 'Colores', en: 'Colours' }, { id: 'clothes', t: 'Ropa', en: 'Clothes' }, { id: 'actions', t: 'Acciones', en: 'Actions' }],
    words: [W('sun', 'weather', 'el sol', 'wx:sun'), W('moon', 'weather', 'la luna', 'wx:moon'), W('rain', 'weather', 'la lluvia', 'wx:rain'), W('snow', 'weather', 'la nieve', 'wx:snow'),
            W('red', 'colours', 'rojo', 'swatch:#ff0000'), W('blue', 'colours', 'azul', 'swatch:#0000ff'), W('green', 'colours', 'verde', 'swatch:#00ff00'), W('black', 'colours', 'negro', 'swatch:#000000'),
            W('sunhat', 'clothes', 'un sombrero', 'animal:golden:6'), W('scarf', 'clothes', 'una bufanda', 'animal:panda-red:8'), W('nightcap', 'clothes', 'un gorro', 'animal:koala-nsw:9'), W('coat', 'clothes', 'un abrigo', null),
            W('hops', 'actions', 'salta', 'animal:golden:1'), W('walks', 'actions', 'camina', 'animal:panda-red:1'), W('sleeps', 'actions', 'duerme', 'animal:koala-nsw:5')],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.' }, rainy: { t: 'Llueve.', en: 'It is raining.' }, snowy: { t: 'Nieva.', en: 'It is snowing.' } },
    phrases: [{ id: 'wears', t: '{animal} lleva {clothes}.', en: '{animal} is wearing {clothes}.' }, { id: 'does', t: '{animal} {action}.', en: '{animal} {action}.' }] };
  let seed = 7; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const makeCtx = (extra = {}) => Cx.makeContext({ code: 'zz', content, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['golden'], speech: null, ...extra });
  // Plays the whole game without the page: policy(round, state) says whether the answer is right.
  const play = (ctx, said, policy) => {
    const sampler = Lv.makeSampler(ctx, said), state = Lv.newCheck(said), rounds = [];
    while (!state.done) {
      const r = sampler.next(state.tier, state.n); if (!r) break;
      rounds.push(r);
      const right = policy(r, state) === true;
      if (right) St.place(ctx.code, r.key, 2);
      Lv.stepCheck(state, { key: r.key, group: r.group, kind: r.kind, right, idk: !right });
    }
    return { state, rounds, voice: sampler.voice };
  };
  const feed = (said, pattern, limit = 99) => { const s = Lv.newCheck(said); for (let i = 0; i < limit && !s.done; i++) Lv.stepCheck(s, { key: 'w:k' + i, group: 'g', kind: 'read', right: pattern[i % pattern.length] === 'R' }); return s; };
"""


def _run(browser, base, body, arg=None, init=None):
    """Opens the app (sample weather) and runs `body` (JavaScript that ends with `return …`) after the prelude."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")
    if init:
        s.ctx.add_init_script(init)
    try:
        p = s.open()
        return p.evaluate("async (arg) => {" + PRELUDE + body + "}", arg)
    finally:
        s.close()


def _session(browser, base, voices=("en-US", "es-MX", "fr-FR"), storage=None):
    s = Session(browser, base, demo=True, extra_storage=storage)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")      # no game tiles are needed here
    s.ctx.add_init_script("window.__wfLangLevelCard = true;")   # after the harness's own "false": the card is on
    s.ctx.add_init_script(NO_SPEECH if voices is None else SPEECH_STUB % json.dumps(list(voices)))
    return s


def _open(s, card=True):
    p = s.open()
    p.click("#openLanguage")
    p.wait_for_selector("#laRoot[data-ready='1']", state="attached", timeout=20000)
    p.wait_for_function("() => typeof window.__wfLangLevel === 'function'", timeout=20000)
    if card:
        p.wait_for_selector("#lvCard", timeout=20000)
    return p


def _choose(p, level):
    p.click(f"#lvCard [data-lv-level={level}]")
    p.wait_for_function(f"() => ['check', 'result'].includes({STATE}.mode) && ({STATE}.mode === 'result' || !!{STATE}.round)", timeout=20000)


def _answer(p, right):
    """Answers the round on screen (right, or with "I don't know") and waits for the next round or the result."""
    st = p.evaluate(STATE)
    n, r = st["n"], st["round"]
    if not right:
        p.click("#lvIdk")
        p.wait_for_selector("#lvNext:not([hidden])")
        shown = p.evaluate("""() => ({ glow: document.querySelectorAll('#lvStage .lp-glow').length, built: document.querySelectorAll('#lvStage .lv-built li').length,
          live: document.querySelector('#lvCheck [role=status]').textContent, idk: document.getElementById('lvIdk').hidden })""")
        p.click("#lvNext")
    else:
        shown = None
        if r["mode"] == "choice":
            p.click(f"#lvStage [data-lv-pick='{r['answer']}']")
        else:
            for want in r["tiles"]:
                p.evaluate("""(want) => { const b = Array.from(document.querySelectorAll('#lvStage .lv-tile')).find((x) => !x.hidden && x.textContent === want); b.click(); }""", want)
    p.wait_for_function(f"(n) => {STATE}.mode === 'result' || ({STATE}.mode === 'check' && {STATE}.n === n + 1 && document.getElementById('lvStage').dataset.lvRound === String(n + 2))", arg=n, timeout=20000)
    return r, shown


def _play(p, right):
    """Plays to the end; `right` is True, False, or a function of the round number. Returns the rounds asked."""
    asked = []
    for i in range(20):
        if p.evaluate(STATE)["mode"] == "result":
            break
        asked.append(_answer(p, right(i) if callable(right) else right))
    assert p.evaluate(STATE)["mode"] == "result", "the game did not end"
    return asked


# ---------------------------------------------------------------- the rules (pure) ----------------------------------------------------------------

@test
def langplus_level_plan_values(browser, base):
    r = _run(browser, base, r"""
      const P = Lv.levelPlan;
      return { new: P('new'), some: P('some'), lots: P('lots'), none: P(null), odd: P('expert').level,
        allows: ['new', 'some', 'lots'].map((lv) => [0, 1, 2, 3].map((w) => [Lv.allows(lv, 'read', w), Lv.allows(lv, 'build', w), Lv.allows(lv, 'spell', w), Lv.allows(lv, 'listen', w)])),
        tiers: ['new', 'some', 'lots', 'x'].map(Lv.startTier), fresh: P('lots') !== P('lots') };""")
    n, s, l = r["new"], r["some"], r["lots"]
    assert (n["placement"], n["sampleSize"], n["maxNew"], n["newPerDay"], n["readFrom"], n["english"], n["soundGuide"]) == (False, 0, 3, None, 2, "tap", "always"), n
    assert (s["placement"], s["sampleSize"], s["perGroup"], s["maxNew"], s["newPerDay"], s["readFrom"]) == (True, 10, False, 3, None, 1), s
    assert (l["placement"], l["sampleSize"], l["perGroup"], l["newPerDay"], l["readFrom"], l["buildFrom"], l["spellFrom"], l["english"]) == (True, 16, True, 9, 0, 0, 0, "tap"), l
    assert r["none"]["level"] is None and r["none"]["maxNew"] == 3 and r["none"]["readFrom"] == 2 and r["odd"] is None
    assert r["tiers"] == [1, 2, 3, 1] and r["fresh"] is True
    # Just starting: pictures and listening only until a word is a sprout (level 2). Listening is always allowed.
    assert [x[0] for x in r["allows"][0]] == [False, False, True, True] and all(x[3] for lv in r["allows"] for x in lv)
    assert [x[0] for x in r["allows"][1]] == [False, True, True, True] and [x[1] for x in r["allows"][1]] == [False, False, True, True]
    assert all(x[0] and x[1] and x[2] for x in r["allows"][2])


@test
def langplus_level_tier_movement_and_round_limits(browser, base):
    r = _run(browser, base, r"""
      const tiers = (s) => s.answers.map((a) => a.tier), out = {};
      const pack = (s) => ({ n: s.n, why: s.why, tier: s.tier, tiers: tiers(s), done: s.done });
      out.allRightNew = pack(feed('new', 'R'));
      out.allRightSome = pack(feed('some', 'R'));
      out.allRightLots = pack(feed('lots', 'R'));
      out.allWrongNew = pack(feed('new', 'M'));
      out.allWrongLots = pack(feed('lots', 'M'));
      out.swing = pack(feed('new', 'RRMM'));
      out.steady = pack(feed('some', 'RM'));
      out.twoMissesEarly = pack(feed('new', 'MM', 2));
      const s = feed('new', 'M'); const before = s.n; Lv.stepCheck(s, { right: true }); out.afterDone = s.n === before;
      out.limits = Lv.CHECK;
      return out;""")
    assert r["limits"] == {"min": 6, "max": 14, "opening": 4, "stable": 3}
    # Two right in a row move up; at the top it stops once three answers there brought no move (and six were asked).
    assert r["allRightNew"] == {"n": 7, "why": "stable", "tier": 3, "tiers": [1, 1, 2, 2, 3, 3, 3], "done": True}, r["allRightNew"]
    assert r["allRightSome"]["tiers"] == [2, 2, 3, 3, 3, 3] and r["allRightSome"]["why"] == "stable"
    assert r["allRightLots"]["tiers"] == [3] * 6 and r["allRightLots"]["n"] == 6
    # Two misses in a row move down; at tier 1 they end the game, but not before the four opening rounds.
    assert r["allWrongNew"] == {"n": 4, "why": "floor", "tier": 1, "tiers": [1, 1, 1, 1], "done": True}, r["allWrongNew"]
    assert r["allWrongLots"]["tiers"] == [3, 3, 2, 2, 1, 1] and r["allWrongLots"]["why"] == "floor" and r["allWrongLots"]["n"] == 6
    assert r["twoMissesEarly"]["done"] is False
    # Never more than 14 rounds, never fewer than 6 unless it ended at the bottom.
    assert r["swing"]["n"] == 14 and r["swing"]["why"] == "max" and set(r["swing"]["tiers"]) == {1, 2}
    assert r["steady"] == {"n": 6, "why": "stable", "tier": 2, "tiers": [2] * 6, "done": True}
    assert r["afterDone"] is True


@test
def langplus_level_assess_cases(browser, base):
    r = _run(browser, base, r"""
      const A = (s) => Lv.assess(s.answers), out = {};
      out.allRight = A(feed('new', 'R')); out.allWrong = A(feed('lots', 'M')); out.allWrongNew = A(feed('new', 'M'));
      out.mixed = A(feed('some', 'RM')); out.earByEar = A(feed('new', 'RRMM')); out.none = Lv.assess([]); out.junk = Lv.assess(null);
      const a = (key, group, kind, tier, right) => ({ key, group, kind, tier, right });
      // Early stop: three misses at tier 1 after two rights is still "new"; one group right twice at tier 2 is known.
      out.early = Lv.assess([a('w:1', 'weather', 'hear', 1, true), a('w:2', 'colours', 'hear', 1, false), a('w:3', 'weather', 'hear', 1, false), a('w:4', 'colours', 'hear', 1, false)]);
      out.groups = Lv.assess([a('w:1', 'clothes', 'read', 2, true), a('w:2', 'clothes', 'gap', 2, true), a('w:3', 'weather', 'hear', 1, true), a('w:4', 'weather', 'read', 2, true),
        a('w:5', 'colours', 'read', 2, true), a('w:6', 'colours', 'read', 2, true), a('w:7', 'colours', 'read', 2, false)]);
      out.listenOnly = Lv.assess([a('w:1', 'g', 'hear', 1, true), a('w:2', 'g', 'hear', 1, true), a('w:3', 'g', 'hearSentence', 2, true), a('w:4', 'g', 'hearSentence', 2, true)]);
      out.keys = Object.keys(out.allRight).sort();
      return out;""")
    assert r["keys"] == ["knownGroups", "level", "readsWell", "tier"], r["keys"]   # no score and no count
    assert (r["allRight"]["level"], r["allRight"]["tier"], r["allRight"]["readsWell"]) == ("lots", 3, True)
    assert r["allRight"]["knownGroups"] == ["g"]
    assert (r["allWrong"]["level"], r["allWrong"]["tier"], r["allWrong"]["knownGroups"], r["allWrong"]["readsWell"]) == ("new", 1, [], False)
    assert r["allWrongNew"]["level"] == "new" and r["none"] == {"level": "new", "tier": 1, "knownGroups": [], "readsWell": False} and r["junk"]["level"] == "new"
    assert (r["mixed"]["level"], r["mixed"]["tier"]) == ("some", 2) and r["mixed"]["knownGroups"] == []
    assert r["earByEar"]["level"] == "some"          # half right by ear: some words, though it never stayed at tier 2
    assert r["early"]["level"] == "new" and r["early"]["tier"] == 1
    assert r["groups"]["knownGroups"] == ["clothes"], r["groups"]   # weather: only one at tier 2; colours: one was missed
    assert r["listenOnly"]["readsWell"] is False and r["listenOnly"]["level"] == "some"


@test
def langplus_level_sampler_rounds(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {};
      const ctx = makeCtx();
      const g = play(ctx, 'new', () => true);
      out.voice = g.voice;
      out.rounds = g.rounds.map((x) => ({ mode: x.mode, kind: x.kind, key: x.key, group: x.group, n: x.choices ? x.choices.length : x.tiles.length, hasAnswer: x.choices ? x.choices.some((c) => c.id === x.answer) : true, say: x.say, tiles: x.tiles || null, shown: x.shown || null }));
      out.tiers = g.state.answers.map((a) => a.tier); out.why = g.state.why;
      out.boxes = g.rounds.map((x) => St.item('zz', x.key).b);
      out.newToday = (JSON.parse(localStorage.getItem(St.progressKey('zz'))).days || {});
      const hard = play(makeCtx(), 'lots', () => false);
      out.hardFirst = hard.rounds[0].kind; out.hardKeys = hard.rounds.map((x) => x.key);
      const s = Lv.sentenceFor(ctx, 'wears', 'golden', 'w:sunhat');
      out.sentence = s;
      // Hebrew: an action beside a feminine animal takes its feminine form.
      const he = Cx.makeContext({ code: 'zz', content: { ...content, animals: { golden: { t: 'ha-tzfardea', en: 'the frog', g: 'f' } }, words: [{ id: 'hops', group: 'actions', t: 'kofetz', tf: 'kofetzet', en: 'hops', icon: 'animal:golden:1' }] }, plus: null, rand, speech: null });
      out.fem = Lv.sentenceFor(he, 'does', 'golden', 'w:hops').t;
      return out;""", init=NO_SPEECH)
    # No voice for the language: nothing is "heard" anywhere, and tier 1 shows the word instead.
    assert r["voice"] is False and all(not x["kind"].startswith("hear") and x["say"] is None for x in r["rounds"]), r["rounds"]
    assert r["tiers"] == [1, 1, 2, 2, 3, 3, 3] and r["why"] == "stable"
    kinds = [x["kind"] for x in r["rounds"]]
    assert kinds[:4] == ["text", "text", "read", "readSentence"] and set(kinds[4:]) <= {"gap", "build"} and "build" in kinds[4:], kinds
    assert [x["n"] for x in r["rounds"][:2]] == [2, 2] and all(x["n"] == 3 for x in r["rounds"][2:])   # two choices to begin with
    assert all(x["hasAnswer"] for x in r["rounds"]) and len({x["key"] for x in r["rounds"]}) == len(r["rounds"])
    assert r["rounds"][0]["group"] != r["rounds"][1]["group"]             # neighbours come from different groups
    build = next(x for x in r["rounds"] if x["kind"] == "build")
    assert len(build["tiles"]) == 3 and sorted(build["shown"]) == [0, 1, 2] and build["shown"] != [0, 1, 2]
    assert all(b == 2 for b in r["boxes"]), r["boxes"]                    # first-try right answers start in box 2
    assert all(d.get("new", 0) == 0 for d in r["newToday"].values())     # and do not count as today's new words
    assert r["hardFirst"] in ("gap", "build") and len(set(r["hardKeys"])) == len(r["hardKeys"])
    s = r["sentence"]
    assert s["t"] == "La rana lleva un sombrero." and s["gap"] == "La rana lleva ___." and s["chunks"] == ["La rana", "lleva", "un sombrero."] and s["en"] == "The frog is wearing en sunhat."
    assert r["fem"] == "Ha-tzfardea kofetzet."


@test
def langplus_level_group_placement_never_lowers_a_box(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), now = Date.now();
      St.record('zz', 'w:nightcap', { skill: 'l', result: 'right', now });   // box 1 ...
      const p = JSON.parse(localStorage.getItem(St.progressKey('zz'))); p.items['w:nightcap'].b = 4; p.items['w:rain'] = { b: 1, due: 0, lapses: 2 };
      localStorage.setItem(St.progressKey('zz'), JSON.stringify(p)); St._forget();
      const newBefore = Object.values(JSON.parse(localStorage.getItem(St.progressKey('zz'))).days).reduce((n, d) => n + (d.new || 0), 0);
      const a = (key, group, kind, tier, right) => ({ key, group, kind, tier, right });
      const kept = Lv.finishCheck(ctx, 'lots', [a('w:sunhat', 'clothes', 'read', 2, true), a('w:scarf', 'clothes', 'gap', 2, true), a('w:sun', 'weather', 'text', 1, true),
        a('w:moon', 'weather', 'read', 2, true), a('w:red', 'colours', 'read', 2, true), a('w:blue', 'colours', 'read', 2, false)]);
      St._forget();
      const box = (k) => St.item('zz', k).b;
      const newAfter = Object.values(JSON.parse(localStorage.getItem(St.progressKey('zz'))).days).reduce((n, d) => n + (d.new || 0), 0);
      return { kept, clothes: ['sunhat', 'scarf', 'nightcap', 'coat'].map((id) => box('w:' + id)), weather: ['sun', 'moon', 'rain', 'snow'].map((id) => box('w:' + id)),
        colours: ['red', 'blue', 'green'].map((id) => box('w:' + id)), lapses: St.item('zz', 'w:rain').lapses, newBefore, newAfter, s: settings(),
        level: Lv.levelOf('zz'), said: Lv.saidOf('zz'), result: Lv.checkResult('zz') };""")
    assert r["kept"]["knownGroups"] == ["clothes"] and r["kept"]["knownNames"] == ["Clothes"]
    assert r["clothes"] == [2, 2, 4, 2], r["clothes"]         # the rest of a known group is placed; a higher box stays
    assert r["weather"] == [0, 0, 1, 0] and r["colours"] == [0, 0, 0] and r["lapses"] == 2   # finishCheck places groups only
    assert r["newBefore"] == r["newAfter"]
    # Both are kept: what the child said and what the game found.
    assert r["said"] == "lots" and r["level"] == r["kept"]["level"] == "some"
    assert r["s"]["said"] == {"zz": "lots"} and r["s"]["level"] == {"zz": "some"} and r["s"]["placed"]["zz"] is True
    assert r["result"]["listening"] in (True, False) and r["result"]["rounds"] == 6 and r["result"]["said"] == "lots"


@test
def langplus_level_storage_and_hooks(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {};
      out.before = [Lv.hasLevel('zz'), Lv.levelOf('zz'), Lv.planFor('zz').level, Lv.earlyReading('zz', 1), Lv.lendAllowed('zz', 'build', 1)];
      St.setSetting('myOwnSwitch', 7);                                  // a field level.js does not know
      St.record('zz', 'w:sun', { skill: 'l', result: 'right', now: Date.now() });
      Lv.setLevel('zz', 'some', { said: 'some' });
      out.some = [Lv.levelOf('zz'), Lv.saidOf('zz'), settings().newPerDay, Lv.maxNewFor('zz'), Lv.readingAllowed('zz', 1), Lv.readingAllowed('zz', 0)];
      out.hopSome = [1, 2, 3].map((b) => [Lv.earlyReading('zz', b), Lv.lendAllowed('zz', 'gap', b), Lv.lendAllowed('zz', 'build', b), Lv.lendAllowed('zz', 'sayit', b)]);
      Lv.setLevel('zz', 'lots');
      out.lots = [Lv.levelOf('zz'), Lv.saidOf('zz'), settings().newPerDay, St.newLeftToday('zz') > 6];
      Lv.setLevel('zz', 'new'); Lv.setLevel('zz', 'expert');
      out.back = [Lv.levelOf('zz'), settings().newPerDay, settings().myOwnSwitch, St.item('zz', 'w:sun').b];
      Lv.setLevel('yy', 'lots', { raise: false });
      out.two = settings().level;
      St.reset('zz'); out.afterReset = [Lv.hasLevel('zz'), Lv.hasLevel('yy'), Lv.saidOf('zz')];
      // Without store.js the same key is used through the app's own storage wrapper.
      out.raw = settings();
      return out;""")
    assert r["before"] == [False, None, None, False, True]
    assert r["some"] == ["some", "some", 6, 3, True, False]
    assert r["hopSome"] == [[True, True, False, True], [True, True, True, True], [True, True, True, True]]
    assert r["lots"] == ["lots", "some", 9, True]
    assert r["back"] == ["new", 9, 7, 1]            # changing level never lowers the setting, the word's box or other fields
    assert r["two"] == {"zz": "new", "yy": "lots"}
    assert r["afterReset"] == [False, True, None] and r["raw"]["level"] == {"yy": "lots"}


@test
def langplus_level_wording(browser, base):
    r = _run(browser, base, r"""return { es: Lv.wording('es', 'Spanish'), en: Lv.wording('en', 'English'), bzj: Lv.wording('bzj').title };""")
    es, en = r["es"], r["en"]
    assert es["title"] == "How much Spanish do you know?"
    assert es["choices"] == {"new": "I'm just starting", "some": "I know some words", "lots": "I know a lot"}
    assert en["title"] == "How much can you read and spell?"
    assert en["choices"] == {"new": "I'm learning my letters", "some": "I can read some words", "lots": "I can read a lot"}
    assert es["help"] == en["help"] == "Ask a grown-up if you are not sure" and es["notSure"] == "Not sure" and es["change"] == "Change level"
    assert es["game"] == "Let's see which words the animals already know with you" and es["idk"] == "I don't know"
    assert es["result"]["new"] == "Great! We'll start with some new words." and es["result"]["lots"] == "You know lots already! Let's go further."
    assert r["bzj"] == "How much Belize Kriol do you know?"
    # Never called a test to the child, and nothing about being wrong.
    said = json.dumps(es).lower()
    assert not any(w in said for w in ("test", "quiz", "score", "wrong", "fail", "exam")), said


# ---------------------------------------------------------------- the screen ----------------------------------------------------------------

@test
def langplus_level_card_once_per_language(browser, base):
    s = _session(browser, base)
    try:
        p = _open(s)
        code = p.get_attribute("#laRoot", "data-lang")
        name = p.get_attribute("#laRoot", "data-lang-name")
        # Before anything else: the words and the games are not on screen, only the card.
        assert not p.locator("#laRoot").is_visible() and not p.locator("#laPlusRoot").is_visible()
        want = "How much can you read and spell?" if code == "en" else f"How much {name} do you know?"
        assert p.inner_text("#lvTitle") == want and p.evaluate("document.activeElement.id") == "lvTitle"
        labels = [b.inner_text().strip() for b in p.locator("#lvCard .lv-choice").all()]
        assert labels == (["I'm learning my letters", "I can read some words", "I can read a lot"] if code == "en" else ["I'm just starting", "I know some words", "I know a lot"])
        assert [b.get_attribute("data-lv-plant") for b in p.locator("#lvCard .lv-choice .lv-plant").all()] == ["1", "2", "4"]
        assert p.locator("#lvCard .lv-choice svg").count() == 3 and p.locator("#lvCard .lv-choice [aria-hidden=true]").count() == 3
        assert "Ask a grown-up if you are not sure" in p.inner_text("#lvCard") and p.inner_text("#lvNotSure") == "Not sure"
        assert p.locator("#lvKeep").count() == 0
        # A speaker for the question, each choice and the grown-up line; each says its own words in English.
        says = [b.get_attribute("aria-label") for b in p.locator("#lvCard .lv-say").all()]
        assert says == [f"Hear it: {t}" for t in [want] + labels + ["Ask a grown-up if you are not sure"]] and all(b.is_visible() for b in p.locator("#lvCard .lv-say").all())
        # The card asks the network for nothing, whatever is tapped on it.
        p.wait_for_load_state("networkidle")
        asked = []
        p.on("request", lambda q: asked.append(q.url))
        p.locator("#lvCard .lv-item .lv-say").nth(1).click()
        assert p.evaluate("window.__spoken.slice(-1)[0]") == {"text": labels[1], "lang": "en-US"}
        p.keyboard.press("Shift+Tab"); p.keyboard.press("Tab"); p.wait_for_timeout(300)
        assert asked == [], asked
        # Keyboard: the choices are real buttons; Enter chooses.
        assert p.evaluate("Array.from(document.querySelectorAll('#lvCard .lv-choice, #lvNotSure')).every((b) => b.tagName === 'BUTTON' && b.tabIndex === 0)")
        p.focus("#lvCard [data-lv-level=some]"); p.keyboard.press("Enter")
        p.wait_for_function(f"() => {STATE}.mode === 'check' && !!{STATE}.round", timeout=20000)
        assert p.evaluate(SETTINGS)["said"] == {code: "some"} and p.evaluate(SETTINGS)["level"] == {code: "some"}
        assert all(u.startswith(base) for u in asked), [u for u in asked if not u.startswith(base)]
        assert p.inner_text("#lvCheckTitle") == "Let's see which words the animals already know with you"
        assert p.evaluate(STATE)["tier"] == 2 and p.locator("#lvIdk").is_visible() and p.inner_text("#lvIdk") == "I don't know"
        # Leaving the game loses nothing and the card does not come back.
        assert p.get_attribute("#lvStop", "aria-label") == "Stop the game"
        p.click("#lvStop")
        assert p.locator("#laRoot").is_visible() and p.locator("#lvCard").count() == 0
        assert p.evaluate("document.activeElement.id") == "laLevelChange" and "Change level" in p.inner_text("#laLevelChange")
        assert p.get_attribute("#laLevelChange", "data-lv-level") == "some"
        p.reload(); p.wait_for_selector("#openLanguage")
        p.click("#openLanguage"); p.wait_for_selector("#laLevelChange", timeout=20000)
        assert p.locator("#lvCard").count() == 0 and p.locator("#laRoot").is_visible()
        # Another language has no level yet: its own card, once.
        other = next(c for c in p.evaluate("window.__wfLanguage().languages") if c not in (code, "en"))
        p.click(f"#laRoot [data-la-lang={other}]", force=True) if p.locator(f"#laRoot [data-la-lang={other}]").is_visible() else None
        p.wait_for_selector(f"#lvCard[data-lv-code={other}]", timeout=20000)
        assert p.inner_text("#lvTitle") == f"How much {p.get_attribute('#laRoot', 'data-lang-name')} do you know?"
        p.click("#lvNotSure")
        p.wait_for_function(f"() => {STATE}.mode === 'check' || {STATE}.mode === 'result'", timeout=20000)
        st = p.evaluate(SETTINGS)
        assert st["said"] == {code: "some", other: "new"} and st["level"][other] == "new"
        s.assert_no_console_errors()
    finally:
        s.close()


@test
def langplus_level_game_all_right_ends_at_lots(browser, base):
    s = _session(browser, base)
    try:
        p = _open(s)
        code = p.get_attribute("#laRoot", "data-lang")
        _choose(p, "new")
        first = p.evaluate(STATE)
        assert first["tier"] == 1 and first["round"]["kind"] in ("hear", "text") and len(first["round"]["choices"]) == 2
        assert p.get_attribute("#lvStage", "data-lv-kind") == first["round"]["kind"]
        # Picture choices are named for a screen reader, and nothing on the card is a number or a mark.
        assert all((b.get_attribute("aria-label") or "").strip() for b in p.locator("#lvStage .lp-choice").all())
        asked = _play(p, True)
        assert 6 <= len(asked) <= 14 and len({r["key"] for r, _ in asked}) == len(asked)
        assert p.inner_text("#lvResultLine") == "You know lots already! Let's go further."
        assert p.get_attribute("#lvResult .lv-plant", "data-lv-plant") == "4"
        assert not any(ch.isdigit() for ch in p.inner_text("#lvResult")) and "%" not in p.inner_text("#lvResult")
        st = p.evaluate(SETTINGS)
        assert st["said"] == {code: "new"} and st["level"] == {code: "lots"}       # the measured level replaces the chosen one
        chk = st["levelCheck"][code]
        assert chk["said"] == "new" and chk["level"] == "lots" and chk["tier"] == 3 and chk["rounds"] == len(asked) and chk["readsWell"] is True
        assert st["newPerDay"] == 9 and st["placed"][code] is True
        prog = p.evaluate(f"JSON.parse(localStorage.getItem('wf-lang-progress:v1:{code}'))")
        assert all(prog["items"][r["key"]]["b"] == 2 for r, _ in asked)
        assert all(d.get("new", 0) == 0 for d in prog.get("days", {}).values())
        p.click("#lvGo")
        assert p.locator("#laRoot").is_visible() and p.get_attribute("#laLevelChange", "data-lv-level") == "lots"
        s.assert_no_console_errors()
    finally:
        s.close()


@test
def langplus_level_i_dont_know_is_kind_and_ends_early(browser, base):
    s = _session(browser, base)
    try:
        p = _open(s)
        code = p.get_attribute("#laRoot", "data-lang")
        _choose(p, "new")
        asked = _play(p, False)
        assert len(asked) == 4 and all(r["kind"] in ("hear", "text") for r, _ in asked)       # the four easiest, then it stops
        # After "I don't know": only the right picture is shown. No words about it, and the button steps aside.
        assert all(shown == {"glow": 1, "built": 0, "live": "", "idk": True} for _, shown in asked), asked
        assert p.inner_text("#lvResultLine") == "Great! We'll start with some new words." and p.get_attribute("#lvResult .lv-plant", "data-lv-plant") == "1"
        st = p.evaluate(SETTINGS)
        assert st["level"] == {code: "new"} and st["levelCheck"][code]["knownGroups"] == [] and st["levelCheck"][code]["rounds"] == 4
        assert st.get("newPerDay", 6) == 6
        prog = p.evaluate(f"JSON.parse(localStorage.getItem('wf-lang-progress:v1:{code}') || '{{}}')")
        assert not any(it.get("b", 0) > 0 for it in prog.get("items", {}).values())            # nothing was placed or marked
        s.assert_no_console_errors()
    finally:
        s.close()


@test
def langplus_level_no_voice_uses_pictures_and_text(browser, base):
    s = _session(browser, base, voices=None)
    try:
        p = _open(s)
        code = p.get_attribute("#laRoot", "data-lang")
        name = p.get_attribute("#laRoot", "data-lang-name")
        assert all(not b.is_visible() for b in p.locator("#lvCard .lv-say").all())     # no English voice: no speaker buttons
        _choose(p, "some")
        asked = _play(p, lambda i: i % 2 == 0)
        assert all(not r["kind"].startswith("hear") for r, _ in asked) and p.locator("#lvHear").count() == 0
        st = p.evaluate(SETTINGS)
        assert st["levelCheck"][code]["listening"] is False
        row = p.evaluate("""async (code) => { const Lv = await import(new URL('js/langplus/level.js', document.baseURI).href);
          const el = Lv.levelRow(code); return { text: el.innerText || el.textContent, again: !!el.querySelector('[data-lv-grown-again]'), said: el.querySelector('[data-lv-grown-said]').dataset.lvGrownSaid }; }""", code)
        assert f"Listening could not be checked: this device has no {name} voice." in row["text"]
        assert "Your child chose: “I know some words”." in row["text"] and "rough guide from a few questions" in row["text"] and row["again"] and row["said"] == "some"
        s.assert_no_console_errors()
    finally:
        s.close()


@test
def langplus_level_change_level_keeps_progress(browser, base):
    progress = {"v": 1, "lang": "es", "items": {"w:sun": {"b": 4, "due": 0, "n": 9, "ok": 8}, "w:scarf": {"b": 3, "due": 0}, "w:moon": {"b": 1, "due": 0, "lapses": 2}}, "days": {"2026-12-01": {"n": 5, "ok": 4, "new": 3}}}
    s = _session(browser, base, storage={"wf-lang": "es", "wf-lang-settings:v1": {"lang": "es", "level": {"es": "new"}, "said": {"es": "new"}, "newPerDay": 3},
                                         "wf-lang-progress:v1:es": progress})
    try:
        p = _open(s, card=False)
        p.wait_for_selector("#laLevelChange", timeout=20000)
        assert p.locator("#lvCard").count() == 0 and p.get_attribute("#laLevelChange", "data-lv-level") == "new"
        assert "Now: I'm just starting (a seed)" in p.locator("#laLevelChange").text_content()
        p.click("#laLevelChange")
        p.wait_for_selector("#lvCard")
        assert [b.get_attribute("aria-pressed") for b in p.locator("#lvCard .lv-choice").all()] == ["true", "false", "false"]
        # "Keep it as it is" changes nothing.
        p.click("#lvKeep")
        assert p.locator("#lvCard").count() == 0 and p.evaluate(SETTINGS)["level"] == {"es": "new"}
        p.click("#laLevelChange"); p.wait_for_selector("#lvCard")
        _choose(p, "lots")
        assert p.evaluate(STATE)["tier"] == 3 and p.evaluate(STATE)["round"]["kind"] in ("gap", "build")
        asked = _play(p, False)
        assert len(asked) == 6
        st = p.evaluate(SETTINGS)
        assert st["said"] == {"es": "lots"} and st["level"] == {"es": "new"} and st["newPerDay"] == 3
        after = p.evaluate("JSON.parse(localStorage.getItem('wf-lang-progress:v1:es'))")
        assert after["items"] == progress["items"] and after["days"] == progress["days"]      # nothing erased, no box lowered
        s.assert_no_console_errors()
    finally:
        s.close()
