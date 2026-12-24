"""Language Animals "plus", game 1: Today's Hop (js/langplus/hop.js).
The module is imported inside the app's own page and driven there with a small made-up language, with the time
passed in, so nothing depends on the real clock or on a voice being installed. Run through tests/run_all.py:
    python3 tests/run_all.py langplus_hop"""
from harness import test, Session

# Shared by every check: the modules, a clean slate and a made-up language of 24 words in four groups and three
# animals. The colours and numbers come first in the file, so "today's words first" can be told from file order.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Rn = await import(u('js/langplus/runner.js'));
  const Rg = await import(u('js/langplus/registry.js'));
  const Hop = await import(u('js/langplus/hop.js'));
  const at = (y, m, d, h = 10, mi = 0) => new Date(y, m - 1, d, h, mi, 0, 0).getTime();
  const wipe = () => { localStorage.removeItem(St.progressKey('zz')); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const put = (items) => { localStorage.setItem(St.progressKey('zz'), JSON.stringify({ v: 1, lang: 'zz', items, days: {} })); St._forget(); };
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  let count = 0;
  const W = (id, group, icon) => { count++; return { id, group, t: 'palabra ' + id, en: 'en ' + id, say: 'say ' + id, icon: icon === undefined ? 'swatch:#' + (0x101010 + count * 0x050709).toString(16) : icon }; };
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { frog: { t: 'la rana', en: 'the frog', say: 'la RA-na' }, toad: { t: 'el sapo', en: 'the toad', say: 'el SA-po' }, newt: { t: 'el triton', en: 'the newt', say: 'el tri-TON' } },
    groups: [{ id: 'colours', t: 'C', en: 'Colours' }, { id: 'numbers', t: 'N', en: 'Numbers' }, { id: 'weather', t: 'W', en: 'Weather' }, { id: 'clothes', t: 'R', en: 'Clothes' }],
    words: ['c1', 'c2', 'c3', 'c4', 'c5', 'c6'].map((id) => W(id, 'colours')).concat(['n1', 'n2', 'n3', 'n4', 'n5', 'n6'].map((id) => W(id, 'numbers')),
      ['moon', 'cloud', 'sun', 'rain', 'star', 'fog'].map((id) => W(id, 'weather')), [W('scarf', 'clothes'), W('sunhat', 'clothes'), W('coat', 'clothes', null), W('boots', 'clothes'), W('gloves', 'clothes'), W('shoes', 'clothes')]),
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } },
    phrases: [{ id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  let seed = 7; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  // Today: sunny, the frog, in a sun hat. `voice: true` pretends the device has a voice for the language.
  const hopCtx = (extra = {}, voice = false) => {
    const ctx = Cx.makeContext({ code: 'zz', content, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null, ...extra });
    Object.defineProperty(ctx, 'outfit', { value: 'w:sunhat' }); Object.defineProperty(ctx, 'cell', { value: 0 });
    if (voice) Object.defineProperty(ctx, 'hasVoice', { get: () => true });
    return ctx;
  };
  const shape = (steps) => steps.map((s) => [s.key, s.kind, s.round.prompt || null, s.round.answers || null, s.round.mode || null]);
  const kinds = (steps) => steps.map((s) => s.kind), keysOf = (steps) => steps.map((s) => s.key);
  const lender = (ids) => (id, ctx, key) => (ids.includes(id) ? { key, skill: 'b', mount() {} } : null);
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
def langplus_hop_empty_record_meets_three_then_asks(browser, base):
    r = _run(browser, base, r"""
      wipe(); const ctx = hopCtx(), out = {}, t = at(2026, 12, 24, 10);
      out.feature = [Hop.default.id, Hop.default.order, Hop.default.title, typeof Hop.default.mount, Hop.default.available(ctx)];
      out.relevant = Hop.relevantToday(ctx); const pool = Hop.hopPool(ctx);
      out.pool = [pool.length, new Set(pool).size, pool.slice(0, 14).join(), pool.slice(-2).join()];
      const made = Hop.hopRounds(ctx, { now: t });
      out.session = [made.session.keys, made.session.newKeys, made.session.dueKeys, made.session.mode];
      out.steps = shape(made.steps); out.rounds = made.rounds.length; out.choices = made.steps.slice(3).map((s) => s.round.choices.length);
      out.withVoice = shape(Hop.hopRounds(hopCtx({}, true), { now: t }).steps).slice(3);
      // Another kind of weather, and an animal with nothing on: only the weather word leads.
      const rainy = Cx.makeContext({ code: 'zz', content, rand, weather: { mood: 'rainy', isDay: true, tempC: 9 }, animalsToday: ['newt'], speech: null });
      Object.defineProperty(rainy, 'outfit', { value: null });
      out.rainy = [Hop.relevantToday(rainy), Hop.hopPool(rainy).slice(0, 8).join()];
      out.saved = localStorage.getItem(St.progressKey('zz'));
      wipe(); return out;""")
    assert r["feature"] == ["hop", 1, "Today's hop", "function", True], r["feature"]
    assert r["relevant"] == ["w:sun", "w:sunhat"], r["relevant"]
    assert r["pool"] == [27, 27, "w:sun,w:sunhat,w:moon,w:cloud,w:rain,w:star,w:fog,w:scarf,w:coat,w:boots,w:gloves,w:shoes,a:frog,w:c1", "a:toad,a:newt"], \
        f"today's words, their groups, today's animal, then the rest in file order: {r['pool']}"
    assert r["session"] == [["w:sun", "w:sunhat", "w:moon"], ["w:sun", "w:sunhat", "w:moon"], [], "learn"], f"three new words and nothing else: {r['session']}"
    assert r["steps"] == [["w:sun", "meet", None, None, None], ["w:sunhat", "meet", None, None, None], ["w:moon", "meet", None, None, None],
                          ["w:sun", "choice", "text", "picture", "meaning"], ["w:sunhat", "choice", "text", "picture", "meaning"], ["w:moon", "choice", "text", "picture", "meaning"]], \
        f"three meetings, then a question about each (no voice here, so the written word is the prompt): {r['steps']}"
    assert r["rounds"] == 6 and r["choices"] == [2, 2, 2], (r["rounds"], r["choices"])
    assert [s[2:4] for s in r["withVoice"]] == [["hear", "picture"]] * 3, f"with a voice the new words are heard: {r['withVoice']}"
    assert r["rainy"] == [["w:rain"], "w:rain,w:moon,w:cloud,w:sun,w:star,w:fog,a:newt,w:c1"], r["rainy"]
    assert r["saved"] is None, "planning a hop saves nothing"


@test
def langplus_hop_twenty_due_and_the_daily_cap(browser, base):
    r = _run(browser, base, r"""
      wipe(); const ctx = hopCtx(), out = {}, t = at(2026, 12, 24, 10), pool = Hop.hopPool(ctx);
      const items = {}; pool.slice(0, 20).forEach((k, i) => { items[k] = { b: 2, due: t - 1000 * (i + 1) }; }); put(items);
      let made = Hop.hopRounds(ctx, { now: t });
      out.due = [made.session.keys.length, made.session.keys.slice().sort().join(), made.session.newKeys.length, made.session.dueKeys.length, made.session.mode, new Set(made.session.keys).size];
      out.dueKinds = kinds(made.steps);
      // Six new words met today (the day's allowance): the next hop is review only.
      wipe(); for (const k of pool.slice(0, 6)) St.record('zz', k, { result: 'seen', now: t });
      made = Hop.hopRounds(ctx, { now: t + 1 });
      out.capped = [made.session.keys.length, made.session.newKeys.length, made.session.dueKeys.length, made.session.mode, kinds(made.steps).includes('meet'), St.newLeftToday('zz', t + 1)];
      // The same six answered right: none is ready until tomorrow and no new word is allowed, so it is extra practice.
      for (const k of pool.slice(0, 6)) St.record('zz', k, { skill: 'l', result: 'right', now: t + 2 });
      made = Hop.hopRounds(ctx, { now: t + 3 });
      out.extra = [made.session.keys, made.session.newKeys.length, made.session.dueKeys.length, made.session.mode, kinds(made.steps)];
      const before = pool.slice(0, 6).map((k) => St.box('zz', k));
      for (const k of pool.slice(0, 6)) St.record('zz', k, { skill: 'l', result: 'right', now: t + 4 });
      out.noSecondStep = [before, pool.slice(0, 6).map((k) => St.box('zz', k))];
      // Tomorrow there are new words again.
      made = Hop.hopRounds(ctx, { now: at(2026, 12, 25, 10) });
      out.tomorrow = [made.session.keys.length, made.session.newKeys.length, made.session.dueKeys.length, made.session.mode];
      wipe(); return out;""")
    assert r["due"] == [8, "a:frog,w:c1,w:c2,w:c3,w:c4,w:c5,w:c6,w:n1", 0, 8, "review", 8], f"eight of the twenty ready words (the longest waiting), no new ones: {r['due']}"
    assert r["dueKinds"] == ["choice"] * 8, r["dueKinds"]
    assert r["capped"] == [6, 0, 6, "review", False, 0], f"after the day's six new words a hop is review only: {r['capped']}"
    assert r["extra"] == [["w:sun", "w:sunhat", "w:moon", "w:cloud", "w:rain", "w:star"], 0, 0, "extra", ["choice"] * 6], r["extra"]
    assert r["noSecondStep"] == [[2] * 6, [2] * 6], f"extra practice never moves a word up twice in a day: {r['noSecondStep']}"
    assert r["tomorrow"] == [8, 2, 6, "learn"], f"six ready words leave room for two new ones: {r['tomorrow']}"


@test
def langplus_hop_fallbacks_and_no_two_making_rounds_together(browser, base):
    r = _run(browser, base, r"""
      wipe(); const out = {};
      put({ 'w:c1': { b: 3, due: 1 }, 'w:c2': { b: 5, due: 1 }, 'w:c3': { b: 5, due: 1 }, 'w:n1': { b: 2, due: 1 }, 'w:n2': { b: 1, due: 1 }, 'w:n3': { b: 4, due: 1 } });
      const session = { keys: ['w:c1', 'w:c2', 'w:c3', 'w:n1'], newKeys: [] };
      const quiet = hopCtx(), loud = hopCtx({}, true);
      // No other game is registered: the registry itself is asked and gives nothing.
      out.registry = Rg.features().map((f) => f.id);
      out.alone = shape(Hop.hopPlan(loud, session));
      out.boxes = shape(Hop.hopPlan(loud, { keys: ['w:n2', 'w:n3'], newKeys: [] }, { borrow: () => null }));
      out.noVoice = shape(Hop.hopPlan(quiet, session, { borrow: () => null }));
      // Only "Build a sentence" lends rounds: three in a row are broken up, and the last is asked the plain way.
      let steps = Hop.hopPlan(loud, session, { borrow: lender(['build']) });
      out.build = [keysOf(steps), kinds(steps), steps.map((s) => s.production), shape(steps)[3].slice(2)];
      // Every game lends, the microphone is off: box 3 gets the gap, box 4-5 the building.
      steps = Hop.hopPlan(loud, session, { borrow: lender(['gap', 'build', 'sayit']) });
      out.micOff = [keysOf(steps), kinds(steps)];
      // A grown-up has turned the microphone on: box 4-5 gets "Say it".
      const speech = { mode: () => 'compare', attempt: async () => ({ mode: 'compare', stars: 1, heard: '' }), playback: () => false };
      const talk = hopCtx({ speech }, true);
      out.modeBefore = talk.speech.mode(); St.setSetting('mic', true); out.modeAfter = talk.speech.mode();
      steps = Hop.hopPlan(talk, session, { borrow: lender(['gap', 'build', 'sayit']) });
      out.micOn = [keysOf(steps), kinds(steps)];
      const adjacent = (list) => list.some((s, i) => i > 0 && s.production && list[i - 1].production);
      out.adjacent = [adjacent(steps), adjacent(Hop.hopPlan(talk, { keys: ['w:c2', 'w:c3', 'w:n3'], newKeys: [] }, { borrow: lender(['sayit', 'build']) }))];
      out.allMaking = kinds(Hop.hopPlan(talk, { keys: ['w:c2', 'w:c3', 'w:n3'], newKeys: [] }, { borrow: lender(['sayit', 'build']) }));
      // A lender that throws, or gives something that is not a round, is passed over.
      out.broken = kinds(Hop.hopPlan(loud, session, { borrow: (id) => { if (id === 'gap') throw new Error('x'); return { nothing: true }; } }));
      wipe(); return out;""")
    assert r["registry"] == [], r["registry"]
    plain = [["w:c1", "choice", "picture", "text", "meaning"], ["w:c2", "choice", "hear", "text", "sound"], ["w:c3", "choice", "hear", "text", "sound"], ["w:n1", "choice", "hear", "picture", "meaning"]]
    assert r["alone"] == plain, f"with no other game: box 3 picture to word, box 4-5 hear and read sound-alikes, box 2 hear and tap: {r['alone']}"
    assert r["boxes"] == [["w:n2", "choice", "hear", "picture", "meaning"], ["w:n3", "choice", "hear", "text", "sound"]], r["boxes"]
    assert [s[2] for s in r["noVoice"]] == ["picture", "picture", "picture", "text"] and all(s[2] != "hear" and s[3] != "sound" for s in r["noVoice"]), \
        f"with no voice for the language nothing is asked by ear: {r['noVoice']}"
    assert r["build"] == [["w:c1", "w:n1", "w:c2", "w:c3"], ["build", "choice", "build", "choice"], [True, False, True, False], ["hear", "text", "sound"]], r["build"]
    assert r["micOff"] == [["w:c1", "w:c2", "w:n1", "w:c3"], ["gap", "build", "choice", "build"]], r["micOff"]
    assert r["modeBefore"] == "off" and r["modeAfter"] == "compare", (r["modeBefore"], r["modeAfter"])
    assert r["micOn"] == [["w:c1", "w:c2", "w:n1", "w:c3"], ["gap", "sayit", "choice", "sayit"]], r["micOn"]
    assert r["adjacent"] == [False, False], "two making rounds must never be neighbours"
    assert r["allMaking"] == ["sayit", "choice", "sayit"], r["allMaking"]
    assert r["broken"] == ["choice"] * 4, r["broken"]


@test
def langplus_hop_screen_from_start_card_to_garden(browser, base):
    r = _run(browser, base, r"""
      wipe(); Rn._resetVisit(); const out = {}; let closed = 0, gardens = 0, gardenGone = 0;
      const ctx = hopCtx({ close: () => { closed++; } });
      const offGarden = Rg.register({ id: 'garden', title: 'Garden', icon: 'wx:sun', order: 3, available: () => true,
        mount(el) { gardens++; el.innerHTML = '<p id="fakeGarden">garden</p>'; return () => { gardenGone++; }; } });
      const host = document.createElement('div'); document.body.appendChild(host);
      const unmount = Hop.default.mount(host, ctx);
      const q = (s) => host.querySelector(s);
      out.start = [q('[data-hop-card]').dataset.hopCard, q('[data-hop-start]').textContent, q('[data-hop-plants]').dataset.hopPlants, !!q('[data-hop-garden]'),
        q('[data-hop-mood]').dataset.hopMood, q('[data-hop-mood] .lp-t').textContent, q('h2').textContent, document.activeElement === q('h2'), q('.la-en').hidden];
      q('.lp-peek').click(); out.peek = [q('.la-en').hidden, q('.la-en').textContent, q('.lp-peek').getAttribute('aria-expanded')];
      out.name = [q('.lp-hopstart .lp-word .lp-t').textContent, q('.lp-hopstart .lp-word .lp-t').lang];
      q('[data-hop-start]').click();
      out.running = [!!q('[data-lp-run]'), q('.lp-run .lp-title').textContent, host.querySelectorAll('.lp-dots li').length, !!q('[data-hop-card]')];
      const met = [];
      for (let i = 0; i < 3; i++) { met.push(q('.lp-meet').dataset.lpKey); q('[data-lp-next="meet"]').click(); await wait(40); }
      const asked = [];
      for (let i = 0; i < 3; i++) { const k = q('.lp-choiceround').dataset.lpKey; asked.push(k); q(`[data-lp-pick="${k}"]`).click(); q('[data-lp-next="round"]').click(); await wait(40); }
      out.met = met; out.asked = asked;
      out.end = [!!q('[data-lp-endcard]'), q('.lp-endtitle') && q('.lp-endtitle').textContent, host.querySelectorAll('.lp-grew li').length, !!q('[data-lp-endcard] [data-hop-garden="end"]')];
      out.boxes = met.map((k) => St.box('zz', k)); out.left = St.newLeftToday('zz');
      q('[data-lp-end="done"]').click();
      out.back = [!!q('[data-lp-run]'), q('[data-hop-card]').dataset.hopCard, q('[data-hop-plants]').dataset.hopPlants, q('[data-hop-plants]').textContent.trim(), !!q('[data-hop-garden="start"]'), closed];
      q('[data-hop-garden="start"]').click();
      out.garden = [gardens, !!q('#fakeGarden'), !!q('[data-hop-card]')];
      unmount(); unmount(); out.gone = [host.children.length, gardenGone];
      // With no garden game there is no garden button, and the close button leaves through ctx.close().
      offGarden(); const again = Hop.default.mount(host, ctx);
      out.noGarden = !!q('[data-hop-garden]'); q('[data-hop-start]').click(); q('.lp-close').click(); out.closed = closed; again();
      host.remove(); wipe(); return out;""")
    assert r["start"] == ["learn", "Hop!", "0", False, "m:sunny", "Hace sol.", "Today's hop", True, True], r["start"]
    assert r["peek"] == [False, "It is sunny.", "true"], f"English only after a peek: {r['peek']}"
    assert r["name"] == ["la rana", "zz"], f"today's animal is named in the language: {r['name']}"
    assert r["running"] == [True, "Today's hop", 6, False], r["running"]
    assert r["met"] == ["w:sun", "w:sunhat", "w:moon"] and r["asked"] == ["w:sun", "w:sunhat", "w:moon"], (r["met"], r["asked"])
    assert r["end"] == [True, "You helped 3 plants grow", 3, True], r["end"]
    assert r["boxes"] == [2, 2, 2] and r["left"] == 3, f"met then answered right: box 2, and three of today's six new words used: {r['boxes']}, {r['left']}"
    assert r["back"] == [False, "learn", "3", "3 plants in your garden", True, 0], f"Done goes back to the start card, ready for another hop: {r['back']}"
    assert r["garden"] == [1, True, False], r["garden"]
    assert r["gone"] == [0, 1], r["gone"]
    assert r["noGarden"] is False and r["closed"] == 1, (r["noGarden"], r["closed"])
