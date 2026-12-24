"""Language Animals "plus", game 12: Sound Guide and Letters (js/langplus/sounds.js).
The module is imported inside the app's own page and driven there with small made-up languages: one written in
our letters with its own "plus" sounds, one in Russian letters and one in Hebrew letters. None has a voice on the
test machine, so nothing is spoken and the cards show the sound guides in large letters. Expected values were
worked out by hand. Run through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_sounds"""
from harness import test, Session

# Shared by every check: the modules, a clean slate, and the made-up languages.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Rn = await import(u('js/langplus/runner.js'));
  const Sn = await import(u('js/langplus/sounds.js'));
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const raw = (code) => JSON.parse(localStorage.getItem(St.progressKey(code)));
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const W = (id, group, t, icon, tr) => ({ id, group, t, en: 'en ' + id, say: 'say ' + id, icon, ...(tr ? { tr } : {}) });
  const rest = { animals: { frog: { t: 'la rana', en: 'the frog', say: 'la RA-na' } }, groups: [{ id: 'g1', t: 'Uno', en: 'One' }, { id: 'g2', t: 'Dos', en: 'Two' }],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } },
    phrases: [{ id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  // Written in our letters.
  const latin = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] }, ...rest,
    words: [W('nino', 'g1', 'el niño', 'dots:1'), W('nina', 'g1', 'la niña', 'dots:2'), W('rain', 'g1', 'la lluvia', 'wx:rain'),
            W('star', 'g1', 'la estrella', 'wx:star'), W('sun', 'g2', 'el sol', 'wx:sun'), W('moon', 'g2', 'la luna', 'wx:moon')] };
  const latinPlus = { version: 1, code: 'zz', sounds: [
    { id: 'enye', letters: 'ñ', like: 'ny in canyon', words: ['w:nino', 'w:nina', 'w:nothing'] },
    { id: 'll', letters: 'll', like: 'y in yes', words: ['w:rain', 'w:star'] },
    { id: 'bad', letters: '', like: 'x', words: ['w:sun'] }, { letters: 'q', like: 'no id' },
    { id: 'solo', letters: 's', words: ['w:sun', 'w:star', 'w:moon', 'w:rain'] }] };
  // Written in Russian letters (the stress mark is a sign of its own after the vowel).
  const russian = { version: 1, language: { code: 'zr', en: 'Testrussian', own: 'Test', dir: 'ltr', voices: ['zr'] }, ...rest,
    words: [W('sun', 'g1', 'со\u0301лнце', 'wx:sun', 'solntse'), W('snow', 'g1', 'снег', 'wx:snow', 'sneg'), W('moon', 'g1', 'луна\u0301', 'wx:moon', 'luna'),
            W('cloud', 'g2', 'о\u0301блако', 'wx:cloud', 'oblako'), W('one', 'g2', 'оди\u0301н', 'dots:1', 'odin'), W('hat', 'g2', 'шля\u0301па', null, 'shlyapa'),
            W('scarf', 'g2', 'Шарф', 'dots:2', 'sharf'), W('ok', 'g2', 'ok', null)] };
  const russianPlus = { version: 1, code: 'zr', sounds: [{ id: 'sh', letters: 'ш', like: 'sh in ship', words: ['w:hat'] }, { id: 'o', letters: 'о', like: 'o in more', words: ['w:cloud'] }] };
  // Written in Hebrew letters, with vowel points: the sun, the moon, black, white.
  const SUN = '\u05D4\u05B7\u05E9\u05B6\u05BC\u05C1\u05DE\u05B6\u05E9\u05C1', MOON = '\u05D4\u05B7\u05D9\u05B8\u05BC\u05E8\u05B5\u05D7\u05B7';
  const BLACK = '\u05E9\u05B8\u05C1\u05D7\u05B9\u05E8', WHITE = '\u05DC\u05B8\u05D1\u05B8\u05DF';
  const hebrew = { version: 1, language: { code: 'zh', en: 'Testhebrew', own: 'Test', dir: 'rtl', voices: ['zh'] }, ...rest,
    words: [W('sun', 'g1', SUN, 'wx:sun', 'ha-shemesh'), W('moon', 'g1', MOON, 'wx:moon', 'ha-yareakh'), W('black', 'g2', BLACK, 'swatch:#1b1b1b', 'shakhor'), W('white', 'g2', WHITE, 'swatch:#ffffff', 'lavan')] };
  const hebrewPlus = { version: 1, code: 'zh', sounds: [{ id: 'shin', letters: '\u05E9\u05C1', like: 'sh' }, { id: 's', letters: '\u05E9', like: 's or sh' }, { id: 'sin', letters: '\u05E9\u05C2', like: 's' }] };
  let seed = 7; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const makeCtx = (content, plus, extra = {}) => Cx.makeContext({ code: content.language.code, content, plus, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null, ...extra });
  const F = (t, l) => { const f = Sn.findLetters(t, l); return f && [f.start, f.end, f.match, f.before + f.match + f.after === t.normalize('NFC')]; };
  const L = (t) => { const f = Sn.firstLetter(t); return f && [f.plain, f.at, f.end]; };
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
def langplus_sounds_highlight_positions(browser, base):
    r = _run(browser, base, r"""
      const out = {};
      out.accent = [F('la niña', 'ñ'), F('nin\u0303a', 'ñ'), F('nin\u0303a', 'n'), F('el arcoíris', 'í'), F('el arcoíris', 'i'), F('Ñandú', 'ñ'), F('la lluvia', 'LL')];
      out.russian = [F('со\u0301лнце', 'о'), F('со\u0301лнце', 'лн'), F('чёрный', 'е'), F('чёрный', 'ё'), F('Шарф', 'ш')];
      out.hebrew = [F(SUN, '\u05E9'), F(SUN, '\u05E9\u05C1'), F(SUN, '\u05E9\u05C2'), F(SUN, '\u05DE'), F(BLACK, '\u05E9\u05C1')];
      out.several = [F('шля\u0301па', 'Ш ш'), F('la chica', 'tch, ch'), F('la chica', 'x / la')];
      out.none = [F('sol', ''), F('sol', 'x'), F('', 'a'), F('sol', null), F('sol', '   ')];
      out.first = [L('¡hola!'), L(SUN), L('О\u0301блако'), L('123'), L('  la luna')];
      out.clusters = Sn.clusters(SUN).map((c) => [c.at, c.end, c.marks.length]);
      // On the page: the marked letters sit in a <mark> inside the word, which keeps its language and direction.
      const ctx = makeCtx(hebrew, null); const el = Sn.markedText(ctx, SUN, Sn.findLetters(SUN, '\u05E9'));
      out.dom = [el.tagName, el.lang, el.dir, el.querySelector('mark').textContent === SUN.normalize('NFC').slice(2, 6), el.textContent === SUN.normalize('NFC'), el.querySelectorAll('mark').length];
      const plain = Sn.markedText(ctx, SUN, null); out.plain = [plain.querySelectorAll('mark').length, plain.textContent === SUN.normalize('NFC')];
      return out;""")
    assert r["accent"] == [[5, 6, "ñ", True], [2, 3, "ñ", True], [0, 1, "n", True], [7, 8, "í", True], [9, 10, "i", True], [0, 1, "Ñ", True], [3, 5, "ll", True]], \
        f"an accented letter is its own letter, however the file wrote it; capitals and small letters alike: {r['accent']}"
    assert r["russian"] == [[1, 3, "о\u0301", True], [3, 5, "лн", True], None, [1, 2, "ё", True], [0, 1, "Ш", True]], \
        f"a Russian vowel is marked together with its stress mark: {r['russian']}"
    sun = "\u05D4\u05B7\u05E9\u05B6\u05BC\u05C1\u05DE\u05B6\u05E9\u05C1"
    assert r["hebrew"][0] == [2, 6, sun[2:6], True] and r["hebrew"][1] == [2, 6, sun[2:6], True], f"a Hebrew letter is marked with its points: {r['hebrew']}"
    assert r["hebrew"][2] is None, "sin (the dot on the left) is not found in a word that has only shin"
    assert r["hebrew"][3] == [6, 8, sun[6:8], True] and r["hebrew"][4][:2] == [0, 3], r["hebrew"]
    assert r["several"] == [[0, 1, "ш", True], [3, 5, "ch", True], [0, 2, "la", True]], r["several"]
    assert r["none"] == [None, None, None, None, None], r["none"]
    assert r["first"] == [["h", 1, 2], ["\u05D4", 0, 2], ["о", 0, 2], None, ["l", 2, 3]], r["first"]
    assert r["clusters"] == [[0, 2, 1], [2, 6, 3], [6, 8, 1], [8, 10, 1]], r["clusters"]
    assert r["dom"] == ["BDI", "zh", "rtl", True, True, 1], r["dom"]
    assert r["plain"] == [0, True], r["plain"]


@test
def langplus_sounds_fallback_letters_for_other_scripts(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); wipe('zr'); wipe('zh'); const Ft = Sn.default, out = {};
      out.shape = [Ft.id, Ft.title, Ft.order, Ft.icon, typeof Ft.mount, typeof Ft.makeRound];
      const ru = makeCtx(russian, null), he = makeCtx(hebrew, null), la = makeCtx(latin, null);
      out.script = [Sn.isNonLatin(ru), Sn.isNonLatin(he), Sn.isNonLatin(la)];
      out.ru = Sn.letterList(ru).map((l) => [l.letter, l.words]);
      out.he = Sn.letterList(he).map((l) => [l.letter, l.words]);
      out.la = Sn.letterList(la).length;
      out.cards = Sn.cards(ru).map((c) => [c.id, c.key, c.letters, c.like, c.words, c.met]);
      out.heCards = Sn.cards(he).map((c) => c.id);
      out.available = [Ft.available(ru), Ft.available(he), Ft.available(la), Ft.available(makeCtx(latin, latinPlus)),
                       Ft.available(makeCtx(latin, { version: 1, code: 'zz', sounds: [] })), Ft.available(makeCtx(latin, { version: 1, code: 'zz', sounds: [{ id: 'bad', letters: '' }, { letters: 'q' }] })),
                       Ft.available(makeCtx(latin, { version: 1, code: 'zz' })), Ft.available(null)];
      // The plus file's sounds win over the first letters.
      out.withPlus = Sn.cards(makeCtx(russian, russianPlus)).map((c) => [c.id, c.key]);
      // On the page: a first-letter card has no "sounds like" line and saves nothing.
      const host = document.createElement('div'); document.body.appendChild(host);
      const un = Ft.mount(host, ru); const q = (s) => host.querySelector(s);
      out.card = [q('.sn-card').getAttribute('data-sn-card'), q('.sn-letters').textContent, q('.sn-letters .lp-t').lang, !!q('[data-sn="like"]'), q('[data-sn="grownup"]').textContent,
                  host.querySelectorAll('.sn-examples li').length, q('.sn-examples mark').textContent, q('.sn-examples .la-tr').textContent,
                  !!q('[data-sn="game"]'), !!q('[data-sn="wait"]'), host.querySelectorAll('.lp-dots li').length];
      q('[data-sn="next"]').click(); out.second = q('.sn-card').getAttribute('data-sn-card');
      out.saved = localStorage.getItem(St.progressKey('zr'));
      un(); host.remove();
      return out;""")
    assert r["shape"] == ["sounds", "Sounds and Letters", 12, "animal:alala", "function", "function"], r["shape"]
    assert r["script"] == [True, True, False], r["script"]
    assert r["ru"] == [["с", ["w:sun", "w:snow"]], ["л", ["w:moon"]], ["о", ["w:cloud", "w:one"]], ["ш", ["w:hat", "w:scarf"]]], \
        f"the different first letters, in the order they first come (a capital is the same letter; a word in our letters is left out): {r['ru']}"
    assert r["he"] == [["\u05D4", ["w:sun", "w:moon"]], ["\u05E9", ["w:black"]], ["\u05DC", ["w:white"]]], r["he"]
    assert r["la"] == 0, "a language written in our letters has no first-letter cards"
    assert r["cards"] == [["letter:с", None, "с", "", ["w:sun", "w:snow"], False], ["letter:л", None, "л", "", ["w:moon"], False],
                          ["letter:о", None, "о", "", ["w:cloud", "w:one"], False], ["letter:ш", None, "ш", "", ["w:hat", "w:scarf"], False]], r["cards"]
    assert r["heCards"] == ["letter:\u05D4", "letter:\u05E9", "letter:\u05DC"], r["heCards"]
    assert r["available"] == [True, True, False, True, False, False, False, False], \
        f"without plus.sounds only a language in other letters gets the game: {r['available']}"
    assert r["withPlus"] == [["sh", "s:sh"], ["o", "s:o"]], r["withPlus"]
    assert r["card"] == ["letter:с", "с", "zr", False, "Read these aloud together.", 2, "с", "solntse", False, True, 4], r["card"]
    assert r["second"] == "letter:л"
    assert r["saved"] is None, "first-letter cards have no sound to save under: nothing is saved"


@test
def langplus_sounds_card_order_and_seen(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}, t = new Date(2026, 11, 24, 10).getTime();
      const calls = []; const store = { ...St, record: (c, k, o) => { calls.push([k, o.result, o.skill || null]); return St.record(c, k, o); } };
      let closed = 0; const ctx = makeCtx(latin, latinPlus, { store, close: () => { closed++; } });
      const view = () => Sn.cards(ctx).map((c) => [c.id, c.key, c.words, c.met]);
      out.fresh = view();
      St.record('zz', 'w:moon', { result: 'seen', now: t }); out.one = view();
      St.record('zz', 'w:star', { result: 'seen', now: t }); out.two = view();
      wipe('zz');
      // On the page, with no voice: the sound guides in large letters and the line for the grown-up.
      const host = document.createElement('div'); document.body.appendChild(host);
      const un = Sn.default.mount(host, ctx); const q = (s) => host.querySelector(s), qa = (s) => Array.from(host.querySelectorAll(s));
      out.card = [q('.sn-card').getAttribute('data-sn-card'), q('h2').textContent, q('.sn-letters').textContent, q('.sn-letters .lp-t').lang, q('[data-sn="like"]').textContent,
                  q('[data-sn="grownup"]').textContent, qa('.sn-examples li').map((li) => li.getAttribute('data-sn-word')), qa('.sn-examples mark').map((m) => m.textContent),
                  q('.sn-examples .lp-t').textContent, q('.sn-examples .lp-guidebig').textContent, qa('.la-speak').length];
      out.nav = [qa('.lp-dots li').length, q('.lp-dots').getAttribute('aria-label'), !!q('[data-sn="prev"]'), !!q('[data-sn="next"]'), !!q('[data-sn="game"]'), !!q('[data-sn="wait"]')];
      out.english = [qa('.sn-examples .la-en').map((e) => e.hidden), q('[data-sn="peek"]').getAttribute('aria-expanded')];
      q('[data-sn="peek"]').click();
      out.peeked = [qa('.sn-examples .la-en').map((e) => [e.hidden, e.textContent]), q('[data-sn="peek"]').getAttribute('aria-expanded')];
      out.c1 = calls.slice(); out.item = [raw('zz').items['s:enye'].b, raw('zz').items['s:enye'].seen, raw('zz').items['s:enye'].n];
      q('[data-sn="next"]').click();
      out.second = [q('.sn-card').getAttribute('data-sn-card'), qa('.sn-examples mark').map((m) => m.textContent), q('.lp-dots').getAttribute('aria-label')];
      q('[data-sn="prev"]').click(); q('[data-sn="next"]').click(); q('[data-sn="next"]').click();
      out.third = [q('.sn-card').getAttribute('data-sn-card'), !!q('[data-sn="like"]'), !!q('[data-sn="next"]'), qa('.sn-examples li').length];
      out.calls = calls.slice();                              // each card once in a visit, however often it is turned to
      q('[data-sn="done"]').click(); out.closed = closed;
      un(); un(); out.gone = host.children.length; host.remove();
      out.wrong = calls.filter((c) => c[1] !== 'seen').length;
      // "Show English: always" (a grown-up's choice): the English is there from the start and there is no peek button.
      St.setSetting('peek', 'always'); const host2 = document.createElement('div'); document.body.appendChild(host2);
      const un2 = Sn.default.mount(host2, ctx);
      out.always = [Array.from(host2.querySelectorAll('.sn-examples .la-en')).map((e) => e.hidden), !!host2.querySelector('[data-sn="peek"]')];
      un2(); host2.remove(); wipe('zz');
      return out;""")
    assert r["fresh"] == [["enye", "s:enye", ["w:nino", "w:nina"], False], ["ll", "s:ll", ["w:rain", "w:star"], False], ["solo", "s:solo", ["w:sun", "w:star", "w:moon"], False]], \
        f"file order, entries without an id or letters dropped, unknown words dropped, three examples at most: {r['fresh']}"
    assert r["one"] == [["solo", "s:solo", ["w:moon", "w:sun", "w:star"], True], ["enye", "s:enye", ["w:nino", "w:nina"], False], ["ll", "s:ll", ["w:rain", "w:star"], False]], \
        f"a sound with a word the child has met comes first, and that word leads its examples: {r['one']}"
    assert r["two"] == [["ll", "s:ll", ["w:star", "w:rain"], True], ["solo", "s:solo", ["w:star", "w:moon", "w:sun"], True], ["enye", "s:enye", ["w:nino", "w:nina"], False]], r["two"]
    assert r["card"] == ["enye", "Sounds and Letters", "ñ", "zz", "Sounds like ny in canyon", "Read these aloud together.", ["w:nino", "w:nina"], ["ñ", "ñ"],
                         "el niño", "Say it like this: say nino", 0], r["card"]
    assert r["nav"] == [3, "Sound 1 of 3", False, True, False, False], f"no letter game for a language in our letters: {r['nav']}"
    assert r["english"] == [[True, True], "false"], f"English only on peek: {r['english']}"
    assert r["peeked"] == [[[False, "en nino"], [False, "en nina"]], "true"], r["peeked"]
    assert r["c1"] == [["s:enye", "seen", None]] and r["item"] == [1, 1, 0], (r["c1"], r["item"])
    assert r["second"] == ["ll", ["ll", "ll"], "Sound 2 of 3"], f"'la lluvia' and 'la estrella' each have their ll marked: {r['second']}"
    assert r["third"] == ["solo", False, False, 3], r["third"]
    assert r["calls"] == [["s:enye", "seen", None], ["s:ll", "seen", None], ["s:solo", "seen", None]], r["calls"]
    assert r["closed"] == 1 and r["gone"] == 0 and r["wrong"] == 0, (r["closed"], r["gone"], r["wrong"])
    assert r["always"] == [[False, False], False], r["always"]


@test
def langplus_sounds_letter_game_plan(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); wipe('zr'); wipe('zh'); const out = {}, t = new Date(2026, 11, 24, 10).getTime(), Ft = Sn.default;
      const ctx = makeCtx(russian, russianPlus);
      out.before = [Sn.canPlay(ctx), Sn.letterPlan(ctx).length, Sn.makeRounds(ctx).length, Ft.makeRound(ctx, 's:sh')];
      for (const k of ['w:sun', 'w:snow', 'w:moon', 'w:hat']) St.record('zr', k, { result: 'seen', now: t });
      const p = Sn.letterPlan(ctx);
      out.plan = [Sn.canPlay(ctx), p.length, p.slice(0, 3).map((x) => x.letter).sort(), p[3].letter, new Set(p.map((x) => x.word)).size,
                  p.map((x) => x.word).sort(), p.every((x) => x.choices.length === 3 && new Set(x.choices).size === 3 && x.choices.includes(x.letter)),
                  p.every((x) => x.choices.every((c) => ['с', 'л', 'о', 'ш'].includes(c))), p.map((x) => [x.letter, x.key]).sort()];
      out.short = [Sn.letterPlan(ctx, { rounds: 2 }).length, Sn.letterPlan(ctx, { rounds: 0 }).length];
      out.latin = [Sn.canPlay(makeCtx(latin, latinPlus)), Sn.letterPlan(makeCtx(latin, latinPlus)).length];
      out.keys = [Sn.soundKeyFor(ctx, 'ш'), Sn.soundKeyFor(ctx, 'Шарф'), Sn.soundKeyFor(ctx, 'я'), Sn.soundKeyFor(ctx, ''), Sn.soundKeyFor(makeCtx(russian, null), 'ш')];
      const he = makeCtx(hebrew, hebrewPlus);
      out.heKeys = [Sn.soundKeyFor(he, Sn.firstLetter(BLACK)), Sn.soundKeyFor(he, '\u05E9'), Sn.soundKeyFor(he, '\u05DC')];
      const scored = Sn.letterRound(ctx, { word: 'w:hat', key: 's:sh', choices: ['с', 'ш', 'л'] });
      const free = Sn.letterRound(ctx, { word: 'w:moon', key: null, choices: ['л', 'с', 'ш'] });
      out.rounds = [[scored.key, scored.skill, scored.record, scored.letter, scored.peek, scored.kind], [free.key, free.skill, free.record, free.letter, free.peek]];
      out.bad = [Sn.letterRound(ctx, { word: 'w:nothing', key: null, choices: ['л', 'с', 'ш'] }), Sn.letterRound(ctx, { word: 'w:moon', key: null, choices: ['с', 'ш'] }), Sn.letterRound(ctx, { word: 'w:moon', key: null })];
      const lent = Ft.makeRound(ctx, 's:sh');
      out.lent = [lent && lent.key, lent && lent.word, lent && lent.choices.length, Ft.makeRound(ctx, 's:o'), Ft.makeRound(ctx, 'w:hat'), Ft.makeRound(makeCtx(latin, latinPlus), 's:enye')];
      // The cards now offer the game.
      const host = document.createElement('div'); document.body.appendChild(host);
      const un = Ft.mount(host, ctx);
      out.offer = [!!host.querySelector('[data-sn="game"]'), !!host.querySelector('[data-sn="wait"]'), host.querySelector('.sn-card').getAttribute('data-sn-card')];
      host.querySelector('[data-sn="game"]').click();
      out.game = [host.querySelector('[data-sn-game]').getAttribute('data-sn-view'), !!host.querySelector('[data-lp-run]'), host.querySelector('.lp-title').textContent,
                  host.querySelectorAll('.lp-dots li').length, !!host.querySelector('.sn-find'), host.querySelectorAll('.sn-tile').length];
      host.querySelector('.lp-close').click();
      out.back = [host.querySelector('[data-sn-game]').getAttribute('data-sn-view'), !!host.querySelector('.sn-card'), !!host.querySelector('[data-lp-run]')];
      un(); host.remove(); wipe('zr');
      return out;""")
    assert r["before"] == [False, 0, 0, None], f"no word met yet: the letter game waits: {r['before']}"
    assert r["plan"][:5] == [True, 4, ["л", "с", "ш"], "с", 4], f"different letters first, then a letter again with another word: {r['plan']}"
    assert r["plan"][5] == ["w:hat", "w:moon", "w:snow", "w:sun"], f"only words the child has met: {r['plan'][5]}"
    assert r["plan"][6] is True and r["plan"][7] is True, "three different letters, the right one among them, all first letters of the word list"
    assert r["plan"][8] == [["л", None], ["с", None], ["с", None], ["ш", "s:sh"]], f"saved under a sound only where the plus file has that letter: {r['plan'][8]}"
    assert r["short"] == [2, 0], r["short"]
    assert r["latin"] == [False, 0], "the letter game is only for a language that is not written in our letters"
    assert r["keys"] == ["s:sh", "s:sh", None, None, None], r["keys"]
    assert r["heKeys"] == ["s:shin", "s:s", None], f"the entry that names the most signs wins; a bare letter does not match one with a dot: {r['heKeys']}"
    assert r["rounds"] == [["s:sh", "r", None, "ш", "en hat", "letter"], [None, "r", False, "л", "en moon"]], r["rounds"]
    assert r["bad"] == [None, None, None], r["bad"]
    assert r["lent"] == ["s:sh", "w:hat", 3, None, None, None], r["lent"]
    assert r["offer"] == [True, False, "sh"], f"the met word 'hat' puts its sound first: {r['offer']}"
    assert r["game"] == ["game", True, "Find the letter", 4, True, 3], r["game"]
    assert r["back"] == ["cards", True, False], "closing the game goes back to the cards"


@test
def langplus_sounds_letter_game_scoring(browser, base):
    r = _run(browser, base, r"""
      wipe('zr'); Rn._resetVisit(); const calls = [], out = {}, t = new Date(2026, 11, 24, 10).getTime();
      for (const k of ['w:moon', 'w:hat', 'w:scarf']) St.record('zr', k, { result: 'seen', now: t });
      const store = { ...St, record: (c, k, o) => { calls.push([k, o.result, o.skill || null]); return St.record(c, k, o); } };
      const ctx = makeCtx(russian, russianPlus, { store });
      const host = document.createElement('div'); document.body.appendChild(host);
      const q = (s) => host.querySelector(s), qa = (s) => Array.from(host.querySelectorAll(s));
      const tile = (l) => qa('.sn-tile').find((b) => b.getAttribute('data-sn-pick') === l);
      const next = async () => { q('[data-lp-next="round"]').click(); await wait(30); };
      const rounds = [Sn.letterRound(ctx, { word: 'w:hat', key: 's:sh', choices: ['с', 'ш', 'л'] }),
                      Sn.letterRound(ctx, { word: 'w:moon', key: null, choices: ['л', 'с', 'ш'] }),
                      Sn.letterRound(ctx, { word: 'w:scarf', key: 's:sh', choices: ['о', 'ш', 'с'] })];
      const stop = Rn.runRounds(host, ctx, rounds, { title: 'Find the letter' });
      // 1. the word large with its first letter marked, its spelling in our letters, three letter tiles
      out.first = [q('.sn-find').getAttribute('data-sn-word'), q('.sn-find').getAttribute('data-sn-letter'), q('.sn-find mark').textContent, q('.sn-find .lp-word .lp-t').textContent === 'шля\u0301па',
                   q('.sn-find .lp-word .lp-t').lang, q('.sn-find .la-tr').textContent, qa('.sn-tile').map((b) => b.textContent), qa('.sn-tile').map((b) => b.getAttribute('aria-label')), q('.lp-ask').textContent];
      tile('ш').click(); out.c1 = calls.slice(); out.right = [tile('ш').classList.contains('is-right'), tile('с').disabled, !q('[data-lp-next="round"]').hidden]; await next();
      // 2. a letter with no sound in the plus file: played the same way, nothing saved
      out.free = [q('.sn-find').getAttribute('data-lp-key'), q('.sn-find mark').textContent];
      tile('л').click(); out.c2 = calls.length; await next();
      // 3. a miss: the tapped tile wobbles and fades, the right one is ringed, nothing is saved until the child taps it
      out.capital = [q('.sn-find mark').textContent, q('.sn-find').getAttribute('data-sn-letter')];
      tile('о').click();
      out.miss = [tile('о').classList.contains('lp-wobble'), tile('ш').classList.contains('lp-glow'), tile('с').disabled, tile('ш').disabled, calls.length, q('.lp-feedback').textContent];
      tile('с').click(); tile('о').click(); out.still = calls.length;
      tile('ш').click(); out.c3 = calls.slice(1);
      await wait(1300);
      // 4. the missed letter comes back once more in the sitting and is not saved again
      out.again = [q('.sn-find').getAttribute('data-sn-word'), qa('.lp-dots li').length];
      tile('ш').click(); out.c4 = calls.length; await next();
      out.end = [!!q('[data-lp-endcard]'), q('.lp-endtitle') && q('.lp-endtitle').textContent];
      const it = St.item('zr', 's:sh'); out.item = [it.b, it.n, it.ok, it.sk.r, it.lapses];
      const moon = St.item('zr', 'w:moon'); out.word = [moon.n, moon.seen];
      stop(); host.remove(); wipe('zr');
      return out;""")
    assert r["first"] == ["w:hat", "ш", "ш", True, "zr", "shlyapa", ["с", "ш", "л"], ["с", "ш", "л"], "Which letter does the word start with?"], r["first"]
    assert r["c1"] == [["s:sh", "right", "r"]] and r["right"] == [True, True, True], (r["c1"], r["right"])
    assert r["free"] == ["", "л"] and r["c2"] == 1, f"no matching sound: not saved: {r['free']}, {r['c2']}"
    assert r["capital"] == ["Ш", "ш"], f"a capital first letter is the same letter: {r['capital']}"
    assert r["miss"] == [True, True, True, False, 1, "Almost! Look at the marked letter, then tap the same one."], r["miss"]
    assert r["still"] == 1 and r["c3"] == [["s:sh", "wrong", "r"]], (r["still"], r["c3"])
    assert r["again"] == ["w:scarf", 4] and r["c4"] == 2, (r["again"], r["c4"])
    assert r["end"] == [True, "You helped 1 plant grow"], r["end"]
    assert r["item"] == [1, 2, 1, [1, 2], 1], r["item"]
    assert r["word"] == [0, 1], "the word itself is not scored by the letter game"
