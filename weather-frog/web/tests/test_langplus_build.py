"""Language Animals "plus", game 5: Build a Sentence (js/langplus/build.js).
The module is imported inside the app's own page and driven there with a small made-up language whose animals are
real ones (so "who hops, who walks" comes from the app's own animal list) and with the time passed in where the
store takes it. Run through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_build"""
from harness import test, Session

# Shared by every check: the modules, a local-time maker, a clean slate, and a small made-up language.
# golden walks, glass-manduriacu hops, panda-red walks (js/data/animals.js); koala-nsw and panda-giant are not in this language.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Rn = await import(u('js/langplus/runner.js'));
  const B = await import(u('js/langplus/build.js'));
  const at = (y, m, d, h = 10, mi = 0) => new Date(y, m - 1, d, h, mi, 0, 0).getTime();
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const raw = (code) => JSON.parse(localStorage.getItem(St.progressKey(code)));
  const setBox = (code, key, b) => { const p = raw(code) || { v: 1, lang: code, items: {}, days: {} }; p.items[key] = { ...(p.items[key] || {}), b, due: 0 }; localStorage.setItem(St.progressKey(code), JSON.stringify(p)); St._forget(); };
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const W = (id, group, t, en, icon) => ({ id, group, t, en, say: 'say ' + id, icon });
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { golden: { t: 'la rana dorada', en: 'the golden frog', say: 'la RA-na do-RA-da' },
               'glass-manduriacu': { t: 'la rana de cristal', en: 'the glass frog', say: 'la RA-na de cris-TAL' },
               'panda-red': { t: 'el panda rojo', en: 'the red panda', say: 'el PAN-da RO-ho' } },
    groups: [{ id: 'clothes', t: 'La ropa', en: 'Clothes' }, { id: 'actions', t: 'Las acciones', en: 'Actions' }, { id: 'colours', t: 'Los colores', en: 'Colours' }],
    words: [W('sunhat', 'clothes', 'un sombrero', 'a sun hat', 'animal:golden:6'), W('leafumbrella', 'clothes', 'un paraguas de hoja', 'a leaf umbrella', 'animal:glass-manduriacu:7'),
            W('scarf', 'clothes', 'una bufanda', 'a scarf', 'animal:panda-red:8'), W('winterhat', 'clothes', 'un gorro', 'a woolly hat', 'animal:panda-giant:8'),
            W('coat', 'clothes', 'un abrigo', 'a coat', null),
            W('walks', 'actions', 'camina', 'walks', 'animal:panda-giant:1'), W('hops', 'actions', 'salta', 'hops', 'animal:glass-manduriacu:1'),
            W('eats', 'actions', 'come', 'eats', 'animal:panda-red:3'), W('sleeps', 'actions', 'duerme', 'sleeps', 'animal:koala-nsw:5'),
            W('red', 'colours', 'rojo', 'red', 'swatch:#ff0000')],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } },
    phrases: [{ id: 'wears', t: '{animal} lleva {clothes}.', en: '{animal} is wearing {clothes}.' }, { id: 'does', t: '{animal} {action}.', en: '{animal} {action}.' },
              { id: 'here', t: '{animal} está aquí.', en: '{animal} is here.' }, { id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  let seed = 7; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const makeCtx = (extra = {}) => Cx.makeContext({ code: 'zz', content, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['golden'], speech: null, ...extra });
  const texts = (list) => list.map((x) => x.t);
  const show = (p) => p && [p.phrase, p.key, p.animal, p.word, p.picture, p.filled.t, texts(p.target), p.target.map((x) => x.key), p.extras,
    texts(p.tray).sort().join('|') === texts(p.target).sort().join('|'), texts(p.tray).join('|') !== texts(p.target).join('|')];
"""


def _run(browser, base, body, arg=None):
    """Opens the app (sample weather) and runs `body` (JavaScript that ends with `return …`) after the prelude."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")  # the hub asks for no game files here
    try:
        p = s.open()
        return p.evaluate("async (arg) => {" + PRELUDE + body + "}", arg)
    finally:
        s.close()


@test
def langplus_build_sentence_and_tiles_for_each_phrase(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {};
      out.moves = ['golden', 'glass-manduriacu', 'panda-red'].map((id) => ctx.moveOf(id));
      const wears = B.plan(ctx, 'w:sunhat'); out.wears = show(wears); out.wearsEn = wears.filled.en;
      out.hops = show(B.plan(ctx, 'w:hops'));        // an animal that really hops, in its own moving picture
      out.walks = show(B.plan(ctx, 'w:walks'));      // two animals walk: today's is chosen
      out.eats = show(B.plan(ctx, 'w:eats'));        // nobody "moves" by eating: the animal in the word's own picture
      out.sleeps = show(B.plan(ctx, 'w:sleeps'));    // that picture's animal is not in this language: any animal, resting
      out.here = show(B.plan(ctx, 'a:golden'));
      out.none = [B.plan(ctx, 'w:coat'), B.plan(ctx, 'w:winterhat'), B.plan(ctx, 'w:red'), B.plan(ctx, 'w:zzz'), B.plan(ctx, 'm:sunny')];
      out.slots = ['w:sunhat', 'w:hops', 'a:golden', 'w:red', 'm:sunny', 'w:zzz'].map((k) => B.slotOf(ctx, k));
      out.fixed = show(B.plan(ctx, 'w:scarf', { animal: 'glass-manduriacu' }));
      const tile = wears.target[2]; out.tile = [tile.whole, tile.say, wears.target[1].whole, wears.target[1].say];
      wipe('zz'); return out;""")
    assert r["moves"] == ["w:walks", "w:hops", "w:walks"], r["moves"]
    assert r["wears"] == ["wears", "w:sunhat", "a:golden", "w:sunhat", "animal:golden:6", "La rana dorada lleva un sombrero.",
                          ["La rana dorada", "lleva", "un sombrero."], ["a:golden", None, "w:sunhat"], 0, True, True], r["wears"]
    assert r["wearsEn"] == "The golden frog is wearing a sun hat.", r["wearsEn"]
    assert r["hops"] == ["does", "w:hops", "a:glass-manduriacu", "w:hops", "animal:glass-manduriacu:1", "La rana de cristal salta.",
                         ["La rana de cristal", "salta."], ["a:glass-manduriacu", "w:hops"], 0, True, True], r["hops"]
    assert r["walks"][2:6] == ["a:golden", "w:walks", "animal:golden:1", "La rana dorada camina."], r["walks"]
    assert r["eats"][2:7] == ["a:panda-red", "w:eats", "animal:panda-red:3", "El panda rojo come.", ["El panda rojo", "come."]], r["eats"]
    assert r["sleeps"][2:6] == ["a:golden", "w:sleeps", "animal:golden:0", "La rana dorada duerme."], r["sleeps"]
    assert r["here"] == ["here", "a:golden", "a:golden", None, "animal:golden:0", "La rana dorada está aquí.",
                         ["La rana dorada", "está", "aquí."], ["a:golden", None, None], 0, True, True], r["here"]
    assert r["none"] == [None, None, None, None, None], f"no picture, no animal or no sentence: no round: {r['none']}"
    assert r["slots"] == ["clothes", "action", "animal", None, None, None], r["slots"]
    assert r["fixed"][2:7] == ["a:glass-manduriacu", "w:scarf", "animal:glass-manduriacu:8", "La rana de cristal lleva una bufanda.",
                               ["La rana de cristal", "lleva", "una bufanda."]], r["fixed"]
    assert r["tile"] == [True, "say sunhat", False, None], r["tile"]


@test
def langplus_build_no_action_levels_and_availability(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}, t = at(2026, 12, 24, 10);
      const barred = makeCtx({ plus: { version: 1, code: 'zz', noAction: ['glass-manduriacu'] } });
      out.barred = show(B.plan(barred, 'w:hops')).slice(2, 6);                 // the hopper may not be used: another animal, resting
      out.barredFixed = B.plan(barred, 'w:hops', { animal: 'glass-manduriacu' });
      out.barredWears = show(B.plan(barred, 'w:leafumbrella', { animal: 'glass-manduriacu' })).slice(2, 5);   // clothes are not actions
      const all = makeCtx({ plus: { version: 1, code: 'zz', noAction: ['golden', 'glass-manduriacu', 'panda-red'] } });
      out.allBarred = [B.plan(all, 'w:hops'), B.plan(all, 'w:eats'), !!B.plan(all, 'w:sunhat'), !!B.plan(all, 'a:golden')];
      const unsure = Cx.makeContext({ code: 'zz', rand, animalsToday: ['golden'], speech: null,
        content: { ...content, phrases: content.phrases.map((p) => (p.id === 'wears' ? { ...p, sure: false } : p)).filter((p) => p.id !== 'here') } });
      out.unsure = [B.plan(unsure, 'w:sunhat'), B.plan(unsure, 'a:golden'), !!B.plan(unsure, 'w:hops')];
      // Only words that are sprouts or better (box 2 and up) are used, and only ones with a picture.
      const ctx = makeCtx(), F = B.default;
      out.feature = [F.id, F.order, F.title, typeof F.mount, typeof F.makeRound];
      out.empty = [B.candidates(ctx), F.available(ctx), B.session(ctx).length];
      St.place('zz', 'w:sunhat', 2, t); St.place('zz', 'w:coat', 2, t); St.record('zz', 'w:hops', { result: 'seen', now: t });
      out.one = [B.candidates(ctx), F.available(ctx)];
      St.place('zz', 'w:hops', 2, t);
      out.two = [B.candidates(ctx), B.session(ctx).map((p) => p.key).sort()];
      setBox('zz', 'a:golden', 2);
      const s = B.session(ctx); out.withHere = [s.length, s[1].key, s[1].phrase, s.map((p) => p.key).sort()];
      // Rounds lent to Today's Hop.
      const round = F.makeRound(ctx, 'w:sunhat');
      out.round = [round.key, round.skill, round.kind, round.peek, typeof round.mount];
      out.noRound = [F.makeRound(ctx, 'w:red'), F.makeRound(ctx, 'w:coat'), F.makeRound(ctx, 'm:sunny'), F.makeRound(ctx, 'w:zzz')];
      // The game itself: a run of rounds, or a kind card when nothing is ready.
      const host = document.createElement('div'); document.body.appendChild(host);
      let off = F.mount(host, ctx);
      out.mounted = [!!host.querySelector('[data-lp-run]'), host.querySelector('.lp-title').textContent, !!host.querySelector('.lpb'), host.querySelectorAll('.lp-dots li').length];
      off(); out.unmounted = host.children.length;
      wipe('zz'); let closed = 0; const bare = makeCtx({ close: () => { closed++; } });
      off = F.mount(host, bare); out.nothing = [!!host.querySelector('[data-lpb-empty]'), !!host.querySelector('[data-lp-run]')];
      host.querySelector('[data-lpb-empty] button').click(); out.closed = closed; off(); host.remove();
      wipe('zz'); return out;""")
    assert r["barred"] == ["a:golden", "w:hops", "animal:golden:0", "La rana dorada salta."], f"an animal in noAction never gets a 'does' sentence: {r['barred']}"
    assert r["barredFixed"] is None
    assert r["barredWears"] == ["a:glass-manduriacu", "w:leafumbrella", "animal:glass-manduriacu:7"], r["barredWears"]
    assert r["allBarred"] == [None, None, True, True], r["allBarred"]
    assert r["unsure"] == [None, None, True], f"a pattern marked not sure, or missing, is not used: {r['unsure']}"
    assert r["feature"] == ["build", 5, "Build a Sentence", "function", "function"], r["feature"]
    assert r["empty"] == [[], False, 0], r["empty"]
    assert r["one"] == [["w:sunhat"], True], f"the coat has no picture and 'hops' is only a seed: {r['one']}"
    assert r["two"] == [["w:sunhat", "w:hops"], ["w:hops", "w:sunhat"]], r["two"]
    assert r["withHere"] == [3, "a:golden", "here", ["a:golden", "w:hops", "w:sunhat"]], r["withHere"]
    assert r["round"] == ["w:sunhat", "b", "build", "The golden frog is wearing a sun hat.", "function"], r["round"]
    assert r["noRound"] == [None, None, None, None], r["noRound"]
    assert r["mounted"] == [True, "Build a Sentence", True, 3], r["mounted"]
    assert r["unmounted"] == 0
    assert r["nothing"] == [True, False] and r["closed"] == 1, (r["nothing"], r["closed"])


@test
def langplus_build_multi_word_tiles_by_box(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {}, key = 'w:leafumbrella', opts = { animal: 'golden' };
      const cut = (p) => [texts(p.target), p.target.map((x) => x.whole), p.target.map((x) => x.key)];
      setBox('zz', key, 2); out.box2 = cut(B.plan(ctx, key, opts));
      setBox('zz', key, 3); out.box3 = cut(B.plan(ctx, key, opts));
      setBox('zz', key, 4); out.box4 = cut(B.plan(ctx, key, opts));
      setBox('zz', key, 5); out.box5 = texts(B.plan(ctx, key, opts).target);
      setBox('zz', 'a:golden', 4); out.both = texts(B.plan(ctx, key, opts).target);
      setBox('zz', key, 3); out.animalOnly = texts(B.plan(ctx, key, opts).target);
      // An extra tile beside a split word is one word too, with the full stop the gap has.
      setBox('zz', key, 4); setBox('zz', 'a:golden', 0);
      const p = B.plan(ctx, key, { animal: 'golden', extras: 1 }), extra = p.tray.filter((x) => x.extra);
      out.extra = [p.extras, extra.length, extra[0].whole, extra[0].t, p.tray.length];
      out.tilesOf = texts(B.tilesOf(ctx, [{ t: 'Un', key: 'w:sunhat' }, { t: 'sombrero', key: 'w:sunhat' }, { t: 'y', key: null }, { t: 'un', key: 'w:sunhat' }]));
      wipe('zz'); return out;""")
    one = [["La rana dorada", "lleva", "un paraguas de hoja."], [True, False, True], ["a:golden", None, "w:leafumbrella"]]
    assert r["box2"] == one and r["box3"] == one, f"a name of several words is ONE tile up to box 3: {r['box2']} {r['box3']}"
    assert r["box4"] == [["La rana dorada", "lleva", "un", "paraguas", "de", "hoja."], [True, False, False, False, False, False],
                         ["a:golden", None, "w:leafumbrella", "w:leafumbrella", "w:leafumbrella", "w:leafumbrella"]], f"from box 4 it is one tile per word: {r['box4']}"
    assert r["box5"] == ["La rana dorada", "lleva", "un", "paraguas", "de", "hoja."], r["box5"]
    assert r["both"] == ["La", "rana", "dorada", "lleva", "un", "paraguas", "de", "hoja."], r["both"]
    assert r["animalOnly"] == ["La", "rana", "dorada", "lleva", "un paraguas de hoja."], f"each item follows its own box: {r['animalOnly']}"
    assert r["extra"][:3] == [1, 1, False] and r["extra"][3] in ("sombrero.", "bufanda.", "gorro.", "abrigo.") and r["extra"][4] == 7, r["extra"]
    assert r["tilesOf"] == ["Un sombrero", "y", "un"], f"only neighbours of one item join: {r['tilesOf']}"


@test
def langplus_build_rtl_order_and_feminine_form(browser, base):
    r = _run(browser, base, r"""
      wipe('he'); const out = {};
      const he = { version: 1, language: { code: 'he', en: 'Hebrew', own: 'עברית', dir: 'rtl', voices: ['he-IL', 'he'] },
        animals: { golden: { t: 'הצפרדע', tr: 'ha-tsfardea', en: 'the frog', g: 'f' }, 'koala-nsw': { t: 'הקואלה', tr: 'ha-koala', en: 'the koala', g: 'm' },
                   'panda-red': { t: 'הפנדה', tr: 'ha-panda', en: 'the panda' } },
        groups: [{ id: 'clothes', t: 'בגדים', en: 'Clothes' }, { id: 'actions', t: 'פעולות', en: 'Actions' }],
        words: [{ id: 'scarf', group: 'clothes', t: 'צעיף', tr: 'tsaif', en: 'a scarf', say: 'tsa-IF', icon: 'animal:panda-red:8' },
                { id: 'walks', group: 'actions', t: 'הולך', tr: 'holekh', en: 'walks', say: 'ho-LEKH', tf: 'הולכת', trf: 'holekhet', sayf: 'ho-LE-khet', icon: 'animal:panda-giant:1' },
                { id: 'climbs', group: 'actions', t: 'מטפס', tr: 'metapes', en: 'climbs', say: 'me-ta-PES', tf: 'מטפסת', trf: 'metapeset', sayf: 'me-ta-PE-set', icon: 'animal:koala-qld:1' }],
        moods: {},
        phrases: [{ id: 'wears', t: '{animal} עם {clothes}.', tr: '{animal} im {clothes}.', en: '{animal} is wearing {clothes}.' },
                  { id: 'does', t: '{animal} {action}.', tr: '{animal} {action}.', en: '{animal} {action}.' }] };
      const hx = Cx.makeContext({ code: 'he', content: he, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['golden'], speech: null });
      const wears = B.plan(hx, 'w:scarf'); out.wears = [texts(wears.target), wears.target.map((x) => x.key), wears.filled.t, wears.picture];
      const walks = B.plan(hx, 'w:walks'); out.walks = [texts(walks.target), walks.filled.t, walks.filled.tr, walks.target[1].tr, walks.target[1].say, walks.animal];
      const climbs = B.plan(hx, 'w:climbs'); out.climbs = [texts(climbs.target), climbs.animal, climbs.target[1].tr];
      out.unknown = B.plan(hx, 'w:walks', { animal: 'panda-red' });   // the file does not say which form this animal takes
      out.forms = [B.actionForm(hx.get('w:walks'), hx.get('a:golden')).t, B.actionForm(hx.get('w:walks'), hx.get('a:koala-nsw')).t, B.actionForm(hx.get('w:walks'), hx.get('a:panda-red'))];
      // Answers are judged in reading order: the first word first, whatever side it is drawn on.
      const judge = B.board(wears), place = (t) => wears.tray.findIndex((x) => x.t === t);
      out.judge = [judge.tap(place('צעיף.')).ok, judge.tap(place('הצפרדע')).ok, judge.tap(place('עם')).ok, judge.tap(place('צעיף.')).done, judge.result()];
      // On screen the line and the tray run right to left; the round's frame and its dots do not.
      Rn._resetVisit(); const host = document.createElement('div'); document.body.appendChild(host);
      const stop = Rn.runRounds(host, hx, [B.buildRound(hx, wears)], {});
      const line = host.querySelector('[data-lpb-line]'), tray = host.querySelector('[data-lpb-tray]');
      out.dom = [line.getAttribute('dir'), line.getAttribute('lang'), tray.getAttribute('dir'), host.querySelector('[data-lp-run]').getAttribute('dir'), host.querySelector('.lp-dots').getAttribute('dir'),
        line.querySelectorAll('.lpb-slot').length, tray.querySelector('.lpb-tile bdi').getAttribute('dir'), tray.querySelector('.lpb-tile').getAttribute('lang')];
      const first = host.querySelector('[data-lpb-t="הצפרדע"]'); first.click();
      out.locked = [line.querySelector('[data-lpb-slot="0"]').textContent.includes('הצפרדע'), line.querySelector('[data-lpb-slot="0"]').classList.contains('is-full'), first.disabled];
      stop(); host.remove(); wipe('he'); return out;""")
    assert r["wears"] == [["הצפרדע", "עם", "צעיף."], ["a:golden", None, "w:scarf"], "הצפרדע עם צעיף.", "animal:golden:8"], f"Hebrew tiles are in reading (logical) order: {r['wears']}"
    assert r["walks"] == [["הצפרדע", "הולכת."], "הצפרדע הולכת.", "Ha-tsfardea holekhet.", "holekhet", "ho-LE-khet", "a:golden"], f"a feminine animal takes the feminine form: {r['walks']}"
    assert r["climbs"] == [["הקואלה", "מטפס."], "a:koala-nsw", "metapes"], r["climbs"]
    assert r["unknown"] is None
    assert r["forms"] == ["הולכת", "הולך", None], r["forms"]
    assert r["judge"] == [False, True, True, True, "helped"], r["judge"]
    assert r["dom"] == ["rtl", "he", "rtl", "ltr", "ltr", 3, "rtl", "he"], r["dom"]
    assert r["locked"] == [True, True, True], r["locked"]


@test
def langplus_build_scoring_zero_one_and_repeated_misses(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); Rn._resetVisit(); const out = {}, calls = [];
      const store = { ...St, record: (c, k, o) => { calls.push([k, o.result, o.skill || null]); return St.record(c, k, o); } };
      const ctx = makeCtx({ store });
      const p = B.plan(ctx, 'w:sunhat'), place = (t) => p.tray.findIndex((x) => x.t === t);
      const A = place('La rana dorada'), L = place('lleva'), C = place('un sombrero.');
      let j = B.board(p);
      out.zero = [j.tap(A), j.tap(L), j.tap(C), j.result(), j.misses, j.done, j.tap(A).ignored];
      j = B.board(p);
      out.one = [j.tap(L), j.tap(A).ok, j.tap(L).ok, j.tap(C).done, j.result(), j.misses];
      j = B.board(p);
      const m1 = j.tap(C), m2 = j.tap(L), ok = j.tap(A), used = j.tap(A), m3 = j.tap(C);
      out.many = [m1.pulse, m2.pulse === A, ok.ok, used.ignored === true, m3.pulse, m3.slot, j.tap(L).ok, j.tap(C).done, j.result(), j.misses];
      // The same on screen, through the runner: each round is saved once, the animal is only noted as seen.
      const host = document.createElement('div'); document.body.appendChild(host);
      const stop = Rn.runRounds(host, ctx, [B.makeRound(ctx, 'w:sunhat'), B.makeRound(ctx, 'w:hops'), B.makeRound(ctx, 'a:golden')], { title: 'Build' });
      const tile = (t) => host.querySelector('[data-lpb-t="' + t + '"]'), next = () => host.querySelector('[data-lp-next="round"]');
      out.start = [host.querySelector('[data-lpb-picture]').dataset.lpbPicture, host.querySelectorAll('.lpb-slot.is-empty').length, host.querySelectorAll('.lpb-tile').length,
        host.querySelector('.lpb-tile').getAttribute('lang'), next().hidden];
      // No voice for this language: a long press (or the menu key) shows the sound guide; nothing is spoken.
      tile('un sombrero.').dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true }));
      out.guide = [host.querySelector('[data-lpb-guide]').hidden, host.querySelector('[data-lpb-guide]').textContent];
      for (const t of ['La rana dorada', 'lleva', 'un sombrero.']) tile(t).click();
      await wait(80);
      out.first = [calls.slice(), host.querySelectorAll('.lpb-slot.is-full').length, host.querySelector('[data-lpb-tray]').hidden, next().hidden,
        host.querySelector('[data-lpb-line]').classList.contains('is-done'), host.querySelector('[data-lpb-whole]').textContent];
      next().click(); await wait(30);
      // Round two: two misses on the first gap, then the right tiles.
      const wrong = tile('salta.'); wrong.click();
      out.miss1 = [wrong.classList.contains('lp-wobble'), wrong.disabled, host.querySelector('.lp-feedback').textContent, host.querySelectorAll('.lpb-pulse').length, calls.length];
      wrong.click();
      out.miss2 = [tile('La rana de cristal').classList.contains('lpb-pulse'), calls.length];
      tile('La rana de cristal').click(); tile('salta.').click(); await wait(80);
      out.second = calls.slice(2);
      next().click(); await wait(30);
      // Round three: a "here" sentence is about the animal itself.
      for (const t of ['La rana dorada', 'está', 'aquí.']) tile(t).click();
      await wait(80);
      out.third = calls.slice(4);
      const it = St.item('zz', 'w:sunhat'), hop = St.item('zz', 'w:hops');
      out.saved = [it.sk.b, it.ok, hop.sk.b, hop.ok, St.item('zz', 'a:glass-manduriacu').seen, St.item('zz', 'a:glass-manduriacu').n];
      // Leaving while the finished sentence is still being said keeps the answer.
      stop(); calls.length = 0;
      let release = null; const slow = makeCtx({ store }); slow.say = (text) => (text === 'El panda rojo come.' ? new Promise((res) => { release = res; }) : Promise.resolve(false));
      const stop2 = Rn.runRounds(host, slow, [B.makeRound(slow, 'w:eats')], {});
      for (const t of ['El panda rojo', 'come.']) tile(t).click();
      await wait(30); out.waiting = calls.length; stop2(); out.left = calls.slice(); if (release) release(false); await wait(30); out.after = calls.length;
      host.remove(); wipe('zz'); return out;""")
    assert r["zero"] == [{"ok": True, "slot": 0, "done": False}, {"ok": True, "slot": 1, "done": False}, {"ok": True, "slot": 2, "done": True}, "right", 0, True, True], r["zero"]
    assert r["one"] == [{"ok": False, "slot": 0, "pulse": None}, True, True, True, "helped", 1], f"one miss: the tile goes back and the round is 'helped': {r['one']}"
    assert r["many"] == [None, True, True, True, None, 1, True, True, "helped", 3], f"the right tile pulses from the second miss on one gap: {r['many']}"
    assert r["start"] == ["animal:golden:6", 3, 3, "zz", True], r["start"]
    assert r["guide"][0] is False and "say sunhat" in r["guide"][1], r["guide"]
    assert r["first"][0] == [["a:golden", "seen", None], ["w:sunhat", "right", "b"]], f"no miss is 'right' for the clothes word, skill b; the animal is 'seen': {r['first'][0]}"
    assert r["first"][1:5] == [3, True, False, True], r["first"]
    assert r["miss1"][:2] == [True, False] and "Nearly" in r["miss1"][2] and r["miss1"][3:] == [0, 2], f"a wrong tile wobbles and stays; nothing is saved yet: {r['miss1']}"
    assert r["miss2"] == [True, 2], r["miss2"]
    assert r["second"] == [["a:glass-manduriacu", "seen", None], ["w:hops", "helped", "b"]], r["second"]
    assert r["third"] == [["a:golden", "right", "b"]], f"a 'here' sentence is scored on the animal, once: {r['third']}"
    assert r["saved"] == [[1, 1], 1, [0, 1], 0, 1, 0], r["saved"]
    assert r["waiting"] == 0 and r["left"] == [["a:panda-red", "seen", None], ["w:eats", "right", "b"]] and r["after"] == 2, (r["waiting"], r["left"], r["after"])


@test
def langplus_build_extra_tiles_never_fit_the_picture(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {}, t = at(2026, 12, 24, 10);
      const extras = (p) => p.tray.filter((x) => x.extra);
      out.fits = [B.fitsPicture(ctx, 'animal:golden:8', 'w:winterhat'), B.fitsPicture(ctx, 'animal:golden:8', 'w:scarf'), B.fitsPicture(ctx, 'animal:golden:8', 'w:sunhat'),
        B.fitsPicture(ctx, 'animal:golden:8', 'w:coat'), B.fitsPicture(ctx, 'animal:panda-red:3', 'w:eats'), B.fitsPicture(ctx, 'animal:golden:1', 'w:walks'),
        B.fitsPicture(ctx, 'animal:golden:1', 'w:hops'), B.fitsPicture(ctx, 'animal:golden:0', 'w:sleeps')];
      // The first time a pattern is built there are no extra tiles; after that one; two once the word is in box 4.
      out.first = [B.plan(ctx, 'w:scarf', { animal: 'golden' }).extras, B.plan(ctx, 'w:hops').extras, B.plan(ctx, 'a:golden').extras];
      St.record('zz', 'w:sunhat', { skill: 'b', result: 'right', now: t });
      out.later = [B.plan(ctx, 'w:scarf', { animal: 'golden' }).extras, B.plan(ctx, 'w:hops').extras, B.plan(ctx, 'a:golden').extras];
      // The scarf picture (cell 8) also shows the woolly hat: that tile would be a second right answer, so it never appears.
      const seen = new Set(); let bad = [];
      for (let i = 0; i < 30; i++) {
        const p = B.plan(ctx, 'w:scarf', { animal: 'golden' }), ex = extras(p);
        if (ex.length !== 1 || p.tray.length !== p.target.length + 1) bad.push(['count', ex.length]);
        for (const x of ex) { seen.add(x.key); if (!x.t.endsWith('.') || x.key === 'w:scarf' || ctx.get(x.key).group !== 'clothes') bad.push(['tile', x.key, x.t]); }
        if (new Set(p.tray.map((x) => B.plainText(x.t))).size !== p.tray.length) bad.push(['same words twice']);
      }
      out.bad = bad; out.neverHat = !seen.has('w:winterhat');
      out.all = extras(B.plan(ctx, 'w:scarf', { animal: 'golden', extras: 9 })).map((x) => x.key).sort();
      out.actions = extras(B.plan(ctx, 'w:hops', { extras: 9 })).map((x) => [x.key, x.t]).sort();
      out.walking = extras(B.plan(ctx, 'w:walks', { animal: 'golden', extras: 9 })).map((x) => x.key).sort();
      const here = extras(B.plan(ctx, 'a:golden', { extras: 2 })); out.here = [here.length, here.every((x) => ctx.get(x.key).group === 'clothes' && x.t === ctx.get(x.key).t)];
      setBox('zz', 'w:scarf', 4); const big = B.plan(ctx, 'w:scarf', { animal: 'golden' });
      out.box4 = [big.extras, big.tray.length, texts(big.target), extras(big).every((x) => !x.whole && x.t.endsWith('.') && !/\s/.test(x.t))];
      // Two cards with the same words: the twin is never an extra tile.
      const twin = Cx.makeContext({ code: 'zz', rand, animalsToday: ['golden'], speech: null, content: { ...content, words: content.words.concat([W('hat2', 'clothes', 'Un Sombrero', 'a hat', null)]) } });
      out.twin = extras(B.plan(twin, 'w:sunhat', { extras: 9 })).map((x) => x.key).sort();
      wipe('zz'); return out;""")
    assert r["fits"] == [True, True, False, False, True, True, False, False], r["fits"]
    assert r["first"] == [0, 0, 0], f"no extra tiles the first time a pattern is built: {r['first']}"
    assert r["later"] == [1, 0, 0], f"one extra tile once that pattern has been built (each pattern on its own): {r['later']}"
    assert r["bad"] == [] and r["neverHat"] is True, f"extra tiles: {r['bad'][:4]}, woolly hat kept out: {r['neverHat']}"
    assert r["all"] == ["w:coat", "w:leafumbrella", "w:sunhat"], r["all"]
    assert r["actions"] == [["w:eats", "come."], ["w:sleeps", "duerme."], ["w:walks", "camina."]], r["actions"]
    assert r["walking"] == ["w:eats", "w:hops", "w:sleeps"], r["walking"]
    assert r["here"] == [2, True], r["here"]
    assert r["box4"] == [2, 6, ["La rana dorada", "lleva", "una", "bufanda."], True], r["box4"]
    assert r["twin"] == ["w:coat", "w:leafumbrella", "w:scarf", "w:winterhat"], f"'Un Sombrero' reads the same as 'un sombrero': {r['twin']}"
