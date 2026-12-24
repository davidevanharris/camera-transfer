"""Language Animals "plus", game 7: Frog Says (js/langplus/frogsays.js).
The module is imported inside the app's own page and driven there with a small made-up language, its own "plus"
commands and no voice (so nothing is spoken and the six-second wait starts at once). Run through tests/run_all.py
(picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_frogsays"""
from harness import test, Session

# Shared by every check: the modules, a clean slate, and a small made-up language with eight commands.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Rn = await import(u('js/langplus/runner.js'));
  const Fs = await import(u('js/langplus/frogsays.js'));
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const raw = (code) => JSON.parse(localStorage.getItem(St.progressKey(code)));
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const W = (id, group, t, icon) => ({ id, group, t, en: 'en ' + id, say: 'say ' + id, icon });
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { frog: { t: 'la rana', en: 'the frog', say: 'la RA-na' } },
    groups: [{ id: 'actions', t: 'Uno', en: 'Actions' }, { id: 'body', t: 'Dos', en: 'Body' }, { id: 'hello', t: 'Tres', en: 'Hello' }],
    words: [W('hops', 'actions', 'salta', 'animal:glass-manduriacu:1'), W('walks', 'actions', 'camina', 'dots:2'),
            W('head', 'body', 'la cabeza', null), W('please', 'hello', 'por favor', null)],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } },
    phrases: [{ id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  const C = (id, t, en, word) => ({ id, t, en, say: 'say ' + id, word });
  const plus = { version: 1, code: 'zz', commands: [C('jump', '¡Salta!', 'Jump!', 'w:hops'), C('walk', '¡Camina!', 'Walk!', 'w:walks'),
    C('sleep', '¡Duerme!', 'Sleep!', 'w:sleeps'), C('wave', '¡Saluda!', 'Wave!', null), C('clap', '¡Aplaude!', 'Clap your hands!', null),
    C('touchHead', '¡Toca tu cabeza!', 'Touch your head!', 'w:head'), C('touchNose', '¡Toca tu nariz!', 'Touch your nose!', 'w:nose'), C('spin', '¡Gira!', 'Spin around!', null)] };
  let seed = 7; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const makeCtx = (extra = {}) => Cx.makeContext({ code: 'zz', content, plus, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null, ...extra });
  // Saves a plan the way playing it would: shown rounds as "seen", the others as "right".
  const play = (list, now) => list.forEach((p, i) => St.record('zz', p.key, { skill: 'l', result: p.mode === 'show' ? 'seen' : 'right', now: now + i }));
  const ids = (list) => list.map((p) => p.key.slice(2)), modes = (list) => list.map((p) => p.mode);
  const neighbours = (list) => list.some((p, i) => i > 0 && list[i - 1].key === p.key);
  const put = (code, items) => { localStorage.setItem(St.progressKey(code), JSON.stringify({ v: 1, lang: code, items, days: {} })); St._forget(code); };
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
def langplus_frogsays_unavailable_without_commands(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const F = Fs.default, out = {};
      out.shape = [F.id, F.title, F.order, typeof F.icon, typeof F.mount, typeof F.makeRound];
      out.none = [F.available(makeCtx({ plus: null })), F.available(makeCtx({ plus: { version: 1, code: 'zz' } })), F.available(makeCtx({ plus: { version: 1, code: 'zz', commands: [] } })),
                  F.available(makeCtx({ plus: { version: 1, code: 'zz', commands: [C('jump', '', 'Jump!', 'w:hops'), { t: 'x' }] } }))];
      const ctx = makeCtx(); out.yes = F.available(ctx);
      out.keys = Fs.commandKeys(ctx).length; out.plans = [Fs.plan(makeCtx({ plus: null })).length, Fs.makeRounds(makeCtx({ plus: null })).length];
      const r = F.makeRound(ctx, 'c:jump'); out.round = r && [r.key, r.skill, r.mode, r.peek, r.word, r.motion];
      out.nulls = [F.makeRound(ctx, 'w:hops'), F.makeRound(ctx, 'c:nothing'), F.makeRound(makeCtx({ plus: null }), 'c:jump'), Fs.frogRound(ctx, 'a:frog')];
      out.links = [Fs.linkedWord(ctx, 'c:sleep'), Fs.linkedWord(ctx, 'c:wave'), Fs.linkedWord(ctx, 'c:touchHead')];
      out.pics = [Fs.pictureSpec(ctx, 'c:jump'), Fs.pictureSpec(ctx, 'c:walk'), Fs.pictureSpec(ctx, 'c:touchHead'), Fs.pictureSpec(ctx, 'c:spin')];
      out.motions = ['jump', 'walk', 'sleep', 'wave', 'clap', 'touchHead', 'touchNose', 'spin', 'other'].map(Fs.motionFor);
      return out;""")
    assert r["shape"] == ["frogsays", "Frog Says", 7, "string", "function", "function"], r["shape"]
    assert r["none"] == [False, False, False, False], f"no commands (or none with words): the game is not offered: {r['none']}"
    assert r["yes"] is True and r["keys"] == 8 and r["plans"] == [0, 0], (r["yes"], r["keys"], r["plans"])
    assert r["round"] == ["c:jump", "l", "show", "Jump!", "w:hops", "bounce"], r["round"]
    assert r["nulls"] == [None, None, None, None], r["nulls"]
    assert r["links"] == [None, None, "w:head"], f"a link to a word the language file does not have is dropped: {r['links']}"
    assert r["pics"] == ["animal:glass-manduriacu:1", "dots:2", "animal:frog", "animal:frog"], r["pics"]
    assert r["motions"] == ["bounce", "sway", "sway", "sway", "bounce", "bounce", "bounce", "spin", "bounce"], r["motions"]


@test
def langplus_frogsays_show_then_withhold(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {}, t = new Date(2026, 11, 24, 10).getTime();
      const p1 = Fs.plan(ctx); out.p1 = [ids(p1), modes(p1), neighbours(p1)];
      out.saved0 = localStorage.getItem(St.progressKey('zz'));                 // planning saves nothing
      play(p1, t); out.met = ['c:jump', 'c:walk', 'c:sleep', 'c:wave'].map((k) => Fs.timesMet(ctx, k));
      const p2 = Fs.plan(ctx); out.p2 = [ids(p2), modes(p2), neighbours(p2)];
      play(p2, t + 100); play(Fs.plan(ctx), t + 200); play(Fs.plan(ctx), t + 300); play(Fs.plan(ctx), t + 400);
      const p6 = Fs.plan(ctx); out.p6 = [modes(p6).every((m) => m === 'listen'), new Set(ids(p6)).size, neighbours(p6)];
      out.short = [Fs.plan(ctx, { rounds: 3 }).length, Fs.plan(ctx, { rounds: 0 }).length];
      out.rounds = Fs.makeRounds(ctx).map((x) => x.mode).join();
      // One command only: it is still played, shown twice and then only said.
      wipe('zz'); const one = makeCtx({ plus: { version: 1, code: 'zz', commands: [C('jump', '¡Salta!', 'Jump!', 'w:hops')] } });
      out.one = modes(Fs.plan(one, { rounds: 4 }));
      wipe('zz'); return out;""")
    assert r["p1"] == [["jump", "walk", "sleep", "jump", "walk", "sleep", "jump", "walk"],
                       ["show", "show", "show", "show", "show", "show", "listen", "listen"], False], \
        f"a command is shown the first two times and only said from the third: {r['p1']}"
    assert r["saved0"] is None
    assert r["met"] == [3, 3, 2, 0], r["met"]
    assert r["p2"] == [["jump", "wave", "walk", "clap", "wave", "sleep", "clap", "touchHead"],
                       ["listen", "show", "listen", "show", "show", "listen", "show", "show"], False], r["p2"]
    assert r["p6"] == [True, 8, False], f"once every command has been met twice, all eight are only said: {r['p6']}"
    assert r["short"] == [3, 0], r["short"]
    assert r["rounds"] == "listen,listen,listen,listen,listen,listen,listen,listen", r["rounds"]
    assert r["one"] == ["show", "show", "listen", "listen"], r["one"]


@test
def langplus_frogsays_sitting_mode_filters_commands(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {};
      out.keys = Fs.commandKeys(ctx, { sitting: true }); out.all = Fs.commandKeys(ctx).length; out.list = Fs.SITTING;
      const p = Fs.plan(ctx, { sitting: true }); out.plan = [ids(p), modes(p), neighbours(p)];
      const noHands = makeCtx({ plus: { version: 1, code: 'zz', commands: [C('jump', '¡Salta!', 'Jump!', 'w:hops'), C('spin', '¡Gira!', 'Spin around!', null)] } });
      out.noHands = [Fs.commandKeys(noHands, { sitting: true }).length, Fs.plan(noHands, { sitting: true }).length];
      // The start card: stand up, or play sitting down; sitting starts the rounds with hand actions only.
      let closed = 0; const cx = makeCtx({ close: () => { closed++; } });
      const host = document.createElement('div'); document.body.appendChild(host);
      const un = Fs.default.mount(host, cx);
      const card = host.querySelector('[data-fs-card="start"]');
      out.card = [!!card, card.querySelector('h2').textContent, card.querySelector('.lp-ask').textContent, Array.from(card.querySelectorAll('button')).map((b) => b.dataset.fs)];
      card.querySelector('[data-fs="sit"]').click();
      out.sitting = [host.querySelector('[data-fs-game]').getAttribute('data-fs-sitting'), !!host.querySelector('[data-lp-run]'), host.querySelector('.lp-title').textContent,
                     host.querySelector('.lp-frogsays').getAttribute('data-lp-key'), host.querySelectorAll('.lp-dots li').length, !!host.querySelector('[data-fs-card="start"]')];
      host.querySelector('.lp-close').click(); out.closed = closed;
      un(); un(); out.gone = host.children.length;
      const un2 = Fs.default.mount(host, noHands); out.noSit = [!!host.querySelector('[data-fs="stand"]'), !!host.querySelector('[data-fs="sit"]')];
      host.querySelector('[data-fs="back"]').click(); un2(); host.remove();
      out.saved = localStorage.getItem(St.progressKey('zz'));
      wipe('zz'); return out;""")
    assert r["keys"] == ["c:wave", "c:clap", "c:touchHead", "c:touchNose"] and r["all"] == 8, r["keys"]
    assert r["list"] == ["wave", "clap", "touchHead", "touchNose"], r["list"]
    assert r["plan"] == [["wave", "clap", "touchHead", "wave", "clap", "touchHead", "wave", "clap"],
                         ["show", "show", "show", "show", "show", "show", "listen", "listen"], False], r["plan"]
    assert r["noHands"] == [0, 0], r["noHands"]
    assert r["card"] == [True, "Frog Says", "Find some space and stand up.", ["stand", "sit", "back"]], r["card"]
    assert r["sitting"] == ["1", True, "Frog Says", "c:wave", 8, False], r["sitting"]
    assert r["closed"] == 1 and r["gone"] == 0, (r["closed"], r["gone"])
    assert r["noSit"] == [True, False], f"no hand actions in the file: no sitting button: {r['noSit']}"
    assert r["saved"] is None, "looking at the cards and leaving saves nothing"


@test
def langplus_frogsays_store_calls_for_each_branch(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); Rn._resetVisit(); const calls = [], out = {};
      const store = { ...St, record: (c, k, o) => { calls.push([k, o.result, o.skill || null]); return St.record(c, k, o); } };
      const ctx = makeCtx({ store });
      const host = document.createElement('div'); document.body.appendChild(host);
      const q = (s) => host.querySelector(s), next = async () => { q('[data-lp-next="round"]').click(); await wait(30); };
      const rounds = [Fs.frogRound(ctx, 'c:jump', { mode: 'show' }), Fs.frogRound(ctx, 'c:sleep', { mode: 'show' }),
                      Fs.frogRound(ctx, 'c:walk', { mode: 'listen', revealMs: 60000 }), Fs.frogRound(ctx, 'c:wave', { mode: 'listen', revealMs: 60000 }),
                      Fs.frogRound(ctx, 'c:clap', { mode: 'listen', revealMs: 500 }), Fs.frogRound(ctx, 'c:spin', { mode: 'listen', revealMs: 60000 })];
      const stop = Rn.runRounds(host, ctx, rounds, { title: 'Frog Says' });
      // 1. said and shown at once: the picture, the linked word and the command are all on screen
      out.show = [q('.lp-frogsays').getAttribute('data-fs-mode'), q('.fs-stage').hidden, q('.fs-stage').getAttribute('data-fs-moving'), q('.fs-stage .lp-t').textContent,
                  q('.lp-frogsays .lp-word.lp-big .lp-t').textContent, q('.lp-frogsays .lp-word.lp-big .lp-t').lang, !!q('[data-fs="still"]'), q('.lp-peek').hidden];
      q('[data-fs="did"]').click(); out.c1 = calls.slice(); await wait(60);
      // 2. shown, but its word is not in the language file: only the command is saved
      out.noWord = !!q('.fs-stage .lp-word');
      q('[data-fs="did"]').click(); out.c2 = calls.slice(2); await wait(60);
      // 3. only said: the picture waits; "I did it!" brings it, "Yes!" is "right"
      out.listen = [q('.lp-frogsays').getAttribute('data-fs-mode'), q('.fs-stage').hidden, calls.length];
      q('[data-fs="did"]').click();
      out.revealed = [q('.fs-stage').hidden, q('.fs-check').textContent, !!q('[data-fs="did"]'), calls.length, q('.fs-stage').getAttribute('data-fs-moving')];
      q('[data-fs="yes"]').click(); out.c3 = calls.slice(3); out.nextShown = !q('[data-lp-next="round"]').hidden; await next();
      // 4. "Show me again" is "helped", once, however often it is tapped
      q('[data-fs="did"]').click(); q('[data-fs="again"]').click(); q('[data-fs="again"]').click(); q('[data-fs="yes"]').click();
      out.c4 = calls.slice(4); await next();
      // 5. six quiet seconds (here half a second) only bring the answer: nothing is saved until the child says so
      out.before = q('.fs-stage').hidden; await wait(1500);
      out.quiet = [q('.fs-stage').hidden, !!q('[data-fs="yes"]'), calls.length];
      q('[data-fs="yes"]').click(); out.c5 = calls.slice(5); await next();
      // 6. a peek at the English turns "right" into "helped" (the runner's rule)
      q('.lp-peek').click(); out.peek = q('.lp-peektext').textContent;
      q('[data-fs="did"]').click(); q('[data-fs="yes"]').click(); out.c6 = calls.slice(6); await next();
      out.end = [!!q('[data-lp-endcard]'), q('.lp-endtitle') && q('.lp-endtitle').textContent];
      out.wrong = calls.filter((c) => c[1] === 'wrong').length;
      const it = St.item('zz', 'c:walk'); out.walk = [it.b, it.n, it.ok, it.sk.l, it.lapses];
      stop();
      // Reduced motion: the picture fades in instead of hopping.
      document.documentElement.classList.add('calm');
      const stop2 = Rn.runRounds(host, ctx, [Fs.frogRound(ctx, 'c:jump', { mode: 'show' })], {});
      out.calm = q('.fs-stage').getAttribute('data-fs-moving');
      document.documentElement.classList.remove('calm'); stop2(); host.remove();
      wipe('zz'); return out;""")
    assert r["show"] == ["show", False, "bounce", "salta", "¡Salta!", "zz", False, False], r["show"]
    assert r["c1"] == [["w:hops", "seen", None], ["c:jump", "seen", "l"]], f"shown: 'seen' for the linked word and for the command: {r['c1']}"
    assert r["noWord"] is False and r["c2"] == [["c:sleep", "seen", "l"]], (r["noWord"], r["c2"])
    assert r["listen"] == ["listen", True, 3], f"only said: the picture is held back and nothing is saved yet: {r['listen']}"
    assert r["revealed"] == [False, "Did you do the same?", False, 3, "sway"], r["revealed"]
    assert r["c3"] == [["c:walk", "right", "l"]] and r["nextShown"] is True, (r["c3"], r["nextShown"])
    assert r["c4"] == [["c:wave", "helped", "l"]], r["c4"]
    assert r["before"] is True and r["quiet"] == [False, True, 5], f"the wait only shows the answer: {r['quiet']}"
    assert r["c5"] == [["c:clap", "right", "l"]], r["c5"]
    assert r["peek"] == "Spin around!" and r["c6"] == [["c:spin", "helped", "l"]], (r["peek"], r["c6"])
    assert r["end"] == [True, "You helped 6 plants grow"], r["end"]
    assert r["wrong"] == 0, "Frog Says never saves 'wrong'"
    assert r["walk"] == [1, 1, 1, [1, 1], 0], r["walk"]
    assert r["calm"] == "fade", r["calm"]


@test
def langplus_frogsays_tricky_mode_is_off_until_a_grown_up_turns_it_on(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); Rn._resetVisit(); const out = {}, calls = [];
      const two = { version: 1, code: 'zz', commands: [C('jump', '¡Salta!', 'Jump!', 'w:hops'), C('walk', '¡Camina!', 'Walk!', 'w:walks')] };
      const known = (b) => put('zz', { 'c:jump': { b, due: 0, seen: 2, n: 3 }, 'c:walk': { b, due: 0, seen: 2, n: 3 } });
      known(5);
      const never = makeCtx({ plus: two, rand: () => 0 });
      out.off = [St.settings().tricky === true, Fs.pleaseKey(never), modes(Fs.plan(never)).join()];
      out.offRound = Fs.frogRound(never, 'c:jump', { mode: 'trick' }).mode;
      St.setSetting('tricky', true);
      out.on = [Fs.pleaseKey(never), modes(Fs.plan(never)).join(), modes(Fs.plan(makeCtx({ plus: two, rand: () => 0.9 }))).join()];
      known(3); out.notTop = modes(Fs.plan(never)).join();                      // only for commands at the top level
      const noWord = makeCtx({ plus: two, rand: () => 0, content: { ...content, words: content.words.filter((w) => w.id !== 'please') } });
      known(5); out.noPlease = [Fs.pleaseKey(noWord), modes(Fs.plan(noWord)).join()];
      // The four ways a tricky round can end: never "wrong".
      const store = { ...St, record: (c, k, o) => { calls.push([k, o.result, o.skill || null]); return St.record(c, k, o); } };
      const ctx = makeCtx({ plus: two, store });
      const host = document.createElement('div'); document.body.appendChild(host);
      const q = (s) => host.querySelector(s), next = async () => { q('[data-lp-next="round"]').click(); await wait(30); };
      const R = (k, mode, ms = 60000) => Fs.frogRound(ctx, k, { mode, revealMs: ms });
      const stop = Rn.runRounds(host, ctx, [R('c:jump', 'trick'), R('c:walk', 'trick'), R('c:jump', 'please'), R('c:walk', 'please'), R('c:jump', 'trick', 80)], {});
      out.trick = [q('.lp-frogsays').getAttribute('data-fs-mode'), q('.lp-frogsays .lp-ask').textContent, Array.from(host.querySelectorAll('.lp-frogsays .lp-row button')).map((b) => b.dataset.fs),
                   Array.from(host.querySelectorAll('.lp-frogsays .lp-t')).map((x) => x.textContent)];
      q('[data-fs="still"]').click(); out.t1 = [calls.slice(), q('.fs-check').textContent, q('.fs-stage').getAttribute('data-fs-moving')]; await next();
      q('[data-fs="did"]').click(); out.t2 = calls.slice(1); await next();
      out.please = [q('.lp-frogsays').getAttribute('data-fs-mode'), Array.from(host.querySelectorAll('.lp-frogsays .lp-t')).map((x) => x.textContent)];
      q('.lp-peek').click(); out.peek = q('.lp-peektext').textContent;          // (this round then counts as helped at best)
      q('[data-fs="still"]').click(); out.t3 = [calls.slice(2), q('.fs-stage').hidden, !!q('[data-fs="again"]')]; await next();
      q('[data-fs="did"]').click(); q('[data-fs="yes"]').click(); out.t4 = calls.slice(3); await next();
      await wait(1000); out.quiet = [q('.fs-check').textContent.includes('Did you stay still?'), calls.length];
      q('[data-fs="moved"]').click(); out.t5 = calls.slice(4);
      stop(); host.remove(); wipe('zz'); return out;""")
    assert r["off"] == [False, None, "listen,listen,listen,listen,listen,listen,listen,listen"], f"tricky mode is off by default: {r['off']}"
    assert r["offRound"] == "listen", r["offRound"]
    assert r["on"] == ["w:please", "please,trick,trick,please,please,please,please,please", "please,please,please,please,please,please,please,please"], \
        f"never the first round, at most two tricks a sitting: {r['on']}"
    assert r["notTop"] == "listen,listen,listen,listen,listen,listen,listen,listen", r["notTop"]
    assert r["noPlease"] == [None, "listen,listen,listen,listen,listen,listen,listen,listen"], r["noPlease"]
    assert r["trick"] == ["trick", "Only when the frog says please!", ["did", "still"], ["¡Salta!"]], r["trick"]
    assert r["t1"][0] == [["c:jump", "right", "l"]] and "listened carefully" in r["t1"][1] and r["t1"][2] == "still", r["t1"]
    assert r["t2"] == [["c:walk", "helped", "l"]], f"moving on a trick round is 'helped', never 'wrong': {r['t2']}"
    assert r["please"] == ["please", ["¡Salta!", "por favor"]], r["please"]
    assert r["peek"] == "Jump! En please.", r["peek"]
    assert r["t3"] == [[["c:jump", "helped", "l"]], False, True], r["t3"]
    assert r["t4"] == [["c:walk", "right", "l"]], r["t4"]
    assert r["quiet"] == [True, 4] and r["t5"] == [["c:jump", "helped", "l"]], (r["quiet"], r["t5"])
