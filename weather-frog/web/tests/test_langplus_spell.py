"""Language Animals "plus", game 16: Spelling (js/langplus/spell.js).
The module is imported inside the app's own page and driven there with the real language files and a made-up
record of progress, so nothing depends on the real clock, on storage or on a voice being installed.
Run through tests/run_all.py:    python3 tests/run_all.py langplus_spell"""
from harness import test, Session

PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const Cx = await import(u('js/langplus/context.js'));
  const Rn = await import(u('js/langplus/runner.js'));
  const Sp = await import(u('js/langplus/spell.js'));
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const getJSON = async (p) => { try { const r = await fetch(u(p)); return r.ok ? await r.json() : null; } catch (e) { return null; } };
  const CODES = (await getJSON('data/lang/index.json')).languages;
  const mulberry = (a) => () => { a |= 0; a = (a + 0x6D2B79F5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
  // A record of progress that lives in this test only: boxes by key, the keys that are ready for review, and a
  // list of everything the game saved.
  const fakeStore = (boxes = {}, due = []) => {
    const saved = [];
    return { saved, boxes,
      item: (code, key) => ({ b: boxes[key] || 0 }), box: (code, key) => boxes[key] || 0,
      level: (code, key) => [0, 1, 2, 3, 4, 4][boxes[key] || 0],
      due: (code, keys) => keys.filter((k) => due.includes(k)),
      record: (code, key, o) => { saved.push([code, key, o.skill, o.result]); return { box: boxes[key] || 1, prevBox: boxes[key] || 0, promoted: false, level: 1, due: 0 }; },
      settings: () => ({ lang: 'es', mic: false, slow: false, peek: 'tap', newPerDay: 6, placed: {} }), addTime() {}, onChange: () => () => {} };
  };
  const ctxFor = async (code, { boxes, due, seed = 5, voice = false, plus } = {}) => {
    const content = await getJSON(`data/lang/${code}.json`);
    const ctx = Cx.makeContext({ code, content, plus: plus === undefined ? await getJSON(`data/lang/${code}.plus.json`) : plus, store: fakeStore(boxes, due), rand: mulberry(seed),
      weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['golden'], speech: null });
    Object.defineProperty(ctx, 'hasVoice', { get: () => voice });
    return ctx;
  };
  const letters = (parts) => parts.filter((p) => p.kind === 'letter' && !p.given).map((p) => p.t);
  const show = (parts) => parts.map((p) => (p.kind === 'fixed' ? '[' + p.t + ']' : p.given ? '(' + p.t + ')' : p.t)).join('|');
"""


def _run(browser, base, body, arg=None):
    """Opens the app (sample weather) and runs `body` (JavaScript that ends with `return ...`) after the prelude."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")  # no game files are asked for by the hub here
    try:
        p = s.open()
        return p.evaluate("async (arg) => {" + PRELUDE + body + "}", arg)
    finally:
        s.close()


@test
def langplus_spell_letters_are_what_a_reader_sees(browser, base):
    r = _run(browser, base, r"""
      const out = {};
      out.en = show(Sp.spellWord('the sun', 'en').parts);
      out.enSome = show(Sp.spellWord('some boots', 'en').parts);
      out.enAn = show(Sp.spellWord('an umbrella', 'en').parts);
      out.enBare = show(Sp.spellWord('a', 'en').parts);
      out.enApos = show(Sp.spellWord("you're welcome", 'en').parts);
      out.esEnye = letters(Sp.spellWord('la montaña', 'es').parts);
      out.esAccent = show(Sp.spellWord('el a\u0301rbol', 'es').parts);       // typed as a + combining accent
      out.esMulti = show(Sp.spellWord('un gorro de dormir', 'es').parts);
      out.esCount = [Sp.spellWord('un gorro de dormir', 'es').count, Sp.spellWord('un paraguas de hoja', 'es').count, Sp.spellWord('sí', 'es').count];
      out.frElide = show(Sp.spellWord("l'arc-en-ciel", 'fr').parts);
      out.ptNotArticle = show(Sp.spellWord('até logo', 'pt').parts);
      out.ru = letters(Sp.spellWord('со\u0301лнце', 'ru').parts);
      out.ruShort = letters(Sp.spellWord('чёрный', 'ru').parts);              // ё and й stay whole letters
      const he = Sp.spellWord('הַשֶּׁמֶשׁ', 'he');
      out.he = { tiles: letters(he.parts), plain: he.parts.map((p) => p.plain), joined: he.parts.map((p) => p.t).join('') === 'הַשֶּׁמֶשׁ'.normalize('NFC'),
        marks: he.parts.every((p) => /^\p{Script=Hebrew}\p{M}*$/u.test(p.t)), given: he.parts.some((p) => p.given) };
      out.plain = [Sp.plainOf('S'), Sp.plainOf('Ñ'), Sp.plainOf('á'), Sp.plainOf('שֶּׁ')];
      out.modes = [0, 1, 2, 3, 4, 5, 9, -1].map((b) => Sp.modeForBox(b));
      out.gaps = [2, 3].map((b) => Sp.gapsForBox(b));
      return out;""")
    assert r["en"] == "(t)|(h)|(e)|[ ]|s|u|n", r["en"]
    assert r["enSome"] == "(s)|(o)|(m)|(e)|[ ]|b|o|o|t|s" and r["enAn"].startswith("(a)|(n)|[ ]|u|m"), (r["enSome"], r["enAn"])
    assert r["enBare"] == "a", "an article with nothing after it is the word itself"
    assert r["enApos"] == "y|o|u|[']|r|e|[ ]|w|e|l|c|o|m|e", r["enApos"]
    assert r["esEnye"] == list("montaña") and len(r["esEnye"]) == 7, r["esEnye"]
    assert r["esAccent"] == "(e)|(l)|[ ]|á|r|b|o|l", r["esAccent"]
    assert r["esMulti"] == "(u)|(n)|[ ]|g|o|r|r|o|[ ]|d|e|[ ]|d|o|r|m|i|r", r["esMulti"]
    assert r["esCount"] == [13, 14, 2], r["esCount"]
    assert r["frElide"] == "(l)|[']|a|r|c|[-]|e|n|[-]|c|i|e|l", r["frElide"]
    assert r["ptNotArticle"] == "a|t|é|[ ]|l|o|g|o", r["ptNotArticle"]
    assert r["ru"] == list("солнце"), r["ru"]
    assert r["ruShort"] == list("чёрный"), r["ruShort"]
    he = r["he"]
    assert len(he["tiles"]) == 4 and he["plain"] == ["ה", "ש", "מ", "ש"], he   # logical order, first letter first
    assert he["joined"] and he["marks"] and not he["given"], he                  # points stay with their letter
    assert r["plain"] == ["s", "ñ", "á", "ש"], r["plain"]
    assert r["modes"] == ["copy", "copy", "missing", "missing", "scramble", "memory", "memory", "copy"], r["modes"]
    assert r["gaps"] == [1, 2], r["gaps"]


@test
def langplus_spell_rounds_grow_with_the_box(browser, base):
    r = _run(browser, base, r"""
      const out = {};
      const ctx = await ctxFor('es', { boxes: { 'w:sun': 1, 'w:moon': 2, 'w:star': 3, 'w:cloud': 4, 'w:rain': 5 } });
      const pick = (m) => ({ mode: m.mode, slots: m.slots.length, tiles: m.tiles.length, perSlot: m.mode === 'missing' ? m.slots.map((_, n) => m.tiles.filter((t) => t.slot === n).length) : null,
        lower: m.tiles.every((t) => t.t === t.t.toLowerCase()), shows: m.showsWord });
      for (const k of ['w:rainbow', 'w:sun', 'w:moon', 'w:star', 'w:cloud', 'w:rain']) out[k] = pick(Sp.makeModel(ctx, k));
      // From memory needs a sound or a picture: a word with no picture, on a device with no voice, is scrambled.
      const bare = (voice) => { const c = Cx.makeContext({ code: 'zz', content: { language: { code: 'zz', dir: 'ltr', voices: [] }, animals: {}, groups: [], moods: {}, phrases: [],
        words: [{ id: 'x', group: 'g', t: 'sol', en: 'sun', icon: null }, { id: 'y', group: 'g', t: 'mar', en: 'sea', icon: null }] }, store: fakeStore({ 'w:x': 5 }), rand: mulberry(3), speech: null });
        Object.defineProperty(c, 'hasVoice', { get: () => voice }); return c; };
      out.noCue = Sp.makeModel(bare(false), 'w:x').mode;
      out.withVoice = Sp.makeModel(bare(true), 'w:x').mode;
      out.tooLong = [Sp.makeModel(ctx, 'w:leafumbrella'), Sp.makeModel(ctx, 'a:golden'), Sp.makeModel(ctx, 'w:nothing'), Sp.eligible(ctx, 'w:leafumbrella'), Sp.eligible(ctx, 'w:sun')];
      out.round = (() => { const x = Sp.spellRound(ctx, 'w:sun'); return [x.key, x.skill, x.kind, x.mode, typeof x.mount, Sp.spellRound(ctx, 'w:leafumbrella')]; })();
      out.feature = [Sp.default.id, Sp.default.title, Sp.default.order, typeof Sp.default.mount, typeof Sp.default.makeRound, Sp.default.makeRound(ctx, 'w:sun').skill];
      // The gaps of a missing-letter round: the right letter is among the three, once.
      const mm = Sp.makeModel(ctx, 'w:star');
      out.gapChoices = mm.slots.map((part, n) => mm.tiles.filter((t) => t.slot === n && t.plain === mm.parts[part].plain).length);
      out.gapDistinct = mm.slots.map((_, n) => new Set(mm.tiles.filter((t) => t.slot === n).map((t) => t.plain)).size);
      return out;""")
    assert r["w:rainbow"]["mode"] == "copy" and r["w:rainbow"]["shows"] is True and r["w:rainbow"]["slots"] == r["w:rainbow"]["tiles"] == 8, r["w:rainbow"]   # "el arcoíris": the article is given, í is one letter
    assert r["w:sun"] == {"mode": "copy", "slots": 3, "tiles": 3, "perSlot": None, "lower": True, "shows": True}, r["w:sun"]
    assert r["w:moon"]["mode"] == "missing" and r["w:moon"]["perSlot"] == [3], r["w:moon"]            # box 2: one gap
    assert r["w:star"]["mode"] == "missing" and r["w:star"]["perSlot"] == [3, 3], r["w:star"]          # box 3: two gaps
    assert r["w:cloud"]["mode"] == "scramble" and r["w:cloud"]["slots"] == 4 and 4 <= r["w:cloud"]["tiles"] <= 6 and not r["w:cloud"]["shows"], r["w:cloud"]
    assert r["w:rain"]["mode"] == "memory" and r["w:rain"]["slots"] == 6 and 6 <= r["w:rain"]["tiles"] <= 10, r["w:rain"]
    assert r["noCue"] == "scramble" and r["withVoice"] == "memory", (r["noCue"], r["withVoice"])
    assert r["tooLong"] == [None, None, None, False, True], r["tooLong"]
    assert r["round"] == ["w:sun", "b", "spell", "copy", "function", None], r["round"]
    assert r["feature"] == ["spell", "Spelling", 16, "function", "function", "b"], r["feature"]
    assert r["gapChoices"] == [1, 1] and r["gapDistinct"] == [3, 3], (r["gapChoices"], r["gapDistinct"])


@test
def langplus_spell_scoring_for_no_miss_one_miss_and_repeated_misses(browser, base):
    r = _run(browser, base, r"""
      const out = {};
      const ctx = await ctxFor('es', { boxes: { 'w:sun': 4 } });
      const rightFor = (m) => m.tray().find((t) => t.plain === m.parts[m.slots[m.next]].plain);
      const wrongFor = (m) => m.tray().find((t) => t.plain !== m.parts[m.slots[m.next]].plain);
      // No miss.
      let m = Sp.makeModel(ctx, 'w:sun', { mode: 'scramble' }); const steps = [];
      while (!m.done) { const t = rightFor(m), x = m.tap(t.id); steps.push([x.ok, x.done, x.part]); }
      out.clean = [steps, m.result(), m.helped, m.tray().every((t) => !['s', 'o', 'l'].includes(t.plain)), m.tap(0).ignored];
      // One miss: the tile goes back, the round is "helped", nothing pulses.
      m = Sp.makeModel(ctx, 'w:sun', { mode: 'scramble' });
      const before = m.tray().length, w = wrongFor(m), miss = m.tap(w.id);
      out.oneMiss = [miss.ok, miss.pulse, m.next, m.tray().length === before, m.helped];
      while (!m.done) m.tap(rightFor(m).id);
      out.oneMissResult = m.result();
      // A second miss on the same letter: the right tile pulses. A miss on a later letter starts counting again.
      m = Sp.makeModel(ctx, 'w:sun', { mode: 'scramble' });
      m.tap(wrongFor(m).id); const second = m.tap(wrongFor(m).id), want = rightFor(m);
      out.twoMisses = [second.ok, second.pulse === want.id, m.next];
      m.tap(want.id);
      const later = m.tap(wrongFor(m).id);
      out.nextLetter = [later.pulse, m.next];
      while (!m.done) m.tap(rightFor(m).id);
      out.twoMissResult = m.result();
      // Capital or small, the same letter: the first letter of the word takes a tile whatever the case.
      const cap = Sp.makeModel(Cx.makeContext({ code: 'zz', content: { language: { code: 'zz', dir: 'ltr', voices: [] }, animals: {}, groups: [], moods: {}, phrases: [],
        words: [{ id: 'x', group: 'g', t: 'Sol', en: 'sun', icon: null }, { id: 'y', group: 'g', t: 'mar', en: 'sea', icon: null }] }, store: fakeStore(), rand: mulberry(3), speech: null }), 'w:x', { mode: 'copy' });
      out.cap = [cap.tiles.map((t) => t.t).sort().join(''), cap.tap(cap.tray().find((t) => t.plain === 's').id).ok, cap.parts[0].t];
      // Peeking at the word in "from memory" turns the answer into "helped".
      const mem = Sp.makeModel(await ctxFor('es', { boxes: { 'w:sun': 5 } }), 'w:sun');
      mem.peek(); while (!mem.done) mem.tap(rightFor(mem).id);
      out.peeked = [mem.mode, mem.result()];
      return out;""")
    steps, result, helped, used_up, after = r["clean"]
    assert [s[0] for s in steps] == [True, True, True] and [s[1] for s in steps] == [False, False, True], steps
    assert result == "right" and helped is False and used_up and after is True, r["clean"]
    assert r["oneMiss"] == [False, None, 0, True, True] and r["oneMissResult"] == "helped", (r["oneMiss"], r["oneMissResult"])
    assert r["twoMisses"] == [False, True, 0], r["twoMisses"]
    assert r["nextLetter"] == [None, 1] and r["twoMissResult"] == "helped", (r["nextLetter"], r["twoMissResult"])
    assert r["cap"] == ["los", True, "S"], r["cap"]
    assert r["peeked"] == ["memory", "helped"], r["peeked"]


@test
def langplus_spell_extra_letters_never_make_a_second_word(browser, base):
    """Every language, every word that can be spelled, several mixes: with the tiles on the tray no other word of
    the language can be built, unless the word's own letters already hold it. The check here is worked out again
    from the tiles, not with the game's own sums."""
    r = _run(browser, base, r"""
      const bad = [], seen = {};
      const count = (list) => { const m = {}; for (const x of list) m[x] = (m[x] || 0) + 1; return m; };
      const inside = (a, b) => Object.keys(a).every((k) => (b[k] || 0) >= a[k]);
      for (const code of CODES) {
        const ctx = await ctxFor(code, { plus: null });
        const words = ctx.keys('w').map((k) => ({ k, plains: Sp.spellWord(ctx.get(k).t, code).parts.filter((p) => p.kind === 'letter' && !p.given).map((p) => p.plain) }));
        let rounds = 0, extras = 0;
        for (const c of Sp.candidates(ctx)) {
          const me = words.find((w) => w.k === c.key), own = count(me.plains);
          for (const mode of ['scramble', 'memory']) for (const seed of [1, 2, 3]) {
            const m = Sp.makeModel(ctx, c.key, { mode, rand: mulberry(seed * 77 + rounds) });
            if (!m) { bad.push([code, c.key, 'no model']); continue; }
            rounds++;
            const tiles = count(m.tiles.map((t) => t.plain));
            if (!inside(own, tiles)) bad.push([code, c.key, 'letters missing']);
            const more = m.tiles.length - me.plains.length; extras += more;
            if (more < 0 || more > (mode === 'memory' ? 4 : 2)) bad.push([code, c.key, mode, 'extras', more]);
            for (const w of words) {
              if (w.k === c.key || w.plains.join('|') === me.plains.join('|') || !w.plains.length) continue;
              const need = count(w.plains);
              if (inside(need, tiles) && !inside(need, own)) bad.push([code, c.key, mode, 'also builds', w.k]);
            }
          }
          // Missing letter: a wrong choice never turns the word into another word.
          const mm = Sp.makeModel(ctx, c.key, { mode: 'missing', gaps: 2, rand: mulberry(rounds) });
          const lp = []; mm.parts.forEach((p, i) => { if (p.kind === 'letter' && !p.given) lp.push(i); });
          mm.slots.forEach((part, n) => {
            for (const t of mm.tiles.filter((x) => x.slot === n && x.plain !== mm.parts[part].plain)) {
              const tried = me.plains.slice(); tried[lp.indexOf(part)] = t.plain;
              if (words.some((w) => w.plains.join('|') === tried.join('|'))) bad.push([code, c.key, 'gap makes', tried.join('')]);
            }
          });
        }
        seen[code] = [rounds, extras > 0];
      }
      return { bad: bad.slice(0, 12), seen, codes: CODES };""")
    assert r["bad"] == [], r["bad"]
    assert set(r["seen"]) == set(r["codes"]) and all(n > 100 and some for n, some in r["seen"].values()), r["seen"]


@test
def langplus_spell_is_there_for_every_language_and_picks_met_words_shortest_first(browser, base):
    r = _run(browser, base, r"""
      const out = { langs: {} };
      for (const code of CODES) {
        const ctx = await ctxFor(code, { plus: null });
        const keys = Sp.sessionKeys(ctx), cand = Sp.candidates(ctx);
        out.langs[code] = [Sp.default.available(ctx), cand.length, keys.length, keys.every((k) => !!Sp.spellRound(ctx, k)), cand.every((c) => c.count >= 2 && c.count <= 12),
          keys.map((k) => cand.find((c) => c.key === k).count), keys.map((k) => Sp.makeModel(ctx, k).mode)];
      }
      // Met words only when there are enough of them; those ready for review first; shortest first within each.
      const boxes = { 'w:rainbow': 1, 'w:sun': 2, 'w:moon': 2, 'w:storm': 3, 'w:cloud': 1, 'w:wind': 1, 'w:fog': 4, 'w:leafumbrella': 2 };
      const ctx = await ctxFor('en', { boxes, due: ['w:storm', 'w:fog', 'w:rainbow'] });
      out.met = Sp.sessionKeys(ctx);
      out.small = Sp.sessionKeys(ctx, { size: 2 });
      // Only two words met: up to three words not met yet come along, shortest first, as "Look and copy".
      const few = await ctxFor('en', { boxes: { 'w:rainbow': 1, 'w:sun': 2 } });
      out.few = Sp.sessionKeys(few); out.fewModes = out.few.map((k) => Sp.makeModel(few, k).mode);
      out.fewCounts = out.few.map((k) => Sp.candidates(few).find((c) => c.key === k).count);
      // A language with nothing that can be spelled has no Spelling tile.
      const none = Cx.makeContext({ code: 'zz', content: { language: { code: 'zz', dir: 'ltr', voices: [] }, animals: {}, groups: [], moods: {}, phrases: [],
        words: [{ id: 'x', group: 'g', t: 'a', en: 'a', icon: null }] }, store: fakeStore(), speech: null });
      out.none = [Sp.default.available(none), Sp.sessionKeys(none)];
      return out;""")
    for code, (available, cands, picked, all_rounds, in_range, counts, modes) in r["langs"].items():
        assert available is True and cands >= 40, (code, available, cands)
        assert picked == 3 and all_rounds and in_range, (code, picked)          # nothing met yet: three first words
        assert counts == sorted(counts) and modes == ["copy"] * 3, (code, counts, modes)
    assert r["met"] == ["w:fog", "w:storm", "w:rainbow", "w:wind", "w:cloud", "w:sun"], r["met"]
    assert r["small"] == ["w:fog", "w:storm"], r["small"]
    assert r["few"][:2] == ["w:sun", "w:rainbow"] or r["few"][:2] == ["w:rainbow", "w:sun"], r["few"]
    assert len(r["few"]) == 5 and r["fewModes"][2:] == ["copy"] * 3 and r["fewCounts"][2:] == sorted(r["fewCounts"][2:]), (r["few"], r["fewModes"], r["fewCounts"])
    assert r["none"] == [False, []], r["none"]


@test
def langplus_spell_english_patterns_are_pointed_out(browser, base):
    r = _run(browser, base, r"""
      const out = {};
      const plus = await getJSON('data/lang/en.plus.json');
      const ctx = await ctxFor('en', { boxes: { 'w:moon': 2, 'w:rock': 3 } });
      out.ids = plus.sounds.map((s) => s.id);
      // Every word a pattern lists holds the pattern's letters.
      out.missing = [];
      for (const s of plus.sounds) for (const k of s.words) if (Sp.patternFor(ctx, k).length !== s.letters.length && !plus.sounds.some((o) => o !== s && o.words.includes(k))) out.missing.push([s.id, k]);
      const lettersAt = (m) => Array.from(m.pattern).sort((a, b) => a - b).map((i) => m.parts[i].t).join('');
      out.shoes = lettersAt(Sp.makeModel(ctx, 'w:shoes'));
      out.nine = [lettersAt(Sp.makeModel(ctx, 'w:nine')), Array.from(Sp.makeModel(ctx, 'w:nine').pattern)];
      out.sun = Sp.makeModel(ctx, 'w:sun').pattern.size;
      // Missing letter: the gaps fall on the pattern first ("the m__n" at two gaps, one of the two at one gap).
      const one = Sp.makeModel(ctx, 'w:moon'), two = Sp.makeModel(ctx, 'w:rock');
      out.moon = [one.mode, one.slots.length, one.slots.every((i) => one.pattern.has(i))];
      out.rock = [two.mode, two.slots.map((i) => two.parts[i].t).join('')];
      return out;""")
    assert set(r["ids"]) >= {"sh", "th", "ee", "oo", "ai", "ay", "silente", "ck", "ow", "ou"}, r["ids"]
    assert r["missing"] == [], r["missing"]
    assert r["shoes"] == "sh" and r["nine"] == ["e", [3]] and r["sun"] == 0, (r["shoes"], r["nine"], r["sun"])
    assert r["moon"] == ["missing", 1, True] and r["rock"] == ["missing", "ck"], (r["moon"], r["rock"])


@test
def langplus_spell_on_screen_tiles_lock_wobble_and_save_skill_b(browser, base):
    r = _run(browser, base, r"""
      const out = {};
      const host = document.createElement('div'); document.body.appendChild(host);
      const play = async (code, key, boxes, how) => {
        const ctx = await ctxFor(code, { boxes });
        host.textContent = '';
        const stop = Rn.runRounds(host, ctx, [Sp.spellRound(ctx, key)], { title: 'Spelling', onDone() {} });
        const root = host.querySelector('.lp-spell');
        const got = await how(root, ctx);
        stop();
        return { got, saved: ctx.store.saved };
      };
      const want = (root) => { const now = root.querySelector('.lp-spell-cell.is-now'); return now ? Number(now.dataset.lpPart) : -1; };
      const tiles = (root) => Array.from(root.querySelectorAll('.lp-spell-tile:not(.is-used)'));
      const word = (root) => Array.from(root.querySelectorAll('.lp-spell-line .lp-spell-cell')).map((c) => c.textContent || '_').join('');
      const tapRight = (root, parts) => { const p = parts[want(root)]; const b = tiles(root).find((x) => Sp.plainOf(x.textContent) === p.plain); b.click(); };
      const tapWrong = (root, parts) => { const p = parts[want(root)]; const b = tiles(root).find((x) => Sp.plainOf(x.textContent) !== p.plain); b.click(); return b; };

      // English, look and copy, no miss: the article is already there, each tile locks, saved as "right".
      out.copy = await play('en', 'w:sun', { 'w:sun': 1 }, async (root, ctx) => {
        const parts = Sp.spellWord(ctx.get('w:sun').t, 'en').parts, seen = [root.dataset.lpSpell, word(root), root.querySelector('[data-lp-spell-word]').hidden, tiles(root).length];
        const tall = Math.min(...Array.from(root.querySelectorAll('.lp-spell-tile')).map((b) => b.getBoundingClientRect().height));
        tapRight(root, parts); seen.push(word(root), root.querySelectorAll('.is-locked').length, tiles(root).length);
        tapRight(root, parts); tapRight(root, parts);
        await wait(50);
        seen.push(word(root), tiles(root).length, root.querySelector('.lp-spell-line').dir, tall);
        return seen;
      });
      // Spanish, scrambled, two misses on the first letter: wobble, then the right tile pulses; saved as "helped".
      out.miss = await play('es', 'w:moon', { 'w:moon': 4 }, async (root, ctx) => {
        const parts = Sp.spellWord(ctx.get('w:moon').t, 'es').parts, seen = [root.dataset.lpSpell, word(root)];
        const b = tapWrong(root, parts);
        seen.push(b.classList.contains('lp-spell-wobble') || b.classList.contains('lp-spell-fade'), b.classList.contains('is-used'), word(root), root.querySelectorAll('.lp-spell-pulse').length);
        tapWrong(root, parts);
        const glow = root.querySelector('.lp-spell-pulse');
        seen.push(!!glow && Sp.plainOf(glow.textContent) === parts[want(root)].plain);
        const text = root.textContent + ' ' + root.innerHTML;
        seen.push(/wrong|mistake|incorrect|✗|✘|❌|✖|\b\d+\s*(of|\/)\s*\d+/i.test(text));
        while (want(root) >= 0) tapRight(root, parts);
        await wait(50);
        seen.push(word(root));
        return seen;
      });
      // Hebrew: the word and the tray run right to left, and the points stay on their letters.
      out.he = await play('he', 'w:sun', { 'w:sun': 1 }, async (root, ctx) => {
        const parts = Sp.spellWord(ctx.get('w:sun').t, 'he').parts;
        const seen = [root.querySelector('.lp-spell-line').dir, root.querySelector('.lp-spell-tray').dir, root.querySelector('.lp-spell-line').lang, tiles(root).length === parts.filter((p) => p.kind === 'letter').length];
        const first = root.querySelector('.lp-spell-line .lp-spell-cell'), last = root.querySelector('.lp-spell-line .lp-spell-cell:last-child');
        seen.push(first.classList.contains('is-now'), first.getBoundingClientRect().left > last.getBoundingClientRect().left);
        while (want(root) >= 0) tapRight(root, parts);
        await wait(50);
        seen.push(word(root) === ctx.get('w:sun').t.normalize('NFC'));
        return seen;
      });
      // From memory: the word is hidden until "Peek at the word", and peeking makes it "helped". A typed letter works too.
      out.memory = await play('en', 'w:rain', { 'w:rain': 5 }, async (root, ctx) => {
        const seen = [root.dataset.lpSpell, root.querySelector('[data-lp-spell-word]').hidden, word(root)];
        root.querySelector('[data-lp-spell-peek]').click();
        seen.push(root.querySelector('[data-lp-spell-word]').hidden, root.querySelector('[data-lp-spell-peek]').getAttribute('aria-expanded'));
        for (const ch of 'rain') root.dispatchEvent(new KeyboardEvent('keydown', { key: ch, bubbles: true }));
        await wait(50);
        seen.push(word(root));
        return seen;
      });
      host.remove();
      return out;""")
    c = r["copy"]
    assert c["got"][:4] == ["copy", "the ___", False, 3], c["got"]
    assert c["got"][4:7] == ["the s__", 1, 2], c["got"]
    assert c["got"][7:10] == ["the sun", 0, "ltr"] and c["got"][10] >= 48, c["got"]
    assert c["saved"] == [["en", "w:sun", "b", "right"]], c["saved"]
    m = r["miss"]
    assert m["got"][:2] == ["scramble", "la ____"], m["got"]
    assert m["got"][2:6] == [True, False, "la ____", 0], m["got"]      # it wobbled, went back, nothing filled, no glow yet
    assert m["got"][6] is True and m["got"][7] is False and m["got"][8] == "la luna", m["got"]
    assert m["saved"] == [["es", "w:moon", "b", "helped"]], m["saved"]
    h = r["he"]
    assert h["got"] == ["rtl", "rtl", "he", True, True, True, True], h["got"]
    assert h["saved"] == [["he", "w:sun", "b", "right"]], h["saved"]
    mem = r["memory"]
    assert mem["got"] == ["memory", True, "the ____", False, "true", "the rain"], mem["got"]
    assert mem["saved"] == [["en", "w:rain", "b", "helped"]], mem["saved"]
