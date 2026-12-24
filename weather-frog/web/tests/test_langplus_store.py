"""Language Animals "plus": the shared foundation (js/langplus/store.js, pick.js, context.js, runner.js, registry.js).
The modules are imported inside the app's own page and driven there, with the time passed in (every store function
takes `now`), so nothing depends on the real clock. Local times are built in the page (new Date(y, m, d, h)), so the
checks hold in any time zone. Run through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_"""
import json, re

from harness import test, Session, FIX, ROOT

# Shared by every check: the modules, a local-time maker, a clean slate, and a small made-up language.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Pk = await import(u('js/langplus/pick.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Rn = await import(u('js/langplus/runner.js'));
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
"""


def _run(browser, base, body, arg=None):
    """Opens the app (sample weather) and runs `body` (JavaScript that ends with `return …`) after the prelude."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")  # no game files are asked for here
    try:
        p = s.open()
        return p.evaluate("async (arg) => {" + PRELUDE + body + "}", arg)
    finally:
        s.close()


@test
def langplus_store_schedule_rules(browser, base):
    r = _run(browser, base, r"""
      wipe('t1'); const k = 'w:rain', out = {}; const t = at(2026, 12, 24, 10);
      let r = St.record('t1', k, { result: 'seen', now: t });
      out.seen = [r.box, r.prevBox, r.promoted, St.item('t1', k).seen, St.item('t1', k).due === t, raw('t1').days['2026-12-24'].new];
      r = St.record('t1', k, { skill: 'l', result: 'right', now: t + 1000 });
      out.right1 = [r.box, r.promoted, r.due === at(2026, 12, 25, 4), St.item('t1', k).up, r.level];
      r = St.record('t1', k, { skill: 'l', result: 'right', now: t + 2000 });
      out.sameDay = [r.box, r.promoted, r.due === at(2026, 12, 25, 4)];
      r = St.record('t1', k, { skill: 'l', result: 'right', now: at(2026, 12, 25, 3) });
      out.beforeDue = [r.box, r.promoted];
      r = St.record('t1', k, { skill: 'l', result: 'right', now: at(2026, 12, 25, 9) });
      out.day2 = [r.box, r.promoted, r.due === at(2026, 12, 28, 4)];
      r = St.record('t1', k, { skill: 'r', result: 'helped', now: at(2026, 12, 28, 9) });
      out.helped = [r.box, r.promoted, r.due === at(2026, 12, 28, 9) + St.SOON_MS];
      r = St.record('t1', k, { skill: 'l', result: 'wrong', now: at(2026, 12, 28, 10) });
      out.wrong = [r.box, r.prevBox, r.due === at(2026, 12, 28, 10), St.item('t1', k).lapses];
      for (let i = 0; i < 4; i++) r = St.record('t1', k, { skill: 'l', result: 'wrong', now: at(2026, 12, 28, 11) + i });
      out.floor = r.box;
      const it = St.item('t1', k); out.counts = [it.n, it.ok, it.seen, it.sk.l, it.sk.r, it.lapses];
      r = St.record('t1', 'w:sun', { skill: 'l', result: 'right', now: t });
      out.newRight = [r.box, r.promoted, r.due === t + St.SOON_MS];
      r = St.record('t1', 'w:moon', { skill: 'l', result: 'wrong', now: t });
      out.newWrong = [r.box, r.prevBox];
      r = St.record('t1', 'w:star', { skill: 'l', result: 'helped', now: t });
      out.newHelped = [r.box, r.promoted, r.due === t + St.SOON_MS];
      out.newToday = raw('t1').days['2026-12-24'].new;
      // The top box stays the top box, three weeks ahead.
      const p = raw('t1'); p.items['w:top'] = { b: 5, due: 0, up: null }; localStorage.setItem(St.progressKey('t1'), JSON.stringify(p)); St._forget();
      r = St.record('t1', 'w:top', { skill: 'l', result: 'right', now: t });
      out.top = [r.box, r.due === at(2027, 1, 14, 4)];
      St._forget(); out.kept = [St.item('t1', k).b, St.level('t1', k), St.level('t1', 'w:never')];
      out.choices = [0, 1, 2, 3, 4, 5].map(St.choicesForBox); out.levels = [0, 1, 2, 3, 4, 5].map(St.levelOfBox);
      return out;""")
    assert r["seen"] == [1, 0, False, 1, True, 1], r["seen"]
    assert r["right1"] == [2, True, True, "2026-12-24", 2], r["right1"]
    assert r["sameDay"] == [2, False, True], f"one promotion a day: {r['sameDay']}"
    assert r["beforeDue"] == [2, False], f"not promoted before it is due: {r['beforeDue']}"
    assert r["day2"] == [3, True, True], f"box 3 is due three days on at 04:00: {r['day2']}"
    assert r["helped"] == [3, False, True], f"helped never promotes and comes back soon: {r['helped']}"
    assert r["wrong"] == [2, 3, True, 1], r["wrong"]
    assert r["floor"] == 1, "a word never drops below box 1"
    assert r["counts"] == [10, 4, 1, [4, 9], [0, 1], 5], r["counts"]
    assert r["newRight"] == [1, True, True], r["newRight"]
    assert r["newWrong"] == [1, 0], r["newWrong"]
    assert r["newHelped"] == [1, False, True], r["newHelped"]
    assert r["newToday"] == 4, f"rain, sun, moon and star left box 0 today: {r['newToday']}"
    assert r["top"] == [5, True], r["top"]
    assert r["kept"] == [1, 1, 0], r["kept"]
    assert r["choices"] == [2, 2, 3, 3, 4, 4] and r["levels"] == [0, 1, 2, 3, 4, 4], (r["choices"], r["levels"])


@test
def langplus_store_speaking_place_and_top(browser, base):
    r = _run(browser, base, r"""
      wipe('t2'); const k = 'w:rain', out = {}; const t = at(2026, 12, 24, 10);
      let r = St.recordSpeak('t2', k, 1, t); let it = St.item('t2', k);
      out.one = [r.box, it.stars, it.n, it.seen, it.sk.s];
      r = St.recordSpeak('t2', k, 3, t + 1); it = St.item('t2', k);
      out.three = [r.box, r.promoted, it.stars, it.ok, it.sk.s];
      r = St.recordSpeak('t2', k, 2, t + 2); it = St.item('t2', k);
      out.two = [r.box, it.stars, it.sk.s, r.due === t + 2 + St.SOON_MS];
      r = St.recordSpeak('t2', k, 0, t + 3); it = St.item('t2', k);
      out.zero = [r.box, it.stars, it.lapses, it.sk.s]; out.spk = raw('t2').days['2026-12-24'].spk;
      // place: box 2, due tomorrow at 04:00, not one of today's new words, never lowers a box
      const before = raw('t2').days['2026-12-24'].new;
      r = St.place('t2', 'w:sun', 2, t); out.place = [r.box, r.prevBox, r.due === at(2026, 12, 25, 4), St.item('t2', 'w:sun').up, raw('t2').days['2026-12-24'].new - before];
      const p = raw('t2'); p.items['w:high'] = { b: 4, due: 123 }; localStorage.setItem(St.progressKey('t2'), JSON.stringify(p)); St._forget();
      r = St.place('t2', 'w:high', 2, t); out.noLower = [r.box, St.item('t2', 'w:high').due];
      // noteTop: the best level reached is kept when the box falls
      out.top1 = St.noteTop('t2', 'w:high');
      St.record('t2', 'w:high', { skill: 'l', result: 'wrong', now: t }); St.record('t2', 'w:high', { skill: 'l', result: 'wrong', now: t });
      out.top2 = [St.level('t2', 'w:high'), St.noteTop('t2', 'w:high'), raw('t2').items['w:high'].top, St.noteTop('t2', 'w:nothing')];
      // settings: safe defaults, the microphone off
      const s = St.settings(); out.settings = [s.mic, s.slow, s.peek, s.newPerDay, JSON.stringify(s.placed)];
      St.setSetting('peek', 'sideways'); St.setSetting('newPerDay', 3); St._forget(); out.settings2 = [St.settings().peek, St.settings().newPerDay];
      out.left = St.newLeftToday('t2', t);
      let calls = 0; const off = St.onChange(() => { calls++; }); St.addTime('t2', 30, t); off(); St.addTime('t2', 30, t); out.listen = [calls, raw('t2').days['2026-12-24'].sec];
      St.reset('t2'); out.reset = [localStorage.getItem(St.progressKey('t2')), St.item('t2', k).b];
      return out;""")
    assert r["one"] == [1, 1, 0, 1, [0, 0]], f"one star is 'seen': {r['one']}"
    assert r["three"] == [2, True, 3, 1, [1, 1]], f"three stars are 'right': {r['three']}"
    assert r["two"] == [2, 3, [1, 2], True], f"two stars are 'helped' and the best stars are kept: {r['two']}"
    assert r["zero"] == [2, 3, 0, [1, 2]], f"no stars is 'seen', never 'wrong': {r['zero']}"
    assert r["spk"] == 4
    assert r["place"] == [2, 0, True, "2026-12-24", 0], r["place"]
    assert r["noLower"] == [4, 123], r["noLower"]
    assert r["top1"] == 4 and r["top2"] == [2, 4, 4, 0], (r["top1"], r["top2"])
    assert r["settings"] == [False, False, "tap", 6, "{}"], r["settings"]
    assert r["settings2"] == ["tap", 3], r["settings2"]
    assert r["left"] == 2, f"3 a day, and one word left box 0 today (rain; a placed word does not count): {r['left']}"
    assert r["listen"] == [1, 60], r["listen"]
    assert r["reset"] == [None, 0], r["reset"]


@test
def langplus_store_damaged_unknown_and_pruning(browser, base):
    r = _run(browser, base, r"""
      const out = {}, t = at(2026, 12, 24, 10), key = St.progressKey('t3');
      wipe('t3'); localStorage.setItem(key, '{not json'); St._forget();
      out.corrupt = [Object.keys(St.load('t3').items).length, St.item('t3', 'w:x').b, St.record('t3', 'w:x', { result: 'seen', now: t }).box];
      localStorage.setItem(key, '[1,2]'); St._forget(); out.array = Object.keys(St.load('t3').items).length;
      localStorage.setItem(key, JSON.stringify({ v: 1, lang: 't3', items: 'oops', days: 7 })); St._forget(); out.badParts = [St.due('t3', ['w:x'], { now: t }).length, St.summary('t3', ['w:x'], t).levels];
      localStorage.setItem(key, JSON.stringify({ v: 1, lang: 't3', future: { a: 1 }, items: { 'w:x': { b: 2, due: 5, zap: 'keep', sk: { l: [1, 2], q: [9, 9] } } }, days: { '2026-12-01': { n: 1, extra: 'yes' } } })); St._forget();
      St.record('t3', 'w:x', { result: 'seen', now: t });
      const p = raw('t3'); out.unknown = [p.future.a, p.items['w:x'].zap, p.items['w:x'].sk.q, p.items['w:x'].sk.l, p.days['2026-12-01'].extra, p.items['w:x'].b];
      const days = {}; for (let i = 0; i < 120; i++) { const d = new Date(2026, 0, 1 + i); days[St.dayKey(d.getTime())] = { n: 1, ok: 1, new: 0, sec: 1, spk: 0 }; }
      localStorage.setItem(key, JSON.stringify({ v: 1, lang: 't3', items: {}, days })); St._forget();
      St.record('t3', 'w:y', { result: 'seen', now: t });
      const kept = Object.keys(raw('t3').days).sort(); out.pruned = [kept.length, kept[kept.length - 1], kept.includes('2026-01-01'), kept[0]];
      return out;""")
    assert r["corrupt"] == [0, 0, 1], r["corrupt"]
    assert r["array"] == 0
    assert r["badParts"] == [0, [1, 0, 0, 0, 0]], r["badParts"]
    assert r["unknown"] == [1, "keep", [9, 9], [1, 2], "yes", 2], f"fields this version does not know must survive a write: {r['unknown']}"
    assert r["pruned"][:3] == [90, "2026-12-24", False], r["pruned"]


@test
def langplus_store_shared_fixture(browser, base):
    """The same file is decoded by the iPhone tests (web/tests/fixtures/langplus-progress.json)."""
    fixture = json.loads((FIX / "langplus-progress.json").read_text(encoding="utf-8"))
    r = _run(browser, base, r"""
      wipe('es'); localStorage.setItem(St.progressKey('es'), JSON.stringify(arg)); St._forget();
      const now = 1798142400000, keys = ['w:rain', 'w:sun', 'a:golden', 'w:moon', 'w:star'], out = {};
      const s = St.summary('es', keys, now); out.summary = [s.total, s.levels, s.dueNow, s.skills];
      const noon = at(2026, 12, 24, 12), s2 = St.summary('es', keys, noon); out.today = s2.today; out.week = s2.week;
      out.due = St.due('es', keys, { now }); out.fresh = St.fresh('es', keys); out.left = St.newLeftToday('es', noon);
      out.item = St.item('es', 'w:moon'); out.rain = St.item('es', 'w:rain');
      St.record('es', 'w:rain', { result: 'seen', now }); const p = raw('es'); out.kept = [p.futureTop, p.items['w:moon'].futureField, p.items['w:sun'].top];
      wipe('es'); return out;""", fixture)
    assert r["summary"] == [5, [1, 1, 1, 0, 2], 2, {"l": [14, 17], "r": [5, 6], "s": [2, 2], "b": [0, 0]}], r["summary"]
    assert r["today"] == {"n": 12, "ok": 10, "new": 3, "sec": 240, "spk": 2}, r["today"]
    assert r["week"] == [False, False, False, False, True, False, True], r["week"]
    assert r["due"] == ["w:sun", "a:golden"], f"oldest due first: {r['due']}"
    assert r["fresh"] == ["w:star"] and r["left"] == 3, (r["fresh"], r["left"])
    assert r["item"]["b"] == 5 and r["item"]["stars"] == 3 and r["item"]["futureField"] == "kept", r["item"]
    assert r["rain"]["sk"] == {"l": [3, 4], "r": [0, 0], "s": [0, 0], "b": [0, 0]} and r["rain"]["up"] == "2026-12-24", r["rain"]
    assert r["kept"] == [{"x": 1}, "kept", 4], r["kept"]


@test
def langplus_pick_session_and_distractors(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {}, t = at(2026, 12, 24, 10), pool = ctx.keys('w');
      out.pool = pool.length; out.groups = [ctx.keys('w', 'g2').length, ctx.keys('a'), ctx.keys('m'), ctx.keys('c').length];
      const box0 = (keys) => keys.filter((k) => St.item('zz', k).b === 0).length, uniq = (keys) => new Set(keys).size === keys.length;
      let s = Pk.pickSession('zz', pool, { size: 8, maxNew: 3, now: t }); out.empty = [s.length, box0(s), uniq(s), s.slice().sort().join()];
      for (const k of pool.slice(0, 5)) St.record('zz', k, { result: 'seen', now: t });           // five of today's six new words are used
      s = Pk.pickSession('zz', pool, { size: 8, maxNew: 3, now: t + 1 }); out.allowance = [s.length, box0(s), uniq(s), pool.slice(0, 5).every((k) => s.includes(k))];
      s = Pk.pickSession('zz', pool, { size: 8, maxNew: 0, now: t + 1 }); out.noNew = [s.length, box0(s)];
      for (const k of pool.slice(5, 9)) St.place('zz', k, 2, t);                                    // four words known already, not due until tomorrow
      s = Pk.pickSession('zz', pool, { size: 8, maxNew: 0, now: t + 1 }); out.filler = [s.length, box0(s), uniq(s)];
      s = Pk.pickSession('zz', pool, { size: 3, maxNew: 3, now: t + 1 }); out.small = [s.length, box0(s)];
      s = Pk.pickSession('zz', pool.concat(pool), { size: 8, maxNew: 3, now: t + 1 }); out.twice = uniq(s);
      out.spread = Pk.spreadGroups(['w:a1', 'w:a2', 'w:b1', 'w:b2'], (k) => ctx.get(k).group).join();
      // distractors: never the target, never the same word (b3 "El Gato" is a1 "el gato"), never two with one picture (b4 shares a1's)
      let bad = [];
      for (const mode of ['meaning', 'sound']) for (const k of pool) for (const n of [1, 2, 3]) {
        const d = Pk.distractors(ctx, k, n, mode), me = ctx.get(k), icons = [me.icon].concat(d.map((x) => ctx.get(x).icon)).filter(Boolean);
        if (d.length > n || d.includes(k) || !uniq(d)) bad.push([mode, k, 'shape', d]);
        if (d.some((x) => ctx.get(x).t.toLowerCase() === me.t.toLowerCase())) bad.push([mode, k, 'same word', d]);
        if (mode === 'meaning' && new Set(icons).size !== icons.length) bad.push([mode, k, 'same picture', d]);
        if (d.some((x) => !x.startsWith('w:'))) bad.push([mode, k, 'kind', d]);
      }
      out.bad = bad;
      out.sound = Pk.distractors(ctx, 'w:a1', 1, 'sound'); out.soundKey = [Pk.soundKey('El Gató', 'es'), Pk.soundKey("l'été", 'fr'), Pk.editDistance('gato', 'pato'), Pk.soundDistance(ctx, 'w:a1', 'w:a2')];
      out.needIcon = Pk.distractors(ctx, 'w:a1', 3, 'meaning', { needIcon: true }).every((x) => !!ctx.get(x).icon);
      out.easy = Pk.distractors(ctx, 'w:c4', 2, 'meaning').map((x) => ctx.get(x).group);              // box 0: other groups first
      const p = raw('zz'); p.items['w:c4'] = { b: 3, due: 0 }; localStorage.setItem(St.progressKey('zz'), JSON.stringify(p)); St._forget();
      out.hard = Pk.distractors(ctx, 'w:c4', 2, 'meaning').map((x) => ctx.get(x).group);              // box 3: the same group first
      out.animal = Pk.distractors(ctx, 'a:frog', 2, 'meaning');
      wipe('zz'); return out;""")
    assert r["pool"] == 12 and r["groups"] == [4, ["a:frog"], ["m:sunny"], 0], (r["pool"], r["groups"])
    assert r["empty"] == [3, 3, True, "w:a1,w:a2,w:a3"], f"an empty record gives the first three new words: {r['empty']}"
    assert r["allowance"] == [6, 1, True, True], f"five due plus the one new word still allowed today: {r['allowance']}"
    assert r["noNew"] == [5, 0], r["noNew"]
    assert r["filler"] == [8, 0, True], f"due first, then met words that are not due yet: {r['filler']}"
    assert r["small"] == [3, 0], f"due words fill a small session before any new one: {r['small']}"
    assert r["twice"] is True
    assert r["spread"] == "w:a1,w:b1,w:a2,w:b2", r["spread"]
    assert r["bad"] == [], f"distractor rules broken: {r['bad'][:4]}"
    assert r["sound"] == ["w:a2"], f"'el pato' is the nearest in sound to 'el gato': {r['sound']}"
    assert r["soundKey"][:3] == ["gato", "ete", 1] and abs(r["soundKey"][3] - 1 / 7) < 1e-9, r["soundKey"]
    assert r["needIcon"] is True
    assert all(g != "g3" for g in r["easy"]) and r["hard"] == ["g3", "g3"], (r["easy"], r["hard"])
    assert r["animal"] == [], "the only animal has nobody to be mixed up with"


@test
def langplus_fill_tokens_ltr_and_rtl(browser, base):
    r = _run(browser, base, r"""
      const ctx = makeCtx(), out = {};
      let f = Pk.fill(ctx, 'wears', { animal: 'a:frog', clothes: 'w:c1' });
      out.es = [f.t, f.en, f.tokens.map((x) => x.t), f.tokens.map((x) => x.key)];
      f = Pk.fill(ctx, 'almost', { word: 'w:b2' }); out.almost = [f.t, f.tokens.map((x) => x.key)];
      out.missing = Pk.fill(ctx, 'nothing', {}); out.plain = Pk.fill(ctx, 'almost', { word: 'Ana' }).t;
      const he = { version: 1, language: { code: 'he', en: 'Hebrew', own: 'עברית', dir: 'rtl', voices: ['he-IL', 'he'] },
        animals: { frog: { t: 'הצפרדע', tr: 'ha-tsfardea', en: 'the frog' } }, groups: [{ id: 'clothes', t: 'בגדים', en: 'Clothes' }],
        words: [{ id: 'hat', group: 'clothes', t: 'כובע שמש', tr: 'kova shemesh', en: 'a sun hat', icon: null }], moods: {},
        phrases: [{ id: 'wears', t: '{animal} עם {clothes}.', tr: '{animal} im {clothes}.', en: '{animal} is wearing {clothes}.' }] };
      const hx = Cx.makeContext({ code: 'he', content: he, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null });
      f = Pk.fill(hx, 'wears', { animal: 'a:frog', clothes: 'w:hat' });
      out.he = [f.t, f.tr, f.tokens.map((x) => x.t), f.tokens.map((x) => x.key), hx.dir];
      const el = hx.text('w:hat'); out.bdi = [el.tagName, el.lang, el.dir, el.textContent];
      const pic = hx.picture('w:hat', 80); out.letter = [pic.className.includes('la-letter'), pic.getAttribute('aria-hidden'), pic.style.width];
      out.pics = ['wx:sun', 'swatch:#ff0000', 'dots:3', 'nonsense'].map((s) => ctx.picture(s, 60).className);
      out.voice = [ctx.hasVoice, await ctx.say('w:a1'), ctx.speech, ctx.weather.mood, ctx.animalsToday];
      return out;""")
    assert r["es"] == ["La rana lleva un gorro de sol.", "The frog is wearing en c1.", ["La", "rana", "lleva", "un", "gorro", "de", "sol."],
                       ["a:frog", "a:frog", None, "w:c1", "w:c1", "w:c1", "w:c1"]], r["es"]
    assert r["almost"] == ["¡Casi! Es el sol.", [None, None, "w:b2", "w:b2"]], r["almost"]
    assert r["missing"] is None and r["plain"] == "¡Casi! Es Ana.", (r["missing"], r["plain"])
    assert r["he"] == ["הצפרדע עם כובע שמש.", "Ha-tsfardea im kova shemesh.", ["הצפרדע", "עם", "כובע", "שמש."], ["a:frog", None, "w:hat", "w:hat"], "rtl"], \
        f"Hebrew tokens are in reading (logical) order: {r['he']}"
    assert r["bdi"] == ["BDI", "he", "rtl", "כובע שמש"], r["bdi"]
    assert r["letter"] == [True, "true", "80px"], r["letter"]
    assert "la-wx" in r["pics"][0] and "la-swatch" in r["pics"][1] and "la-dots" in r["pics"][2] and "la-letter" in r["pics"][3], r["pics"]
    assert r["voice"] == [False, False, None, "sunny", ["frog"]], f"no voice for the language: nothing is spoken: {r['voice']}"


@test
def langplus_runner_reasks_once_and_saves_once(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); Rn._resetVisit(); const calls = [], out = {};
      const store = { ...St, record: (c, k, o) => { calls.push([k, o.result, o.skill || null]); return St.record(c, k, o); } };
      let closed = 0; const ctx = makeCtx({ store, close: () => { closed++; } });
      const host = document.createElement('div'); document.body.appendChild(host);
      const seen = [], apis = [];
      const round = (key) => ({ key, skill: 'l', mount(el, api) { seen.push(key); apis.push(api); el.innerHTML = '<p class="probe">' + key + '</p>'; } });
      let done = null;
      const stop = Rn.runRounds(host, ctx, ['w:a1', 'w:b1', 'w:c2', 'w:b2'].map(round), { title: 'Test', onDone: (x) => { done = x; } });
      out.dots0 = host.querySelectorAll('.lp-dots li').length;
      apis[0].answer('wrong'); apis[0].answer('right');                 // only the first answer of a round counts
      out.dots1 = host.querySelectorAll('.lp-dots li').length; await wait(1100);
      apis[1].answer('seen'); await wait(60);
      host.querySelector('.lp-peek').click(); out.peek = host.querySelector('.lp-peektext').textContent;
      apis[2].answer('right'); out.nextShown = !host.querySelector('[data-lp-next="round"]').hidden; out.praise = host.querySelector('.lp-feedback').textContent;
      host.querySelector('[data-lp-next="round"]').click(); await wait(20);
      out.back = [seen[3], apis[3].scored];
      apis[3].answer('right'); host.querySelector('[data-lp-next="round"]').click(); await wait(20);
      apis[4].answer('helped'); host.querySelector('[data-lp-next="round"]').click(); await wait(20);
      out.seen = seen; out.calls = calls.slice();   // a copy: the same list is emptied and used again below
      const end = host.querySelector('[data-lp-endcard]'); out.end = [!!end, end && end.querySelector('.lp-endtitle').textContent, end && end.querySelectorAll('.lp-grew li').length];
      out.plants = Array.from(host.querySelectorAll('.lp-grew .lp-plant')).map((x) => x.getAttribute('aria-label'));
      host.querySelector('[data-lp-end="done"]').click(); out.done = [done && done.keys.length, done && done.asked, closed];
      out.time = (raw('zz').days[St.dayKey()] || {}).sec || 0;
      stop(); stop(); out.gone = host.children.length;
      // A real choice round: a wrong tap is not an ending; the right one glows, and tapping it goes on.
      wipe('zz'); calls.length = 0;
      const one = Rn.choiceRound(ctx, 'w:a1', { prompt: 'text', answers: 'picture' });
      out.round = [one.skill, one.prompt, one.answers, one.choices.length, one.choices.includes('w:a1')];
      const stop2 = Rn.runRounds(host, ctx, [one, Rn.meetRound(ctx, 'w:c2')], {});
      const wrongBtn = Array.from(host.querySelectorAll('[data-lp-pick]')).find((b) => b.dataset.lpPick !== 'w:a1');
      wrongBtn.click(); const rightBtn = host.querySelector('[data-lp-pick="w:a1"]');
      out.afterMiss = [rightBtn.classList.contains('lp-glow'), wrongBtn.disabled, host.querySelector('.lp-feedback').textContent, calls.length, rightBtn.getAttribute('aria-label'), rightBtn.getAttribute('lang')];
      rightBtn.click(); out.afterRight = [calls.slice(), rightBtn.classList.contains('is-right')]; await wait(1100);
      out.meet = [!!host.querySelector('.lp-meet'), host.querySelector('.lp-meet .lp-t').textContent];
      host.querySelector('[data-lp-next="meet"]').click(); await wait(60);
      out.comesBack = [!!host.querySelector('.lp-choiceround'), calls.slice()];
      out.noText = Rn.choiceRound(ctx, 'w:a4', { prompt: 'hear', answers: 'picture' });   // no picture and no voice: asked with words
      out.noText = out.noText && [out.noText.prompt, out.noText.answers, out.noText.skill];
      out.none = Rn.choiceRound(ctx, 'a:frog', {}); out.unknown = [Rn.choiceRound(ctx, 'w:zzz', {}), Rn.meetRound(ctx, 'w:zzz')];
      stop2(); host.remove(); wipe('zz'); return out;""")
    assert r["dots0"] == 4 and r["dots1"] == 5, f"a missed word adds one more step: {r['dots0']}, {r['dots1']}"
    assert r["seen"] == ["w:a1", "w:b1", "w:c2", "w:a1", "w:b2"], f"the missed word comes back after two other rounds: {r['seen']}"
    assert r["back"] == ["w:a1", False], r["back"]
    assert r["calls"] == [["w:a1", "wrong", "l"], ["w:b1", "seen", "l"], ["w:c2", "helped", "l"], ["w:b2", "helped", "l"]], \
        f"each word is saved once (a peek turns 'right' into 'helped'; the word that came back is not saved again): {r['calls']}"
    assert r["peek"] == "en c2" and r["nextShown"] is True and "Muy bien" in r["praise"], (r["peek"], r["nextShown"], r["praise"])
    assert r["end"] == [True, "You helped 4 plants grow", 4], r["end"]
    assert len(r["plants"]) == 4 and all(p in ("seed", "sprout", "bud", "flower", "new") for p in r["plants"]), r["plants"]
    assert r["done"] == [4, 4, 0], r["done"]
    assert r["gone"] == 0
    assert r["round"] == ["r", "text", "picture", 2, True], r["round"]
    assert r["afterMiss"][0] is True and r["afterMiss"][1] is True and "Casi" in r["afterMiss"][2] and r["afterMiss"][3] == 0, r["afterMiss"]
    assert r["afterMiss"][4:] == ["el gato", "zz"], f"picture tiles are labelled in the language: {r['afterMiss']}"
    assert r["afterRight"] == [[["w:a1", "wrong", "r"]], True], r["afterRight"]
    assert r["meet"] == [True, "rojo"], r["meet"]
    assert r["comesBack"][0] is True and r["comesBack"][1] == [["w:a1", "wrong", "r"], ["w:c2", "seen", None]], r["comesBack"]
    assert r["noText"] == ["english", "text", "r"], r["noText"]
    assert r["none"] is None and r["unknown"] == [None, None], (r["none"], r["unknown"])


def _game_files_on_disk():
    """The game files in js/langplus: every file there that has a default export (the helpers have none)."""
    return sorted(f.stem for f in (ROOT / "js" / "langplus").glob("*.js") if re.search(r"^export default\b", f.read_text(encoding="utf-8"), re.M))


@test
def langplus_lists_name_only_files_on_disk(browser=None, base=None):
    """Nothing optional is asked for blind: a request for a file that is not there is a "404" error in the console.
    registry.js names exactly the game files in js/langplus, and data/lang/index.json names exactly the plus files."""
    src = (ROOT / "js" / "langplus" / "registry.js").read_text(encoding="utf-8")
    m = re.search(r"^export const FEATURE_FILES = \[(.*?)\];", src, re.M)
    assert m, "registry.js must keep FEATURE_FILES as a one-line list of file names"
    listed = re.findall(r'"([a-z0-9-]+)"', m.group(1))
    on_disk = _game_files_on_disk()
    assert len(listed) == len(set(listed)), f"FEATURE_FILES names a file twice: {listed}"
    assert sorted(listed) == on_disk, (f"js/langplus/registry.js FEATURE_FILES and the folder disagree: listed but not on disk "
                                       f"{sorted(set(listed) - set(on_disk))}, on disk but not listed {sorted(set(on_disk) - set(listed))}")
    lang = ROOT / "data" / "lang"
    idx = json.loads((lang / "index.json").read_text(encoding="utf-8"))
    plus = idx.get("plus", [])
    have = sorted(f.name[:-len(".plus.json")] for f in lang.glob("*.plus.json"))
    assert isinstance(plus, list) and sorted(plus) == have and len(plus) == len(set(plus)), (
        f'web/data/lang/index.json "plus" is {plus}, but the plus files on disk are {have} (copy the index to WeatherFrog/Animals/lang-index.json too)')
    assert set(plus) <= set(idx["languages"]), f'"plus" names a language that is not on offer: {plus}'
    ctx = (ROOT / "js" / "langplus" / "context.js").read_text(encoding="utf-8")
    assert "plusCodes()" in ctx and ".plus.json" in ctx, "context.js must ask the index before it asks for a plus file"


@test
def langplus_hub_shows_only_working_games(browser, base):
    """The tiles under Language Animals: a game that is registered and available gets a tile, opening it hides the
    first-version screen, ctx.close() brings it back, and with no games nothing is drawn."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")
    try:
        p = s.open()
        p.click("#openLanguage")
        p.wait_for_function("document.getElementById('laRoot').dataset.ready === '1' && window.__wfLangPlus && window.__wfLangPlus().ready", timeout=30000)
        st = p.evaluate("window.__wfLangPlus()")
        assert st["code"] == "es" and st["features"] == [] and st["open"] is None, st
        assert p.evaluate("document.querySelectorAll('#laPlusRoot .lp-tile').length") == 0, "no games, no tiles"
        r = p.evaluate("""async () => {
          const u = (x) => new URL(x, document.baseURI).href;
          const Rg = await import(u('js/langplus/registry.js')), St = await import(u('js/langplus/store.js'));
          window.__mounted = 0; window.__unmounted = 0;
          Rg.register({ id: 'demo', title: 'Demo game', icon: 'wx:sun', order: 2, available: () => true,
            mount(el, ctx) { window.__mounted++; el.innerHTML = '<h2>Demo</h2><button id="lpDemoClose" type="button">Close</button>'; el.querySelector('#lpDemoClose').onclick = () => ctx.close(); window.__demoCtx = ctx; return () => { window.__unmounted++; }; },
            makeRound: (ctx, key) => ({ key, skill: 'l', mount() {} }) });
          Rg.register({ id: 'hidden', title: 'Not for this language', icon: null, order: 1, available: () => false, mount() {} });
          Rg.register({ id: 'throws', title: 'Broken', icon: null, order: 3, available: () => { throw new Error('x'); }, mount() {} });
          Rg.register({ id: 'bad' });                                    // the wrong shape: ignored
          St.setSetting('slow', false);                                  // any settings change draws the tiles again
          const ctx = { code: 'es' };
          return { ids: Rg.features().map((f) => f.id), tiles: Array.from(document.querySelectorAll('#laPlusRoot .lp-tile')).map((b) => b.dataset.lpFeature),
            round: !!Rg.makeRound('demo', ctx, 'w:sun'), none: [Rg.makeRound('hidden', ctx, 'w:sun'), Rg.makeRound('gap', ctx, 'w:sun'), Rg.makeRound('throws', ctx, 'w:sun')],
            files: Rg.FEATURE_FILES };
        }""")
        assert r["ids"] == ["hidden", "demo", "throws"], r["ids"]
        assert r["tiles"] == ["demo"], f"only games that say they are available get a tile: {r['tiles']}"
        assert r["round"] is True and r["none"] == [None, None, None], (r["round"], r["none"])
        assert sorted(r["files"]) == _game_files_on_disk(), f"FEATURE_FILES must name the game files on disk and no others: {r['files']}"
        p.click('#laPlusRoot [data-lp-feature="demo"]')
        opened = p.evaluate("({ root: document.getElementById('laRoot').hidden, open: window.__wfLangPlus().open, mounted: window.__mounted, code: window.__demoCtx.code, words: window.__demoCtx.keys('w').length, mic: window.__demoCtx.speech ? window.__demoCtx.speech.mode() : 'none' })")
        assert opened["root"] is True and opened["open"] == "demo" and opened["mounted"] == 1 and opened["code"] == "es" and opened["words"] > 50, opened
        assert opened["mic"] in ("off", "none"), f"the microphone is off until a grown-up turns it on: {opened['mic']}"
        p.click("#lpDemoClose")
        closed = p.evaluate("({ root: document.getElementById('laRoot').hidden, open: window.__wfLangPlus().open, unmounted: window.__unmounted, focus: document.activeElement && document.activeElement.dataset.lpFeature })")
        assert closed == {"root": False, "open": None, "unmounted": 1, "focus": "demo"}, closed
        # Leaving the screen closes an open game.
        p.click('#laPlusRoot [data-lp-feature="demo"]')
        p.click("#languageBack") if p.is_visible("#languageBack") else p.keyboard.press("Escape")
        p.wait_for_function("window.__unmounted === 2", timeout=5000)
        assert p.evaluate("Object.keys(localStorage).filter((k) => k.startsWith('wf-lang-progress')).length") == 0, "looking at the tiles saves nothing"
        s.assert_no_console_errors(allow=("Failed to load resource",))  # a language may have no plus file yet
    finally:
        s.close()
