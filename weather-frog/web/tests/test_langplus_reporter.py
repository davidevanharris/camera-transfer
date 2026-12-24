"""Language Animals "plus", game 10: Weather Reporter (js/langplus/reporter.js).
The module is imported inside the app's own page and driven there with a made-up language, made-up weather, a
made-up speaking helper (so no microphone is ever opened) and a store that notes every write. Run through
tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_reporter
Expected values were worked out by hand."""
from harness import test, Session

FEEDBACK = {3: "The animal understood you!", 2: "So close. Listen once more.", 1: "I heard you! Let's listen again.",
            0: "I didn't catch that. Try a bit louder?"}
GROWN_UP_NOTE = "Grown-ups: the microphone can be turned on in the grown-up area."
MIC_GONE_NOTE = "The microphone is not available just now. A grown-up can check it in the grown-up area."

# Shared by every check: the modules, a clean slate, a small made-up language, a pretend speaking helper whose
# takes note when they are played and let go, a context for one kind of weather (the animal's clothes follow the
# weather as in the app: sun hat, leaf umbrella, scarf, nightcap, or nothing), and a store that notes what is saved.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Rep = await import(u('js/langplus/reporter.js'));
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const W = (id, group, t, en, icon, say) => ({ id, group, t, en, icon, ...(say ? { say } : {}) });
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { frog: { t: 'la rana', en: 'the frog', say: 'la RA-na' } },
    groups: [{ id: 'clothes', t: 'La ropa', en: 'Clothes' }, { id: 'actions', t: 'Las acciones', en: 'Actions' }, { id: 'hello', t: 'Los saludos', en: 'Hello' }],
    words: [W('sunhat', 'clothes', 'un sombrero', 'a sun hat', 'animal:golden:6', 'un som-BRE-ro'), W('leafumbrella', 'clothes', 'un paraguas de hoja', 'a leaf umbrella', 'animal:glass-manduriacu:7'),
            W('scarf', 'clothes', 'una bufanda', 'a scarf', 'animal:panda-red:8'), W('winterhat', 'clothes', 'un gorro', 'a woolly hat', 'animal:panda-giant:8'),
            W('nightcap', 'clothes', 'un gorro de dormir', 'a nightcap', 'animal:koala-nsw:9'), W('coat', 'clothes', 'un abrigo', 'a coat', 'pic:coat'), W('boots', 'clothes', 'unas botas', 'boots', 'pic:boots'),
            W('hops', 'actions', 'salta', 'hops', 'animal:glass-manduriacu:1'), W('walks', 'actions', 'camina', 'walks', 'animal:panda-giant:1'), W('flies', 'actions', 'vuela', 'flies', 'animal:alala:1'),
            W('hi', 'hello', 'hola', 'hello', 'pic:hi', 'O-la'), W('bye', 'hello', 'adiós', 'goodbye', 'pic:bye'), W('goodnight', 'hello', 'buenas noches', 'good night', 'pic:goodnight')],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' }, hot: { t: 'Hace calor.', en: 'It is hot.' }, rainy: { t: 'Está lloviendo.', en: 'It is raining.' },
             snowy: { t: 'Está nevando.', en: 'It is snowing.' }, clearNight: { t: 'La noche está despejada.', en: 'The night is clear.' }, cloudy: { t: 'Está nublado.', en: 'It is cloudy.' } },
    phrases: [{ id: 'wears', t: '{animal} lleva {clothes}.', en: '{animal} is wearing {clothes}.' }, { id: 'does', t: '{animal} {action}.', en: '{animal} {action}.' },
              { id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  const plus = { version: 1, code: 'zz', praise: [{ t: '¡Genial!', en: 'Great!' }], noAction: [] };
  let seedN = 7; const rand = () => { seedN = (seedN * 16807) % 2147483647; return (seedN - 1) / 2147483646; };
  const said = [];
  const CELL = { sunny: 6, hot: 6, rainy: 7, snowy: 8, clearNight: 9 }, WEAR = { 6: 'w:sunhat', 7: 'w:leafumbrella', 8: 'w:scarf', 9: 'w:nightcap' };
  // A reporter's context for one kind of weather. o: { isDay, real, animals, move, plus, content, store, speech, voice }.
  const rep = (mood, o = {}) => {
    const base = Cx.makeContext({ code: 'zz', content: o.content || content, plus: o.plus === undefined ? plus : o.plus, rand, store: o.store,
      weather: { mood, isDay: o.isDay !== false, tempC: 20, ...(o.real === false ? { real: false } : {}) },
      animalsToday: o.animals || ['frog'], speech: o.speech === undefined ? null : o.speech });
    const cell = CELL[mood] || 0;
    const extra = { cell: { get: () => cell }, outfit: { get: () => WEAR[cell] || null }, moveOf: { value: () => (o.move === undefined ? 'w:hops' : o.move) } };
    if (o.voice !== false) { extra.hasVoice = { get: () => true }; extra.say = { value: (t) => { said.push(t); return Promise.resolve(true); } }; }
    return Object.create(base, extra);
  };
  // A pretend speaking helper. Every try hands back a numbered take that notes when it is played and when it is let go.
  const fakeSpeech = (mode, stars) => { const f = { now: mode, tries: 0, played: [], released: [], back: 0, stopped: 0, dropped: 0, hold: null, refuse: false, noTake: false,
    mode() { return f.now; },
    async attempt() { const n = ++f.tries; if (f.hold) await f.hold; if (f.refuse) return { mode: 'off', stars: 0, heard: '' };
      return { mode: f.now, stars: Array.isArray(stars) ? stars[Math.min(n - 1, stars.length - 1)] : stars, heard: 'SECRETWORD',
        take: f.noTake ? undefined : { n, play() { f.played.push(n); return Promise.resolve(true); }, release() { f.released.push(n); } } }; },
    playback() { f.back++; return Promise.resolve(true); }, stop() { f.stopped++; }, drop() { f.dropped++; } }; return f; };
  const spy = () => { const calls = { record: [], speak: [] };
    const store = { ...St, record: (c, k, o) => { calls.record.push([k, o.skill || null, o.result]); return St.record(c, k, o); },
      recordSpeak: (c, k, s, n) => { calls.speak.push([k, s]); return St.recordSpeak(c, k, s, n); } };
    return { calls, store }; };
  const open = (ctx) => { const el = document.createElement('div'); document.body.appendChild(el); let closed = 0;
    const c = Object.create(ctx, { close: { value: () => { closed++; } } }); const stop = Rep.default.mount(el, c); return { el, stop, closed: () => closed }; };
  const q = (el, sel) => el.querySelector(sel);
  const has = (el, name) => !!el.querySelector('[data-wr="' + name + '"]');
  const step = (el) => el.querySelector('.wr').getAttribute('data-wr-step');
  const tap = async (el, name) => { el.querySelector('[data-wr="' + name + '"]').click(); await wait(30); };
  const cardKeys = (el) => Array.from(el.querySelectorAll('[data-wr-pick]')).map((b) => b.getAttribute('data-wr-pick'));
  const pick = async (el, key) => { el.querySelector('[data-wr-pick="' + key + '"]').click(); await wait(30); };
  const says = (el) => el.querySelector('.wr-says').textContent;
  const shown = (el) => Array.from(el.querySelectorAll('[data-wr-script] li')).map((li) => li.querySelector('.lp-t').textContent);
  // From the studio to the script, choosing the right card each time.
  const toScript = async (el, mood, word) => { await tap(el, 'start'); await pick(el, mood); await tap(el, 'next'); if (step(el) === 'second') { await pick(el, word); await tap(el, 'next'); } };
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
def langplus_reporter_lines_for_each_mood(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}, f = Rep.default;
      out.shape = [f.id, f.order, f.title, f.icon, typeof f.available, typeof f.mount, typeof f.makeRound];
      const L = (ctx) => Rep.reportLines(ctx).map((l) => [l.id, l.key, l.t, l.en]);
      out.sunny = L(rep('sunny')); out.rainy = L(rep('rainy')); out.snowy = L(rep('snowy'));
      out.night = L(rep('clearNight', { isDay: false })); out.cloudy = L(rep('cloudy'));
      out.guides = Rep.reportLines(rep('sunny')).map((l) => l.say);
      // Fewer lines when something is missing; never a broken sentence.
      out.noAction = L(rep('cloudy', { plus: { ...plus, noAction: ['frog'] } })).map((l) => l[0]);
      out.noMove = L(rep('cloudy', { move: null })).map((l) => l[0]);
      out.noAnimal = L(rep('sunny', { animals: [] })).map((l) => l[0]);
      out.noHello = L(rep('sunny', { content: { ...content, words: content.words.filter((w) => w.group !== 'hello') } })).map((l) => l[0]);
      out.noPhrase = L(rep('sunny', { content: { ...content, phrases: content.phrases.filter((p) => p.id !== 'wears') } })).map((l) => l[0]);
      const p = Rep.plan(rep('snowy')); out.plan = [p.mood, p.pretend, p.animal, p.cell, p.second, p.hello, p.bye];
      out.available = [f.available(rep('sunny')), f.available(rep('windy')), f.available(rep('sunny', { animals: [] }))];
      // The cards: today's among them, never two kinds of weather that can both be true, never two clothes drawn alike.
      const wc = Rep.weatherCards(rep('sunny'), 'm:sunny'); out.weatherCards = [wc.length, wc.includes('m:sunny'), wc.includes('m:hot'), new Set(wc).size];
      const sc = Rep.secondCards(rep('snowy'), { kind: 'wears', key: 'w:scarf' }, 8); out.clothesCards = [sc.length, sc.includes('w:scarf'), sc.includes('w:winterhat'), sc.every((k) => rep('snowy').get(k).group === 'clothes')];
      const ac = Rep.secondCards(rep('cloudy'), { kind: 'does', key: 'w:hops' }, 0); out.actionCards = ac.slice().sort();
      wipe('zz'); return out;""")
    assert r["shape"] == ["reporter", 10, "Weather reporter", "wx:cloud", "function", "function", "undefined"], r["shape"]
    assert r["sunny"] == [["hello", "w:hi", "Hola", "Hello"], ["weather", "m:sunny", "Hace sol.", "It is sunny."],
                          ["wears", "w:sunhat", "La rana lleva un sombrero.", "The frog is wearing a sun hat."], ["bye", "w:bye", "Adiós", "Goodbye"]], r["sunny"]
    assert [l[2] for l in r["rainy"]] == ["Hola", "Está lloviendo.", "La rana lleva un paraguas de hoja.", "Adiós"], r["rainy"]
    assert [l[2] for l in r["snowy"]] == ["Hola", "Está nevando.", "La rana lleva una bufanda.", "Adiós"], r["snowy"]
    assert [l[2] for l in r["night"]] == ["Hola", "La noche está despejada.", "La rana lleva un gorro de dormir.", "Buenas noches"], f"at night the sign-off is good night: {r['night']}"
    assert r["cloudy"] == [["hello", "w:hi", "Hola", "Hello"], ["weather", "m:cloudy", "Está nublado.", "It is cloudy."],
                           ["does", "w:hops", "La rana salta.", "The frog hops."], ["bye", "w:bye", "Adiós", "Goodbye"]], f"an animal that wears nothing today does something instead: {r['cloudy']}"
    assert r["guides"] == ["O-la", "A-se SOL", "la RA-na · un som-BRE-ro", ""], r["guides"]
    assert r["noAction"] == ["hello", "weather", "bye"] and r["noMove"] == ["hello", "weather", "bye"] and r["noAnimal"] == ["hello", "weather", "bye"], (r["noAction"], r["noMove"], r["noAnimal"])
    assert r["noHello"] == ["weather", "wears"] and r["noPhrase"] == ["hello", "weather", "does", "bye"], (r["noHello"], r["noPhrase"])
    assert r["plan"] == ["m:snowy", False, "a:frog", 8, {"kind": "wears", "key": "w:scarf"}, "w:hi", "w:bye"], r["plan"]
    assert r["available"] == [True, False, True], f"needs today's weather sentence, nothing else: {r['available']}"
    assert r["weatherCards"] == [3, True, False, 3], f"sunny is never offered beside hot: {r['weatherCards']}"
    assert r["clothesCards"] == [3, True, False, True], f"the woolly hat is drawn with the scarf on, so it is left out: {r['clothesCards']}"
    assert r["actionCards"] == ["w:flies", "w:hops", "w:walks"], r["actionCards"]


@test
def langplus_reporter_cards_are_scored_kindly(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {};
      // Right first time on both cards.
      let s = spy(), g = open(rep('sunny', { store: s.store })), el = g.el;
      out.studio = [step(el), has(el, 'start'), !!q(el, '.wr-desk'), q(el, '.lp-title').textContent];
      await tap(el, 'start');
      out.weather = [step(el), cardKeys(el).length, cardKeys(el).includes('m:sunny'), q(el, '.lp-prompt .lp-t').textContent, said.includes('m:sunny'), q(el, '[data-wr-pick="m:sunny"]').getAttribute('aria-label')];
      await pick(el, 'm:sunny');
      out.right = [s.calls.record.slice(), says(el), has(el, 'next'), q(el, '[data-wr-pick="m:sunny"]').classList.contains('is-right')];
      await tap(el, 'next');
      out.second = [step(el), cardKeys(el).includes('w:sunhat'), cardKeys(el).every((k) => k.startsWith('w:')), !!q(el, '.lp-choices .lp-pic')];
      await pick(el, 'w:sunhat'); out.right2 = s.calls.record.slice(1);
      await tap(el, 'next'); out.script = [step(el), shown(el)];
      g.stop(); el.remove(); wipe('zz');
      // A miss first: the tapped card wobbles, the right one glows, nothing is marked wrong, and it is saved as "helped".
      s = spy(); g = open(rep('sunny', { store: s.store })); el = g.el; await tap(el, 'start');
      const wrong = cardKeys(el).find((k) => k !== 'm:sunny'); await pick(el, wrong);
      out.miss = [s.calls.record.length, q(el, '[data-wr-pick="' + wrong + '"]').classList.contains('lp-wobble'), q(el, '[data-wr-pick="m:sunny"]').classList.contains('lp-glow'),
                  says(el), /wrong|✗|score/i.test(el.textContent), has(el, 'next')];
      await pick(el, 'm:sunny'); out.helped = s.calls.record.slice();
      await tap(el, 'next'); const wrong2 = cardKeys(el).find((k) => k !== 'w:sunhat'); await pick(el, wrong2); await pick(el, 'w:sunhat');
      out.helped2 = s.calls.record.slice(1);
      g.stop(); el.remove(); wipe('zz');
      // A peek at the English first: also "helped".
      s = spy(); g = open(rep('sunny', { store: s.store })); el = g.el; await tap(el, 'start');
      out.peekHidden = q(el, '.lp-peektext').hidden; await tap(el, 'peek');
      out.peek = [q(el, '.lp-peektext').hidden, q(el, '.lp-peektext').textContent]; await pick(el, 'm:sunny'); out.peeked = s.calls.record.slice();
      g.stop(); el.remove(); wipe('zz');
      // An animal that wears nothing today: the action card is only "seen".
      s = spy(); g = open(rep('cloudy', { store: s.store })); el = g.el; await tap(el, 'start'); await pick(el, 'm:cloudy'); await tap(el, 'next');
      out.does = [step(el), cardKeys(el).slice().sort(), !!q(el, '.lp-choices .lp-pic')]; await pick(el, 'w:hops'); out.doesSaved = s.calls.record.slice(1);
      g.stop(); el.remove(); wipe('zz');
      // No real weather to report: the child chooses the weather, any card is fine, and the report follows the choice.
      s = spy(); g = open(rep('sunny', { store: s.store, real: false })); el = g.el; await tap(el, 'start');
      const chosen = cardKeys(el).find((k) => k !== 'm:sunny'); out.pretendPrompt = !!q(el, '.lp-prompt'); await pick(el, chosen);
      out.pretend = [s.calls.record.slice(), has(el, 'next')]; out.chosen = chosen;
      await tap(el, 'next'); if (step(el) === 'second') { await pick(el, 'w:sunhat'); await tap(el, 'next'); }
      out.pretendLine = [shown(el)[1], rep('sunny').get(chosen).t];
      g.stop(); el.remove(); wipe('zz'); return out;""")
    assert r["studio"] == ["studio", True, True, "Weather reporter"], r["studio"]
    assert r["weather"] == ["weather", 3, True, "Hace sol.", True, "Hace sol."], f"the weather sentence is shown and said; the cards are labelled in the language: {r['weather']}"
    assert r["right"] == [[["m:sunny", "r", "right"]], "¡Genial!", True, True], r["right"]
    assert r["second"] == ["second", True, True, False], f"clothes cards are words, not pictures (the animal's picture shows the answer): {r['second']}"
    assert r["right2"] == [["w:sunhat", "r", "right"], ["a:frog", None, "seen"]], r["right2"]
    assert r["script"] == ["script", ["Hola", "Hace sol.", "La rana lleva un sombrero.", "Adiós"]], r["script"]
    assert r["miss"] == [0, True, True, "Hace sol.", False, False], f"a miss saves nothing yet and shows the answer: {r['miss']}"
    assert r["helped"] == [["m:sunny", "r", "helped"]], f"never 'wrong': {r['helped']}"
    assert r["helped2"] == [["w:sunhat", "r", "helped"], ["a:frog", None, "seen"]], r["helped2"]
    assert r["peekHidden"] is True and r["peek"] == [False, "It is sunny."] and r["peeked"] == [["m:sunny", "r", "helped"]], (r["peekHidden"], r["peek"], r["peeked"])
    assert r["does"] == ["second", ["w:flies", "w:hops", "w:walks"], True] and r["doesSaved"] == [["w:hops", None, "seen"], ["a:frog", None, "seen"]], (r["does"], r["doesSaved"])
    assert r["pretendPrompt"] is False and r["pretend"] == [[[r["chosen"], None, "seen"]], True], r["pretend"]
    assert r["pretendLine"][0] == r["pretendLine"][1], f"the report uses the weather the child chose: {r['pretendLine']}"


@test
def langplus_reporter_off_mode_says_it_out_loud(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const before = new Set(Object.keys(localStorage)), out = {};
      // A speaking helper is there, but no grown-up has turned the microphone on: it stays off.
      const s = spy(), sp = fakeSpeech('compare', 1), g = open(rep('sunny', { store: s.store, speech: sp })), el = g.el;
      out.mode = Rep.speechMode(rep('sunny', { speech: sp }));
      await toScript(el, 'm:sunny', 'w:sunhat');
      out.script = [step(el), shown(el), has(el, 'hear'), has(el, 'air'), has(el, 'peek'), Array.from(el.querySelectorAll('[data-wr-script] .la-en')).every((x) => x.hidden)];
      said.length = 0; await tap(el, 'hear'); await wait(30); out.heard = said.slice();
      await tap(el, 'peek'); out.english = Array.from(el.querySelectorAll('[data-wr-script] .la-en')).map((x) => [x.hidden, x.textContent]);
      const cards = s.calls.record.length; said.length = 0;
      await tap(el, 'air');
      out.air = [step(el), q(el, '[data-wr-air]').getAttribute('data-wr-air'), q(el, '[data-wr-air] .lp-t').textContent, has(el, 'mic'), has(el, 'next'), has(el, 'skip'),
                 q(el, '.wr-grown').textContent, q(el, '[data-wr-onair]').getAttribute('data-wr-onair'), said.slice()];
      const order = [];
      for (let i = 0; i < 4; i++) { order.push(q(el, '[data-wr-air]').getAttribute('data-wr-air')); await tap(el, 'next'); }
      out.order = order; out.saved = s.calls.record.slice(cards);
      out.done = [step(el), has(el, 'play'), has(el, 'again'), has(el, 'done'), q(el, '.lp-endtitle').textContent, shown(el).length];
      out.nothingSpoken = [s.calls.speak.length, sp.tries, Rep._takesHeld()];
      await tap(el, 'done'); out.closed = g.closed();
      await tap(el, 'again'); out.again = step(el);
      out.noWayOut = [el.querySelectorAll('a').length, /export|share|download|save my/i.test(el.textContent)];
      g.stop(); out.gone = el.children.length; el.remove();
      // No voice for the language (Belize Kriol): the script shows the sound guides, and nothing is read aloud.
      said.length = 0;
      const g2 = open(rep('sunny', { voice: false })), el2 = g2.el; await toScript(el2, 'm:sunny', 'w:sunhat');
      out.noVoice = [step(el2), has(el2, 'hear'), el2.querySelectorAll('[data-wr-script] .la-sayguide').length, !!q(el2, '[data-wr-script] .lp-speak'), /sound guide/.test(el2.textContent)];
      await tap(el2, 'air'); out.noVoiceAir = [has(el2, 'next'), !!q(el2, '[data-wr-air] .la-sayguide'), said.length];
      g2.stop(); el2.remove();
      out.newKeys = Object.keys(localStorage).filter((k) => !before.has(k) && k.startsWith('wf-lang')).sort();
      wipe('zz'); return out;""")
    lines = ["Hola", "Hace sol.", "La rana lleva un sombrero.", "Adiós"]
    assert r["mode"] == "off", "the microphone is off until a grown-up turns it on"
    assert r["script"] == ["script", lines, True, True, True, True], f"English only on a peek: {r['script']}"
    assert r["heard"] == lines, f"'Hear the report' says the lines in order: {r['heard']}"
    assert r["english"] == [[False, "Hello"], [False, "It is sunny."], [False, "The frog is wearing a sun hat."], [False, "Goodbye"]], r["english"]
    assert r["air"] == ["air", "hello", "Hola", False, True, False, GROWN_UP_NOTE, "off", ["Hola"]], f"hear the line, say it out loud, tap Next; no microphone: {r['air']}"
    assert r["order"] == ["hello", "weather", "wears", "bye"], r["order"]
    assert r["saved"] == [["w:hi", None, "seen"], ["m:sunny", None, "seen"], ["w:sunhat", None, "seen"], ["w:bye", None, "seen"]], r["saved"]
    assert r["done"] == ["done", False, True, True, "That was the weather. Thank you for your report!", 4], r["done"]
    assert r["nothingSpoken"] == [0, 0, 0], f"nothing was recorded: {r['nothingSpoken']}"
    assert r["closed"] == 1 and r["again"] == "studio", (r["closed"], r["again"])
    assert r["noWayOut"] == [0, False], f"no link, no export, no share: {r['noWayOut']}"
    assert r["gone"] == 0, "closing takes the game off the page"
    assert r["noVoice"] == ["script", False, 3, False, True], f"three of the four lines have a sound guide here: {r['noVoice']}"
    assert r["noVoiceAir"] == [True, True, 0], f"nothing is read aloud without a voice of the language: {r['noVoiceAir']}"
    assert r["newKeys"] == ["wf-lang-progress:v1:zz"], f"only the progress record is written: {r['newKeys']}"


@test
def langplus_reporter_takes_play_in_order_and_are_released(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}; St.setSetting('mic', true);
      let urls = 0; const realUrl = URL.createObjectURL; URL.createObjectURL = (...a) => { urls++; return realUrl.apply(URL, a); };
      const s = spy(), sp = fakeSpeech('compare', 3), g = open(rep('sunny', { store: s.store, speech: sp })), el = g.el;
      out.mode = Rep.speechMode(rep('sunny', { speech: sp }));
      await toScript(el, 'm:sunny', 'w:sunhat'); await tap(el, 'air');
      out.air = [step(el), has(el, 'mic'), has(el, 'skip'), has(el, 'next'), q(el, '[data-wr-onair]').getAttribute('data-wr-onair')];
      // The on-air light is on only while the microphone listens.
      let letGo; sp.hold = new Promise((res) => { letGo = res; });
      q(el, '[data-wr="mic"]').click(); await wait(30);
      out.listening = [q(el, '[data-wr-onair]').getAttribute('data-wr-onair'), q(el, '[data-wr="mic"]').getAttribute('aria-pressed'), says(el), q(el, '[data-wr-onair]').getAttribute('aria-label')];
      letGo(); sp.hold = null; await wait(30);
      out.try1 = [q(el, '[data-wr-onair]').getAttribute('data-wr-onair'), s.calls.speak.slice(), says(el), has(el, 'me'), has(el, 'next'), q(el, '[data-wr="mic"]').hidden, Rep._takesHeld(), !!q(el, '.si-stars, [data-wr-stars]')];
      await tap(el, 'me'); out.me = [sp.played.slice(), sp.back]; sp.played.length = 0;
      await tap(el, 'mic'); out.retry = [sp.tries, sp.released.slice(), Rep._takesHeld(), s.calls.speak.length];
      await tap(el, 'next');
      for (let i = 1; i < 4; i++) { await tap(el, 'mic'); await tap(el, 'next'); }
      out.done = [step(el), has(el, 'play'), Rep._takesHeld(), s.calls.speak.map((c) => c[0])];
      said.length = 0; await tap(el, 'play'); await wait(60);
      out.broadcast = [sp.played.slice(), said.slice(), sp.back];
      out.secret = [el.textContent.includes('SECRETWORD'), JSON.stringify(localStorage).includes('SECRETWORD')];
      g.stop(); out.closed = [Rep._takesHeld(), sp.released.slice().sort(), sp.dropped >= 1, sp.stopped >= 1, urls];
      el.remove(); wipe('zz');
      // "Again" also lets the takes go.
      St.setSetting('mic', true);
      const sp2 = fakeSpeech('compare', 1), g2 = open(rep('sunny', { speech: sp2 })), el2 = g2.el;
      await toScript(el2, 'm:sunny', 'w:sunhat'); await tap(el2, 'air'); await tap(el2, 'mic'); await tap(el2, 'next'); await tap(el2, 'skip'); await tap(el2, 'skip'); await tap(el2, 'skip');
      out.skipped = [step(el2), sp2.tries, Rep._takesHeld(), has(el2, 'play')];
      await tap(el2, 'again'); out.again = [step(el2), Rep._takesHeld(), sp2.released.slice()];
      g2.stop(); el2.remove(); wipe('zz');
      // A helper that hands back no take: "Hear me" plays the last try, and there is no broadcast to play.
      St.setSetting('mic', true);
      const sp3 = fakeSpeech('compare', 1); sp3.noTake = true; const g3 = open(rep('sunny', { speech: sp3 })), el3 = g3.el;
      await toScript(el3, 'm:sunny', 'w:sunhat'); await tap(el3, 'air'); await tap(el3, 'mic'); await tap(el3, 'me');
      out.noTake = [sp3.back, Rep._takesHeld()];
      for (let i = 0; i < 4; i++) await tap(el3, has(el3, 'next') ? 'next' : 'skip');
      out.noTakeDone = [step(el3), has(el3, 'play')];
      g3.stop(); el3.remove(); wipe('zz');
      // Where the device listens for the words (never on the web today): stars pick the kind words, and a quiet try is never "wrong".
      St.setSetting('mic', true);
      const s4 = spy(), sp4 = fakeSpeech('asr', [0, 2, 3]), g4 = open(rep('sunny', { store: s4.store, speech: sp4 })), el4 = g4.el;
      await toScript(el4, 'm:sunny', 'w:sunhat'); await tap(el4, 'air');
      const tries = []; for (let i = 0; i < 3; i++) { await tap(el4, 'mic'); tries.push([says(el4), has(el4, 'me'), q(el4, '[data-wr="mic"]').hidden]); }
      out.asr = tries; out.asrSaved = s4.calls.speak.slice(); out.asrItem = [St.item('zz', 'w:hi').lapses, St.item('zz', 'w:hi').stars];
      q(el4, '[data-wr="mic"]').click(); await wait(30); out.noFourth = sp4.tries;
      g4.stop(); el4.remove(); wipe('zz');
      // The microphone is refused: carry on out loud, with one line for a grown-up; nothing is saved for the try.
      St.setSetting('mic', true);
      const s5 = spy(), sp5 = fakeSpeech('compare', 1); sp5.refuse = true; const g5 = open(rep('sunny', { store: s5.store, speech: sp5 })), el5 = g5.el;
      await toScript(el5, 'm:sunny', 'w:sunhat'); await tap(el5, 'air'); await tap(el5, 'mic');
      out.refused = [step(el5), has(el5, 'mic'), has(el5, 'next'), q(el5, '.wr-grown').textContent, s5.calls.speak.length];
      // Closing while the microphone listens: the take that comes back late is let go at once.
      g5.stop(); el5.remove(); wipe('zz'); St.setSetting('mic', true);
      const sp6 = fakeSpeech('compare', 1); let late; sp6.hold = new Promise((res) => { late = res; });
      const g6 = open(rep('sunny', { speech: sp6 })), el6 = g6.el; await toScript(el6, 'm:sunny', 'w:sunhat'); await tap(el6, 'air');
      q(el6, '[data-wr="mic"]').click(); await wait(30); g6.stop(); late(); await wait(30);
      out.late = [Rep._takesHeld(), sp6.released.slice()];
      el6.remove(); URL.createObjectURL = realUrl; wipe('zz'); return out;""")
    assert r["mode"] == "compare"
    assert r["air"] == ["air", True, True, False, "off"], r["air"]
    assert r["listening"] == ["on", "true", "On air! Listening.", "On air light: on"], r["listening"]
    assert r["try1"] == ["off", [["w:hi", 1]], "I heard you!", True, True, False, 1, False], f"record and listen: at most one star is saved, none is shown: {r['try1']}"
    assert r["me"] == [[1], 0], f"'Hear me' plays this line's take: {r['me']}"
    assert r["retry"] == [2, [1], 1, 2], f"a new try replaces the old take, which is let go: {r['retry']}"
    assert r["done"] == ["done", True, 4, ["w:hi", "w:hi", "m:sunny", "w:sunhat", "w:bye"]], r["done"]
    assert r["broadcast"] == [[2, 3, 4, 5], [], 0], f"the takes play in order with nothing in between: {r['broadcast']}"
    assert r["secret"] == [False, False], "what the device thought it heard is never shown or saved"
    assert r["closed"] == [0, [1, 2, 3, 4, 5], True, True, 0], f"closing lets every take go; no object URLs were made: {r['closed']}"
    assert r["skipped"] == ["done", 1, 1, True] and r["again"] == ["studio", 0, [1]], (r["skipped"], r["again"])
    assert r["noTake"] == [1, 0] and r["noTakeDone"] == ["done", False], (r["noTake"], r["noTakeDone"])
    assert r["asr"] == [[FEEDBACK[0], False, False], [FEEDBACK[2], True, False], [FEEDBACK[3], True, True]], r["asr"]
    assert r["asrSaved"] == [["w:hi", 0], ["w:hi", 2], ["w:hi", 3]] and r["asrItem"] == [0, 3], (r["asrSaved"], r["asrItem"])
    assert r["noFourth"] == 3, "three tries on a line, then on"
    assert r["refused"] == ["air", False, True, MIC_GONE_NOTE, 0], r["refused"]
    assert r["late"] == [0, [1]], f"a take that arrives after closing is let go: {r['late']}"
