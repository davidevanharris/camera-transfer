"""Language Animals "plus", game 11: Chat with an Animal (js/langplus/chat.js): question, pause, answer.
The module is imported inside the app's own page and driven there with a made-up language, a made-up speaking
helper (so no microphone is ever opened), a context that behaves as if the device had a voice, and a store that
notes every write. The quiet gap is made short for the checks (Chat._setGap). Run through tests/run_all.py
(picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_chat"""
import re

from harness import test, Session, ROOT

# Shared by every check: the modules, a clean slate, a small made-up language with hello words, a plus file with
# the chat lines, a pretend speaking helper, and a store that notes what is saved.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Ch = await import(u('js/langplus/chat.js'));
  const FAR = 4102444800000;
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const seed = (items) => { localStorage.setItem(St.progressKey('zz'), JSON.stringify({ v: 1, lang: 'zz', items, days: {} })); St._forget(); };
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const W = (id, group, t, icon) => ({ id, group, t, en: 'en ' + id, say: 'say ' + id, icon });
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { frog: { t: 'la rana', en: 'the frog', kind: 'rana', say: 'la RA-na' } },
    groups: [{ id: 'g1', t: 'Uno', en: 'One' }, { id: 'g2', t: 'Dos', en: 'Two' }, { id: 'hello', t: 'Hola', en: 'Hello' }],
    words: [W('a1', 'g1', 'el gato', 'dots:1'), W('a2', 'g1', 'el pato', 'dots:2'), W('a3', 'g1', 'la mesa', 'dots:3'), W('a4', 'g1', 'un abrigo', null),
            W('b1', 'g2', 'la luna', 'wx:moon'), W('b2', 'g2', 'el sol', 'wx:sun'), W('b3', 'g2', 'la nube', 'dots:4'),
            W('hi', 'hello', 'hola', 'dots:9'), W('bye', 'hello', 'adiós', 'dots:10')],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } },
    phrases: [{ id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  const plus = { version: 1, code: 'zz', praise: [{ t: '¡Genial!', en: 'Great!' }],
    prompts: { howAreYou: { t: '¿Cómo estás?', en: 'How are you?' }, imFine: { t: 'Estoy bien, gracias.', en: "I'm fine, thank you." },
      whatIsIt: { t: '¿Qué es?', en: 'What is it?' }, isIt: { t: '¿Es {word}?', en: 'Is it {word}?' }, yes: { t: 'Sí.', en: 'Yes.' }, no: { t: 'No.', en: 'No.' },
      whatsYourName: { t: '¿Cómo te llamas?', en: 'What is your name?' }, myNameIs: { t: 'Me llamo {name}.', en: 'My name is {name}.' } } };
  const makeCtx = (extra = {}) => Cx.makeContext({ code: 'zz', content, plus, rand: () => 0, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null, ...extra });
  // A pretend speaking helper: `script` is the stars for each try in turn (the last one repeats).
  const fakeSpeech = (mode, script) => { const f = { now: mode, tries: 0, asked: [], stopped: 0, dropped: 0,
    mode() { return f.now; },
    attempt(x) { const s = script[Math.min(f.tries, script.length - 1)]; f.tries++; f.asked.push(x); return Promise.resolve({ mode: f.now, stars: s, heard: 'SECRETWORD' }); },
    playback() { return Promise.resolve(true); }, stop() { f.stopped++; }, drop() { f.dropped++; } }; return f; };
  const said = [];
  const voiced = (ctx) => Object.create(ctx, { hasVoice: { get: () => true }, say: { value: (t, o) => { said.push(t); return Promise.resolve(true); } } });
  const spy = () => { const calls = { record: [], speak: [] };
    const store = { ...St, record: (c, k, o) => { calls.record.push([k, o.result, o.skill || null]); return St.record(c, k, o); },
      recordSpeak: (c, k, s, n) => { calls.speak.push([k, s]); return St.recordSpeak(c, k, s, n); } };
    return { calls, store }; };
  const host = () => { const el = document.createElement('div'); document.body.appendChild(el); return el; };
  const q = (el, sel) => el.querySelector(sel);
  const has = (el, name) => !!el.querySelector('[data-ch="' + name + '"]');
  const tap = async (el, name, ms = 40) => { el.querySelector('[data-ch="' + name + '"]').click(); await wait(ms); };
  const pick = async (el, id, ms = 60) => { el.querySelector('[data-ch-pick="' + id + '"]').click(); await wait(ms); };
  const root = (el) => el.querySelector('[data-ch-chat]');
  const says = (el) => el.querySelector('.ch-says').textContent;
  const kinds = (s) => s.map((t) => t.kind);
  const typing = (el) => el.querySelectorAll('input, textarea, select, [contenteditable]').length;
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
def langplus_chat_script_builder(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}, f = Ch.default, ctx = makeCtx();
      out.shape = [f.id, f.order, f.title, f.icon, typeof f.available, typeof f.mount, typeof f.makeRound];
      out.available = f.available(ctx);
      // Nothing met yet: hello, one friendly question, goodbye. No word is asked that the child has never met.
      let s = Ch.buildScript(ctx);
      out.empty = [kinds(s), s.map((t) => t.mode), s[0].key, s[0].right, s[0].bubbles.map((b) => b.id).sort(), s[0].ask.t, s[0].answer.t];
      out.how = [s[1].ask.t, s[1].answer.t, s[1].key, s[1].speakKey, s[1].listen];
      out.bye = [s[2].key, s[2].right, s[2].ask.t];
      // The other friendly question: the animal gives its own kind word as its name. Never the child's name.
      s = Ch.buildScript(makeCtx({ rand: () => 0.9 }));
      out.name = [kinds(s), s[1].ask.t, s[1].answer.t, s[1].answer.en, s[1].key, s[1].listen, s[1].mode];
      // Words that are sprouts or more: two "What is it?" turns, the one ready for review first.
      seed({ 'w:a1': { b: 2, due: 0 }, 'w:b1': { b: 3, due: FAR }, 'w:a2': { b: 1, due: 0 }, 'w:a4': { b: 5, due: 0 } });
      out.whatKeys = [Ch.whatKeys(ctx, 2), Ch.whatKeys(ctx, 5)];
      s = Ch.buildScript(ctx);
      out.full = [kinds(s), s.map((t) => t.mode)];
      out.what = [s[2].key, s[2].speakKey, s[2].picture, s[2].ask.t, s[2].answer.t, s[2].right, s[2].bubbles.length, s[2].bubbles.some((b) => b.id === 'w:a1')];
      out.isit = [s[3].key, s[3].speakKey, s[3].picture, s[3].ask.t, s[3].ask.en, s[3].answer.t, s[3].then, s[3].right, s[3].bubbles.map((b) => b.id)];
      s = Ch.buildScript(makeCtx({ rand: () => 0.9 }));
      out.isitNo = [s[3].kind, s[3].ask.t !== '¿Es la luna?', s[3].answer.t, s[3].then, s[3].right];
      out.gap = Ch.GAP_MS;
      wipe('zz'); return out;""")
    assert r["shape"] == ["chat", 11, "Chat with an animal", "pic:hi", "function", "function", "undefined"], r["shape"]
    assert r["available"] is True
    assert r["empty"] == [["greet", "how", "bye"], ["bubbles", "say", "bubbles"], "w:hi", "w:hi", ["w:bye", "w:hi"], "hola", "hola"], r["empty"]
    assert r["how"] == ["¿Cómo estás?", "Estoy bien, gracias.", None, None, True], r["how"]
    assert r["bye"] == ["w:bye", "w:bye", "adiós"], r["bye"]
    assert r["name"] == [["greet", "name", "bye"], "¿Cómo te llamas?", "Me llamo Rana.", "My name is Frog.", None, False, "say"], \
        f"the name is the animal's own kind word, and the microphone is not used for it: {r['name']}"
    assert r["whatKeys"] == [["w:a1", "w:b1"], ["w:a1", "w:b1", "w:a2"]], f"ready first, then known, then met; a word with no picture is left out: {r['whatKeys']}"
    assert r["full"] == [["greet", "how", "what", "isit", "bye"], ["bubbles", "say", "bubbles", "say", "bubbles"]], \
        f"hello, one friendly question, two picture turns, goodbye; bubbles below level 3: {r['full']}"
    assert r["what"] == ["w:a1", "w:a1", "w:a1", "¿Qué es?", "el gato", "w:a1", 2, True], r["what"]
    assert r["isit"] == ["w:b1", None, "w:b1", "¿Es la luna?", "Is it en b1?", "Sí.", None, "yes", ["yes", "no"]], r["isit"]
    assert r["isitNo"] == ["isit", True, "No.", "w:b1", "no"], f"a 'no' answer is followed by the word itself: {r['isitNo']}"
    assert r["gap"] == 4000


@test
def langplus_chat_degraded_without_plus(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}, f = Ch.default; Ch._setGap(60);
      seed({ 'w:a1': { b: 3, due: 0 }, 'w:b1': { b: 4, due: FAR } });
      const ctx = voiced(makeCtx({ plus: null }));
      const s = Ch.buildScript(ctx);
      out.script = [kinds(s), s.map((t) => t.mode), s[1].ask, s[1].picture, s[1].answer.t, s[1].key];
      // On screen: the picture and a wait, then the word.
      const el = host(), stop = Ch.runChat(el, ctx, s.filter((t) => t.kind === 'show')); await wait(30);
      const b = q(el, '.ch-line.is-now [data-ch-bubble="animal"]');
      out.show = [root(el).getAttribute('data-ch-kind'), root(el).getAttribute('data-ch-mode'), !!q(b, '.lp-pic'), !!q(b, '.lp-t'), q(el, '.ch-panel .lp-ask').textContent, !!q(el, '.ch-gap'), said.slice()];
      await wait(300);
      out.after = [q(el, '[data-ch-bubble="model"] .lp-t').textContent, said.slice(), el.textContent.includes('Did you say it?'), has(el, 'yes'), has(el, 'now')];
      stop(); el.remove();
      // No hello words at all: no tile, an empty script, and a kind card if it is opened anyway.
      const bare = makeCtx({ plus: null, content: { ...content, words: content.words.filter((w) => w.group !== 'hello') } });
      const el2 = host(); let closed = 0; const bare2 = Object.create(bare, { close: { value: () => { closed++; } } });
      const un = f.mount(el2, bare2);
      out.none = [f.available(bare), Ch.buildScript(bare).length, !!q(el2, '.ch-empty'), !!root(el2)];
      q(el2, '[data-ch="back"]').click(); out.closed = closed; un(); out.cleared = el2.children.length; el2.remove();
      Ch._setGap(); wipe('zz'); return out;""")
    assert r["script"] == [["greet", "show", "show", "bye"], ["bubbles", "say", "say", "bubbles"], None, "w:a1", "el gato", "w:a1"], \
        f"without the plus file: only hello and goodbye, and a picture with a wait: {r['script']}"
    assert r["show"] == ["show", "say", True, False, "What is it? Say it out loud!", True, []], r["show"]
    assert r["after"] == ["el gato", ["el gato"], True, True, True], r["after"]
    assert r["none"] == [False, 0, True, False] and r["closed"] == 1 and r["cleared"] == 0, (r["none"], r["closed"], r["cleared"])


@test
def langplus_chat_gap_extends_and_never_fails(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}; Ch._setGap(1000);
      // The gap on its own.
      let ended = 0; const g = Ch.startGap(() => { ended++; });
      out.unit = [g.el.querySelectorAll('.ch-dot').length, g.total(), g.el.getAttribute('role'), /\d/.test(g.el.getAttribute('aria-label') + g.el.textContent)];
      g.more(); out.unit.push(g.total()); g.end(); g.end(); g.more(); out.unit.push(ended, g.total(), g.el.querySelectorAll('.ch-dot.is-full').length);
      // In the chat: "More time" adds one more gap; when it ends the animal simply answers.
      const { calls, store } = spy(), ctx = voiced(makeCtx({ store })), el = host();
      const how = Ch.buildScript(ctx).filter((t) => t.kind === 'how');
      const stop = Ch.runChat(el, ctx, how); await wait(60);
      out.start = [q(el, '.ch-gap').getAttribute('data-ch-gap'), has(el, 'more'), /\d/.test(q(el, '.ch-panel').textContent), !!q(el, '[data-ch-bubble="model"]')];
      await tap(el, 'more');
      out.more = q(el, '.ch-gap').getAttribute('data-ch-gap');
      await wait(1200);
      out.midway = [!!q(el, '.ch-gap'), !!q(el, '[data-ch-bubble="model"]')];
      await wait(1400);
      out.ended = [!!q(el, '.ch-gap'), q(el, '[data-ch-bubble="model"] .lp-t').textContent, el.textContent.includes('Did you say it?'), calls.record.length, calls.speak.length];
      out.kind = !/wrong|too slow|time is up|try harder|failed/i.test(el.textContent);
      stop(); el.remove(); Ch._setGap(); wipe('zz'); return out;""")
    assert r["unit"] == [3, 1000, "img", False, 2000, 1, 2000, 3], f"three dots, no number, more time adds a gap, it ends once: {r['unit']}"
    assert r["start"] == ["1000", True, False, False], r["start"]
    assert r["more"] == "2000"
    assert r["midway"] == [True, False], f"after 'More time' the gap is still open past its first length: {r['midway']}"
    assert r["ended"] == [False, "Estoy bien, gracias.", True, 0, 0], f"when the gap ends the animal answers and nothing is marked: {r['ended']}"
    assert r["kind"] is True


@test
def langplus_chat_say_mode_scores_as_seen_or_stars(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}; Ch._setGap(60);
      seed({ 'w:a1': { b: 3, due: 0 }, 'w:b1': { b: 3, due: FAR } });
      // 1. No listening (the microphone is off): "Did you say it?" Both answers are saved as "seen", once.
      let s = spy(), sp = fakeSpeech('asr', [3]), ctx = voiced(makeCtx({ store: s.store, speech: sp })), el = host();
      let script = Ch.buildScript(ctx).filter((t) => ['how', 'what', 'isit'].includes(t.kind));
      out.order = [kinds(script), script.map((t) => t.mode)];
      let stop = Ch.runChat(el, ctx, script); await wait(300);
      out.how = [root(el).getAttribute('data-ch-kind'), el.textContent.includes('Did you say it?'), has(el, 'yes'), has(el, 'now'), !!q(el, '.ch-listening')];
      await tap(el, 'yes', 300);
      out.afterHow = [root(el).getAttribute('data-ch-kind'), s.calls.record.slice()];
      said.length = 0; await tap(el, 'now');
      out.now = [s.calls.record.slice(), said.slice(), has(el, 'said'), has(el, 'yes')];
      await tap(el, 'said', 300);
      out.isit = [root(el).getAttribute('data-ch-kind'), s.calls.record.length];
      await tap(el, 'yes');
      out.end = [!!q(el, '[data-ch-end]'), s.calls.record.slice(), s.calls.speak.length, sp.tries];
      let it = St.item('zz', 'w:a1'); out.item = [it.b, it.seen, it.n, it.lapses];
      stop(); el.remove();
      // 2. The device listens for words: stars go to recordSpeak; the name turn never listens.
      St.setSetting('mic', true);
      s = spy(); sp = fakeSpeech('asr', [3, 1, 0]); ctx = voiced(makeCtx({ store: s.store, speech: sp })); el = host();
      const name = Ch.buildScript(voiced(makeCtx({ rand: () => 0.9 }))).find((t) => t.kind === 'name');
      const all = Ch.buildScript(ctx), by = (k) => all.find((t) => t.kind === k);
      stop = Ch.runChat(el, ctx, [by('what'), by('how'), name, by('isit')]); await wait(200);
      out.three = [s.calls.speak.slice(), says(el), sp.asked.slice(), el.textContent.includes('Did you say it?'), has(el, 'next'), root(el).getAttribute('data-ch-stars')];
      await tap(el, 'next', 200);
      out.one = [s.calls.speak.length, s.calls.record.length, says(el), sp.asked[1], sp.tries];
      await tap(el, 'next', 300);
      out.name = [root(el).getAttribute('data-ch-kind'), sp.tries, el.textContent.includes('Did you say it?'), !!q(el, '.ch-tip') || el.textContent.includes('Me llamo Rana.'), typing(el)];
      await tap(el, 'yes', 200);
      out.zero = [root(el).getAttribute('data-ch-kind'), sp.tries, s.calls.speak.length, s.calls.record.slice(), says(el), has(el, 'next')];
      out.secret = [el.textContent.includes('SECRETWORD'), JSON.stringify(localStorage).includes('SECRETWORD')];
      await tap(el, 'next'); out.end2 = !!q(el, '[data-ch-end]');
      it = St.item('zz', 'w:a1'); out.item2 = [it.stars, it.sk.s];
      stop(); out.dropped = sp.dropped >= 1; el.remove();
      Ch._setGap(); wipe('zz'); return out;""")
    assert r["order"] == [["how", "what", "isit"], ["say", "say", "say"]], r["order"]
    assert r["how"] == ["how", True, True, True, False], r["how"]
    assert r["afterHow"] == ["what", []], f"the friendly question has no word to save: {r['afterHow']}"
    assert r["now"] == [[["w:a1", "seen", None]], ["el gato"], True, False], f"'I'll say it now' is saved as 'seen' and the answer is said again: {r['now']}"
    assert r["isit"] == ["isit", 1], f"'I said it' does not save a second time: {r['isit']}"
    assert r["end"] == [True, [["w:a1", "seen", None], ["w:b1", "seen", None]], 0, 0], f"'Yes' is saved as 'seen'; the microphone is never opened while it is off: {r['end']}"
    assert r["item"] == [3, 1, 0, 0], r["item"]
    assert r["three"] == [[["w:a1", 3]], "The animal understood you!", ["w:a1"], False, True, "3"], r["three"]
    assert r["one"] == [1, 0, "I heard you!", "Estoy bien, gracias.", 2], f"a sentence with no word of its own saves nothing: {r['one']}"
    assert r["name"] == ["name", 2, True, True, 0], f"the name turn never listens and has nowhere to type: {r['name']}"
    assert r["zero"] == ["isit", 3, 1, [["w:b1", "seen", None]], "", True], f"a yes/no answer gives no stars to the word; nothing heard is never 'wrong': {r['zero']}"
    assert r["secret"] == [False, False], "what the device thought it heard is never shown or kept"
    assert r["end2"] is True and r["item2"] == [3, [1, 1]] and r["dropped"] is True, (r["end2"], r["item2"], r["dropped"])


@test
def langplus_chat_bubbles_mode_scores_listening(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}; seed({ 'w:a1': { b: 2, due: 0 } });
      const { calls, store } = spy(), sp = fakeSpeech('asr', [3]); St.setSetting('mic', true);
      const ctx = voiced(makeCtx({ store, speech: sp })), el = host();
      const script = Ch.buildScript(ctx).filter((t) => t.kind !== 'how');
      out.script = [kinds(script), script.map((t) => t.mode)];
      const stop = Ch.runChat(el, ctx, script); await wait(40);
      out.start = [root(el).getAttribute('data-ch-mode'), el.querySelectorAll('[data-ch-pick]').length, !!q(el, '.ch-gap'), q(el, '.lp-dots').children.length, said.slice()];
      const b = q(el, '[data-ch-pick="w:hi"]'); b.focus(); out.focus = [document.activeElement === b, b.tagName, b.type, !!q(b, '.lp-pic'), q(b, '.lp-t').textContent];
      await pick(el, 'w:hi');
      out.right = [calls.record.slice(), root(el).getAttribute('data-ch-result'), q(el, '[data-ch-bubble="model"] .lp-t').textContent, says(el), has(el, 'next'), q(el, '[data-ch-pick="w:bye"]').disabled];
      await tap(el, 'next');
      // A wrong tap: it fades, the right one glows and is said, the child taps it to go on. Saved as "wrong", once.
      const wrong = Array.from(el.querySelectorAll('[data-ch-pick]')).map((x) => x.getAttribute('data-ch-pick')).find((id) => id !== 'w:a1');
      said.length = 0; await pick(el, wrong);
      out.miss = [calls.record.length, q(el, '[data-ch-pick="w:a1"]').classList.contains('lp-glow'), says(el), said.slice(), has(el, 'next')];
      await pick(el, wrong);
      await pick(el, 'w:a1');
      out.wrong = [calls.record.slice(1), root(el).getAttribute('data-ch-result'), has(el, 'next')];
      await pick(el, 'w:a1'); out.once = calls.record.length;
      await tap(el, 'next');
      // A peek at the English first: a right answer is then saved as "helped".
      out.beforePeek = q(el, '.ch-line.is-now .ch-en').hidden;
      await tap(el, 'peek');
      out.peek = [q(el, '.ch-line.is-now .ch-en').hidden, q(el, '.ch-line.is-now .ch-en').textContent, q(el, '[data-ch="peek"]').getAttribute('aria-expanded')];
      await pick(el, 'w:bye');
      out.helped = calls.record.slice(2);
      await tap(el, 'next'); out.end = [!!q(el, '[data-ch-end]'), q(el, '.lp-dots').getAttribute('aria-label')];
      const hi = St.item('zz', 'w:hi'), a1 = St.item('zz', 'w:a1');
      out.items = [hi.b, hi.sk.l, a1.b, a1.lapses, a1.sk.l]; out.mic = [sp.tries, calls.speak.length];
      stop(); el.remove(); wipe('zz'); return out;""")
    assert r["script"] == [["greet", "what", "bye"], ["bubbles", "bubbles", "bubbles"]], r["script"]
    assert r["start"] == ["bubbles", 2, False, 3, ["hola"]], f"two bubbles, no gap, the animal says hello: {r['start']}"
    assert r["focus"] == [True, "BUTTON", "button", True, "hola"], f"each bubble is a real button with a picture and the word: {r['focus']}"
    assert r["right"] == [[["w:hi", "right", "l"]], "right", "hola", "¡Genial!", True, True], r["right"]
    assert r["miss"] == [1, True, "¡Casi! Es el gato.", ["el gato"], False], f"nothing is saved on the wrong tap itself: {r['miss']}"
    assert r["wrong"] == [[["w:a1", "wrong", "l"]], "wrong", True], r["wrong"]
    assert r["once"] == 2, "a turn is saved once"
    assert r["beforePeek"] is True and r["peek"] == [False, "en bye", "true"], (r["beforePeek"], r["peek"])
    assert r["helped"] == [["w:bye", "helped", "l"]], r["helped"]
    assert r["end"] == [True, "All done"], r["end"]
    assert r["items"] == [1, [1, 1], 1, 1, [0, 1]], f"through store.record, skill 'l': {r['items']}"
    assert r["mic"] == [0, 0], "tapping bubbles never opens the microphone"


@test
def langplus_chat_no_name_input_rtl_and_open_close(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {}; Ch._setGap(60);
      // Right-to-left: the bubbles follow the language, the chat and its dots do not turn round.
      const rtl = voiced(makeCtx({ plus: null, content: { ...content, language: { ...content.language, dir: 'rtl' } } }));
      let el = host(), stop = Ch.runChat(el, rtl, Ch.buildScript(rtl)); await wait(40);
      const bub = q(el, '[data-ch-bubble="animal"]'), pk = q(el, '[data-ch-pick]');
      out.rtl = [root(el).getAttribute('dir'), q(el, '.lp-dots').getAttribute('dir'), bub.getAttribute('dir'), bub.classList.contains('ch-rtl'),
                 q(bub, 'bdi').getAttribute('dir'), q(bub, 'bdi').getAttribute('lang'), pk.getAttribute('dir'), pk.classList.contains('ch-rtl')];
      stop(); out.gone = el.children.length; stop(); el.remove();
      // The whole game, opened the way the hub opens it: nowhere to type at any step, and it closes cleanly.
      let closed = 0; const before = new Set(Object.keys(localStorage));
      const ctx = voiced(makeCtx({ rand: () => 0.9, close: () => { closed++; } })), f = Ch.default; el = host();
      const un = f.mount(el, ctx); await wait(40);
      const seen = [typing(el)]; out.title = [q(el, '.lp-title').textContent, !!document.getElementById('lpChatCss'), !!q(el, '.ch-friend .lp-pic')];
      await pick(el, 'w:hi'); seen.push(typing(el)); await tap(el, 'next', 300);
      out.name = [root(el).getAttribute('data-ch-kind'), q(el, '.ch-line.is-now [data-ch-bubble="model"] .lp-t').textContent]; seen.push(typing(el));
      await tap(el, 'yes'); seen.push(typing(el));
      await pick(el, 'w:bye'); await tap(el, 'next'); seen.push(typing(el));
      out.typing = seen; out.end = !!q(el, '[data-ch-end]');
      out.kept = Object.keys(localStorage).filter((k) => !before.has(k)).sort();
      out.noName = !/rana/i.test(JSON.stringify(Object.fromEntries(out.kept.map((k) => [k, localStorage.getItem(k)]))));
      await tap(el, 'again');
      out.again = [el.querySelectorAll('[data-ch-chat]').length, q(el, '.lp-dots li').className, root(el).getAttribute('data-ch-kind')];
      q(el, '[data-ch="close"]').click(); out.closed = closed;
      un(); out.cleared = el.children.length; un(); el.remove();
      Ch._setGap(); wipe('zz'); return out;""")
    assert r["rtl"] == ["ltr", "ltr", "rtl", True, "rtl", "zz", "rtl", True], r["rtl"]
    assert r["gone"] == 0
    assert r["title"] == ["Chat with an animal", True, True], r["title"]
    assert r["name"] == ["name", "Me llamo Rana."], r["name"]
    assert r["typing"] == [0, 0, 0, 0, 0], f"there is never anywhere to type a name: {r['typing']}"
    assert r["end"] is True
    assert r["kept"] == ["wf-lang-progress:v1:zz"], f"only the progress record is written: {r['kept']}"
    assert r["noName"] is True, "no name is kept"
    assert r["again"] == [1, "is-now", "greet"], f"'Again' starts a fresh chat: {r['again']}"
    assert r["closed"] == 1 and r["cleared"] == 0, (r["closed"], r["cleared"])


@test
def langplus_chat_source_asks_for_no_name_and_no_storage(browser=None, base=None):
    """The file itself: nothing to type into, no storage of its own, no network, and the microphone only through ctx.speech."""
    src = (ROOT / "js" / "langplus" / "chat.js").read_text(encoding="utf-8")
    code = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    code = "\n".join(line for line in code.splitlines() if not line.strip().startswith("//"))
    for banned in ("<input", "<textarea", "contenteditable", "localStorage", "sessionStorage", "indexedDB", "document.cookie",
                   "fetch(", "XMLHttpRequest", "sendBeacon", "WebSocket", "getUserMedia", "SpeechRecognition", "MediaRecorder"):
        assert banned not in code, f"chat.js must not use {banned}"
    assert not re.search(r"createElement\(\s*[\"'](input|textarea|select)[\"']", code), "chat.js must not make anything to type into"
    assert not re.search(r"\b(prompt|confirm|alert)\(", code), "chat.js must not ask with a system box"
    assert not re.search(r"h\(\s*[\"'](input|textarea|select)[\"']", code), "chat.js must not make anything to type into"
