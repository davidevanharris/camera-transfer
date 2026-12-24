"""Language Animals "plus", game 14: Quick Peek (js/langplus/placement.js).
The module is imported inside the app's own page and driven there with a small made-up language, as in
test_langplus_store.py. The page has no voice for the made-up language, so a copy of the context that says it has
one (`voiced`) is used wherever hear-and-tap is checked; nothing is ever really spoken.
Run through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_placement"""
import json

from harness import test, Session, ROOT

# Shared by every check: the modules, a local-time maker, a clean slate, and a small made-up language:
# five groups of four words, every word with its own picture except g3w1, which has none.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Pl = await import(u('js/langplus/placement.js'));
  const at = (y, m, d, h = 10, mi = 0) => new Date(y, m - 1, d, h, mi, 0, 0).getTime();
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const raw = (code) => JSON.parse(localStorage.getItem(St.progressKey(code)));
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const groupIds = ['g1', 'g2', 'g3', 'g4', 'g5'], words = [];
  groupIds.forEach((g, gi) => { for (let i = 1; i <= 4; i++) { const n = gi * 4 + i;
    words.push({ id: g + 'w' + i, group: g, t: 'palabra' + n, en: 'word ' + n, say: 'say ' + n,
                 icon: g + 'w' + i === 'g3w1' ? null : n <= 10 ? 'dots:' + n : 'swatch:#' + (n * 11).toString(16).padStart(2, '0') + '4080' }); } });
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { frog: { t: 'la rana', en: 'the frog', say: 'la RA-na' } },
    groups: groupIds.map((id) => ({ id, t: 'Grupo ' + id, en: 'Group ' + id })), words,
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } },
    phrases: [{ id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  let seed = 7; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const makeCtx = (extra = {}) => Cx.makeContext({ code: 'zz', content, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null, ...extra });
  // The same context, but one that says the device has a voice; what it is asked to say is kept in `said`.
  const said = [];
  const voiced = (c) => Object.create(c, { hasVoice: { get: () => true }, say: { value: (t) => { said.push(t); return Promise.resolve(true); } } });
  const K = (list) => list.map((id) => 'w:' + id);
  // Puts words straight into a box, as the store tests do.
  const setBoxes = (boxes) => { const p = raw('zz') || { v: 1, lang: 'zz', items: {}, days: {} };
    for (const k of Object.keys(boxes)) p.items[k] = { b: boxes[k], due: 123 };
    localStorage.setItem(St.progressKey('zz'), JSON.stringify(p)); St._forget(); };
  const boxes = (keys) => keys.map((k) => St.item('zz', k).b);
  // The page: which card is up, and taps on the pictures.
  const view = (host) => { const r = host.querySelector('.lp-placement'); return r ? r.dataset.plView : null; };
  const asked = (host) => host.querySelector('.lp-choiceround').dataset.lpKey;
  const tapRight = async (host) => { const k = asked(host); host.querySelector(`[data-lp-pick="${k}"]`).click(); await wait(40); return k; };
  const tapWrong = async (host) => { const k = asked(host);
    Array.from(host.querySelectorAll('[data-lp-pick]')).find((b) => b.dataset.lpPick !== k).click();
    const shown = host.querySelectorAll('.lp-glow').length;                       // the right picture is shown ...
    host.querySelector(`[data-lp-pick="${k}"]`).click(); await wait(40);          // ... and the child taps it to go on
    return [k, shown]; };
"""

FIRST_TEN = ["w:g1w1", "w:g2w1", "w:g3w2", "w:g4w1", "w:g5w1", "w:g1w2", "w:g2w2", "w:g3w3", "w:g4w2", "w:g5w2"]


def _run(browser, base, body, arg=None):
    """Opens the app (sample weather) and runs `body` (JavaScript that ends with `return …`) after the prelude."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")  # the hub loads no game files here; the module is imported by hand
    try:
        p = s.open()
        return p.evaluate("async (arg) => {" + PRELUDE + body + "}", arg)
    finally:
        s.close()


def _expected_sample(doc, size, per_group=2):
    """The rule in words: one word from every group in file order, then a second one, only words with a picture."""
    per = {g["id"]: [] for g in doc["groups"]}
    for w in doc["words"]:
        if w.get("icon") and w.get("t") and w.get("group"):
            got = per.setdefault(w["group"], [])
            if len(got) < per_group:
                got.append("w:" + w["id"])
    out = []
    for i in range(per_group):
        for got in per.values():
            if i < len(got) and len(out) < size:
                out.append(got[i])
    return out


@test
def langplus_placement_sampling(browser, base):
    es = json.loads((ROOT / "data" / "lang" / "es.json").read_text(encoding="utf-8"))
    r = _run(browser, base, r"""
      wipe('zz'); wipe('es'); const ctx = makeCtx(), v = voiced(ctx), out = {};
      out.first = Pl.sample(v); out.four = Pl.sample(v, { size: 4 }); out.one = Pl.sample(v, { perGroup: 1 }); out.none = Pl.sample(v, { size: 0 });
      out.quiet = Pl.sample(ctx);                                                      // the same words with or without a voice
      const seen = at(2026, 12, 24, 10);
      St.record('zz', 'w:g2w1', { result: 'seen', now: seen });                        // met, not known: still asked
      St.place('zz', 'w:g1w1', 2, seen);                                               // a sprout already: not asked again
      out.later = Pl.sample(v);
      out.plans = [Pl.plan(v)];
      St.setSetting('level', { zz: 'some' }); out.plans.push(Pl.plan(v));
      St.setSetting('level', { zz: 'lots' }); out.plans.push(Pl.plan(v)); out.lots = Pl.buildRounds(v).length;
      St.setSetting('level', { zz: 'sideways' }); out.plans.push(Pl.plan(v));
      wipe('zz');
      out.rounds = Pl.buildRounds(v).map((x) => [x.key, x.prompt, x.answers, x.choices.length, new Set(x.choices).size, x.choices.includes(x.key), x.choices.every((k) => !!v.get(k).icon)]);
      out.quietRound = (() => { const x = Pl.makeRound(ctx, 'w:g1w1'); return [x.prompt, x.answers, x.choices.length]; })();
      out.noPicture = Pl.sample(v).includes('w:g3w1');
      // The real Spanish file.
      const es = await (await fetch(u('data/lang/es.json'))).json();
      const ev = voiced(Cx.makeContext({ code: 'es', content: es, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: [], speech: null }));
      out.es10 = Pl.sample(ev); out.es16 = Pl.sample(ev, { size: 16 });
      out.esRounds = Pl.buildRounds(ev).map((x) => [x.prompt, x.answers, x.choices.length].join());
      out.esGroups = out.es10.map((k) => ev.get(k).group);
      wipe('zz'); wipe('es'); return out;""")
    assert r["first"] == FIRST_TEN, f"one word from every group in file order, then a second one: {r['first']}"
    assert r["four"] == FIRST_TEN[:4] and r["none"] == [], (r["four"], r["none"])
    assert r["one"] == FIRST_TEN[:5], f"one word a group: {r['one']}"
    assert r["quiet"] == FIRST_TEN, r["quiet"]
    assert r["later"] == ["w:g1w2", "w:g2w1", "w:g3w2", "w:g4w1", "w:g5w1", "w:g1w3", "w:g2w2", "w:g3w3", "w:g4w2", "w:g5w2"], \
        f"a word that is a sprout already is not asked again; a word only met still is: {r['later']}"
    assert r["plans"] == [{"size": 10, "perGroup": False, "ask": True}, {"size": 10, "perGroup": False, "ask": False},
                          {"size": 16, "perGroup": True, "ask": False}, {"size": 10, "perGroup": False, "ask": True}], r["plans"]
    assert r["lots"] == 10, f"never more than two words from one group, whatever the size: {r['lots']}"
    assert [x[0] for x in r["rounds"]] == FIRST_TEN, r["rounds"]
    for x in r["rounds"]:
        assert x[1:] == ["hear", "picture", 3, 3, True, True], f"hear the word, three different pictures, the right one among them: {x}"
    assert r["quietRound"] == ["text", "picture", 3], f"no voice: the written word instead of the voice: {r['quietRound']}"
    assert r["noPicture"] is False, "a word with no picture is never asked"
    assert r["es10"] == _expected_sample(es, 10) and len(r["es10"]) == 10, r["es10"]
    assert r["es16"] == _expected_sample(es, 16), r["es16"]
    assert max(r["esGroups"].count(g) for g in set(r["esGroups"])) <= 2 and len(set(r["esGroups"])) >= 5, f"1 or 2 words a group: {r['esGroups']}"
    assert r["esRounds"] == ["hear,picture,3"] * 10, r["esRounds"]


@test
def langplus_placement_writes(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const v = voiced(makeCtx()), out = {}, t = at(2026, 12, 24, 10);
      const g = Pl.newGame(Pl.sample(v));
      const o = Pl.answer(v, g, true, t); let it = St.item('zz', 'w:g1w1');
      out.right = [o.box, o.prevBox, o.promoted, it.b, it.due === at(2026, 12, 25, 4), it.up, it.n, it.ok, it.seen, it.lapses, it.sk.l];
      out.notNew = [(raw('zz').days['2026-12-24'] || {}).new || 0, St.newLeftToday('zz', t), St.summary('zz', v.keys('w'), t).today.n];
      out.miss = [Pl.answer(v, g, false, t), Object.keys(raw('zz').items), St.item('zz', 'w:g2w1').b];
      out.game = [g.at, g.right, g.missed, g.run, g.over, g.early];
      out.dueNow = St.due('zz', v.keys('w'), { now: t }).length;                      // placed words wait until tomorrow
      out.dueTomorrow = St.due('zz', v.keys('w'), { now: at(2026, 12, 25, 4) });
      // The page: a right tap saves box 2 at once; a miss saves nothing and only shows the right picture.
      wipe('zz'); said.length = 0;
      const host = document.createElement('div'); document.body.appendChild(host);
      const un = Pl.start(host, v, { pause: 0 });
      out.ask = [view(host), host.querySelector('[data-pl-card="ask"] .lp-ask').textContent, host.querySelectorAll('[data-pl-answer]').length, raw('zz')];
      host.querySelector('[data-pl-answer="yes"]').click();
      out.round1 = [view(host), asked(host), host.querySelector('[data-pl-line="game"]').textContent, host.querySelectorAll('.lp-choice').length,
                    host.querySelectorAll('.lp-dots li').length, said.slice(), !!host.querySelector('.lp-peek'), !!host.querySelector('.lp-turtle'),
                    document.activeElement && document.activeElement.dataset.lpPick != null];
      const k1 = await tapRight(host);
      out.afterRight = [k1, St.item('zz', k1).b, Object.keys(raw('zz').items), asked(host)];
      const [k2, shown] = await tapWrong(host);
      out.afterWrong = [k2, shown, Object.keys(raw('zz').items), asked(host), host.querySelector('.lp-feedback').textContent, !!host.querySelector('.lp-almost')];
      out.noReturn = host.querySelectorAll('.lp-dots li').length;                     // a missed word does not come back
      un(); out.left = [host.children.length, St.settings().placed.zz];
      host.remove(); wipe('zz'); return out;""")
    assert r["right"] == [2, 0, True, 2, True, "2026-12-24", 0, 0, 0, 0, [0, 0]], f"right on the first try: box 2, due tomorrow at 04:00, no answer counted: {r['right']}"
    assert r["notNew"] == [0, 6, 0], f"a placed word is not one of today's new words: {r['notNew']}"
    assert r["miss"] == [None, ["w:g1w1"], 0], f"a miss saves nothing: {r['miss']}"
    assert r["game"] == [2, ["w:g1w1"], ["w:g2w1"], 1, False, False], r["game"]
    assert r["dueNow"] == 0 and r["dueTomorrow"] == ["w:g1w1"], (r["dueNow"], r["dueTomorrow"])
    assert r["ask"] == ["ask", "Do you know some words already?", 2, None], r["ask"]
    assert r["round1"] == ["rounds", "w:g1w1", "Which ones do the animals already know with you?", 3, 10, ["w:g1w1"], False, True, True], r["round1"]
    assert r["afterRight"] == ["w:g1w1", 2, ["w:g1w1"], "w:g2w1"], r["afterRight"]
    assert r["afterWrong"] == ["w:g2w1", 1, ["w:g1w1"], "w:g3w2", "", False], f"a miss: the right picture glows, nothing is saved or said about it: {r['afterWrong']}"
    assert r["noReturn"] == 10, r["noReturn"]
    assert r["left"] == [0, True], f"leaving in the middle keeps what was answered and does not ask again: {r['left']}"


@test
def langplus_placement_early_stop(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const v = voiced(makeCtx()), out = {}, t = at(2026, 12, 24, 10);
      let g = Pl.newGame(Pl.sample(v));
      for (const a of [true, false, false, true, false, false]) Pl.answer(v, g, a, t);
      out.before = [g.at, g.run, g.over, g.early];
      Pl.answer(v, g, false, t); out.stopped = [g.at, g.run, g.over, g.early, g.right, g.missed.length];
      out.ignored = [Pl.answer(v, g, true, t), g.at, St.item('zz', 'w:g4w2').b];      // nothing more is taken after the end
      const res = Pl.finish(v, g, { now: t }); out.finish = [res.groups, res.extra, res.early, St.settings().placed.zz];
      wipe('zz'); g = Pl.newGame(Pl.sample(v));
      for (let i = 0; i < 10; i++) Pl.answer(v, g, i % 3 !== 2, t);                     // never three misses in a row
      out.whole = [g.at, g.over, g.early, g.right.length, g.missed.length];
      g = Pl.newGame(['w:g1w1', 'w:g1w2', 'w:g2w1']); for (let i = 0; i < 3; i++) Pl.step(g, false);
      out.lastThree = [g.over, g.early];
      out.empty = (() => { const e = Pl.newGame([]); return [e.over, e.early, Pl.step(e, true).at]; })();
      // The page: three misses in a row end the game with kind words and no list.
      wipe('zz');
      const host = document.createElement('div'); document.body.appendChild(host);
      let closed = 0; const c = voiced(makeCtx({ close: () => { closed++; } }));
      const un = Pl.start(host, c, { pause: 0 });
      host.querySelector('[data-pl-answer="yes"]').click();
      await tapRight(host); await tapWrong(host); await tapWrong(host); out.mid = view(host); await tapWrong(host);
      const card = host.querySelector('[data-pl-card]');
      out.end = [view(host), card.dataset.plCard, host.querySelector('.lp-endtitle').textContent, /\d/.test(card.textContent), !!host.querySelector('.lp-choiceround'),
                 host.querySelectorAll('.lp-dots li').length, !!host.querySelector('.lp-grew, .lp-plant'), document.activeElement === host.querySelector('.lp-endtitle')];
      out.saved = [Object.keys(raw('zz').items), St.settings().placed.zz];
      host.querySelector('[data-pl-end="done"]').click(); out.closed = closed;
      un(); host.remove(); wipe('zz'); return out;""")
    assert r["before"] == [6, 2, False, False], r["before"]
    assert r["stopped"] == [7, 3, True, True, ["w:g1w1", "w:g4w1"], 5], f"three misses in a row end the game: {r['stopped']}"
    assert r["ignored"] == [None, 7, 0], r["ignored"]
    assert r["finish"] == [[], [], True, True], r["finish"]
    assert r["whole"] == [10, True, False, 7, 3], f"misses that are not in a row do not end it: {r['whole']}"
    assert r["lastThree"] == [True, True] and r["empty"] == [True, False, 0], (r["lastThree"], r["empty"])
    assert r["mid"] == "rounds", "two misses in a row: still playing"
    assert r["end"] == ["end", "early", "Great, let's meet some new words!", False, False, 0, False, True], f"kind words, no score, no list: {r['end']}"
    assert r["saved"] == [["w:g1w1"], True], r["saved"]
    assert r["closed"] == 1, "Done goes back to the games"


@test
def langplus_placement_never_lowers_a_box(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const v = voiced(makeCtx()), out = {}, t = at(2026, 12, 24, 10);
      const play = (misses, opts = {}) => { const g = Pl.newGame(Pl.sample(v)); for (const k of g.keys.slice()) Pl.answer(v, g, !misses.includes(k), t); return [g, Pl.finish(v, g, { now: t, ...opts })]; };
      out.marks = [Pl.passMark(10), Pl.passMark(16), Pl.passMark(5), Pl.passMark(2)];
      // 8 of 10 right, both g5 words missed: the rest of g1 to g4 is placed; a flower stays a flower.
      setBoxes({ 'w:g1w4': 4, 'w:g2w3': 1 });
      let [g, res] = play(K(['g5w1', 'g5w2']));
      out.eight = [g.right.length, g.early, res.groups, res.extra];
      out.g1 = boxes(v.keys('w', 'g1')); out.high = St.item('zz', 'w:g1w4').due; out.g2 = boxes(v.keys('w', 'g2')); out.g3 = boxes(v.keys('w', 'g3')); out.g5 = boxes(v.keys('w', 'g5'));
      out.g5saved = Object.keys(raw('zz').items).filter((k) => k.startsWith('w:g5'));
      out.again = Pl.finish(v, g, { now: t }).extra;                                   // a second time moves nothing
      // A word in a high box, answered right: place() leaves it where it is.
      const one = Pl.newGame(['w:g1w4']); const o = Pl.answer(v, one, true, t);
      out.kept = [o.box, o.promoted, St.item('zz', 'w:g1w4').b, St.item('zz', 'w:g1w4').due];
      // 7 of 10 right: only the words answered right are placed ...
      wipe('zz'); [g, res] = play(K(['g4w1', 'g5w1', 'g5w2']));
      out.seven = [g.right.length, g.early, res.groups, res.extra, boxes(K(['g1w1', 'g1w2', 'g1w3', 'g1w4', 'g4w1', 'g4w2']))];
      // ... unless the child said "I know lots": then each group is judged by itself.
      wipe('zz'); [g, res] = play(K(['g4w1', 'g5w1', 'g5w2']), { perGroup: true });
      out.byGroup = [res.groups, res.extra.length, boxes(K(['g1w3', 'g3w1', 'g4w3', 'g5w3']))];
      // One word of a group asked and right is not enough to place the group.
      wipe('zz'); const half = Pl.newGame(K(['g1w1', 'g2w1', 'g2w2'])); for (let i = 0; i < 3; i++) Pl.answer(v, half, true, t);
      out.half = Pl.knownGroups(v, half, { perGroup: true });
      wipe('zz'); return out;""")
    assert r["marks"] == [8, 8, 4, 2], r["marks"]
    assert r["eight"] == [8, False, ["g1", "g2", "g3", "g4"], K(["g1w3", "g2w3", "g2w4", "g3w1", "g3w4", "g4w3", "g4w4"])], r["eight"]
    assert r["g1"] == [2, 2, 2, 4] and r["high"] == 123, f"a higher box is never lowered or touched: {r['g1']}, {r['high']}"
    assert r["g2"] == [2, 2, 2, 2] and r["g3"] == [2, 2, 2, 2], f"a seed in a known group becomes a sprout: {r['g2']}, {r['g3']}"
    assert r["g5"] == [0, 0, 0, 0] and r["g5saved"] == [], f"a missed group is left alone: {r['g5']}"
    assert r["again"] == [], r["again"]
    assert r["kept"] == [4, False, 4, 123], r["kept"]
    assert r["seven"] == [7, False, [], [], [2, 2, 0, 0, 0, 2]], f"under 8 right no group is placed: {r['seven']}"
    # g1, g2 and g3 each had both asked words right: their other words (g1w3, g1w4, g2w3, g2w4, g3w1, g3w4) move up.
    assert r["byGroup"] == [["g1", "g2", "g3"], 6, [2, 2, 0, 0]], r["byGroup"]
    assert r["half"] == ["g2"], r["half"]


def K(ids):
    return ["w:" + i for i in ids]


@test
def langplus_placement_placed_flag(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); wipe('yy'); const ctx = makeCtx(), v = voiced(ctx), out = {}, Game = Pl.default;
      out.feature = [Game.id, Game.title, Game.order, typeof Game.icon, typeof Game.mount, typeof Game.makeRound];
      const state = () => [Pl.placedState(v), Game.available(v), Game.available(ctx)];
      out.fresh = state();                                                             // never played: offered where there is a voice
      St.setSetting('level', { zz: 'new' }); out.saidNew = state();                    // "I am just starting": not offered
      St.setSetting('level', { zz: 'some' }); out.saidSome = state();
      St.setSetting('placed', { yy: true }); Pl.again(ctx); out.asked = state().concat([JSON.stringify(St.settings().placed)]);   // a grown-up asked for it: also with no voice
      Pl.markPlaced(v, true); out.done = state().concat([JSON.stringify(St.settings().placed)]);
      St.reset('zz'); out.reset = [Pl.placedState(v), St.settings().placed.yy];
      wipe('zz'); setBoxes(Object.fromEntries(v.keys('w').map((k) => [k, 2]))); out.allKnown = Game.available(v);   // nothing left to ask
      const host = document.createElement('div'); document.body.appendChild(host);
      // "Not yet": the mark is set, no word is touched, kind words and the way back.
      wipe('zz'); let closed = 0; const c = voiced(makeCtx({ close: () => { closed++; } }));
      let un = Game.mount(host, c);
      host.querySelector('[data-pl-answer="no"]').click();
      out.notYet = [view(host), host.querySelector('.lp-endtitle').textContent, St.settings().placed.zz, raw('zz'), Game.available(c)];
      host.querySelector('[data-pl-end="done"]').click(); out.closed = closed; un(); out.gone = host.children.length;
      // Looking and leaving without an answer: nothing is marked, the question is asked again next time.
      wipe('zz'); un = Game.mount(host, c); un(); out.looked = [Pl.placedState(c), raw('zz')];
      un = Pl.start(host, c, { pause: 0 }); host.querySelector('[data-pl-answer="yes"]').click(); un(); out.yesOnly = Pl.placedState(c);
      // The whole game, every word right: every group is placed, the mark is set, and the end shows no score.
      wipe('zz'); un = Pl.start(host, c, { pause: 0 });
      host.querySelector('[data-pl-answer="yes"]').click();
      const order = []; for (let i = 0; i < 10; i++) { if (i === 3) out.praise = await (async () => { const k = asked(host); host.querySelector(`[data-lp-pick="${k}"]`).click(); const p = host.querySelector('.lp-praise'); const got = [p && p.textContent, p && p.querySelector('.lp-t') && p.querySelector('.lp-t').lang]; await wait(40); order.push(k); return got; })(); else order.push(await tapRight(host)); }
      const card = host.querySelector('[data-pl-card]');
      out.whole = [order, view(host), card.dataset.plCard, host.querySelector('.lp-endtitle').textContent, /\d/.test(card.textContent), St.settings().placed.zz,
                   boxes(v.keys('w')).filter((b) => b === 2).length, (raw('zz').days['2026-12-24'] || {}).new || 0, Game.available(c)];
      un();
      // The level card was answered "some": the first question is not asked twice.
      wipe('zz'); St.setSetting('level', { zz: 'some' }); un = Pl.start(host, c, { pause: 0 }); out.skipAsk = [view(host), asked(host)]; un();
      // No voice, started by a grown-up: the written word is the prompt, and nothing can be heard.
      wipe('zz'); Pl.again(ctx); un = Pl.start(host, ctx, { pause: 0 });
      out.quiet = [view(host), !!host.querySelector('[data-lp-prompt="text"]'), host.querySelectorAll('.lp-speak').length, host.querySelectorAll('.lp-choice').length];
      un(); host.remove(); wipe('zz'); wipe('yy'); return out;""")
    assert r["feature"] == ["placement", "Quick peek", 14, "string", "function", "undefined"], r["feature"]
    assert r["fresh"] == ["never", True, False], f"offered the first time, but not where the language has no voice: {r['fresh']}"
    assert r["saidNew"] == ["never", False, False], r["saidNew"]
    assert r["saidSome"] == ["never", True, False], r["saidSome"]
    assert r["asked"][:3] == ["asked", True, True] and json.loads(r["asked"][3]) == {"yy": True, "zz": False}, r["asked"]
    assert r["done"][:3] == ["done", False, False] and json.loads(r["done"][3]) == {"yy": True, "zz": True}, f"another language's mark is kept: {r['done']}"
    assert r["reset"] == ["never", True], r["reset"]
    assert r["allKnown"] is False, "with nothing left to ask there is no tile"
    assert r["notYet"] == ["end", "Great, let's meet some new words!", True, None, False], r["notYet"]
    assert r["closed"] == 1 and r["gone"] == 0, (r["closed"], r["gone"])
    assert r["looked"] == ["never", None] and r["yesOnly"] == "never", (r["looked"], r["yesOnly"])
    assert r["praise"] == ["¡Muy bien!", "zz"], f"a kind word in the language after a right answer: {r['praise']}"
    assert r["whole"] == [FIRST_TEN, "end", "end", "Thank you! Now the animals know where to start.", False, True, 20, 0, False], r["whole"]
    assert r["skipAsk"] == ["rounds", "w:g1w1"], r["skipAsk"]
    assert r["quiet"] == ["rounds", True, 0, 3], f"no voice: written prompt, pictures, no speaker: {r['quiet']}"
