"""Language Animals "plus", game 9: Careful Ears (js/langplus/ears.js).
The module is imported inside the app's own page and driven there with a small made-up language, as in
test_langplus_store.py. The page has no voice for the made-up language, so a copy of the context that says it has
one (`voiced`) is used wherever listening is checked; nothing is ever really spoken, and what would have been said
is kept in `said` as [words or key, slowly?].
The made-up language's code is "zz", so no leading "the" or "a" is taken off: the sound distance between two words
is just the number of letter changes divided by the longer length (gato / pato = 1 / 4).
Run through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_ears"""
from harness import test, Session

# Shared by every check: the modules, a clean slate, and a small made-up language of words that sound alike.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Pk = await import(u('js/langplus/pick.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Rn = await import(u('js/langplus/runner.js'));
  const Er = await import(u('js/langplus/ears.js'));
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const raw = (code) => JSON.parse(localStorage.getItem(St.progressKey(code)));
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const W = (id, t, n) => ({ id, group: 'g1', t, en: 'en ' + id, say: 'say ' + id, icon: 'dots:' + n });
  const WORDS = [W('gato', 'gato', 1), W('pato', 'pato', 2), W('mesa', 'mesa', 3), W('pesa', 'pesa', 4), W('luna', 'luna', 5), W('cuna', 'cuna', 6),
                 W('sol', 'sol', 7), W('sal', 'sal', 8), W('elefante', 'elefante', 9), W('azul', 'azul', 10), W('papa1', 'papá', 1), W('papa2', 'papa', 2),
                 W('rio', 'río', 3), W('tio', 'tío', 4), W('dedo', 'dedo', 5), W('dado', 'dado', 6)];
  const contentOf = (words) => ({ version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { frog: { t: 'la rana', en: 'the frog', say: 'la RA-na' } },
    groups: [{ id: 'g1', t: 'Uno', en: 'One' }],
    words,
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } },
    phrases: [{ id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] });
  const content = contentOf(WORDS);
  let seed = 7; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const makeCtx = (extra = {}) => Cx.makeContext({ code: 'zz', content, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null, ...extra });
  // The same context, but one that says the device has a voice; what it is asked to say is kept in `said`.
  const said = [];
  const voiced = (c) => Object.create(c, { hasVoice: { get: () => true }, say: { value: (t, o) => { said.push([t, !!(o && o.slow)]); return Promise.resolve(true); } } });
  // Puts words straight into a box (met and ready to practise), as the other game tests do.
  const setBoxes = (boxes) => { const p = raw('zz') || { v: 1, lang: 'zz', items: {}, days: {} };
    for (const k of Object.keys(boxes)) p.items[k] = { b: boxes[k], due: 0 };
    localStorage.setItem(St.progressKey('zz'), JSON.stringify(p)); St._forget(); };
  const meet = (ids, box = 1) => setBoxes(Object.fromEntries(ids.map((id) => ['w:' + id, box])));
  const ALL = WORDS.map((w) => w.id);
  const flat = (pairs) => pairs.map((p) => [p.a.slice(2), p.b.slice(2), Math.round(p.d * 100) / 100]);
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
def langplus_ears_pair_builder(browser, base):
    """Pairs come only from words the child has met; each pair is listed once; nothing further apart than 0.5;
    the closest come first; at most twelve are kept."""
    r = _run(browser, base, r"""
      wipe('zz'); const v = voiced(makeCtx()), out = {};
      out.consts = [Er.THRESHOLD, Er.MAX_PAIRS, Er.MIN_PAIRS, Er.ROUNDS];
      out.none = Er.buildPairs(v).length;                                   // nothing met yet
      meet(['gato', 'pato', 'mesa', 'elefante', 'azul']);
      out.seen = Er.seenWords(v).map((k) => k.slice(2)); out.few = flat(Er.buildPairs(v)); out.fewEnough = Er.enoughPairs(v);
      meet(['pesa', 'luna', 'sol', 'sal', 'papa1', 'papa2']);
      out.some = flat(Er.buildPairs(v));                                    // "cuna" is not met, so "luna" has no partner
      meet(ALL);
      const all = Er.buildPairs(v); out.all = flat(all); out.allEnough = Er.enoughPairs(v);
      const order = new Map(v.keys('w').map((k, i) => [k, i]));
      out.symmetry = all.every((p) => order.get(p.a) < order.get(p.b) && Pk.soundDistance(v, p.a, p.b) === Pk.soundDistance(v, p.b, p.a) && Pk.soundDistance(v, p.a, p.b) === p.d);
      out.once = new Set(all.map((p) => [p.a, p.b].sort().join('|'))).size === all.length;
      out.within = all.every((p) => p.d > 0 && p.d <= Er.THRESHOLD);
      out.sorted = all.every((p, i) => i === 0 || all[i - 1].d <= p.d);
      out.accents = all.some((p) => (p.a === 'w:papa1' && p.b === 'w:papa2'));   // papá / papa sound the same here: not a pair
      out.far = [Math.round(Pk.soundDistance(v, 'w:elefante', 'w:gato') * 100) / 100, Math.round(Pk.soundDistance(v, 'w:azul', 'w:sol') * 100) / 100];
      // The cap: fifteen pairs of long words one letter apart ("bbbbba" / "bbbbbo"), all equally close.
      const many = []; 'bcdfghjklmnprst'.split('').forEach((c, i) => { many.push(W('x' + i + 'a', c.repeat(5) + 'a', 1 + (i % 10)), W('x' + i + 'o', c.repeat(5) + 'o', 1 + (i % 10))); });
      wipe('zz'); const big = voiced(makeCtx({ content: contentOf(many) }));
      setBoxes(Object.fromEntries(many.map((w) => ['w:' + w.id, 1])));
      const capped = Er.buildPairs(big); out.cap = [capped.length, capped[0].a, capped[0].b, capped[11].a, capped[11].b, Math.round(capped[0].d * 1000) / 1000];
      wipe('zz'); return out;""")
    assert r["consts"] == [0.5, 12, 4, 6], r["consts"]
    assert r["none"] == 0, "no pairs before any word is met"
    assert r["seen"] == ["gato", "pato", "mesa", "elefante", "azul"], r["seen"]
    assert r["few"] == [["gato", "pato", 0.25]] and r["fewEnough"] is False, f"only met words pair, and far-apart words never do: {r['few']}"
    assert r["some"] == [["gato", "pato", 0.25], ["mesa", "pesa", 0.25], ["sol", "sal", 0.33], ["pato", "papa1", 0.5], ["pato", "papa2", 0.5]], r["some"]
    assert r["all"] == [["gato", "pato", 0.25], ["mesa", "pesa", 0.25], ["luna", "cuna", 0.25], ["dedo", "dado", 0.25], ["sol", "sal", 0.33],
                        ["rio", "tio", 0.33], ["pato", "papa1", 0.5], ["pato", "papa2", 0.5]], f"closest first, then file order: {r['all']}"
    assert r["allEnough"] is True
    assert r["symmetry"] is True, "a pair is the same whichever word found it, and its first word comes first in the file"
    assert r["once"] is True, "no pair is listed twice"
    assert r["within"] is True and r["sorted"] is True
    assert r["accents"] is False, "words that sound the same once accents are taken off are not a pair"
    assert r["far"] == [0.75, 0.75], f"these are too far apart to be sound-alikes: {r['far']}"
    assert r["cap"] == [12, "w:x0a", "w:x0o", "w:x11a", "w:x11o", 0.167], f"the twelve closest pairs are kept: {r['cap']}"


@test
def langplus_ears_half_same_half_different(browser, base):
    """"Same or different?" is half and half; "Which one is it?" asks six words with two choices that sound alike."""
    r = _run(browser, base, r"""
      wipe('zz'); const v = voiced(makeCtx()), out = {};
      const partner = (pairs, key, other) => pairs.some((p) => (p.a === key && p.b === other) || (p.b === key && p.a === other));
      const look = (pairs) => { const plan = Er.planB(v, pairs);
        return { n: plan.length, same: plan.filter((s) => s.same).length, keys: new Set(plan.map((s) => s.key)).size,
          sameOk: plan.filter((s) => s.same).every((s) => s.other === s.key),
          diffOk: plan.filter((s) => !s.same).every((s) => s.other !== s.key && partner(pairs, s.key, s.other)) }; };
      meet(ALL); const all = Er.buildPairs(v);
      out.tries = []; for (let i = 0; i < 8; i++) out.tries.push(look(all));           // eight different mixes
      const rounds = Er.roundsB(v, all);
      out.rounds = [rounds.length, rounds.filter((x) => x.same).length, rounds.every((x) => x.skill === 'l' && x.record === false && x.kind === 'samediff' && x.peek === '')];
      out.four = look(all.slice(0, 4)); out.one = look(all.slice(0, 1)); out.empty = look([]);
      // Game A
      const a = Er.roundsA(v, all);
      out.a = [a.length, new Set(a.map((x) => x.key)).size, a.every((x) => x.choices.length === 2 && x.choices.includes(x.key) && x.mode === 'sound' && x.prompt === 'hear' && x.answers === 'picture' && x.skill === 'l')];
      out.aNear = a.every((x) => Pk.soundDistance(v, x.choices[0], x.choices[1]) <= Er.THRESHOLD);
      out.targets = Er.targetsA(v, all).every((k) => all.some((p) => p.a === k || p.b === k));
      setBoxes({ 'w:gato': 4 }); const reader = Er.whichRound(v, 'w:gato');
      out.reader = [reader.answers, reader.skill, reader.choices.length, reader.game];
      out.unknown = Er.whichRound(v, 'w:nothing');
      wipe('zz'); return out;""")
    for t in r["tries"]:
        assert t == {"n": 6, "same": 3, "keys": 6, "sameOk": True, "diffOk": True}, f"six rounds, three the same and three different, no word first twice: {t}"
    assert r["rounds"] == [6, 3, True], r["rounds"]
    assert r["four"] == {"n": 6, "same": 3, "keys": 6, "sameOk": True, "diffOk": True}, f"four pairs still give six rounds (each pair both ways round): {r['four']}"
    assert r["one"] == {"n": 2, "same": 1, "keys": 2, "sameOk": True, "diffOk": True}, r["one"]
    assert r["empty"]["n"] == 0, r["empty"]
    assert r["a"] == [6, 6, True], f"six hear-and-choose rounds with two pictures each: {r['a']}"
    assert r["aNear"] is True, "the two choices sound alike"
    assert r["targets"] is True
    assert r["reader"] == ["text", "r", 2, "which"], f"from box 4 the choices are written words: {r['reader']}"
    assert r["unknown"] is None


@test
def langplus_ears_same_or_different_scoring(browser, base):
    """A right answer is saved as "right" (listening) for the first word; the other answer is saved as "helped",
    never "wrong": no box is lost, and both words are shown and said again."""
    r = _run(browser, base, r"""
      wipe('zz'); const v = voiced(makeCtx()), out = {};
      out.table = [Er.resultFor(true, true), Er.resultFor(false, false), Er.resultFor(true, false), Er.resultFor(false, true), Er.resultFor(true, true, true)];
      setBoxes({ 'w:gato': 3, 'w:pato': 3, 'w:mesa': 3, 'w:pesa': 3 });
      const host = document.createElement('div'); document.body.appendChild(host);
      const q = (sel) => host.querySelector(sel);
      const rounds = [Er.sameRound(v, { key: 'w:gato', other: 'w:pato', same: false }), Er.sameRound(v, { key: 'w:mesa', other: 'w:mesa', same: true }),
                      Er.sameRound(v, { key: 'w:pesa', other: 'w:mesa', same: false })];
      let ended = null; said.length = 0;
      const stop = Rn.runRounds(host, v, rounds, { title: 'Ears', onDone: (x) => { ended = x; } });
      await wait(900);
      out.heard1 = said.slice(); out.before = [q('.ears-shown').hidden, q('[data-ears-next]').hidden, q('.ears-same').dataset.earsSame, host.querySelectorAll('[data-ears-pick]').length, q('.lp-peek').hidden];
      // Round 1 is "different"; the child says "same".
      said.length = 0; q('[data-ears-pick="same"]').click(); await wait(900);
      const g = St.item('zz', 'w:gato');
      out.miss = { result: q('.ears-same').dataset.earsResult, item: [g.b, g.n, g.ok, g.lapses, g.sk.l], other: St.item('zz', 'w:pato').n,
        shown: [q('.ears-shown').hidden, host.querySelectorAll('.ears-shown [data-ears-word]').length], next: q('[data-ears-next]').hidden,
        marked: [q('[data-ears-pick="different"]').classList.contains('is-right'), q('[data-ears-pick="same"]').disabled],
        note: q('.lp-note') ? q('.lp-note').textContent : '', again: said.slice(), praise: !!q('.lp-praise') };
      q('[data-ears-next]').click(); await wait(900);
      // Round 2 is "same"; the child says "same".
      out.second = [q('.ears-same').dataset.lpKey, q('.ears-same').dataset.earsSame];
      said.length = 0; q('[data-ears-pick="same"]').click(); await wait(100);
      const m = St.item('zz', 'w:mesa');
      out.hit = { result: q('.ears-same').dataset.earsResult, item: [m.b, m.n, m.ok, m.lapses, m.sk.l], shown: host.querySelectorAll('.ears-shown [data-ears-word]').length,
        praise: !!q('.lp-praise'), runnerNext: q('[data-lp-next="round"]').hidden };
      q('[data-lp-next="round"]').click(); await wait(900);
      // Round 3 is "different"; the child says "different".
      q('[data-ears-pick="different"]').click(); await wait(100);
      const p = St.item('zz', 'w:pesa');
      out.hit2 = [q('.ears-same').dataset.earsResult, p.b, p.n, p.ok, p.sk.l];
      q('[data-lp-next="round"]').click(); await wait(100);
      out.end = [!!q('[data-lp-endcard]'), host.querySelectorAll('.lp-grew li').length, host.querySelectorAll('.lp-dots li').length];
      out.onceEach = [St.item('zz', 'w:gato').n, St.item('zz', 'w:mesa').n, St.item('zz', 'w:pesa').n];
      stop(); host.remove(); wipe('zz'); return out;""")
    assert r["table"] == ["right", "right", "helped", "helped", "helped"], r["table"]
    assert r["heard1"] == [["w:gato", False], ["w:pato", True]], f"the first word, then the second one slowly: {r['heard1']}"
    assert r["before"] == [True, True, "0", 2, True], f"nothing is shown before the answer, and there is no English to peek at: {r['before']}"
    miss = r["miss"]
    assert miss["result"] == "helped" and miss["item"] == [3, 1, 0, 0, [0, 1]], f"the other answer is 'helped': no box lost, no lapse: {miss}"
    assert miss["other"] == 0, "only the first word is scored"
    assert miss["shown"] == [False, 2] and miss["next"] is False, f"both words are shown with their pictures: {miss}"
    assert miss["marked"] == [True, True], miss
    assert "different" in miss["note"] and "wrong" not in miss["note"].lower(), miss["note"]
    assert miss["again"] == [["w:gato", False], ["w:pato", True]], f"both words are said again: {miss['again']}"
    assert miss["praise"] is False
    assert r["second"] == ["w:mesa", "1"], r["second"]
    hit = r["hit"]
    assert hit["result"] == "right" and hit["item"] == [4, 1, 1, 0, [1, 1]], f"a right answer is 'right' for listening and the word grows: {hit}"
    assert hit["shown"] == 1 and hit["praise"] is True and hit["runnerNext"] is False, hit
    assert r["hit2"] == ["right", 4, 1, 1, [1, 1]], r["hit2"]
    assert r["end"] == [True, 3, 3], f"three rounds, three plants, nothing asked twice: {r['end']}"
    assert r["onceEach"] == [1, 1, 1], f"each answer is saved once: {r['onceEach']}"


@test
def langplus_ears_needs_a_voice(browser, base):
    """All listening: not offered where the device has no voice for the language. With a voice but too few pairs
    it says "Meet a few more words first"; with enough it offers the two games, and leaving saves nothing."""
    r = _run(browser, base, r"""
      wipe('zz'); const plain = makeCtx(), out = {}; let closed = 0;
      const v = voiced(makeCtx({ close: () => { closed++; } }));
      const f = Er.default;
      out.shape = [f.id, f.title, f.order, typeof f.mount, typeof f.makeRound, typeof f.icon];
      out.available = [f.available(plain), f.available(v)];
      meet(ALL);
      out.noVoice = [Er.whichRound(plain, 'w:gato'), Er.sameRound(plain, { key: 'w:gato', other: 'w:pato', same: false }), f.makeRound(plain, 'w:gato')];
      out.voice = [!!Er.whichRound(v, 'w:gato'), !!Er.sameRound(v, { key: 'w:gato', other: 'w:pato', same: false }), Er.sameRound(v, { key: 'w:gato', other: 'w:gato', same: false })];
      const host = document.createElement('div'); document.body.appendChild(host);
      const view = () => { const x = host.querySelector('.lp-ears'); return x && [x.dataset.earsView, x.dataset.earsPairs, x.dataset.earsPlaying || null]; };
      // Too few pairs.
      wipe('zz'); meet(['gato', 'pato', 'mesa']);
      let un = f.mount(host, v);
      out.wait = [view(), host.querySelectorAll('[data-ears-game]').length, host.querySelector('.lp-card .lp-ask').textContent];
      host.querySelector('[data-ears-back]').click(); out.closed = closed; un();
      out.gone = host.querySelector('.lp-ears') === null;
      // Enough pairs.
      meet(ALL); un = f.mount(host, v);
      out.menu = [view(), Array.from(host.querySelectorAll('[data-ears-game]')).map((b) => b.dataset.earsGame)];
      const before = JSON.stringify(raw('zz'));
      host.querySelector('[data-ears-game="same"]').click(); await wait(50);
      out.playing = [view(), host.querySelectorAll('.lp-dots li').length, !!host.querySelector('.ears-same')];
      host.querySelector('.lp-run .lp-close').click();
      out.back = [view(), document.activeElement && document.activeElement.dataset.earsGame];
      host.querySelector('[data-ears-game="which"]').click(); await wait(50);
      out.which = [view(), host.querySelectorAll('.lp-dots li').length, host.querySelectorAll('.lp-choice').length, host.querySelector('.lp-prompt').dataset.lpPrompt];
      un(); un();
      out.after = [host.children.length, JSON.stringify(raw('zz')) === before];
      host.remove(); wipe('zz'); return out;""")
    assert r["shape"] == ["ears", "Careful ears", 9, "function", "function", "string"], r["shape"]
    assert r["available"] == [False, True], f"not offered without a voice for the language: {r['available']}"
    assert r["noVoice"] == [None, None, None], r["noVoice"]
    assert r["voice"] == [True, True, None], r["voice"]
    assert r["wait"][0] == ["wait", "1", None] and r["wait"][1] == 0 and r["wait"][2] == "Meet a few more words first.", r["wait"]
    assert r["closed"] == 1 and r["gone"] is True, (r["closed"], r["gone"])
    assert r["menu"] == [["menu", "8", None], ["which", "same"]], r["menu"]
    assert r["playing"] == [["rounds", "8", "same"], 6, True], r["playing"]
    assert r["back"] == [["menu", "8", None], "same"], f"closing a sitting goes back to the two games: {r['back']}"
    assert r["which"] == [["rounds", "8", "which"], 6, 2, "hear"], r["which"]
    assert r["after"] == [0, True], f"looking without answering saves nothing: {r['after']}"
"""Not covered here: the tile on the real Language Animals screen. js/langplus/registry.js lists the game files it
asks for (FEATURE_FILES), and "ears" has to be added to that list (and to the SHELL list in sw.js) by whoever
owns those shared files; until then the hub does not load this game."""
