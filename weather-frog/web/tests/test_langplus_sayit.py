"""Language Animals "plus", game 4: Say It (js/langplus/sayit.js), the speaking ladder.
The module is imported inside the app's own page and driven there with a made-up language, a made-up speaking
helper (so no microphone is ever opened) and a store that notes every write. Run through tests/run_all.py
(picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_sayit"""
from harness import test, Session

FEEDBACK = {3: "The animal understood you!", 2: "So close. Listen once more.", 1: "I heard you! Let's listen again.",
            0: "I didn't catch that. Try a bit louder?"}

# Shared by every check: the modules, a clean slate, a small made-up language, a pretend speaking helper,
# a context that behaves as if the device had a voice (and notes what it is asked to say), and a store that
# notes what is saved.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Rn = await import(u('js/langplus/runner.js'));
  const Say = await import(u('js/langplus/sayit.js'));
  const FAR = 4102444800000;
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const raw = (code) => JSON.parse(localStorage.getItem(St.progressKey(code)));
  const seed = (items) => { localStorage.setItem(St.progressKey('zz'), JSON.stringify({ v: 1, lang: 'zz', items, days: {} })); St._forget(); };
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const W = (id, group, t, icon) => ({ id, group, t, en: 'en ' + id, say: 'say ' + id, icon });
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { frog: { t: 'la rana', en: 'the frog', say: 'la RA-na' } },
    groups: [{ id: 'g1', t: 'Uno', en: 'One' }, { id: 'g2', t: 'Dos', en: 'Two' }, { id: 'g3', t: 'Tres', en: 'Three' }],
    words: [W('a1', 'g1', 'el gato', 'dots:1'), W('a2', 'g1', 'el pato', 'dots:2'), W('a3', 'g1', 'la mesa', 'dots:3'), W('a4', 'g1', 'un abrigo', null),
            W('b1', 'g2', 'la luna', 'wx:moon'), W('b2', 'g2', 'el sol', 'wx:sun'), W('b3', 'g2', 'El Gato', 'dots:4'), W('b4', 'g2', 'la nube', 'dots:1'),
            W('c1', 'g3', 'un gorro de sol', 'dots:5'), W('c2', 'g3', 'rojo', 'swatch:#ff0000'), W('c3', 'g3', 'azul', 'swatch:#0000ff'), W('c4', 'g3', 'la rama', 'dots:6')],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } },
    phrases: [{ id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  const plus = { version: 1, code: 'zz', praise: [{ t: '¡Genial!', en: 'Great!' }],
    prompts: { listen: { t: 'Escucha.', en: 'Listen.' }, yourTurn: { t: '¡Te toca!', en: 'Your turn!' }, again: { t: 'Otra vez.', en: 'Again.' }, slowly: { t: 'Despacio.', en: 'Slowly.' } } };
  let seedN = 7; const rand = () => { seedN = (seedN * 16807) % 2147483647; return (seedN - 1) / 2147483646; };
  const makeCtx = (extra = {}) => Cx.makeContext({ code: 'zz', content, plus, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null, ...extra });
  // A pretend speaking helper: `script` is the stars for each try in turn (the last one repeats), or whole results.
  const fakeSpeech = (mode, script) => { const f = { now: mode, tries: 0, played: 0, stopped: 0, dropped: 0,
    mode() { return f.now; },
    attempt() { const s = script[Math.min(f.tries, script.length - 1)]; f.tries++; return Promise.resolve(typeof s === 'object' ? s : { mode: f.now, stars: s, heard: 'SECRETWORD' }); },
    playback() { f.played++; return Promise.resolve(true); }, stop() { f.stopped++; }, drop() { f.dropped++; } }; return f; };
  const said = [];
  const voiced = (ctx) => Object.create(ctx, { hasVoice: { get: () => true }, say: { value: (t, o) => { said.push([t, !!(o && o.slow)]); return Promise.resolve(true); } } });
  const spy = () => { const calls = { record: [], speak: [] };
    const store = { ...St, record: (c, k, o) => { calls.record.push([k, o.result]); return St.record(c, k, o); },
      recordSpeak: (c, k, s, n) => { calls.speak.push([k, s]); return St.recordSpeak(c, k, s, n); } };
    return { calls, store }; };
  const host = () => { const el = document.createElement('div'); document.body.appendChild(el); return el; };
  const q = (el, sel) => el.querySelector(sel);
  const has = (el, name) => !!el.querySelector('[data-si="' + name + '"]');
  const step = (el) => { const r = el.querySelector('.si-round'); return r ? r.getAttribute('data-si-step') : null; };
  const tap = async (el, name) => { el.querySelector('[data-si="' + name + '"]').click(); await wait(30); };
  const says = (el) => el.querySelector('.si-says').textContent;
  Say._noBeep(); Rn._resetVisit();
"""


def _run(browser, base, body, arg=None):
    """Opens the app (sample weather) and runs `body` (JavaScript that ends with `return …`) after the prelude."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")  # no game files are asked for by the hub here
    try:
        p = s.open()
        return p.evaluate("async (arg) => {" + PRELUDE + body + "}", arg)
    finally:
        s.close()


@test
def langplus_sayit_queue_and_steps_for_each_mode(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}, sp = fakeSpeech('asr', [3]);
      const plain = makeCtx({ speech: sp }), ctx = voiced(plain), f = Say.default;
      out.shape = [f.id, f.order, f.title, f.icon, typeof f.available, typeof f.mount, typeof f.makeRound];
      out.emptyRecord = [f.available(ctx), Say.queue(ctx)];
      seed({ 'w:a1': { b: 2, due: 0 }, 'w:a2': { b: 5, due: FAR }, 'w:a3': { b: 1, due: 0 }, 'w:a4': { b: 2, due: 500 }, 'w:b1': { b: 3, due: 1000 },
             'w:b2': { b: 3, due: FAR }, 'w:c2': { b: 4, due: FAR }, 'a:frog': { b: 2, due: FAR }, 'm:sunny': { b: 2, due: FAR } });
      out.queue = Say.queue(ctx); out.all = Say.queue(ctx, { limit: 20 }); out.available = f.available(ctx);
      // The microphone is off until a grown-up turns it on, whatever the helper says it could do.
      out.micOff = [Say.speechMode(ctx), Say.stepsFor(ctx, 'w:a1'), Say.stepsFor(plain, 'w:a1')];
      St.setSetting('mic', true);
      out.asr = [Say.speechMode(ctx), Say.stepsFor(ctx, 'w:a1'), Say.stepsFor(ctx, 'w:a4')];
      sp.now = 'compare'; out.compare = [Say.speechMode(ctx), Say.stepsFor(ctx, 'w:a1'), Say.stepsFor(plain, 'w:a1')];
      sp.now = 'something else'; out.odd = Say.speechMode(ctx);
      const none = voiced(makeCtx({ speech: null })); out.noHelper = [Say.speechMode(none), Say.stepsFor(none, 'w:a1')];
      const round = f.makeRound(ctx, 'w:a1'); out.round = [round.key, round.skill, round.record, round.peek, typeof round.mount];
      out.unknown = f.makeRound(ctx, 'w:zzz'); out.tries = Say.MAX_TRIES; out.feedback = Say.FEEDBACK;
      wipe('zz'); return out;""")
    assert r["shape"] == ["sayit", 4, "Say it", "wx:star", "function", "function", "function"], r["shape"]
    assert r["emptyRecord"] == [False, []], f"nothing to say before a word is a sprout: {r['emptyRecord']}"
    assert r["queue"] == ["w:a1", "w:a4", "w:b1", "w:a2", "w:c2"], f"ready words first (longest waiting first), then the best known, five in all: {r['queue']}"
    assert r["all"] == ["w:a1", "w:a4", "w:b1", "w:a2", "w:c2", "w:b2", "a:frog", "m:sunny"], f"box 1 is left out; animals and weather sentences count: {r['all']}"
    assert r["available"] is True
    assert r["micOff"] == ["off", ["listen", "shadow", "aloud"], ["guide", "aloud"]], r["micOff"]
    assert r["asr"] == ["asr", ["listen", "shadow", "alone", "name"], ["listen", "shadow", "alone"]], f"a word with no picture has no 'name the picture' step: {r['asr']}"
    assert r["compare"] == ["compare", ["listen", "shadow", "alone", "name"], ["guide", "record"]], r["compare"]
    assert r["odd"] == "off" and r["noHelper"] == ["off", ["listen", "shadow", "aloud"]], (r["odd"], r["noHelper"])
    assert r["round"] == ["w:a1", "s", False, "en a1", "function"], r["round"]
    assert r["unknown"] is None and r["tries"] == 3
    assert r["feedback"] == {str(k): v for k, v in FEEDBACK.items()}, r["feedback"]


@test
def langplus_sayit_stars_go_to_the_store_and_nothing_else(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const before = new Set(Object.keys(localStorage)), out = {};
      St.setSetting('mic', true); seed({ 'w:a1': { b: 2, due: 0 } });
      const { calls, store } = spy(), sp = fakeSpeech('asr', [1, 2, 3]);
      const ctx = voiced(makeCtx({ store, speech: sp })), el = host();
      const stop = Rn.runRounds(el, ctx, [Say.sayRound(ctx, 'w:a1')], {}); await wait(30);
      out.listen = [step(el), el.querySelectorAll('.si-pad').length, q(el, '.si-pads').getAttribute('aria-label'), said.slice(), has(el, 'skip'), has(el, 'mic')];
      await tap(el, 'next');
      out.shadow = [step(el), said.slice(1), calls.record.slice(), has(el, 'skip'), q(el, '.si-cue').textContent];
      await tap(el, 'next');
      out.alone = [step(el), calls.record.length, q(el, '.si-round .lp-word').hidden, q(el, '.si-stars').hidden, sp.tries, has(el, 'skip')];
      const stars = () => { const s = q(el, '.si-stars'); return [s.getAttribute('data-si-stars'), s.textContent, s.getAttribute('aria-label')]; };
      said.length = 0; await tap(el, 'mic');
      out.try1 = [sp.tries, calls.speak.slice(), says(el), stars(), q(el, '[data-si="mic"]').hidden, said.slice(), has(el, 'me'), has(el, 'model')];
      await tap(el, 'me'); out.played = sp.played;
      said.length = 0; await tap(el, 'mic');
      out.try2 = [calls.speak.slice(), says(el), stars()[0], said.slice()];
      await tap(el, 'mic');
      out.try3 = [calls.speak.slice(), says(el), stars(), q(el, '[data-si="mic"]').hidden, !!q(el, '.si-friend')];
      q(el, '[data-si="mic"]').click(); await wait(30); out.noFourth = sp.tries;
      await tap(el, 'next');
      out.name = [step(el), q(el, '.si-round .lp-word').hidden, q(el, '.lp-replay').hidden, calls.record.length];
      await tap(el, 'mic');
      out.named = [q(el, '.si-round .lp-word').hidden, calls.speak.length, sp.tries];
      await tap(el, 'next'); await wait(60);
      out.end = [!!q(el, '[data-lp-endcard]'), q(el, '.lp-endtitle') && q(el, '.lp-endtitle').textContent, sp.dropped >= 1];
      const it = St.item('zz', 'w:a1'); out.item = [it.b, it.stars, it.seen, it.n, it.ok, it.sk.s, raw('zz').days[St.dayKey()].spk];
      out.record = calls.record.slice();
      out.secret = [el.textContent.includes('SECRETWORD'), JSON.stringify(localStorage).includes('SECRETWORD')];
      out.newKeys = Object.keys(localStorage).filter((k) => !before.has(k) && k.startsWith('wf-lang')).sort();
      stop(); el.remove(); wipe('zz'); return out;""")
    assert r["listen"] == ["listen", 4, "Step 1 of 4: listen", [["w:a1", False]], False, False], r["listen"]
    assert r["shadow"] == ["shadow", [["Despacio.", False], ["w:a1", True]], [["w:a1", "seen"]], True, "Despacio."], f"step 2 says it slowly: {r['shadow']}"
    assert r["alone"] == ["alone", 2, False, True, 0, True], r["alone"]
    assert r["try1"] == [1, [["w:a1", 1]], FEEDBACK[1], ["1", "★☆☆", "1 star"], False, [["w:a1", False]], True, True], r["try1"]
    assert r["played"] == 1
    assert r["try2"] == [[["w:a1", 1], ["w:a1", 2]], FEEDBACK[2], "2", [["w:a1", True]]], f"two stars: said again slowly: {r['try2']}"
    assert r["try3"] == [[["w:a1", 1], ["w:a1", 2], ["w:a1", 3]], FEEDBACK[3], ["3", "★★★", "3 stars"], True, True], r["try3"]
    assert r["noFourth"] == 3, "no more than three tries on a step"
    assert r["name"] == ["name", True, True, 2], f"step 4 shows only the picture, and the hear-again button would give it away: {r['name']}"
    assert r["named"] == [False, 4, 4], r["named"]
    assert r["end"] == [True, "You helped 1 plant grow", True], r["end"]
    assert r["item"] == [2, 3, 3, 3, 2, [2, 3], 4], f"1 star is 'seen', 2 'helped', 3 'right'; the best stars are kept: {r['item']}"
    assert r["record"] == [["w:a1", "seen"], ["w:a1", "seen"]], f"only the two listening steps are saved as 'seen': {r['record']}"
    assert r["secret"] == [False, False], "what the device thought it heard is never shown or kept"
    assert r["newKeys"] == ["wf-lang-progress:v1:zz", "wf-lang-settings:v1"], r["newKeys"]


@test
def langplus_sayit_three_tries_on_each_step(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}; St.setSetting('mic', true); seed({ 'w:a1': { b: 2, due: 0 } });
      const { calls, store } = spy(), sp = fakeSpeech('asr', [0]);
      const ctx = voiced(makeCtx({ store, speech: sp })), el = host();
      const stop = Rn.runRounds(el, ctx, [Say.sayRound(ctx, 'w:a1')], {}); await wait(30);
      await tap(el, 'next'); await tap(el, 'next');
      await tap(el, 'mic'); out.one = [says(el), q(el, '[data-si="mic"]').hidden, has(el, 'me'), has(el, 'next'), q(el, '.si-stars').getAttribute('data-si-stars')];
      await tap(el, 'mic'); await tap(el, 'mic');
      out.three = [sp.tries, calls.speak.slice(), says(el), q(el, '[data-si="mic"]').hidden, has(el, 'next')];
      q(el, '[data-si="mic"]').click(); await wait(30); out.capped = [sp.tries, calls.speak.length];
      await tap(el, 'next'); await tap(el, 'mic');
      out.nextStep = [step(el), sp.tries, q(el, '[data-si="mic"]').hidden];
      const it = St.item('zz', 'w:a1'); out.item = [it.b, it.stars, it.n, it.lapses, it.seen];
      stop(); el.remove(); wipe('zz'); return out;""")
    assert r["one"] == [FEEDBACK[0], False, False, True, "0"], r["one"]
    assert r["three"] == [3, [["w:a1", 0], ["w:a1", 0], ["w:a1", 0]], FEEDBACK[0], True, True], r["three"]
    assert r["capped"] == [3, 3], f"a fourth tap does nothing: {r['capped']}"
    assert r["nextStep"] == ["name", 4, False], f"the next step has its own three tries: {r['nextStep']}"
    assert r["item"] == [2, 0, 0, 0, 6], f"a quiet try is never 'wrong': {r['item']}"


@test
def langplus_sayit_compare_mode_is_listen_to_yourself(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}; St.setSetting('mic', true); seed({ 'w:a1': { b: 2, due: 0 } });
      const { calls, store } = spy(), sp = fakeSpeech('compare', [3, 3, 3, { mode: 'compare', stars: 0, heard: '' }]);
      const ctx = voiced(makeCtx({ store, speech: sp })), el = host();
      const stop = Rn.runRounds(el, ctx, [Say.sayRound(ctx, 'w:a1')], {}); await wait(30);
      await tap(el, 'next'); await tap(el, 'next'); await tap(el, 'mic');
      out.first = [calls.speak.slice(), says(el), q(el, '.si-stars').hidden, has(el, 'model'), has(el, 'me'), has(el, 'yes'), has(el, 'again'),
                   el.textContent.includes('Does it sound alike?'), q(el, '[data-si="mic"]').hidden];
      await tap(el, 'me'); said.length = 0; await tap(el, 'model'); out.heard = [sp.played, said.slice()];
      await tap(el, 'again'); await tap(el, 'again');
      out.third = [sp.tries, calls.speak.length, has(el, 'again'), has(el, 'yes')];
      await tap(el, 'yes'); out.after = step(el);
      await tap(el, 'mic');
      out.quiet = [calls.speak[3], says(el), q(el, '[data-si="mic"]').hidden, q(el, '[data-si="skip"]').hidden, has(el, 'me'), q(el, '.si-round .lp-word').hidden];
      await tap(el, 'skip'); await wait(60); out.end = !!q(el, '[data-lp-endcard]');
      out.best = St.item('zz', 'w:a1').stars;
      stop(); el.remove(); wipe('zz'); return out;""")
    assert r["first"] == [[["w:a1", 1]], "I heard you!", True, True, True, True, True, True, True], \
        f"never more than one star without recognition, and no stars on screen: {r['first']}"
    assert r["heard"] == [1, [["w:a1", False]]], r["heard"]
    assert r["third"] == [3, 3, False, True], f"three tries, then only 'Yes': {r['third']}"
    assert r["after"] == "name"
    assert r["quiet"] == [["w:a1", 0], FEEDBACK[0], False, False, False, False], r["quiet"]
    assert r["end"] is True and r["best"] == 1, (r["end"], r["best"])


@test
def langplus_sayit_microphone_off_refused_and_no_voice(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}; seed({ 'w:a1': { b: 2, due: 0 } });
      // 1. A grown-up has not turned the microphone on: listen, say along, say it out loud. Nothing is recorded.
      let s = spy(), sp = fakeSpeech('asr', [3]), ctx = voiced(makeCtx({ store: s.store, speech: sp })), el = host();
      let stop = Rn.runRounds(el, ctx, [Say.sayRound(ctx, 'w:a1')], {}); await wait(30);
      out.offStart = [step(el), el.querySelectorAll('.si-pad').length];
      await tap(el, 'next'); await tap(el, 'next');
      out.off = [step(el), has(el, 'said'), has(el, 'mic'), has(el, 'skip'), q(el, '.si-grown').textContent];
      await tap(el, 'said'); await wait(60);
      out.offEnd = [!!q(el, '[data-lp-endcard]'), s.calls.record.slice(), s.calls.speak.length, sp.tries];
      stop(); el.remove();
      // 2. The microphone is on but was refused: carry on without it, with one line for a grown-up.
      St.setSetting('mic', true);
      s = spy(); sp = fakeSpeech('asr', [{ mode: 'off', stars: 0, heard: '' }]); ctx = voiced(makeCtx({ store: s.store, speech: sp })); el = host();
      stop = Rn.runRounds(el, ctx, [Say.sayRound(ctx, 'w:a1')], {}); await wait(30);
      await tap(el, 'next'); await tap(el, 'next'); out.before = step(el); await tap(el, 'mic');
      out.refused = [step(el), el.querySelectorAll('.si-pad').length, q(el, '.si-grown').textContent, s.calls.speak.length, has(el, 'mic'), has(el, 'said')];
      await tap(el, 'skip'); await wait(60); out.refusedEnd = [!!q(el, '[data-lp-endcard]'), s.calls.record.length];
      stop(); el.remove();
      // 3. No voice for the language (Belize Kriol): read the sound guide with a grown-up, record, hear yourself.
      s = spy(); sp = fakeSpeech('compare', [1]); ctx = makeCtx({ store: s.store, speech: sp }); el = host();
      stop = Rn.runRounds(el, ctx, [Say.sayRound(ctx, 'w:a1')], {}); await wait(30);
      out.guide = [ctx.hasVoice, step(el), el.querySelectorAll('.si-pad').length, q(el, '.lp-guidebig').textContent, q(el, '.lp-replay').hidden, el.querySelectorAll('.la-speak').length];
      await tap(el, 'next'); out.record = [step(el), s.calls.record.slice()];
      await tap(el, 'mic');
      out.noVoice = [says(el), has(el, 'model'), has(el, 'me'), has(el, 'yes'), has(el, 'next'), has(el, 'again'), el.textContent.includes('Does it sound alike?'), s.calls.speak.slice()];
      await tap(el, 'me'); out.played = sp.played;
      await tap(el, 'next'); await wait(60); out.noVoiceEnd = !!q(el, '[data-lp-endcard]');
      stop(); el.remove();
      // 4. No voice and no microphone.
      St.setSetting('mic', false); ctx = makeCtx({ speech: sp }); out.neither = Say.stepsFor(ctx, 'w:a1');
      wipe('zz'); return out;""")
    assert r["offStart"] == ["listen", 3], r["offStart"]
    assert r["off"] == ["aloud", True, False, True, "Grown-ups: the microphone can be turned on in the grown-up area."], r["off"]
    assert r["offEnd"] == [True, [["w:a1", "seen"], ["w:a1", "seen"], ["w:a1", "seen"]], 0, 0], f"'I said it' is saved as 'seen' and the microphone is never opened: {r['offEnd']}"
    assert r["before"] == "alone"
    assert r["refused"] == ["aloud", 3, "The microphone is not available just now. A grown-up can check it in the grown-up area.", 0, False, True], r["refused"]
    assert r["refusedEnd"] == [True, 2], r["refusedEnd"]
    assert r["guide"][:3] == [False, "guide", 2] and r["guide"][3].endswith("say a1") and r["guide"][4:] == [True, 0], f"no voice: no speaker buttons at all: {r['guide']}"
    assert r["record"] == ["record", [["w:a1", "seen"]]], r["record"]
    assert r["noVoice"] == ["I heard you!", False, True, False, True, True, False, [["w:a1", 1]]], f"there is no animal voice to compare with: {r['noVoice']}"
    assert r["played"] == 1 and r["noVoiceEnd"] is True
    assert r["neither"] == ["guide", "aloud"], r["neither"]


@test
def langplus_sayit_skip_saves_nothing(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}; St.setSetting('mic', true); seed({ 'w:a1': { b: 3, due: 0, seen: 4, stars: 1 } });
      const { calls, store } = spy(), sp = fakeSpeech('asr', [3]);
      const ctx = voiced(makeCtx({ store, speech: sp })), el = host(), key = St.progressKey('zz');
      const stop = Rn.runRounds(el, ctx, [Say.sayRound(ctx, 'w:a1')], {}); await wait(30);
      await tap(el, 'next');                                   // listening is saved as "seen"; from here on every step is skipped
      const before = localStorage.getItem(key), settings = localStorage.getItem(St.SETTINGS_KEY);
      const seen = []; seen.push(step(el)); await tap(el, 'skip'); seen.push(step(el)); await tap(el, 'skip'); seen.push(step(el)); await tap(el, 'skip'); await wait(60);
      out.steps = seen; out.same = [localStorage.getItem(key) === before, localStorage.getItem(St.SETTINGS_KEY) === settings];
      out.calls = [calls.record.length, calls.speak.length, sp.tries]; out.end = !!q(el, '[data-lp-endcard]');
      St._forget(); const it = St.item('zz', 'w:a1'); out.item = [it.b, it.stars, it.seen, it.n];
      stop(); el.remove(); wipe('zz'); return out;""")
    assert r["steps"] == ["shadow", "alone", "name"], r["steps"]
    assert r["same"] == [True, True], "skipping must not change what is saved"
    assert r["calls"] == [1, 0, 0], r["calls"]
    assert r["end"] is True and r["item"] == [3, 1, 5, 0], (r["end"], r["item"])


@test
def langplus_sayit_game_opens_runs_and_closes(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}; let closed = 0;
      const ctx = voiced(makeCtx({ speech: null, close: () => { closed++; } })), el = host(), f = Say.default;
      let un = f.mount(el, ctx);
      out.empty = [!!q(el, '.si-empty'), !!q(el, '[data-lp-run]'), q(el, 'h2').textContent];
      q(el, '[data-si="back"]').click(); out.closed = closed; un(); out.cleared = el.children.length;
      seed({ 'w:a1': { b: 2, due: 0 }, 'w:b1': { b: 4, due: FAR } });
      un = f.mount(el, ctx); await wait(30);
      out.run = [q(el, '.lp-title').textContent, el.querySelectorAll('.lp-dots li').length, q(el, '.si-round').getAttribute('data-lp-key'), step(el), !!document.getElementById('lpSayItCss')];
      // The keyboard works: every control is a real button that can take the focus.
      const b = q(el, '[data-si="next"]'); b.focus(); out.focus = [document.activeElement === b, b.tagName, b.type];
      await tap(el, 'next'); await tap(el, 'next'); await tap(el, 'said'); await wait(60);
      out.second = [q(el, '.si-round').getAttribute('data-lp-key'), step(el)];
      await tap(el, 'next'); await tap(el, 'skip'); await tap(el, 'skip'); await wait(60);
      out.end = [!!q(el, '[data-lp-endcard]'), q(el, '.lp-endtitle').textContent];
      q(el, '[data-lp-end="again"]').click(); await wait(60);
      out.again = [el.querySelectorAll('[data-lp-run]').length, step(el), q(el, '.si-round').getAttribute('data-lp-key')];
      un(); out.gone = el.children.length; un();
      el.remove(); wipe('zz'); return out;""")
    assert r["empty"] == [True, False, "Say it"] and r["closed"] == 1 and r["cleared"] == 0, (r["empty"], r["closed"], r["cleared"])
    assert r["run"] == ["Say it", 2, "w:a1", "listen", True], r["run"]
    assert r["focus"] == [True, "BUTTON", "button"], r["focus"]
    assert r["second"] == ["w:b1", "listen"], r["second"]
    assert r["end"] == [True, "You helped 2 plants grow"], r["end"]
    assert r["again"] == [1, "listen", "w:a1"], f"'Again' starts a fresh sitting: {r['again']}"
    assert r["gone"] == 0
