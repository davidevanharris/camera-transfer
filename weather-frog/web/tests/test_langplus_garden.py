"""Language Animals "plus", game 3: The Garden (js/langplus/garden.js).
One plant for every word met, in beds by word group; a watering can on the plants that are ready to practise
again; "Water the garden" asks about just those (ten at most); a plant never looks smaller than it has been.
The module is imported inside the app's own page and driven there with the time passed in, as in
test_langplus_store.py. Run through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_garden"""
import json

from harness import test, Session, FIX

# Shared by every check: the modules, a local-time maker, a clean slate, and a small made-up language
# (the same one as test_langplus_store.py: three groups of four words, one animal, one weather sentence).
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Rg = await import(u('js/langplus/registry.js'));
  const Gd = await import(u('js/langplus/garden.js'));
  const at = (y, m, d, h = 10, mi = 0) => new Date(y, m - 1, d, h, mi, 0, 0).getTime();
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const raw = (code) => JSON.parse(localStorage.getItem(St.progressKey(code)));
  const seed = (code, items, days = {}) => { localStorage.setItem(St.progressKey(code), JSON.stringify({ v: 1, lang: code, items, days })); St._forget(); };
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
  let rs = 7; const rand = () => { rs = (rs * 16807) % 2147483647; return (rs - 1) / 2147483646; };
  const makeCtx = (extra = {}) => Cx.makeContext({ code: 'zz', content, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null, ...extra });
  const newHost = () => { const el = document.createElement('div'); document.body.appendChild(el); return el; };
"""


def _run(browser, base, body, arg=None):
    """Opens the app (sample weather) and runs `body` (JavaScript that ends with `return …`) after the prelude."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")  # no game files are loaded by the tiles here
    try:
        p = s.open()
        return p.evaluate("async (arg) => {" + PRELUDE + body + "}", arg)
    finally:
        s.close()


@test
def langplus_garden_plant_shape_from_level_and_top(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {}, t = at(2026, 12, 24, 10);
      seed('zz', { 'w:a1': { b: 1, due: t + 1000 }, 'w:a2': { b: 2, due: t - 1 }, 'w:b1': { b: 3, due: t + 5 }, 'w:b2': { b: 4, due: t + 5 },
                   'w:c2': { b: 5, due: t + 5 }, 'w:c3': { b: 1, due: t, top: 3 }, 'a:frog': { b: 2, due: t + 5, top: 4 },
                   'm:sunny': { b: 0, due: 0 }, 'w:zzz': { b: 3, due: 0 } });
      const m = Gd.gardenModel(ctx, t);
      out.beds = m.beds.map((b) => [b.id, b.plants.map((p) => [p.key, p.level, p.shape, p.thirsty])]);
      out.counts = [m.met, m.shapes, m.dueCount, m.line, m.review];
      const it = raw('zz').items;
      out.tops = [it['w:a1'].top, it['w:c2'].top, it['w:c3'].top, it['a:frog'].top, it['w:zzz'].top === undefined, it['m:sunny'].top === undefined];
      out.table = [Gd.shapeLevel(2, 0), Gd.shapeLevel(2, 4), Gd.shapeLevel(4, 1), Gd.shapeLevel(0, undefined), Gd.shapeLevel(9, -3)];
      out.labels = [Gd.plantLabel(4, true), Gd.plantLabel(1, false)];
      out.bedList = Gd.bedsOf(ctx).map((b) => [b.id, b.t, b.en, b.keys.length]);
      const f = Gd.default; out.feature = [f.id, f.title, f.icon, f.order, f.available(ctx), typeof f.mount];
      wipe('zz'); return out;""")
    assert r["beds"] == [
        ["g1", [["w:a1", 1, 1, False], ["w:a2", 2, 2, True]]],
        ["g2", [["w:b1", 3, 3, False], ["w:b2", 4, 4, False]]],
        ["g3", [["w:c2", 4, 4, False], ["w:c3", 1, 3, True]]],
        ["animals", [["a:frog", 2, 4, False]]],
    ], f"only met words are plants; the shape is the level or the best it has been: {r['beds']}"
    assert r["counts"] == [7, [0, 1, 1, 2, 3], 2, "2 plants are ready to water.", ["w:a2", "w:c3"]], r["counts"]
    assert r["tops"] == [1, 4, 3, 4, True, True], f"drawing remembers each plant's best level: {r['tops']}"
    assert r["table"] == [2, 4, 4, 0, 4], r["table"]
    assert r["labels"] == [", flower, ready to water", ", seed"], r["labels"]
    assert r["bedList"] == [["g1", "Uno", "One", 4], ["g2", "Dos", "Two", 4], ["g3", "Tres", "Three", 4], ["animals", "", "Animals", 1], ["moods", "", "Today's weather", 1]], r["bedList"]
    assert r["feature"] == ["garden", "The Garden", "wx:rainbow", 3, True, "function"], r["feature"]


@test
def langplus_garden_review_is_due_capped_at_ten(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {}, t = at(2026, 12, 24, 10), pool = ctx.keys('w');
      const items = {}; pool.forEach((k, i) => { items[k] = { b: 1 + (i % 3), due: t - (i + 1) * 1000 }; });
      items['a:frog'] = { b: 1, due: t - 500 }; items['m:sunny'] = { b: 2, due: t + 99999 };
      seed('zz', items);
      const all = Gd.gardenKeys(ctx); out.all = [all.length, all[0], all[all.length - 1], new Set(all).size];
      out.review = Gd.reviewKeys(ctx, t);
      out.same = JSON.stringify(out.review) === JSON.stringify(St.due('zz', all, { now: t, limit: 10 }));
      const m = Gd.gardenModel(ctx, t); out.model = [m.dueCount, m.line, m.review.length];
      const rounds = Gd.reviewRounds(ctx, t);
      out.rounds = [rounds.length, rounds.map((x) => x.key), rounds.every((x) => x.kind === 'choice'), rounds.map((x) => x.choices.length)];
      // Three ready: the number is said. The only animal has nobody to be mixed up with, so it is met again instead.
      seed('zz', { 'w:a1': { b: 1, due: t - 3 }, 'w:b1': { b: 2, due: t - 2 }, 'a:frog': { b: 1, due: t - 1 }, 'w:c1': { b: 3, due: t + 1 } });
      const m3 = Gd.gardenModel(ctx, t), r3 = Gd.reviewRounds(ctx, t);
      out.three = [m3.dueCount, m3.line, m3.review, r3.map((x) => x.kind)];
      out.lines = [Gd.thirstyLine(0), Gd.thirstyLine(1), Gd.thirstyLine(10), Gd.thirstyLine(11), Gd.thirstyLine(250), Gd.thirstyLine(0, 0)];
      // How each word is asked about, by its box, on a device with a voice for the language, and with none.
      seed('zz', { 'w:a2': { b: 1 }, 'w:a3': { b: 2 }, 'w:b1': { b: 3 }, 'w:b2': { b: 4 }, 'w:c2': { b: 5 }, 'w:a4': { b: 1 } });
      const voiced = Object.create(ctx, { hasVoice: { value: true } });
      const mode = (c, k) => { const x = Gd.modeFor(c, k); return x && x.prompt + '>' + x.answers; };
      out.modes = ['w:a1', 'w:a2', 'w:a3', 'w:b1', 'w:b2', 'w:c2', 'w:a4'].map((k) => mode(voiced, k));
      out.quiet = [ctx.hasVoice, mode(ctx, 'w:a1'), mode(ctx, 'w:b2'), mode(ctx, 'w:nope')];
      wipe('zz'); return out;""")
    assert r["all"] == [14, "w:a1", "m:sunny", 14], r["all"]
    assert r["review"] == ["w:c4", "w:c3", "w:c2", "w:c1", "w:b4", "w:b3", "w:b2", "w:b1", "w:a4", "w:a3"], f"the ten that have waited longest: {r['review']}"
    assert r["same"] is True, "the review list is store.due over every plant, capped at 10"
    assert r["model"] == [13, "Some plants are thirsty.", 10], f"never a number above ten: {r['model']}"
    assert r["rounds"][0] == 10 and r["rounds"][2] is True, r["rounds"]
    assert r["rounds"][1] == ["w:c4", "w:b4", "w:c3", "w:b3", "w:c2", "w:b2", "w:c1", "w:b1", "w:a4", "w:a3"], f"mixed across the beds: {r['rounds'][1]}"
    assert r["rounds"][3] == [3, 3, 3, 2, 2, 3, 3, 3, 2, 3], f"two or three choices by box (boxes 1 to 3 here): {r['rounds'][3]}"
    assert r["three"] == [3, "3 plants are ready to water.", ["w:a1", "w:b1", "a:frog"], ["choice", "choice", "meet"]], r["three"]
    assert r["lines"] == ["Every plant has had a drink.", "1 plant is ready to water.", "10 plants are ready to water.", "Some plants are thirsty.", "Some plants are thirsty.", ""], r["lines"]
    assert r["modes"] == ["hear>picture", "hear>picture", "hear>picture", "picture>sound", "hear>text", "hear>text", "hear>text"], r["modes"]
    assert r["quiet"] == [False, "picture>text", "picture>text", None], r["quiet"]


@test
def langplus_garden_lapse_does_not_shrink_the_plant(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {}, t = Date.now();
      seed('zz', { 'w:b2': { b: 4, due: t - 1 }, 'w:a1': { b: 2, due: t + 1000000 } });
      const plantOf = (m, k) => { for (const b of m.beds) for (const p of b.plants) if (p.key === k) return [p.level, p.shape, p.thirsty]; return null; };
      out.before = plantOf(Gd.gardenModel(ctx, t), 'w:b2');
      St.record('zz', 'w:b2', { skill: 'l', result: 'wrong', now: t }); St.record('zz', 'w:b2', { skill: 'l', result: 'wrong', now: t });
      out.store = [St.item('zz', 'w:b2').b, St.level('zz', 'w:b2'), raw('zz').items['w:b2'].top];
      out.after = plantOf(Gd.gardenModel(ctx, t), 'w:b2');
      const host = newHost(), stop = Gd.default.mount(host, ctx, { now: t });
      const b = host.querySelector('[data-lg-plant="w:b2"]'), a = host.querySelector('[data-lg-plant="w:a1"]');
      out.dom = [b.dataset.lgShape, b.dataset.lgThirsty, !!b.querySelector('.lg-can'), b.querySelector('.lp-plant').dataset.lpLevel, b.textContent];
      out.other = [a.dataset.lgShape, a.dataset.lgThirsty, !!a.querySelector('.lg-can'), a.textContent];
      out.word = [b.querySelector('.lp-t').lang, b.querySelector('.lp-t').textContent];
      out.line = [host.querySelector('[data-lg-line]').textContent, !!host.querySelector('[data-lg-water]'), host.querySelector('.lg-root').dataset.lg];
      out.legend = Array.from(host.querySelectorAll('.lg-legend li')).map((x) => x.textContent);
      out.words = /wilt|shrink|lost|missed|streak|wrong/i.test(host.textContent);
      stop(); host.remove(); wipe('zz'); return out;""")
    assert r["before"] == [4, 4, True], r["before"]
    assert r["store"] == [2, 2, 4], f"the box falls quietly in the store and the best level is kept: {r['store']}"
    assert r["after"] == [2, 4, True], f"the plant keeps its tallest shape and shows the watering can: {r['after']}"
    assert r["dom"] == ["4", "1", True, "4", "el sol, flower, ready to water"], r["dom"]
    assert r["other"] == ["2", "0", False, "el gato, sprout"], r["other"]
    assert r["word"] == ["zz", "el sol"], f"the word is marked with its language: {r['word']}"
    assert r["line"] == ["1 plant is ready to water.", True, "garden"], r["line"]
    assert r["legend"] == ["1 sprout", "1 flower"], r["legend"]
    assert r["words"] is False, "no loss words anywhere in the garden"


@test
def langplus_garden_empty_state(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const ctx = makeCtx(), out = {};
      let host = newHost(), stop = Gd.default.mount(host, ctx);
      out.empty = [host.querySelector('.lg-root').dataset.lg, !!host.querySelector('[data-lg-empty]'), host.querySelector('[data-lg-empty]').textContent.includes('Your garden is waiting.'),
                   host.querySelectorAll('[data-lg-plant]').length, !!host.querySelector('[data-lg-water]'), !!host.querySelector('[data-lg-week]')];
      const meet = host.querySelector('[data-lg-meet]'); out.button = [meet.dataset.lgMeet, meet.textContent];
      out.saved = localStorage.getItem(St.progressKey('zz'));                     // looking at an empty garden saves nothing
      // Without Today's Hop the garden introduces the first three words itself.
      meet.click(); const met = [];
      for (let i = 0; i < 3; i++) { const card = host.querySelector('.lp-meet'); met.push(card && card.dataset.lpKey); host.querySelector('[data-lp-next="meet"]').click(); await wait(60); }
      out.met = met; out.end = !!host.querySelector('[data-lp-endcard]');
      host.querySelector('[data-lp-end="done"]').click();
      out.grown = [host.querySelector('.lg-root').dataset.lg, Array.from(host.querySelectorAll('[data-lg-plant]')).map((b) => [b.dataset.lgPlant, b.dataset.lgShape, b.dataset.lgThirsty]),
                   host.querySelector('[data-lg-line]').textContent];
      stop(); out.gone = host.children.length; host.remove();
      // With Today's Hop on offer, the button opens it in the garden's place.
      wipe('zz'); window.__hopOff = 0;
      const remove = Rg.register({ id: 'hop', title: 'Hop', icon: null, order: 1, available: () => true,
        mount(el, c) { el.insertAdjacentHTML('beforeend', '<h2 id="fakeHop">Hop for ' + c.code + '</h2>'); return () => { window.__hopOff++; }; } });
      host = newHost(); stop = Gd.default.mount(host, ctx);
      const viaHop = host.querySelector('[data-lg-meet]'); out.hopButton = viaHop.dataset.lgMeet;
      viaHop.click(); out.hop = [host.querySelector('.lg-root').dataset.lg, host.querySelector('#fakeHop').textContent, !!host.querySelector('[data-lg-empty]')];
      stop(); stop(); out.hopOff = [window.__hopOff, host.children.length];
      remove(); host.remove();
      // No new words left today and no Hop: a kind line, no dead button.
      St.setSetting('newPerDay', 0); host = newHost(); stop = Gd.default.mount(host, ctx);
      out.none = [!!host.querySelector('[data-lg-meet]'), host.querySelector('[data-lg-empty]').textContent.includes('Come back tomorrow')];
      out.css = document.querySelectorAll('link[data-lg-css]').length;
      stop(); host.remove(); wipe('zz'); return out;""")
    assert r["empty"] == ["empty", True, True, 0, False, False], r["empty"]
    assert r["button"] == ["own", "Meet your first words"], r["button"]
    assert r["saved"] is None, "an empty garden writes nothing"
    assert r["met"] == ["w:a1", "w:a2", "w:a3"] and r["end"] is True, (r["met"], r["end"])
    assert r["grown"] == ["garden", [["w:a1", "1", "1"], ["w:a2", "1", "1"], ["w:a3", "1", "1"]], "3 plants are ready to water."], r["grown"]
    assert r["gone"] == 0
    assert r["hopButton"] == "hop" and r["hop"] == ["hop", "Hop for zz", False], (r["hopButton"], r["hop"])
    assert r["hopOff"] == [1, 0], f"leaving the garden also takes Today's Hop down, once: {r['hopOff']}"
    assert r["none"] == [False, True], r["none"]
    assert r["css"] == 1, "the garden's style sheet is added once"


@test
def langplus_garden_week_strip_from_fixture(browser, base):
    """The shared record (web/tests/fixtures/langplus-progress.json) has play on 22 and 24 December 2026."""
    fixture = json.loads((FIX / "langplus-progress.json").read_text(encoding="utf-8"))
    r = _run(browser, base, r"""
      wipe('zz'); localStorage.setItem(St.progressKey('zz'), JSON.stringify(arg)); St._forget();
      const ctx = makeCtx(), out = {}, noon = at(2026, 12, 24, 12);
      out.model = Gd.gardenModel(ctx, noon).week; out.same = JSON.stringify(out.model) === JSON.stringify(St.summary('zz', Gd.gardenKeys(ctx), noon).week);
      St.record('zz', 'w:a1', { result: 'seen', now: noon });                     // one plant, so the garden is not empty
      const strip = (now) => {
        const host = newHost(), stop = Gd.default.mount(host, ctx, { now });
        const el = host.querySelector('[data-lg-week]');
        const got = [el.dataset.lgWeek, el.children.length, el.querySelectorAll('li.is-on').length, el.querySelectorAll('.lg-drop.is-on').length, el.getAttribute('aria-label'), el.getAttribute('dir'),
                     /miss|gap|streak|in a row/i.test(host.textContent), host.querySelectorAll('[data-lg-plant]').length];
        stop(); host.remove(); return got;
      };
      out.now = strip(noon); out.later = strip(at(2027, 1, 5, 12)); out.day26 = strip(at(2026, 12, 26, 9));
      wipe('zz'); return out;""", fixture)
    assert r["model"] == [False, False, False, False, True, False, True] and r["same"] is True, r["model"]
    assert r["now"] == ["0000101", 7, 2, 2, "This week's raindrops: 2 days of play", "ltr", False, 1], r["now"]
    assert r["later"] == ["0000000", 7, 0, 0, "This week's raindrops", "ltr", False, 1], f"a week away changes nothing but the drops: {r['later']}"
    assert r["day26"][0] == "0010100", f"the drops move along with the days: {r['day26']}"


@test
def langplus_garden_plant_card_and_keyboard(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); let closed = 0; const ctx = makeCtx({ close: () => { closed++; } }), out = {}, t = Date.now();
      seed('zz', { 'w:a1': { b: 2, due: t + 1000000 }, 'w:a2': { b: 1, due: t - 1 }, 'w:c2': { b: 3, due: t + 1000000 } });
      const host = newHost(), stop = Gd.default.mount(host, ctx, { now: t });
      const key = (k) => document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: k, bubbles: true, cancelable: true }));
      out.start = document.activeElement && document.activeElement.dataset.lgTitle;
      host.querySelector('[data-lg-plant="w:a1"]').focus();
      key('ArrowRight'); const one = document.activeElement.dataset.lgPlant;
      key('ArrowRight'); const two = document.activeElement.dataset.lgPlant;
      key('ArrowRight'); const three = document.activeElement.dataset.lgPlant;
      key('ArrowLeft'); out.arrows = [one, two, three, document.activeElement.dataset.lgPlant];
      host.querySelector('[data-lg-plant="w:a2"]').click();                       // a real button: Enter and Space do the same
      const card = host.querySelector('[data-lg-card="w:a2"]');
      out.card = [host.querySelector('.lg-root').dataset.lg, !!card, card.querySelector('.lp-t').textContent, card.querySelector('.la-sayguide').textContent.includes('say a2'),
                  !!card.querySelector('.la-pic'), card.querySelector('[data-lg-state]').textContent, card.querySelectorAll('.lp-speak').length, !!card.querySelector('.lp-guidebtn')];
      const english = card.querySelector('[data-lg-english]'); out.english = [english.hidden];
      card.querySelector('.lp-peek').click(); out.english.push(english.hidden, english.textContent);
      card.querySelector('.lp-guidebtn').click(); out.guide = [card.querySelector('.lp-guidebig').hidden, card.querySelector('.lp-guidebig').textContent];
      out.cardFocus = document.activeElement && document.activeElement.dataset.lgBack;
      host.querySelector('[data-lg-back]').click();
      out.back = [host.querySelector('.lg-root').dataset.lg, document.activeElement && document.activeElement.dataset.lgPlant, St.item('zz', 'w:a2').n, St.item('zz', 'w:a2').seen];
      // "Always show the English" (a grown-up's choice): the card shows it at once and has no peek button.
      St.setSetting('peek', 'always'); host.querySelector('[data-lg-plant="w:c2"]').click();
      const c2 = host.querySelector('[data-lg-card="w:c2"]'); out.always = [c2.querySelector('[data-lg-english]').hidden, !!c2.querySelector('.lp-peek'), c2.querySelector('[data-lg-state]').textContent];
      host.querySelector('[data-lg-back]').click();
      // Watering: the runner asks about the one thirsty plant; its close button comes back to the garden.
      host.querySelector('[data-lg-water]').click();
      out.review = [host.querySelector('.lg-root').dataset.lg, !!host.querySelector('[data-lp-run]'), host.querySelector('.lp-title').textContent,
                    (host.querySelector('.lp-choiceround') || host.querySelector('.lp-meet')).dataset.lpKey, host.querySelectorAll('.lp-dots li').length];
      host.querySelector('.lp-run .lp-close').click();
      out.afterReview = [host.querySelector('.lg-root').dataset.lg, closed];
      host.querySelector('[data-lg-close]').click(); out.closed = closed;
      stop(); stop(); out.gone = host.children.length; host.remove(); wipe('zz'); return out;""")
    assert r["start"] == "1", "the heading takes the focus when the garden opens"
    assert r["arrows"] == ["w:a2", "w:c2", "w:a1", "w:c2"], f"arrow keys walk from plant to plant and wrap: {r['arrows']}"
    assert r["card"] == ["card", True, "el pato", True, True, "This plant is a seed.Ready to water.", 1, True], r["card"]
    assert r["english"] == [True, False, "en a2"], f"English only after a peek: {r['english']}"
    assert r["guide"] == [False, "say a2"], f"with no voice the speaker button shows the sound guide in large letters: {r['guide']}"
    assert r["cardFocus"] == "1", r["cardFocus"]
    assert r["back"] == ["garden", "w:a2", 0, 0], f"looking at a card changes no counts and the focus returns to the plant: {r['back']}"
    assert r["always"] == [False, False, "This plant is a bud."], r["always"]
    assert r["review"] == ["review", True, "Water the garden", "w:a2", 1], r["review"]
    assert r["afterReview"] == ["garden", 0], f"closing the watering comes back to the garden, not out of it: {r['afterReview']}"
    assert r["closed"] == 1 and r["gone"] == 0, (r["closed"], r["gone"])
