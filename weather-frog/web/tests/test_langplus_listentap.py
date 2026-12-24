"""Language Animals "plus", game 2: Listen and Tap (js/langplus/listentap.js).
The module is imported inside the app's own page and driven there with a small made-up language, as in
test_langplus_store.py. The page has no voice for the made-up language, so a copy of the context that says it has
one (`voiced`) is used wherever the listening modes are checked; nothing is ever really spoken.
Run through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_listentap"""
import json

from harness import test, Session, ROOT

# Shared by every check: the modules, a local-time maker, a clean slate, and a small made-up language.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Rn = await import(u('js/langplus/runner.js'));
  const Lt = await import(u('js/langplus/listentap.js'));
  const at = (y, m, d, h = 10, mi = 0) => new Date(y, m - 1, d, h, mi, 0, 0).getTime();
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const raw = (code) => JSON.parse(localStorage.getItem(St.progressKey(code)));
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const W = (id, group, t, icon) => ({ id, group, t, en: 'en ' + id, say: 'say ' + id, icon });
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { frog: { t: 'la rana', en: 'the frog', say: 'la RA-na' } },
    groups: [{ id: 'g1', t: 'Uno', en: 'One' }, { id: 'g2', t: 'Dos', en: 'Two' }, { id: 'g3', t: 'Tres', en: 'Three' }],
    words: [W('a1', 'g1', 'el gato', 'dots:1'), W('a2', 'g1', 'el pato', 'dots:2'), W('a3', 'g1', 'la mesa', 'dots:3'), W('a4', 'g1', 'un abrigo', null),
            W('b1', 'g2', 'la luna', 'wx:moon'), W('b2', 'g2', 'el sol', 'wx:sun'), W('b3', 'g2', 'El Gato', 'dots:4'), W('b4', 'g2', 'la nube', 'dots:1'),
            W('c1', 'g3', 'un gorro de sol', 'dots:5'), W('c2', 'g3', 'rojo', 'swatch:#ff0000'), W('c3', 'g3', 'azul', 'swatch:#0000ff'), W('c4', 'g3', 'la rama', 'dots:6')],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } },
    phrases: [{ id: 'wears', t: '{animal} lleva {clothes}.', en: '{animal} is wearing {clothes}.' }, { id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  let seed = 7; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const makeCtx = (extra = {}) => Cx.makeContext({ code: 'zz', content, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null, ...extra });
  // The same context, but one that says the device has a voice; what it is asked to say is kept in `said`.
  const said = [];
  const voiced = (c) => Object.create(c, { hasVoice: { get: () => true }, say: { value: (t) => { said.push(t); return Promise.resolve(true); } } });
  const flat = (m) => m && [m.prompt, m.answers, m.count];
  // Puts words straight into a box (ready to practise), as the store tests do.
  const setBoxes = (boxes) => { const p = raw('zz') || { v: 1, lang: 'zz', items: {}, days: {} };
    for (const k of Object.keys(boxes)) p.items[k] = { b: boxes[k], due: 0 };
    localStorage.setItem(St.progressKey('zz'), JSON.stringify(p)); St._forget(); };
"""


def _run(browser, base, body, arg=None):
    """Opens the app (sample weather) and runs `body` (JavaScript that ends with `return …`) after the prelude."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")  # the hub loads no game files here; the module is imported by hand
    try:
        p = s.open()
        return p.evaluate("async (arg) => {" + PRELUDE + body + "}", arg)
    finally:
        s.close()


@test
def langplus_listentap_mode_by_box(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), v = voiced(ctx), out = {}, boxes = [0, 1, 2, 3, 4, 5];
      out.table = boxes.map((b) => flat(Lt.modeFor(b)));
      out.noIcon = boxes.map((b) => flat(Lt.modeFor(b, { hasIcon: false })));
      out.noVoice = boxes.map((b) => flat(Lt.modeFor(b, { hasVoice: false })));
      out.neither = boxes.map((b) => Lt.modeFor(b, { hasIcon: false, hasVoice: false }));
      out.odd = [flat(Lt.modeFor(-3)), flat(Lt.modeFor(99)), flat(Lt.modeFor('x'))];
      out.rounds = boxes.map((b) => { setBoxes({ 'w:a1': b }); const r = Lt.roundFor(v, 'w:a1');
        return r && [r.prompt, r.answers, r.choices.length, r.skill, r.choices.includes('w:a1'), new Set(r.choices).size, flat(r.plan)]; });
      out.unknown = [Lt.planFor(v, 'w:zzz'), Lt.roundFor(v, 'w:zzz')];
      // "Where is {word}?" from the plus file is spoken before the word when a writer has filled it in.
      const host = document.createElement('div'); document.body.appendChild(host);
      const mountOne = (c, key) => { said.length = 0; const stop = Rn.runRounds(host, c, [Lt.roundFor(c, key)], {});
        const got = { said: said.slice(), focus: document.activeElement && document.activeElement.dataset.lpPick != null, prompt: host.querySelector('.lp-prompt').dataset.lpPrompt, tiles: host.querySelectorAll('.lp-choice').length, speakers: host.querySelectorAll('.lp-soundtile .lp-speak').length };
        stop(); return got; };
      setBoxes({ 'w:a1': 1 });
      const withLead = voiced(makeCtx({ plus: { version: 1, code: 'zz', prompts: { whereIs: { t: '¿Dónde está {word}?', en: 'Where is {word}?' } } } }));
      const blankLead = voiced(makeCtx({ plus: { version: 1, code: 'zz', prompts: { whereIs: { t: '', en: 'Where is {word}?' } } } }));
      out.lead = mountOne(withLead, 'w:a1'); out.blank = mountOne(blankLead, 'w:a1'); out.bare = mountOne(v, 'w:a1');
      setBoxes({ 'w:a1': 3 }); out.flipped = mountOne(withLead, 'w:a1');
      host.remove(); wipe('zz'); return out;""")
    assert r["table"] == [["hear", "picture", 2], ["hear", "picture", 2], ["hear", "picture", 3], ["picture", "sound", 3], ["hear", "text", 4], ["hear", "text", 4]], r["table"]
    assert r["noIcon"] == [None, None, ["hear", "text", 3], ["hear", "text", 3], ["hear", "text", 4], ["hear", "text", 4]], \
        f"a word with no picture is asked with written words only, and only from box 2: {r['noIcon']}"
    assert r["noVoice"] == [["picture", "text", 2], ["picture", "text", 2], ["picture", "text", 3], ["picture", "text", 3], ["picture", "text", 4], ["picture", "text", 4]], \
        f"no voice: picture to written words only: {r['noVoice']}"
    assert r["neither"] == [None] * 6, r["neither"]
    assert r["odd"] == [["hear", "picture", 2], ["hear", "text", 4], ["hear", "picture", 2]], r["odd"]
    assert r["rounds"] == [
        ["hear", "picture", 2, "l", True, 2, ["hear", "picture", 2]],
        ["hear", "picture", 2, "l", True, 2, ["hear", "picture", 2]],
        ["hear", "picture", 3, "l", True, 3, ["hear", "picture", 3]],
        ["picture", "sound", 3, "l", True, 3, ["picture", "sound", 3]],
        ["hear", "text", 4, "r", True, 4, ["hear", "text", 4]],
        ["hear", "text", 4, "r", True, 4, ["hear", "text", 4]]], f"the round for each box: {r['rounds']}"
    assert r["unknown"] == [None, None], r["unknown"]
    assert r["lead"]["said"] == ["¿Dónde está el gato?"] and r["lead"]["prompt"] == "hear" and r["lead"]["tiles"] == 2, r["lead"]
    assert r["blank"]["said"] == ["w:a1"], f"an empty 'whereIs' line is not used: just the word is said: {r['blank']}"
    assert r["bare"]["said"] == ["w:a1"] and r["bare"]["focus"] is True, f"no plus file: just the word; the round starts on a choice: {r['bare']}"
    assert r["flipped"]["said"] == [] and r["flipped"]["prompt"] == "picture" and r["flipped"]["tiles"] == 3 and r["flipped"]["speakers"] == 3, \
        f"box 3: a picture and three speaker tiles, nothing said until one is tapped: {r['flipped']}"


@test
def langplus_listentap_words_without_pictures(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), v = voiced(ctx), out = {}, t = at(2026, 12, 24, 10);
      const group = (c, id) => Lt.groupsOf(c).find((x) => x.id === id);
      out.ids = Lt.groupsOf(v).map((g) => g.id); out.playable = Lt.groupsOf(v).filter(Lt.playable).map((g) => g.id);
      out.plan0 = [Lt.planFor(v, 'w:a4'), Lt.roundFor(v, 'w:a4')];
      out.askable0 = group(v, 'g1').askable; out.keys0 = group(v, 'g1').keys.length;
      out.first = Lt.sessionKeys(v, 'g1', t);                                                   // nothing met yet: two new words, no more
      for (const k of ['w:a1', 'w:a2', 'w:a3']) St.record('zz', k, { result: 'seen', now: t });
      out.second = Lt.sessionKeys(v, 'g1', t + 1);                                              // the word with no picture is still left out
      out.rounds2 = Lt.buildRounds(v, 'g1', t + 1).map((x) => [x.key, x.prompt, x.answers]);
      // No voice (Belize Kriol, or a device without one): picture -> written words, the sound guide under each word.
      const host = document.createElement('div'); document.body.appendChild(host);
      const one = Lt.roundFor(ctx, 'w:a1'); const stop = Rn.runRounds(host, ctx, [one], {});
      out.quiet = [one.prompt, one.answers, one.skill, host.querySelectorAll('.lp-choice').length, host.querySelectorAll('.lp-choice .la-sayguide').length,
                   !!host.querySelector('[data-lp-prompt="picture"]'), host.querySelectorAll('.lp-speak').length];
      stop(); host.remove();
      out.quietA4 = [Lt.planFor(ctx, 'w:a4'), Lt.roundFor(ctx, 'w:a4')];
      St.place('zz', 'w:a4', 2, t);                                                             // now a sprout: it may be read
      out.plan2 = flat(Lt.planFor(v, 'w:a4')); out.third = Lt.sessionKeys(v, 'g1', t + 1);
      const r = Lt.roundFor(v, 'w:a4'); out.round2 = [r.prompt, r.answers, r.skill, r.choices.length];
      out.quietA4b = Lt.roundFor(ctx, 'w:a4');
      // Every word in every box: a picture is only ever shown for a word that has one.
      const bad = [], shapes = new Set(), quietShapes = new Set();
      for (const b of [0, 1, 2, 3, 4, 5]) {
        const all = {}; for (const k of v.keys('w')) all[k] = b; setBoxes(all);
        for (const k of v.keys('w')) {
          const has = !!v.get(k).icon, x = Lt.roundFor(v, k), q = Lt.roundFor(ctx, k);
          if (x) { shapes.add(x.prompt + '>' + x.answers);
            const pics = (x.answers === 'picture' ? x.choices : []).concat(x.prompt === 'picture' ? [k] : []);
            if (pics.some((p) => !v.get(p).icon)) bad.push([b, k, 'a picture for a word without one']);
            if (!has && x.answers !== 'text') bad.push([b, k, 'not a text round']);
            if (!has && b < 2) bad.push([b, k, 'reading before box 2']);
          } else if (has || b >= 2) bad.push([b, k, 'no round']);
          if (q) { quietShapes.add(q.prompt + '>' + q.answers); if (!has) bad.push([b, k, 'no voice, no picture']); } else if (has) bad.push([b, k, 'no quiet round']);
        }
      }
      out.bad = bad; out.shapes = Array.from(shapes).sort(); out.quietShapes = Array.from(quietShapes);
      wipe('zz'); return out;""")
    assert r["ids"] == ["g1", "g2", "g3", "animals"] and r["playable"] == ["g1", "g2", "g3"], f"one animal alone cannot be a game: {r['ids']}, {r['playable']}"
    assert r["plan0"] == [None, None], r["plan0"]
    assert r["askable0"] == ["w:a1", "w:a2", "w:a3"] and r["keys0"] == 4, (r["askable0"], r["keys0"])
    assert r["first"] == ["w:a1", "w:a2"], f"at most two new words in a sitting: {r['first']}"
    assert r["second"] == ["w:a1", "w:a2", "w:a3"], r["second"]
    assert r["rounds2"] == [["w:a1", "hear", "picture"], ["w:a2", "hear", "picture"], ["w:a3", "hear", "picture"]], r["rounds2"]
    assert r["quiet"] == ["picture", "text", "r", 2, 2, True, 0], f"no voice: picture, written words, sound guides, no speaker: {r['quiet']}"
    assert r["quietA4"] == [None, None] and r["quietA4b"] is None, (r["quietA4"], r["quietA4b"])
    assert r["plan2"] == ["hear", "text", 3] and r["round2"] == ["hear", "text", "r", 3], (r["plan2"], r["round2"])
    assert r["third"] == ["w:a1", "w:a2", "w:a3", "w:a4"], r["third"]
    assert r["bad"] == [], f"picture rules broken: {r['bad'][:5]}"
    assert r["shapes"] == ["hear>picture", "hear>text", "picture>sound"] and r["quietShapes"] == ["picture>text"], (r["shapes"], r["quietShapes"])


@test
def langplus_listentap_group_chooser_counts(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), v = voiced(ctx), out = {}, Game = Lt.default;
      setBoxes({ 'w:a1': 1, 'w:a2': 2, 'w:b1': 3, 'w:b2': 5, 'w:c1': 4 });
      const host = document.createElement('div'); document.body.appendChild(host);
      const read = () => Array.from(host.querySelectorAll('[data-lt-group]')).map((b) => {
        const id = b.dataset.ltGroup, keys = id === 'animals' ? v.keys('a') : v.keys('w', id), shown = [0, 0, 0, 0, 0];
        b.querySelectorAll('.lt-count').forEach((c) => { shown[Number(c.dataset.ltLevel)] = Number(c.lastElementChild.textContent); });
        return [id, b.dataset.ltLevels, St.summary('zz', keys).levels.join(), shown.join(), Array.from(b.querySelectorAll('.lp-plant')).map((x) => x.getAttribute('aria-label')).join(),
                b.querySelector('.lp-tiletitle').textContent, b.querySelector('.lp-tiletitle .lp-t') ? b.querySelector('.lp-tiletitle .lp-t').lang : null]; });
      out.feature = [Game.id, Game.title, Game.order, typeof Game.icon, typeof Game.mount, typeof Game.makeRound, Game.available(v), Game.available(ctx)];
      let un = Game.mount(host, v);
      out.view = host.querySelector('.lp-listentap').dataset.ltView; out.tiles = read();
      out.extras = [host.querySelectorAll('.lp-tiles .lp-speak').length, !!host.querySelector('.la-en'), host.querySelector('h2').textContent];
      St.record('zz', 'w:a3', { skill: 'l', result: 'right' });                       // a word grows: the tile follows the store
      un(); out.gone = host.children.length; un = Game.mount(host, v); out.after = read()[0];
      un(); St.setSetting('peek', 'always'); un = Game.mount(host, ctx);             // a grown-up chose "always show English"; no voice here
      out.always = [host.querySelectorAll('.la-en').length, host.querySelectorAll('.lp-tiles .lp-speak').length];
      un(); wipe('zz');
      // Nothing met and no new words left today: a kind card, and the way back.
      St.setSetting('newPerDay', 0); un = Game.mount(host, v);
      host.querySelector('[data-lt-group="g1"]').click();
      out.resting = [host.querySelector('.lp-listentap').dataset.ltView, !!host.querySelector('[data-lp-run]'), document.activeElement && document.activeElement.dataset.ltOther];
      host.querySelector('[data-lt-other]').click();
      out.back = [host.querySelector('.lp-listentap').dataset.ltView, document.activeElement && document.activeElement.dataset.ltGroup, raw('zz')];
      un(); host.remove(); wipe('zz'); return out;""")
    assert r["feature"] == ["listentap", "Listen and tap", 2, "string", "function", "function", True, True], r["feature"]
    assert r["view"] == "groups"
    assert [t[0] for t in r["tiles"]] == ["g1", "g2", "g3"], f"groups in file order; one animal alone gets no tile: {r['tiles']}"
    for t in r["tiles"]:
        assert t[1] == t[2] == t[3], f"the plants on a group tile must equal the store's summary: {t}"
    assert [t[1] for t in r["tiles"]] == ["2,1,1,0,0", "2,0,0,1,1", "3,0,0,0,1"], r["tiles"]
    assert [t[4] for t in r["tiles"]] == ["new,seed,sprout", "new,bud,flower", "new,flower"], f"levels are named and drawn as shapes: {r['tiles']}"
    assert [t[5:] for t in r["tiles"]] == [["Uno", "zz"], ["Dos", "zz"], ["Tres", "zz"]], f"group names are in the language and marked as such: {r['tiles']}"
    assert r["extras"] == [3, False, "Listen and tap"], f"a speaker under each group, no English unless asked for: {r['extras']}"
    assert r["gone"] == 0 and r["after"][1] == "1,2,1,0,0" and r["after"][1] == r["after"][2] == r["after"][3], r["after"]
    assert r["always"] == [3, 0], f"English names when a grown-up chose 'always'; no speaker without a voice: {r['always']}"
    assert r["resting"] == ["resting", False, "1"], r["resting"]
    assert r["back"] == ["groups", "g1", None], f"back at the groups, on the same tile, nothing saved: {r['back']}"


@test
def langplus_listentap_keyboard_completes_a_round(browser, base):
    """Group chooser to end card with the keyboard only: arrows between tiles, Enter to choose, Enter on Next, Tab to Done."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")
    state = """(() => { const L = window.__lt, a = document.activeElement || document.body, root = L.host.querySelector('.lp-listentap'), round = L.host.querySelector('.lp-choiceround');
      return { view: root ? root.dataset.ltView : null, key: round ? round.dataset.lpKey : null, pick: a.dataset.lpPick || null, group: a.dataset.ltGroup || null,
               next: a.dataset.lpNext || null, end: a.dataset.lpEnd || null, title: a.classList.contains('lp-endtitle'), dots: L.host.querySelectorAll('.lp-dots li').length }; })()"""
    try:
        p = s.open()
        first = p.evaluate("async () => {" + PRELUDE + """
          wipe('zz'); Rn._resetVisit();
          const host = document.createElement('div'); document.body.appendChild(host);
          window.__lt = { St, host, wipe, un: Lt.default.mount(host, voiced(makeCtx())) };
          host.querySelector('[data-lt-group="g1"]').focus();
          return document.activeElement.dataset.ltGroup; }""")
        assert first == "g1", first
        p.keyboard.press("ArrowRight")
        assert p.evaluate(state)["group"] == "g2", "the right arrow moves to the next group"
        p.keyboard.press("ArrowLeft")
        assert p.evaluate(state)["group"] == "g1", "the left arrow moves back"
        p.keyboard.press("Enter")
        for n, key in enumerate(["w:a1", "w:a2"]):
            st = p.evaluate(state)
            assert st["view"] == "rounds" and st["key"] == key and st["dots"] == 2, st
            assert st["pick"] is not None, f"each round starts on one of its choices: {st}"
            if st["pick"] != key:
                p.keyboard.press("ArrowRight")           # two choices: the other one
            assert p.evaluate(state)["pick"] == key, "the arrow keys move between the choices"
            p.keyboard.press("Enter")
            st = p.evaluate(state)
            assert st["next"] == "round", f"after a right answer the Next button has the focus: {st}"
            saved = p.evaluate(f"(() => {{ const it = window.__lt.St.item('zz', {json.dumps(key)}); return [it.b, it.n, it.ok, it.sk.l, it.lapses]; }})()")
            assert saved == [1, 1, 1, [1, 1], 0], f"{key} is saved once, as a first-try right answer in listening: {saved}"
            p.keyboard.press("Enter")
        st = p.evaluate(state)
        assert st["title"] is True, f"the end card takes the focus: {st}"
        assert "2 plants" in p.evaluate("window.__lt.host.querySelector('.lp-endtitle').textContent")
        p.keyboard.press("Tab")
        assert p.evaluate(state)["end"] == "again"
        p.keyboard.press("Tab")
        assert p.evaluate(state)["end"] == "done"
        p.keyboard.press("Enter")
        st = p.evaluate(state)
        assert st["view"] == "groups" and st["group"] == "g1", f"Done goes back to the groups, on the group just played: {st}"
        assert p.evaluate("window.__lt.host.querySelector('[data-lt-group=\"g1\"]').dataset.ltLevels") == "2,2,0,0,0", "two seeds planted"
        assert p.evaluate("(() => { window.__lt.un(); const n = window.__lt.host.children.length; window.__lt.host.remove(); window.__lt.wipe('zz'); return n; })()") == 0
        s.assert_no_console_errors(allow=("Failed to load resource",))
    finally:
        s.close()


@test
def langplus_listentap_opens_from_the_hub(browser, base):
    """The real Spanish file through the real hub: the tile, the groups that can be played, a first sitting, and the way back."""
    es = json.loads((ROOT / "data" / "lang" / "es.json").read_text(encoding="utf-8"))
    with_picture = [g["id"] for g in es["groups"] if any(w.get("group") == g["id"] and w.get("icon") for w in es["words"])]
    # Level 2 (js/langplus/level2.js): the words of the first unit on the path are open from the start, so their
    # groups follow the level 1 groups when one of their words has a picture and there is another word to choose from.
    l2 = json.loads((ROOT / "data" / "lang" / "es.level2.json").read_text(encoding="utf-8"))
    l1_ids = {w["id"] for w in es["words"]}
    first = l2["units"][0] if l2.get("units") else {}
    open_ids = set(first.get("words", [])) | set(first.get("more", []))
    open_words = [w for w in l2["words"] if w.get("id") in open_ids and w["id"] not in l1_ids and w.get("t") and not w.get("skip")]
    for g in l2.get("groups", []):
        mine = [w for w in open_words if w.get("group") == g["id"]]
        if g["id"] not in with_picture and len(mine) > 1 and any(w.get("icon") for w in mine):
            with_picture.append(g["id"])
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script('window.__wfLangPlusOnly = ["listentap"];')
    try:
        p = s.open()
        p.click("#openLanguage")
        p.wait_for_function("document.getElementById('laRoot').dataset.ready === '1' && window.__wfLangPlus && window.__wfLangPlus().ready", timeout=30000)
        st = p.evaluate("window.__wfLangPlus()")
        assert st["code"] == "es" and st["features"] == ["listentap"], st
        p.click('#laPlusRoot [data-lp-feature="listentap"]')
        groups = p.evaluate("Array.from(document.querySelectorAll('#laPlusRoot [data-lt-group]')).map((b) => b.dataset.ltGroup)")
        # Nothing is met yet, so a group whose words have no pictures has nothing to ask (reading comes later).
        assert groups == with_picture + ["animals"], f"groups shown: {groups}"
        assert p.evaluate("document.getElementById('laRoot').hidden") is True
        p.click(f'#laPlusRoot [data-lt-group="{with_picture[0]}"]')
        got = p.evaluate("({ view: document.querySelector('#laPlusRoot .lp-listentap').dataset.ltView, dots: document.querySelectorAll('#laPlusRoot .lp-dots li').length,"
                         " round: !!document.querySelector('#laPlusRoot .lp-choiceround'), tiles: document.querySelectorAll('#laPlusRoot .lp-choice').length })")
        assert got == {"view": "rounds", "dots": 2, "round": True, "tiles": 2}, f"a first sitting: two new words, two choices each: {got}"
        p.click("#laPlusRoot .lp-run .lp-close")
        assert p.evaluate("document.querySelector('#laPlusRoot .lp-listentap').dataset.ltView") == "groups", "closing a sitting goes back to the groups"
        p.click("#laPlusRoot .lp-listentap .lp-close")
        closed = p.evaluate("({ root: document.getElementById('laRoot').hidden, open: window.__wfLangPlus().open, left: !!document.querySelector('#laPlusRoot .lp-listentap') })")
        assert closed == {"root": False, "open": None, "left": False}, closed
        assert p.evaluate("Object.keys(localStorage).filter((k) => k.startsWith('wf-lang-progress')).length") == 0, "looking without answering saves nothing"
        s.assert_no_console_errors(allow=("Failed to load resource",))  # a language may have no plus file yet
    finally:
        s.close()
