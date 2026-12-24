"""Language Animals "plus", game 8: Fill the Gap (js/langplus/gap.js).
The module is imported inside the app's own page and driven there with two small made-up languages (one written
left to right, one right to left), so the checks do not depend on any real language file or on the device's voices.
The last check opens the game from its tile with the real Spanish file. Run through tests/run_all.py:
    python3 tests/run_all.py langplus_gap"""
from harness import test, Session

PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Rn = await import(u('js/langplus/runner.js'));
  const Gp = await import(u('js/langplus/gap.js'));
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const boxes = (code, items) => { localStorage.setItem(St.progressKey(code), JSON.stringify({ v: 1, lang: code, items, days: {} })); St._forget(); };
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const W = (id, group, t, en, icon) => ({ id, group, t, en, say: 'say ' + id, icon });
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { golden: { t: 'la rana dorada', en: 'the golden frog', kind: 'rana' }, 'glass-manduriacu': { t: 'la rana de cristal', en: 'the glass frog', kind: 'rana' },
      'panda-red': { t: 'el panda rojo', en: 'the red panda', kind: 'panda' }, 'panda-giant': { t: 'el panda gigante', en: 'the giant panda', kind: 'panda' },
      'koala-nsw': { t: 'el koala', en: 'the koala', kind: 'koala' }, alala: { t: 'el cuervo', en: 'the crow', kind: 'cuervo' } },
    groups: [{ id: 'clothes', t: 'La ropa', en: 'Clothes' }, { id: 'actions', t: 'Las acciones', en: 'Actions' }, { id: 'weather', t: 'El tiempo', en: 'Weather' },
      { id: 'colours', t: 'Los colores', en: 'Colours' }, { id: 'numbers', t: 'Los números', en: 'Numbers' }],
    words: [W('sunhat', 'clothes', 'un sombrero', 'a sun hat', 'animal:golden:6'), W('umbrella', 'clothes', 'un paraguas de hoja', 'a leaf umbrella', 'animal:glass-manduriacu:7'),
      W('scarf', 'clothes', 'una bufanda', 'a scarf', 'animal:panda-red:8'), W('winterhat', 'clothes', 'un gorro', 'a woolly hat', 'animal:panda-giant:8'),
      W('nightcap', 'clothes', 'un gorro de dormir', 'a nightcap', 'animal:koala-nsw:9'), W('coat', 'clothes', 'un abrigo', 'a coat', null),
      W('walks', 'actions', 'camina', 'walks', 'animal:panda-giant:1'), W('hops', 'actions', 'salta', 'hops', 'animal:glass-manduriacu:1'), W('sleeps', 'actions', 'duerme', 'sleeps', 'animal:koala-nsw:5'),
      W('sun', 'weather', 'el sol', 'the sun', 'wx:sun'), W('wind', 'weather', 'el viento', 'the wind', 'wx:wind'), W('rain', 'weather', 'la lluvia', 'the rain', 'wx:rain'), W('fog', 'weather', 'la niebla', 'the fog', 'wx:fog'),
      W('red', 'colours', 'rojo', 'red', 'swatch:#ff0000'), W('one', 'numbers', 'uno', 'one', 'dots:1')],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.' }, windy: { t: 'Hace viento.', en: 'It is windy.' }, hot: { t: 'Hace calor.', en: 'It is hot.' },
      rainy: { t: 'Está lloviendo.', en: 'It is raining.' }, foggy: { t: 'Hay niebla.', en: 'It is foggy.' }, cloudy: { t: 'Nublado.', en: 'It is cloudy.' } },
    phrases: [{ id: 'wears', t: '{animal} lleva {clothes}.', en: '{animal} is wearing {clothes}.' }, { id: 'does', t: '{animal} {action}.', en: '{animal} {action}.' },
      { id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  const he = { version: 1, language: { code: 'he', en: 'Hebrew', own: 'עברית', dir: 'rtl', voices: ['he-IL', 'he'] },
    animals: { golden: { t: 'הצפרדע', tr: 'ha-tsfardea', en: 'the frog', kind: 'frog', g: 'f' }, 'panda-giant': { t: 'הפנדה', tr: 'ha-panda', en: 'the panda', kind: 'panda', g: 'm' } },
    groups: [{ id: 'clothes', t: 'בגדים', en: 'Clothes' }, { id: 'actions', t: 'פעולות', en: 'Actions' }],
    words: [{ id: 'sunhat', group: 'clothes', t: 'כובע שמש', tr: 'kova shemesh', en: 'a sun hat', icon: 'animal:golden:6' },
      { id: 'scarf', group: 'clothes', t: 'צעיף', tr: 'tsaif', en: 'a scarf', icon: 'animal:panda-giant:8' },
      { id: 'nightcap', group: 'clothes', t: 'כובע שינה', tr: 'kova shena', en: 'a nightcap', icon: 'animal:koala-nsw:9' },
      { id: 'hops', group: 'actions', t: 'קופץ', tf: 'קופצת', tr: 'kofets', trf: 'kofetset', en: 'hops', icon: 'animal:golden:1' },
      { id: 'walks', group: 'actions', t: 'הולך', tf: 'הולכת', tr: 'holekh', trf: 'holekhet', en: 'walks', icon: 'animal:panda-giant:1' },
      { id: 'eats', group: 'actions', t: 'אוכל', tf: 'אוכלת', tr: 'okhel', trf: 'okhelet', en: 'eats', icon: 'animal:panda-giant:3' }],
    moods: {},
    phrases: [{ id: 'wears', t: '{animal} עם {clothes}.', tr: '{animal} im {clothes}.', en: '{animal} is wearing {clothes}.' }, { id: 'does', t: '{animal} {action}.', tr: '{animal} {action}.', en: '{animal} {action}.' }] };
  let seed = 11; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const makeCtx = (extra = {}) => Cx.makeContext({ code: 'zz', content, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['golden'], speech: null, ...extra });
  const makeHe = () => Cx.makeContext({ code: 'he', content: he, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['golden'], speech: null });
"""


def _run(browser, base, body, arg=None):
    """Opens the app (sample weather) and runs `body` (JavaScript that ends with `return …`) after the prelude."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")  # the tiles are not needed here
    try:
        p = s.open()
        return p.evaluate("async (arg) => {" + PRELUDE + body + "}", arg)
    finally:
        s.close()


@test
def langplus_gap_never_on_an_untracked_token(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {}, bad = [], usable = [];
      for (const k of ctx.keys('w').concat(ctx.keys('a'), ctx.keys('m'))) {
        const c = Gp.buildCloze(ctx, k, { anyBox: true });
        if (!c) continue;
        usable.push(k);
        const gap = c.tokens.slice(c.gapStart, c.gapEnd), rest = c.tokens.filter((t, i) => i < c.gapStart || i >= c.gapEnd);
        if (!ctx.get(k) || c.key !== k) bad.push([k, 'not an item']);
        if (!gap.length || gap.some((t) => t.key !== k)) bad.push([k, 'gap on an untracked token']);
        if (!rest.length || rest.some((t) => t.key === k)) bad.push([k, 'part of the word left in the sentence']);
        if (c.tokens.map((t) => t.t).join(' ') !== c.t) bad.push([k, 'tokens are not the sentence']);
      }
      out.usable = usable; out.bad = bad;
      const show = (c) => [c.t, c.en, c.gapStart, c.gapEnd, c.answer, c.before, c.after, c.lead, c.trail, c.picture, c.slot];
      out.sunhat = show(Gp.buildCloze(ctx, 'w:sunhat'));
      out.umbrella = show(Gp.buildCloze(ctx, 'w:umbrella')).slice(0, 5);
      out.hops = show(Gp.buildCloze(ctx, 'w:hops'));
      out.animal = show(Gp.buildCloze(ctx, 'a:golden', { anyBox: true }));
      const m = Gp.buildCloze(ctx, 'm:sunny'); out.mood = show(m); out.mates = m.mates.map((x) => [x.id, x.t]);
      const w = Gp.buildCloze(ctx, 'w:sun'); out.weather = [w.key, w.slot, w.answer, w.tokens.map((t) => t.key), w.picture];
      out.slots = ['w:sunhat', 'w:hops', 'w:sun', 'a:golden', 'm:sunny', 'w:red', 'w:one', 'w:zzz'].map((k) => Gp.slotOf(ctx, k));
      out.bare = [Gp.bare('¡sol!'), Gp.bare('sombrero.'), Gp.bare('...')];
      return out;""")
    assert r["bad"] == [], f"gap rules broken: {r['bad'][:4]}"
    assert r["usable"] == ["w:sunhat", "w:umbrella", "w:scarf", "w:winterhat", "w:nightcap", "w:walks", "w:hops", "w:sleeps", "w:sun", "w:wind",
                           "a:golden", "a:glass-manduriacu", "a:panda-red", "a:panda-giant", "a:koala-nsw", "m:sunny", "m:windy", "m:hot"], r["usable"]
    assert r["sunhat"] == ["La rana dorada lleva un sombrero.", "The golden frog is wearing a sun hat.", 4, 6, "un sombrero", "La rana dorada lleva", "", "", ".",
                           "animal:golden:6", "clothes"], r["sunhat"]
    assert r["umbrella"] == ["La rana de cristal lleva un paraguas de hoja.", "The glass frog is wearing a leaf umbrella.", 5, 9, "un paraguas de hoja"], \
        f"a word of several words is one gap: {r['umbrella']}"
    assert r["hops"] == ["La rana de cristal salta.", "The glass frog hops.", 4, 5, "salta", "La rana de cristal", "", "", ".", "animal:glass-manduriacu:1", "action"], r["hops"]
    assert r["animal"] == ["La rana dorada lleva un sombrero.", "The golden frog is wearing a sun hat.", 0, 3, "La rana dorada", "", "lleva un sombrero.", "", "",
                           "animal:golden:6", "animal"], r["animal"]
    assert r["mood"] == ["Hace sol.", "It is sunny.", 1, 2, "sol", "Hace", "", "", ".", "wx:sun", "mood"], r["mood"]
    assert r["mates"] == [["m:windy", "viento"], ["m:hot", "calor"]], r["mates"]
    assert r["weather"] == ["w:sun", "weather", "sol", [None, "w:sun"], "wx:sun"], f"the weather word is the missing word of its own weather sentence: {r['weather']}"
    assert r["slots"] == ["clothes", "action", "weather", "animal", "mood", None, None, None], r["slots"]
    assert r["bare"] == [{"lead": "¡", "core": "sol", "trail": "!"}, {"lead": "", "core": "sombrero", "trail": "."}, {"lead": "", "core": "...", "trail": ""}], r["bare"]


@test
def langplus_gap_other_tiles_never_fit_the_picture(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {}, bad = [];
      const keys = ctx.keys('w').concat(ctx.keys('a'), ctx.keys('m')).filter((k) => !!Gp.buildCloze(ctx, k, { anyBox: true }));
      const cell = (icon) => { const p = Gp.iconParts(icon); return p && p.kind === 'animal' ? p.cell : null; };
      const counts = {};
      for (const b of [0, 2, 3, 5]) {
        boxes('zz', Object.fromEntries(keys.map((k) => [k, { b, due: 0 }])));
        counts[b] = ['w:scarf', 'w:hops', 'm:sunny', 'a:golden', 'w:sun'].map((k) => Gp.gapOptions(ctx, Gp.buildCloze(ctx, k, { anyBox: true })).length);
        for (const k of keys) for (let turn = 0; turn < 6; turn++) {
          const c = Gp.buildCloze(ctx, k, { anyBox: true }), o = Gp.gapOptions(ctx, c), me = ctx.get(k);
          if (!o) { bad.push([b, k, 'no tiles']); continue; }
          const right = o.filter((x) => x.right), texts = o.map((x) => x.t.toLowerCase());
          if (right.length !== 1 || right[0].id !== k) bad.push([b, k, 'the right tile']);
          if (new Set(o.map((x) => x.id)).size !== o.length || new Set(texts).size !== o.length) bad.push([b, k, 'twice']);
          if (o.length < 2 || o.length > St.choicesForBox(b)) bad.push([b, k, 'how many', o.length]);
          for (const x of o.filter((y) => !y.right)) {
            const it = ctx.get(x.id);
            if (!it) { bad.push([b, k, 'unknown', x.id]); continue; }
            if (it.icon && it.icon === c.picture) bad.push([b, k, 'same picture', x.id]);
            if (c.slot === 'mood' || c.slot === 'weather') { if (!x.id.startsWith('m:')) bad.push([b, k, 'not a weather sentence', x.id]); continue; }
            if (it.group !== me.group) bad.push([b, k, 'another kind of word', x.id]);
            if (c.slot === 'clothes' && cell(it.icon) != null && cell(it.icon) === cell(c.picture)) bad.push([b, k, 'same outfit', x.id]);
            if (c.slot === 'animal' && (it.kind === me.kind || Gp.iconParts(c.picture).id === x.id.slice(2))) bad.push([b, k, 'looks the same', x.id]);
          }
        }
      }
      out.bad = bad; out.counts = counts;
      const scarf = Gp.buildCloze(ctx, 'w:scarf');
      out.fits = ['w:winterhat', 'w:sunhat', 'w:coat'].map((k) => Gp.fitsPicture(ctx, scarf, ctx.get(k)));
      out.sunTiles = Gp.gapOptions(ctx, Gp.buildCloze(ctx, 'w:sun')).map((x) => x.t).sort();
      wipe('zz'); return out;""")
    assert r["bad"] == [], f"tile rules broken: {r['bad'][:5]}"
    assert r["counts"]["0"] == [2, 2, 2, 2, 2], r["counts"]
    assert r["counts"]["2"] == [3, 3, 3, 3, 3] and r["counts"]["3"] == [3, 3, 3, 3, 3], r["counts"]
    assert r["counts"]["5"] == [4, 3, 3, 4, 3], f"four tiles in the top boxes, or as many as there are: {r['counts']}"
    assert r["fits"] == [True, False, False], f"the woolly hat is the same outfit picture as the scarf: {r['fits']}"
    assert r["sunTiles"] == ["calor", "sol", "viento"], r["sunTiles"]


@test
def langplus_gap_rtl_gap_placement(browser, base):
    r = _run(browser, base, r"""
      wipe('he'); wipe('zz'); Rn._resetVisit(); const hx = makeHe(), out = {};
      let c = Gp.buildCloze(hx, 'w:sunhat'); out.wears = [c.t, c.tokens.map((t) => t.t), c.gapStart, c.gapEnd, c.answer, c.before, c.trail];
      c = Gp.buildCloze(hx, 'w:hops'); out.fem = [c.t, c.tr, c.answer, Gp.gapOptions(hx, c, 4).map((x) => x.t).sort()];
      c = Gp.buildCloze(hx, 'w:walks'); out.masc = [c.t, c.answer, Gp.gapOptions(hx, c, 4).map((x) => x.t).sort()];
      const host = document.createElement('div'); host.style.width = '900px'; document.body.appendChild(host);
      const side = () => {
        const line = host.querySelector('[data-lp-gapline]'), kids = Array.from(line.children), slot = line.querySelector('[data-lp-gapslot]');
        const pad = line.querySelector('[data-lp-gap]').getBoundingClientRect(), prev = kids[kids.indexOf(slot) - 1].getBoundingClientRect();
        return { dir: line.dir, lang: line.lang, order: kids.map((e) => (e === slot ? 'GAP' : e.textContent)), slotText: slot.textContent,
          padLeftOfPrev: pad.right <= prev.left + 1, padRightOfPrev: pad.left >= prev.right - 1, padWide: pad.width >= 24 };
      };
      let round = Gp.makeRound(hx, 'w:sunhat'); out.round = [round.mode, round.skill, round.choices.length];
      let stop = Rn.runRounds(host, hx, [round], {});
      out.rtl = side();
      out.tiles = Array.from(host.querySelectorAll('[data-lp-pick] .lp-t')).map((e) => [e.lang, e.dir]);
      out.tileTr = host.querySelectorAll('[data-lp-pick] .la-tr').length;
      out.trHidden = host.querySelector('.lp-gaptr').hidden;
      host.querySelector('[data-lp-pick="w:sunhat"]').click();
      const pad = host.querySelector('[data-lp-gap]');
      out.filled = [pad.textContent, pad.lang, pad.classList.contains('is-filled'), host.querySelector('.lp-gaptr').hidden, host.querySelector('.lp-gaptr').textContent, hx.store.item('he', 'w:sunhat').n];
      stop();
      stop = Rn.runRounds(host, makeCtx(), [Gp.makeRound(makeCtx(), 'w:sunhat')], {});
      out.ltr = side();
      stop(); host.remove(); wipe('he'); wipe('zz'); return out;""")
    assert r["wears"] == ["הצפרדע עם כובע שמש.", ["הצפרדע", "עם", "כובע", "שמש."], 2, 4, "כובע שמש", "הצפרדע עם", "."], r["wears"]
    assert r["fem"] == ["הצפרדע קופצת.", "Ha-tsfardea kofetset.", "קופצת", sorted(["קופצת", "הולכת", "אוכלת"])], f"beside a feminine animal every tile is the feminine form: {r['fem']}"
    assert r["masc"] == ["הפנדה הולך.", "הולך", sorted(["הולך", "קופץ", "אוכל"])], r["masc"]
    assert r["round"] == ["text", "r", 2], f"no voice: written tiles: {r['round']}"
    assert r["rtl"]["dir"] == "rtl" and r["rtl"]["lang"] == "he", r["rtl"]
    assert r["rtl"]["order"] == ["הצפרדע", "עם", "GAP"] and r["rtl"]["slotText"] == ".", f"the gap keeps its place in reading order: {r['rtl']}"
    assert r["rtl"]["padLeftOfPrev"] is True and r["rtl"]["padWide"] is True, f"in Hebrew the last word's gap is on the left: {r['rtl']}"
    assert r["tiles"] == [["he", "rtl"], ["he", "rtl"]] and r["tileTr"] == 2 and r["trHidden"] is True, (r["tiles"], r["tileTr"], r["trHidden"])
    assert r["filled"] == ["כובע שמש", "he", True, False, "Ha-tsfardea im kova shemesh.", 1], r["filled"]
    assert r["ltr"]["dir"] == "ltr" and r["ltr"]["order"] == ["La", "rana", "dorada", "lleva", "GAP"] and r["ltr"]["padRightOfPrev"] is True, r["ltr"]


@test
def langplus_gap_no_round_without_a_usable_sentence(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {};
      out.none = ['w:red', 'w:one', 'w:coat', 'w:rain', 'w:fog', 'w:zzz', 'm:rainy', 'm:foggy', 'm:cloudy', 'a:alala', 'c:jump', 's:x', ''].map((k) => Gp.makeRound(ctx, k));
      out.animalNew = Gp.makeRound(ctx, 'a:golden');                       // an animal's name is not the gap at first
      boxes('zz', { 'a:golden': { b: 3, due: 0 } }); out.animalBox3 = Gp.makeRound(ctx, 'a:golden');
      boxes('zz', { 'a:golden': { b: 4, due: 0 } }); const a = Gp.makeRound(ctx, 'a:golden'); out.animalBox4 = a && [a.key, a.slot, a.skill, a.choices.length, a.choices.includes('a:glass-manduriacu')];
      wipe('zz');
      const shy = makeCtx({ plus: { version: 1, code: 'zz', noAction: ['koala-nsw'] } });
      out.noAction = [Gp.makeRound(shy, 'w:sleeps'), !!Gp.makeRound(shy, 'w:walks'), !!Gp.buildCloze(shy, 'a:koala-nsw', { anyBox: true })];
      const one = { ...content, words: content.words.filter((w) => w.group !== 'clothes' || w.id === 'sunhat'), moods: {} };
      const lonely = Cx.makeContext({ code: 'zz', content: one, rand, speech: null, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: [] });
      out.lonely = Gp.makeRound(lonely, 'w:sunhat');                       // nothing else to offer
      const bare = Cx.makeContext({ code: 'zz', content: { ...content, phrases: [], moods: {} }, rand, speech: null, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: [] });
      const f = Gp.default; out.feature = [f.id, f.title, f.order, typeof f.mount, typeof f.makeRound, f.available(ctx), f.available(bare), f.available(null)];
      out.viaFeature = [f.makeRound(ctx, 'w:red'), !!f.makeRound(ctx, 'w:scarf')];
      out.pool = Gp.poolKeys(ctx);
      out.session0 = Gp.sessionRounds(ctx).length;                         // nothing met yet: nothing is asked
      St.place('zz', 'w:scarf'); St.record('zz', 'w:hops', { result: 'seen' }); St.record('zz', 'w:red', { result: 'seen' });
      out.session = Gp.sessionRounds(ctx).map((x) => x.key).sort();
      const host = document.createElement('div'); document.body.appendChild(host);
      wipe('zz'); let closed = 0; const quiet = makeCtx({ close: () => { closed++; } });
      const un = f.mount(host, quiet); out.empty = [!!host.querySelector('[data-lp-gapempty]'), !!host.querySelector('[data-lp-run]')];
      host.querySelector('[data-lp-gapback]').click(); out.closed = closed; un(); out.gone = host.children.length;
      host.remove(); wipe('zz'); return out;""")
    assert r["none"] == [None] * 13, f"colours, numbers and words with no picture or no sentence give no round: {r['none']}"
    assert r["animalNew"] is None and r["animalBox3"] is None, "an animal's name is the gap only from box 4"
    assert r["animalBox4"] == ["a:golden", "animal", "r", 4, False], r["animalBox4"]
    assert r["noAction"] == [None, True, True], f"noAction animals get no 'does' sentence (their clothes sentence stays): {r['noAction']}"
    assert r["lonely"] is None
    assert r["feature"] == ["gap", "Fill the gap", 8, "function", "function", True, False, False], r["feature"]
    assert r["viaFeature"] == [None, True], r["viaFeature"]
    assert r["pool"] == ["w:sunhat", "w:umbrella", "w:scarf", "w:winterhat", "w:nightcap", "w:walks", "w:hops", "w:sleeps", "w:sun", "w:wind", "m:sunny", "m:windy", "m:hot"], r["pool"]
    assert r["session0"] == 0 and r["session"] == ["w:hops", "w:scarf"], (r["session0"], r["session"])
    assert r["empty"] == [True, False] and r["closed"] == 1 and r["gone"] == 0, (r["empty"], r["closed"], r["gone"])


@test
def langplus_gap_speech_pause_and_scoring(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); Rn._resetVisit(); const calls = [], said = [], out = {};
      boxes('zz', { 'w:sunhat': { b: 2, due: 0 }, 'w:scarf': { b: 3, n: 0, due: 0 }, 'w:walks': { b: 3, n: 1, due: 0 } });
      const store = { ...St, record: (c, k, o) => { calls.push([k, o.result, o.skill || null]); return St.record(c, k, o); } };
      const ctx = makeCtx({ store });
      const keysToAsk = ['w:hops', 'w:sunhat', 'w:scarf', 'w:walks'];
      out.noVoice = keysToAsk.map((k) => Gp.tileMode(ctx, k));
      Object.defineProperty(ctx, 'hasVoice', { get: () => true });          // a pretend voice that only writes down what it is asked to say
      ctx.say = (t) => { said.push(String(t)); return Promise.resolve(true); };
      out.withVoice = keysToAsk.map((k) => Gp.tileMode(ctx, k));
      const r1 = Gp.makeRound(ctx, 'w:sunhat'), r2 = Gp.makeRound(ctx, 'w:hops');
      out.rounds = [[r1.mode, r1.skill, r1.choices.length, r1.peek], [r2.mode, r2.skill, r2.choices.length]];
      const host = document.createElement('div'); document.body.appendChild(host);
      let stop = Rn.runRounds(host, ctx, [r1, r2], { title: 'Gap' });
      await wait(Gp.GAP_PAUSE_MS + 200);
      let pad = host.querySelector('[data-lp-gap]');
      out.gapLast = said.slice(); out.pad = [pad.getAttribute('aria-label'), pad.textContent, host.querySelector('.lp-gapround').dataset.lpGapmode, host.querySelectorAll('[data-lp-pick]').length];
      host.querySelector('[data-lp-pick="w:sunhat"]').click();
      out.afterRight = [calls.slice(), said.slice(-2), pad.textContent, pad.classList.contains('is-filled'), !host.querySelector('[data-lp-next="round"]').hidden];
      host.querySelector('[data-lp-next="round"]').click(); await wait(30);
      out.round2 = [host.querySelector('.lp-gapround').dataset.lpGapmode, host.querySelectorAll('.lp-soundtile').length, said[said.length - 1]];
      host.querySelector('.lp-soundtile .lp-speak').click();
      out.tileSays = ['salta', 'camina', 'duerme'].includes(said[said.length - 1]);
      const wrongBtn = Array.from(host.querySelectorAll('[data-lp-pick]')).find((b) => b.dataset.lpPick !== 'w:hops'), rightBtn = host.querySelector('[data-lp-pick="w:hops"]');
      wrongBtn.click();
      out.afterMiss = [rightBtn.classList.contains('lp-glow'), wrongBtn.disabled, host.querySelector('.lp-feedback').textContent.includes('Casi'), calls.length, said[said.length - 1]];
      rightBtn.click(); pad = host.querySelector('[data-lp-gap]');
      out.afterWrong = [calls.slice(), pad.textContent, said[said.length - 1]];
      stop();
      // A sentence whose first words are missing: the quiet moment comes first, then the rest is said.
      boxes('zz', { 'a:golden': { b: 5, due: 0 } }); said.length = 0;
      const r3 = Gp.makeRound(ctx, 'a:golden', { mode: 'text' }); out.round3 = [r3.skill, r3.choices.length];
      stop = Rn.runRounds(host, ctx, [r3], {});
      out.atOnce = said.slice(); await wait(Gp.GAP_PAUSE_MS + 200); out.gapFirst = said.slice();
      host.querySelector('.lp-replay').click(); await wait(Gp.GAP_PAUSE_MS + 200); out.replayed = said.slice();
      stop(); out.gone = host.children.length; host.remove(); wipe('zz'); return out;""")
    assert r["noVoice"] == ["text", "text", "text", "text"], f"no voice: always written tiles: {r['noVoice']}"
    assert r["withVoice"] == ["sound", "text", "text", "sound"], f"speaker tiles first, written in box 2, then taking turns from box 3: {r['withVoice']}"
    assert r["rounds"] == [["text", "r", 3, "The golden frog is wearing a sun hat."], ["sound", "l", 2]], r["rounds"]
    assert r["gapLast"] == ["La rana dorada lleva"], f"when the gap is last the voice just stops: {r['gapLast']}"
    assert r["pad"] == ["missing word", "", "text", 3], r["pad"]
    assert r["afterRight"] == [[["w:sunhat", "right", "r"]], ["¡Muy bien!", "La rana dorada lleva un sombrero."], "un sombrero", True, True], \
        f"a right answer is saved once and the whole sentence is said: {r['afterRight']}"
    assert r["round2"] == ["sound", 2, "La rana de cristal"], r["round2"]
    assert r["tileSays"] is True
    assert r["afterMiss"] == [True, True, True, 1, "salta"], f"a miss saves nothing yet, shows the right tile and says the word: {r['afterMiss']}"
    assert r["afterWrong"] == [[["w:sunhat", "right", "r"], ["w:hops", "wrong", "l"]], "salta", "salta"], r["afterWrong"]
    assert r["round3"] == ["r", 4], r["round3"]
    assert r["atOnce"] == [] and r["gapFirst"] == ["lleva un sombrero."], f"nothing is said for the gap itself: {r['atOnce']}, {r['gapFirst']}"
    assert r["replayed"] == ["lleva un sombrero.", "lleva un sombrero."], r["replayed"]
    assert r["gone"] == 0


@test
def langplus_gap_game_opens_from_its_tile(browser, base):
    """With the real Spanish file: the tile is there, an empty garden gets a kind card, and once two words have
    been met the game asks about them and saves the answer."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = ['gap'];")
    try:
        p = s.open()
        p.click("#openLanguage")
        p.wait_for_function("document.getElementById('laRoot').dataset.ready === '1' && window.__wfLangPlus && window.__wfLangPlus().ready", timeout=30000)
        st = p.evaluate("window.__wfLangPlus()")
        assert st["code"] == "es" and st["features"] == ["gap"], st
        assert p.evaluate("Array.from(document.querySelectorAll('#laPlusRoot .lp-tile')).map((b) => b.dataset.lpFeature)") == ["gap"]
        p.click('#laPlusRoot [data-lp-feature="gap"]')
        first = p.evaluate("({ open: window.__wfLangPlus().open, empty: !!document.querySelector('#laPlusRoot [data-lp-gapempty]'), run: !!document.querySelector('#laPlusRoot [data-lp-run]') })")
        assert first == {"open": "gap", "empty": True, "run": False}, first
        p.click("#laPlusRoot [data-lp-gapback]")
        assert p.evaluate("window.__wfLangPlus().open") is None
        p.evaluate("""async () => {
          const St = await import(new URL('js/langplus/store.js', document.baseURI).href);
          St.place('es', 'w:sunhat'); St.place('es', 'w:hops');
        }""")
        p.click('#laPlusRoot [data-lp-feature="gap"]')
        p.wait_for_selector("#laPlusRoot .lp-gapround", timeout=10000)
        shown = p.evaluate("""() => { const g = document.querySelector('#laPlusRoot .lp-gapround');
          return { key: g.dataset.lpKey, picks: g.querySelectorAll('[data-lp-pick]').length, pad: !!g.querySelector('[data-lp-gap]'), lang: g.querySelector('[data-lp-gapline]').lang,
                   dots: document.querySelectorAll('#laPlusRoot .lp-dots li').length }; }""")
        assert shown["key"] in ("w:sunhat", "w:hops") and shown["picks"] == 3 and shown["pad"] is True and shown["lang"] == "es" and shown["dots"] == 2, shown
        p.click(f'#laPlusRoot [data-lp-pick="{shown["key"]}"]')
        saved = p.evaluate("""async (key) => {
          const St = await import(new URL('js/langplus/store.js', document.baseURI).href);
          const pad = document.querySelector('#laPlusRoot [data-lp-gap]');
          return { n: St.item('es', key).n, ok: St.item('es', key).ok, filled: pad.classList.contains('is-filled'), text: pad.textContent.length > 0 };
        }""", shown["key"])
        assert saved == {"n": 1, "ok": 1, "filled": True, "text": True}, saved
        s.assert_no_console_errors(allow=("Failed to load resource",))  # a language may have no plus file yet
    finally:
        s.close()
