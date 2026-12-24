"""Language Animals "plus", game 13: Count and Colour Chant (js/langplus/chant.js).
The module is imported inside the app's own page and driven there with a small made-up language, a stand-in for the
computer voice (so the order of the words can be read back) and a stand-in for Web Audio (so every tick that was made
can be counted and checked for being stopped). The beat is made very short, so nothing waits on real time. Run
through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_chant"""
from harness import test, Session

# Shared by every check: the modules, a clean slate, a small made-up language, a rhyme, a voice and an audio stand-in.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Ch = await import(u('js/langplus/chant.js'));
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const raw = (code) => JSON.parse(localStorage.getItem(St.progressKey(code)));
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const until = async (fn, tries = 600) => { for (let i = 0; i < tries; i++) { if (fn()) return true; await wait(10); } return false; };
  const W = (id, group, t, icon) => ({ id, group, t, en: 'en ' + id, say: 'say ' + id, icon });
  const language = { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] };
  const base = { version: 1, language, animals: { frog: { t: 'la rana', en: 'the frog', say: 'la RA-na' } },
    groups: [{ id: 'numbers', t: 'Los números', en: 'Numbers' }, { id: 'colours', t: 'Los colores', en: 'Colours' }, { id: 'weather', t: 'El tiempo', en: 'Weather' }],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } },
    phrases: [{ id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  // The numbers are out of order in the file on purpose: the chant counts by the dots.
  const content = { ...base, words: [W('two', 'numbers', 'dos', 'dots:2'), W('one', 'numbers', 'uno', 'dots:1'), W('three', 'numbers', 'tres', 'dots:3'), W('four', 'numbers', 'cuatro', 'dots:4'),
    W('red', 'colours', 'rojo', 'swatch:#d93a3a'), W('blue', 'colours', 'azul', 'swatch:#2f6fdb'), W('green', 'colours', 'verde', 'swatch:#2e9e4f'), W('sun', 'weather', 'el sol', 'wx:sun')] };
  const L = (t, en) => ({ t, en, say: 'say ' + en });
  const plus = { version: 1, code: 'zz', chant: [L('Uno, dos, tres, ¡salta otra vez!', 'One, two, three, jump again!'), L('Cuatro, cinco, seis, la rana salta.', 'Four, five, six, the frog hops.'),
    L('Siete, ocho, nueve, el sol está aquí.', 'Seven, eight, nine, the sun is here.'), L('¡Diez! Adiós.', 'Ten! Goodbye.')] };
  let seed = 7; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const makeCtx = (extra = {}) => Cx.makeContext({ code: 'zz', content, plus, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null, ...extra });
  // A context that "has a voice": what it is asked to say is written down, and each word takes `ms` to say.
  const voiced = (ctx, said, ms = 0) => { Object.defineProperty(ctx, 'hasVoice', { get: () => true });
    ctx.say = (t) => { said.push(t); return ms ? new Promise((r) => setTimeout(() => r(true), ms)) : Promise.resolve(true); }; ctx.stopSaying = () => {}; return ctx; };
  // Web Audio stand-in: every oscillator ever made is kept, with how often it was started, stopped and unplugged.
  const A = { ctxs: 0, closed: 0, osc: [] };
  class FakeAC {
    constructor() { A.ctxs++; this.state = 'running'; this.currentTime = 0; this.destination = {}; }
    createOscillator() { const o = { type: '', started: 0, stops: [], unplugged: 0, onended: null, frequency: { setValueAtTime() {} }, connect() {}, disconnect() { o.unplugged++; },
      start() { o.started++; }, stop(t) { o.stops.push(t === undefined ? 'now' : 'later'); } }; A.osc.push(o); return o; }
    createGain() { return { gain: { setValueAtTime() {}, exponentialRampToValueAtTime() {} }, connect() {}, disconnect() {} }; }
    close() { A.closed++; this.state = 'closed'; return Promise.resolve(); }
  }
  const realAC = [window.AudioContext, window.webkitAudioContext];
  window.AudioContext = FakeAC; window.webkitAudioContext = undefined;
  const allStopped = () => A.osc.every((o) => o.started === 1 && o.stops.includes('now') && o.unplugged >= 1);
  const newHost = () => { const host = document.createElement('div'); document.body.appendChild(host); return host; };
  const state = (host) => { const b = host.querySelector('.chant-play'); return b ? b.getAttribute('data-chant-state') : null; };
  const done = (host) => until(() => state(host) === 'done');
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
def langplus_chant_sequence_and_gap_pattern(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const F = Ch.default, ctx = makeCtx(), out = {};
      out.shape = [F.id, F.title, F.order, F.icon, typeof F.mount, typeof F.makeRound];
      out.beat = [Ch.BPM, Ch.BEAT_MS, Ch.PASSES];
      out.numbers = Ch.numberKeys(ctx); out.colours = Ch.colourKeys(ctx);
      const all = Ch.chants(ctx); out.ids = all.map((c) => c.id); out.icons = all.map((c) => c.icon); out.sizes = all.map((c) => c.items.length);
      out.noPlus = Ch.chants(makeCtx({ plus: null })).map((c) => c.id);
      out.emptyChant = Ch.chants(makeCtx({ plus: { version: 1, code: 'zz', chant: [] } })).map((c) => c.id);
      // Lines with nothing in them are dropped, and four lines are the most.
      const many = makeCtx({ plus: { version: 1, code: 'zz', chant: [L('', 'One'), L('a b', 'Two'), { en: 'Three' }, L('c', 'Four'), L('d', 'Five'), L('e', 'Six'), L('f', 'Seven')] } });
      out.lines = Ch.rhymeLines(many).map((l) => [l.key, l.t, l.en]);
      const nums = all[0].items, rhyme = all[2].items;
      const seq = (items, pass) => Ch.sequence(items, pass).map((s) => [s.index, s.key, s.gap, s.beats]);
      out.listen = seq(nums, 'listen'); out.together = seq(nums, 'together'); out.mine = seq(nums, 'mine');
      out.rhymeMine = seq(rhyme, 'mine');
      out.gapBeats = [Ch.gapBeats(nums[0]), Ch.gapBeats({ key: null, t: 'Hola' }), Ch.gapBeats({ key: null, t: 'a b c d e' })];
      out.nothing = [Ch.sequence([], 'mine').length, Ch.sequence(null, 'listen').length];
      // Without dots pictures the file order is kept; ten numbers are the most.
      const plain = { ...base, words: [W('two', 'numbers', 'dos', null), W('one', 'numbers', 'uno', null)] };
      out.fileOrder = Ch.numberKeys(makeCtx({ content: plain, plus: null }));
      const twelve = { ...base, words: Array.from({ length: 12 }, (_, i) => W('n' + (i + 1), 'numbers', 'num' + (i + 1), 'dots:' + ((i % 10) + 1))) };
      out.cap = Ch.numberKeys(makeCtx({ content: twelve, plus: null })).length;
      // Offered or not: one number is not a chant; a rhyme alone is.
      const lone = { ...base, words: [W('one', 'numbers', 'uno', 'dots:1'), W('sun', 'weather', 'el sol', 'wx:sun')] };
      out.available = [F.available(ctx), F.available(makeCtx({ plus: null })), F.available(makeCtx({ content: lone, plus: null })), F.available(makeCtx({ content: lone })), F.available(null)];
      out.saved = localStorage.getItem(St.progressKey('zz'));
      return out;""")
    assert r["shape"] == ["chant", "Count and Colour Chant", 13, "dots:3", "function", "undefined"], r["shape"]
    assert r["beat"] == [80, 750, ["listen", "together", "mine"]], f"80 beats a minute: {r['beat']}"
    assert r["numbers"] == ["w:one", "w:two", "w:three", "w:four"], f"the numbers are chanted in counting order: {r['numbers']}"
    assert r["colours"] == ["w:red", "w:blue", "w:green"], r["colours"]
    assert r["ids"] == ["numbers", "colours", "rhyme"] and r["sizes"] == [4, 3, 4], (r["ids"], r["sizes"])
    assert r["icons"] == ["dots:3", "swatch:#d93a3a", "animal:frog"], r["icons"]
    assert r["noPlus"] == ["numbers", "colours"] and r["emptyChant"] == ["numbers", "colours"], f"without a rhyme only numbers and colours: {r['noPlus']} {r['emptyChant']}"
    assert r["lines"] == [[None, "a b", "Two"], [None, "c", "Four"], [None, "d", "Five"], [None, "e", "Six"]], r["lines"]
    plain = [[0, "w:one", False, 0], [1, "w:two", False, 0], [2, "w:three", False, 0], [3, "w:four", False, 0]]
    assert r["listen"] == plain and r["together"] == plain, f"listen and together say every word: {r['listen']} {r['together']}"
    assert r["mine"] == [[0, "w:one", False, 0], [1, "w:two", True, 1], [2, "w:three", False, 0], [3, "w:four", True, 1]], \
        f"my turn: every second word is a one-beat gap: {r['mine']}"
    assert r["rhymeMine"] == [[0, None, False, 0], [1, None, True, 6], [2, None, False, 0], [3, None, True, 2]], \
        f"a line of the rhyme gets one beat for each of its words: {r['rhymeMine']}"
    assert r["gapBeats"] == [1, 2, 5] and r["nothing"] == [0, 0], (r["gapBeats"], r["nothing"])
    assert r["fileOrder"] == ["w:two", "w:one"] and r["cap"] == 10, (r["fileOrder"], r["cap"])
    assert r["available"] == [True, True, False, True, False], r["available"]
    assert r["saved"] is None, "working out the chants saves nothing"


@test
def langplus_chant_seen_once_per_word_per_chant(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}, calls = [], said = [];
      const store = { ...St, record: (c, k, o) => { calls.push([k, o.result, o.skill || null]); return St.record(c, k, o); } };
      const ctx = voiced(makeCtx({ store }), said);
      const host = newHost(), q = (s) => host.querySelector(s);
      const un = Ch.mountChant(host, ctx, { beatMs: 5 });
      out.card = [q('[data-chant-card="choose"] h2').textContent, Array.from(host.querySelectorAll('[data-chant-pick]')).map((b) => b.dataset.chantPick), !!q('[data-chant="back"]'), calls.length];
      q('[data-chant-pick="numbers"]').click();                     // choosing a chant starts its "listen" pass
      out.started = [q('.chant-play').dataset.chantOpen, q('.chant-play').dataset.chantPass, host.querySelectorAll('.chant-item').length];
      out.listenDone = await done(host);
      out.listen = [said.slice(), calls.slice(), q('.chant-play').dataset.chantGaps, host.querySelectorAll('.chant-item.is-done').length,
                    q('[data-chant-pass-btn="together"]').classList.contains('chant-nextup'), q('.chant-status').textContent];
      q('[data-chant-pass-btn="together"]').click(); out.togetherDone = await done(host);
      out.together = [said.length, calls.length, q('.chant-play').dataset.chantPass, q('.chant-status').textContent];
      q('[data-chant-pass-btn="mine"]').click(); out.mineDone = await done(host);
      out.mine = [said.slice(8), calls.length, q('.chant-play').dataset.chantGaps, q('.chant-status').textContent, host.querySelectorAll('.chant-item.is-done').length];
      out.stored = ['w:one', 'w:two', 'w:three', 'w:four'].map((k) => [St.item('zz', k).seen, St.item('zz', k).b, St.item('zz', k).n]);
      // Opening the chant again is a new chant: each word is seen once more, however many passes are played.
      q('[data-chant="chooser"]').click(); out.backToCard = !!q('[data-chant-card="choose"]') && !q('.chant-play');
      q('[data-chant-pick="numbers"]').click(); await done(host);
      q('[data-chant-pass-btn="listen"]').click(); await done(host);
      out.again = [calls.length, St.item('zz', 'w:one').seen];
      // The rhyme: its lines are said, and nothing is saved for them.
      q('[data-chant="chooser"]').click(); const before = said.length;
      q('[data-chant-pick="rhyme"]').click(); out.rhymeDone = await done(host);
      out.rhyme = [said.slice(before), calls.length, host.querySelectorAll('.chant-linetile').length];
      out.onlySeen = calls.every((c) => c[1] === 'seen' && c[2] === null);
      un(); un(); out.gone = host.children.length; host.remove();
      out.keys = Object.keys(raw('zz').items).sort();
      // "My turn", slowly enough to look at the gap: only the dots show, nothing is said, then the word comes.
      wipe('zz'); const said2 = [], host2 = newHost(), q2 = (s) => host2.querySelector(s);
      const un2 = Ch.mountChant(host2, voiced(makeCtx(), said2), { beatMs: 300 });
      q2('[data-chant-pick="numbers"]').click(); said2.length = 0; q2('[data-chant-pass-btn="mine"]').click();
      out.gapSeen = await until(() => !!q2('[data-chant-yourturn]'));
      const tile = q2('[data-chant-item="1"]');
      out.gap = [q2('.chant-now .chant-word').hidden, !!q2('.chant-now .la-dots'), q2('.chant-now .la-dots').children.length, said2.slice(), tile.classList.contains('is-lit'), tile.classList.contains('is-gap'),
                 q2('.chant-play').dataset.chantStep, q2('[data-chant-yourturn]').textContent.includes('Your turn!')];
      out.answered = await until(() => !q2('[data-chant-yourturn]') && said2.length === 2);
      out.answer = [q2('.chant-now .chant-word').hidden, q2('.chant-now bdi').textContent, said2.slice()];
      un2(); host2.remove(); wipe('zz');
      window.AudioContext = realAC[0]; window.webkitAudioContext = realAC[1];
      return out;""")
    assert r["card"] == ["Count and Colour Chant", ["numbers", "colours", "rhyme"], True, 0], r["card"]
    assert r["started"] == ["numbers", "listen", 4], r["started"]
    assert r["listenDone"] is True and r["togetherDone"] is True and r["mineDone"] is True and r["rhymeDone"] is True, "every pass comes to its end"
    words = ["w:one", "w:two", "w:three", "w:four"]
    assert r["listen"] == [words, [[k, "seen", None] for k in words], "", 4, True, "Now let's say it together!"], r["listen"]
    assert r["together"] == [8, 4, "together", "Now it's your turn!"], f"the second pass says every word again and saves nothing more: {r['together']}"
    assert r["mine"] == [words, 4, "1,3", "You chanted with the animals!", 4], f"my turn: gaps at the 2nd and 4th word, each then said as the answer: {r['mine']}"
    assert r["stored"] == [[1, 1, 0]] * 4, f"seen once, in box 1, never scored: {r['stored']}"
    assert r["backToCard"] is True
    assert r["again"] == [8, 2], f"a chant opened again counts once more, two passes or not: {r['again']}"
    assert r["rhyme"] == [["Uno, dos, tres, ¡salta otra vez!", "Cuatro, cinco, seis, la rana salta.", "Siete, ocho, nueve, el sol está aquí.", "¡Diez! Adiós."], 8, 4], r["rhyme"]
    assert r["onlySeen"] is True, "nothing in the chant is ever right or wrong"
    assert r["gone"] == 0 and r["keys"] == sorted(words), (r["gone"], r["keys"])
    assert r["gapSeen"] is True
    assert r["gap"] == [True, True, 2, ["w:one"], True, True, "1", True], f"in the gap the word is hidden, the dots show and nothing is said: {r['gap']}"
    assert r["answered"] is True and r["answer"] == [False, "dos", ["w:one", "w:two"]], r["answer"]


@test
def langplus_chant_audio_stopped_on_unmount(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}, said = [];
      const host = newHost(), q = (s) => host.querySelector(s);
      const un = Ch.mountChant(host, voiced(makeCtx(), said, 60), { beatMs: 10 });
      out.quietCard = [A.ctxs, A.osc.length];                        // the chooser makes no sound
      q('[data-chant-pick="colours"]').click(); out.firstTick = A.osc.length;
      out.done = await done(host);
      out.afterPass = [A.ctxs, A.osc.length >= 4, allStopped(), A.osc.every((o) => o.stops[0] === 'later')];
      let n = A.osc.length; q('[data-chant="drum"]').click();
      out.drum = [A.osc.length - n, A.osc[A.osc.length - 1].type];
      // Leave in the middle of a pass: nothing more is made, everything made is stopped, the audio is given back.
      q('[data-chant-pass-btn="together"]').click(); await wait(45);
      const mid = [A.osc.length, said.length, state(host)];
      un();
      const left = [A.osc.length, said.length];
      await wait(120);
      out.unmount = [mid[2], mid[0] > n + 1, A.osc.length === left[0], said.length === left[1], allStopped(), A.closed, host.children.length];
      un(); out.twice = A.closed; host.remove();
      // Beat sound off: the chant still runs to its end on screen, and makes no sound at all.
      const host2 = newHost(), q2 = (s) => host2.querySelector(s);
      const un2 = Ch.mountChant(host2, voiced(makeCtx(), []), { beatMs: 5 });
      q2('[data-chant-pick="numbers"]').click(); q2('[data-chant="sound"]').click(); n = A.osc.length;
      out.mutedDone = await done(host2); q2('[data-chant="drum"]').click();
      out.muted = [A.osc.length - n, q2('[data-chant="sound"]').getAttribute('aria-pressed'), q2('[data-chant="sound"]').textContent, host2.querySelectorAll('.chant-item.is-done').length, allStopped()];
      un2(); host2.remove();
      // The switch is remembered for the next chant on this page (then put back on for the other checks).
      const host3 = newHost(), q3 = (s) => host3.querySelector(s);
      const un3 = Ch.mountChant(host3, voiced(makeCtx(), []), { beatMs: 5 });
      q3('[data-chant-pick="colours"]').click(); await done(host3);
      out.remembered = [A.osc.length - n, q3('[data-chant="sound"]').getAttribute('aria-pressed')];
      q3('[data-chant="sound"]').click(); out.backOn = q3('[data-chant="sound"]').getAttribute('aria-pressed');
      un3(); host3.remove();
      out.totals = [A.ctxs, A.closed];
      // A browser with no Web Audio at all: still a chant.
      window.AudioContext = undefined; window.webkitAudioContext = undefined;
      const host4 = newHost(), un4 = Ch.mountChant(host4, voiced(makeCtx(), []), { beatMs: 5 });
      host4.querySelector('[data-chant-pick="numbers"]').click();
      out.noAudio = [await done(host4), host4.querySelectorAll('.chant-item.is-done').length, Ch.makeBeat({ beatMs: 5 }).drum()];
      un4(); host4.remove();
      // The beat on its own: waiting ends on a tick, stopping ends every wait, closing is final.
      window.AudioContext = FakeAC; const beats = []; const b = Ch.makeBeat({ beatMs: 5, onBeat: (c) => beats.push(c) });
      out.idle = [b.running(), await b.wait(3).then(() => 'at once')];
      b.start(); const c0 = b.count(); await b.wait(2); const c2 = b.count();
      let freed = false; const pending = b.wait(1000).then(() => { freed = true; }); b.stop(); await pending;
      out.beat = [c0, c2, freed, b.running(), b.live(), beats.slice(0, 3)];
      b.close(); b.start(); out.closed = [b.running(), b.drum()];
      window.AudioContext = realAC[0]; window.webkitAudioContext = realAC[1]; wipe('zz');
      return out;""")
    assert r["quietCard"] == [0, 0] and r["firstTick"] == 1, f"no sound before a chant starts; the first tick comes with it: {r['quietCard']} {r['firstTick']}"
    assert r["done"] is True
    assert r["afterPass"] == [1, True, True, True], f"one audio context; every tick is short and is stopped when the pass ends: {r['afterPass']}"
    assert r["drum"] == [1, "triangle"], r["drum"]
    assert r["unmount"] == ["playing", True, True, True, True, 1, 0], \
        f"leaving mid-chant: no more ticks or words, every oscillator stopped and unplugged, the context closed: {r['unmount']}"
    assert r["twice"] == 1, "leaving twice is safe"
    assert r["mutedDone"] is True and r["muted"] == [0, "false", "Beat sound: off", 4, True], f"with the beat sound off the chant still runs: {r['muted']}"
    assert r["remembered"] == [0, "false"] and r["backOn"] == "true", (r["remembered"], r["backOn"])
    assert r["totals"] == [2, 2], f"every audio context that was opened was closed: {r['totals']}"
    assert r["noAudio"] == [True, 4, False], r["noAudio"]
    assert r["idle"] == [False, "at once"], r["idle"]
    assert r["beat"] == [1, 3, True, False, 0, [1, 2, 3]], r["beat"]
    assert r["closed"] == [False, False], f"after close nothing can sound: {r['closed']}"


@test
def langplus_chant_reduced_motion_no_voice_and_hebrew(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {};
      // Calm (or the device's reduced motion): nothing bounces; the chant is the same otherwise.
      document.documentElement.classList.add('calm');
      const saidCalm = [], host = newHost(), q = (s) => host.querySelector(s);
      const un = Ch.mountChant(host, voiced(makeCtx(), saidCalm), { beatMs: 5 });
      q('[data-chant-pick="numbers"]').click(); const calmDone = await done(host); q('[data-chant="drum"]').click();
      out.calm = [calmDone, q('.chant-play').dataset.chantCalm, host.querySelectorAll('.chant-pulse').length, saidCalm.length, host.querySelectorAll('.chant-item.is-done').length];
      un(); host.remove(); document.documentElement.classList.remove('calm');
      // With motion allowed the lit tile and the drum give a small bounce.
      const host1 = newHost(), q1 = (s) => host1.querySelector(s);
      const un1 = Ch.mountChant(host1, voiced(makeCtx(), []), { beatMs: 5 });
      q1('[data-chant-pick="numbers"]').click(); await done(host1); q1('[data-chant="drum"]').click();
      out.motion = [q1('.chant-play').dataset.chantCalm, q1('[data-chant="drum"]').classList.contains('chant-pulse'), host1.querySelectorAll('.chant-item.chant-pulse').length];
      // Tiles are named in the language, English is only on peek, and a tap on a tile after the pass shows the word.
      const t0 = q1('[data-chant-item="0"]'); out.tile = [t0.getAttribute('aria-label'), t0.getAttribute('lang'), t0.tagName];
      t0.click(); out.peek0 = [q1('.chant-en').hidden, q1('[data-chant="peek"]').getAttribute('aria-expanded')];
      q1('[data-chant="peek"]').click(); out.peek1 = [q1('.chant-en').hidden, q1('.chant-en').textContent, q1('[data-chant="peek"]').getAttribute('aria-expanded')];
      un1(); host1.remove();
      // No voice for the language: the beat and the pictures still run, each word stays a little longer, the sound
      // guide is shown for a grown-up, and nothing is read aloud by another voice.
      wipe('zz'); const quiet = makeCtx(), host2 = newHost(), q2 = (s) => host2.querySelector(s);
      const un2 = Ch.mountChant(host2, quiet, { beatMs: 5 });
      out.quietCard = [quiet.hasVoice, !!q2('[data-chant-card="choose"] [data-chant-novoice]')];
      q2('[data-chant-pick="numbers"]').click(); const quietDone = await done(host2);
      q2('[data-chant-item="2"]').click();
      out.quiet = [quietDone, !!q2('.chant-play [data-chant-novoice]'), q2('.chant-now .la-sayguide').textContent.includes('say three'), host2.querySelectorAll('.chant-item.is-done').length, St.item('zz', 'w:three').seen];
      un2(); host2.remove();
      // Hebrew: the row of words runs right to left; the three numbered parts and the screen itself do not.
      const rtl = makeCtx({ content: { ...content, language: { ...language, dir: 'rtl' } } }), host3 = newHost(), q3 = (s) => host3.querySelector(s);
      const un3 = Ch.mountChant(host3, voiced(rtl, []), { beatMs: 5 });
      q3('[data-chant-pick="colours"]').click(); await done(host3);
      out.rtl = [q3('.chant-items').getAttribute('dir'), q3('.chant-passes').getAttribute('dir'), q3('.chant-play').getAttribute('dir'), q3('.chant-now bdi').getAttribute('dir'), q3('.chant-now bdi').getAttribute('lang')];
      out.buttons = Array.from(host3.querySelectorAll('.chant-play button')).every((b) => (b.getAttribute('aria-label') || b.textContent).trim().length > 0);
      un3(); host3.remove(); wipe('zz');
      window.AudioContext = realAC[0]; window.webkitAudioContext = realAC[1];
      return out;""")
    assert r["calm"] == [True, "1", 0, 4, 4], f"reduced motion: no bounce anywhere, the same chant: {r['calm']}"
    assert r["motion"] == ["0", True, 4], r["motion"]
    assert r["tile"] == ["uno", "zz", "BUTTON"], f"tiles are labelled in the language: {r['tile']}"
    assert r["peek0"] == [True, "false"] and r["peek1"] == [False, "en one", "true"], f"English only on peek: {r['peek0']} {r['peek1']}"
    assert r["quietCard"] == [False, True], r["quietCard"]
    assert r["quiet"] == [True, True, True, 4, 1], f"no voice: the chant runs on screen with the sound guide: {r['quiet']}"
    assert r["rtl"] == ["rtl", "ltr", "ltr", "rtl", "zz"], r["rtl"]
    assert r["buttons"] is True, "every button has a name"

