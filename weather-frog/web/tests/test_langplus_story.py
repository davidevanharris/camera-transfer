"""Language Animals "plus", game 6: Story Time (js/langplus/story.js).
The module is imported inside the app's own page and driven there with a small made-up language, so the checks do
not depend on the real word lists, the real weather or a real voice (the test browser has none, so nothing is ever
spoken). Run through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_story"""
from harness import test, Session

# Shared by every check: the modules, a clean slate, and a small made-up language with two of today's animals.
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const Sy = await import(u('js/langplus/story.js'));
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const raw = (code) => JSON.parse(localStorage.getItem(St.progressKey(code)));
  const put = (code, items) => { const p = raw(code) || { v: 1, lang: code, items: {}, days: {} }; Object.assign(p.items, items); localStorage.setItem(St.progressKey(code), JSON.stringify(p)); St._forget(); };
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const W = (id, group, t, icon) => ({ id, group, t, en: 'en ' + id, say: 'say ' + id, icon });
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { frog: { t: 'la rana', en: 'the frog', say: 'la RA-na' }, bat: { t: 'el murciélago', en: 'the bat' }, owl: { t: 'el búho', en: 'the owl' } },
    groups: [{ id: 'clothes', en: 'Clothes' }, { id: 'actions', en: 'Actions' }, { id: 'colours', en: 'Colours' }, { id: 'numbers', en: 'Numbers' }, { id: 'hello', en: 'Hello' }, { id: 'weather', en: 'Weather' }],
    words: [W('sunhat', 'clothes', 'un sombrero', 'animal:frog:6'), W('leafumbrella', 'clothes', 'un paraguas', 'animal:frog:7'), W('scarf', 'clothes', 'una bufanda', 'animal:frog:8'), W('nightcap', 'clothes', 'un gorro', 'animal:frog:9'),
            W('hops', 'actions', 'salta', 'animal:frog:1'), W('flies', 'actions', 'vuela', 'animal:bat:1'),
            W('red', 'colours', 'rojo', 'swatch:#ff0000'), W('three', 'numbers', 'tres', 'dots:3'),
            W('hi', 'hello', 'hola', null), W('bye', 'hello', 'adiós', null), W('goodnight', 'hello', 'buenas noches', 'wx:moon'), W('seeyou', 'hello', 'hasta luego', null),
            W('sun', 'weather', 'el sol', 'wx:sun')],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' }, rainy: { t: 'Está lloviendo.', en: 'It is raining.' }, snowy: { t: 'Está nevando.', en: 'It is snowing.' },
             clearNight: { t: 'La noche está despejada.', en: 'The night is clear.' }, cloudy: { t: 'Está nublado.', en: 'It is cloudy.' } },
    phrases: [{ id: 'wears', t: '{animal} lleva {clothes}.', en: '{animal} is wearing {clothes}.' }, { id: 'does', t: '{animal} {action}.', en: '{animal} {action}.' },
              { id: 'here', t: '{animal} está aquí.', en: '{animal} is here.' }, { id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  let seed = 7; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const moves = { frog: 'w:hops', bat: 'w:flies' };
  const makeCtx = (extra = {}) => {
    const c = Cx.makeContext({ code: 'zz', content, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog', 'bat'], speech: null, ...extra });
    c.moveOf = (id) => moves[id] || null;   // the made-up animals are not in the app's own list
    return c;
  };
  const shape = (s) => s && { ids: s.pages.map((p) => p.id), t: s.pages.map((p) => p.t), pics: s.pages.map((p) => p.picture), keys: s.keys, fresh: s.fresh, show: s.pages.map((p) => p.show) };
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
def langplus_story_generator_for_sun_rain_snow_and_night(browser, base):
    r = _run(browser, base, r"""
      const out = {};
      for (const [name, weather] of [['sunny', { mood: 'sunny', isDay: true }], ['rainy', { mood: 'rainy', isDay: true }], ['snowy', { mood: 'snowy', isDay: true }],
                                     ['night', { mood: 'clearNight', isDay: false }], ['cloudy', { mood: 'cloudy', isDay: true }]]) {
        wipe('zz'); out[name] = shape(Sy.buildStory(makeCtx({ weather })));
      }
      const s = Sy.buildStory(makeCtx()); out.en = s.pages.map((p) => p.en); out.words = s.pages.map((p) => p.words);
      out.tokens = [s.pages[2].lines[0].tokens.map((x) => x.t), s.pages[2].lines[0].tokens.map((x) => x.key)];
      out.say = s.pages[1].say; out.title = s.title.en;
      out.one = shape(Sy.buildStory(makeCtx({ animalsToday: ['frog'] }))).ids;
      out.none = Sy.buildStory(makeCtx({ animalsToday: [] }));
      out.given = shape(Sy.buildStory(makeCtx(), { outfit: 'w:scarf', moveOf: () => 'w:flies' })).t.slice(2, 4);
      wipe('zz'); return out;""")
    five = ["here", "mood", "wears", "does", "friend"]
    assert r["sunny"]["ids"] == five, r["sunny"]["ids"]
    assert r["sunny"]["t"] == ["La rana está aquí.", "Hace sol.", "La rana lleva un sombrero.", "La rana salta.", "El murciélago está aquí."], r["sunny"]["t"]
    assert r["sunny"]["pics"] == ["animal:frog:0", "wx:sun", "animal:frog:6", "animal:frog:1", "animal:bat:0"], r["sunny"]["pics"]
    assert r["sunny"]["keys"] == ["a:frog", "m:sunny", "w:sunhat", "w:hops", "a:bat"], r["sunny"]["keys"]
    assert r["rainy"]["ids"] == five and r["rainy"]["t"][1:3] == ["Está lloviendo.", "La rana lleva un paraguas."] and r["rainy"]["pics"][1:3] == ["wx:rain", "animal:frog:7"], r["rainy"]
    assert r["snowy"]["ids"] == five and r["snowy"]["t"][1:3] == ["Está nevando.", "La rana lleva una bufanda."] and r["snowy"]["pics"][1:3] == ["wx:snow", "animal:frog:8"], r["snowy"]
    assert r["night"]["ids"] == five and r["night"]["t"][1:3] == ["La noche está despejada.", "La rana lleva un gorro."] and r["night"]["pics"][1:3] == ["wx:moon", "animal:frog:9"], r["night"]
    # A cloudy day has nothing to wear, so there is no such page; the room for a new word goes to "hello".
    assert r["cloudy"]["ids"] == ["here", "mood", "does", "friend"], r["cloudy"]["ids"]
    assert r["cloudy"]["t"][0] == "Hola. La rana está aquí." and r["cloudy"]["pics"][1] == "wx:cloud", r["cloudy"]
    assert r["cloudy"]["fresh"] == ["w:hops", "w:hi"] and r["cloudy"]["show"][0] == ["w:hi"], r["cloudy"]
    assert r["en"][0] == "The frog is here." and r["en"][2] == "The frog is wearing en sunhat.", r["en"]
    assert r["words"] == [["a:frog"], ["m:sunny"], ["a:frog", "w:sunhat"], ["a:frog", "w:hops"], ["a:bat"]], r["words"]
    assert r["tokens"] == [["La", "rana", "lleva", "un", "sombrero."], ["a:frog", "a:frog", None, "w:sunhat", "w:sunhat"]], r["tokens"]
    assert r["say"] == "A-se SOL" and r["title"] == "Today's story", (r["say"], r["title"])
    assert r["one"] == ["here", "mood", "wears", "does"], f"with one animal there is no friend page: {r['one']}"
    assert r["none"] is None, "no animals today, no story"
    assert r["given"] == ["La rana lleva una bufanda.", "La rana vuela."], r["given"]


@test
def langplus_story_never_more_than_two_new_words(browser, base):
    r = _run(browser, base, r"""
      const out = {}, t = Date.now(), newOnes = (s) => s.keys.filter((k) => k.startsWith('w:') && St.item('zz', k).b === 0);
      wipe('zz'); let s = Sy.buildStory(makeCtx()); out.empty = [s.fresh, newOnes(s), s.pages.map((p) => p.show)];
      // "hola" is known already: it joins the story, and the two new words are still the hat and the hop.
      St.place('zz', 'w:hi', 2, t); s = Sy.buildStory(makeCtx()); out.oneKnown = [s.pages.map((p) => p.id), s.fresh, newOnes(s), s.pages[0].t];
      // Everything met: all six pages. A word that is ready to look at again is chosen before one that is not.
      for (const k of ['w:sunhat', 'w:hops', 'w:bye', 'w:red', 'w:three', 'w:seeyou']) St.place('zz', k, 2, t);
      put('zz', { 'w:three': { b: 2, due: 0 }, 'w:seeyou': { b: 2, due: 0 } });
      s = Sy.buildStory(makeCtx()); out.all = shape(s);
      // A well-known word comes before one that has only been met.
      put('zz', { 'w:three': { b: 2, due: t + 9e9 }, 'w:seeyou': { b: 2, due: t + 9e9 }, 'w:bye': { b: 4, due: t + 9e9 }, 'w:red': { b: 3, due: t + 9e9 } });
      s = Sy.buildStory(makeCtx()); out.known = [s.pages[4].t, s.pages[5].t];
      // At night the goodbye is "good night", and the animal is asleep in the last picture.
      wipe('zz'); for (const k of ['w:goodnight', 'w:nightcap', 'w:hops']) St.place('zz', k, 2, t);
      s = Sy.buildStory(makeCtx({ weather: { mood: 'clearNight', isDay: false } })); out.night = [s.pages[s.pages.length - 1].t, s.pages[s.pages.length - 1].picture];
      // Many different days, records and animals: never more than two never-met word cards.
      let worst = 0;
      for (const mood of ['sunny', 'rainy', 'snowy', 'clearNight', 'cloudy']) for (const known of [[], ['w:hi'], ['w:hi', 'w:red'], ['w:sunhat', 'w:hops', 'w:hi', 'w:red', 'w:bye']]) {
        wipe('zz'); for (const k of known) St.place('zz', k, 2, t);
        const x = Sy.buildStory(makeCtx({ weather: { mood, isDay: mood !== 'clearNight' } }));
        worst = Math.max(worst, x ? newOnes(x).length : 0, x ? x.fresh.length : 0);
      }
      out.worst = worst; wipe('zz'); return out;""")
    assert r["empty"][0] == ["w:sunhat", "w:hops"] and r["empty"][1] == ["w:sunhat", "w:hops"], r["empty"]
    assert r["empty"][2] == [[], [], ["w:sunhat"], ["w:hops"], []], f"a never-met word shows its picture without a tap: {r['empty'][2]}"
    assert r["oneKnown"] == [["here", "mood", "wears", "does", "friend"], ["w:sunhat", "w:hops"], ["w:sunhat", "w:hops"], "Hola. La rana está aquí."], r["oneKnown"]
    assert r["all"]["ids"] == ["here", "mood", "wears", "does", "friend", "bye"] and r["all"]["fresh"] == [], r["all"]
    assert r["all"]["t"][4] == "El murciélago está aquí. Tres." and r["all"]["t"][5] == "Hasta luego.", f"ready words first: {r['all']['t']}"
    assert r["all"]["pics"][5] == "animal:frog:0" and r["all"]["show"][4] == ["w:three"], r["all"]
    assert r["known"] == ["El murciélago está aquí. Rojo.", "Adiós."], f"then well-known words: {r['known']}"
    assert r["night"] == ["Buenas noches.", "animal:frog:5"], r["night"]
    assert r["worst"] <= 2, f"never more than two new words in one story: {r['worst']}"


@test
def langplus_story_no_action_and_missing_parts(browser, base):
    r = _run(browser, base, r"""
      const out = {}; wipe('zz');
      out.noAction = shape(Sy.buildStory(makeCtx({ plus: { version: 1, code: 'zz', noAction: ['frog'] } })));
      out.otherAnimal = shape(Sy.buildStory(makeCtx({ plus: { version: 1, code: 'zz', noAction: ['bat'] } }))).ids;
      // A pattern the translators are not sure of is never used to build a sentence.
      const unsure = { ...content, phrases: content.phrases.map((p) => (p.id === 'here' ? { ...p, sure: false } : p)) };
      out.unsure = shape(Sy.buildStory(makeCtx({ content: unsure }))).ids;
      const noDoes = { ...content, phrases: content.phrases.filter((p) => p.id !== 'does') };
      out.noDoes = shape(Sy.buildStory(makeCtx({ content: noDoes }))).ids;
      const noMood = { ...content, moods: {} };
      out.noMood = shape(Sy.buildStory(makeCtx({ content: noMood }))).ids;
      const bare = { ...content, moods: {}, phrases: [] };
      out.tooShort = Sy.buildStory(makeCtx({ content: bare }));
      out.available = [Sy.default.available(makeCtx()), Sy.default.available(makeCtx({ content: bare })), Sy.default.available(makeCtx({ animalsToday: [] }))];
      out.feature = [Sy.default.id, Sy.default.title, Sy.default.order, typeof Sy.default.mount, Sy.default.icon];
      wipe('zz'); return out;""")
    assert r["noAction"]["ids"] == ["here", "mood", "wears", "friend"], f"no 'does' page for an animal in noAction: {r['noAction']['ids']}"
    assert r["noAction"]["fresh"] == ["w:sunhat", "w:hi"] and r["noAction"]["t"][0] == "Hola. La rana está aquí.", r["noAction"]
    assert r["otherAnimal"] == ["here", "mood", "wears", "does", "friend"], r["otherAnimal"]
    assert r["unsure"] == ["mood", "wears", "does"], r["unsure"]
    assert r["noDoes"] == ["here", "mood", "wears", "friend"], r["noDoes"]
    assert r["noMood"] == ["here", "wears", "does", "friend"], r["noMood"]
    assert r["tooShort"] is None, "fewer than three pages is not a story"
    assert r["available"] == [True, False, False], r["available"]
    assert r["feature"] == ["story", "Story time", 6, "function", "wx:rainbow"], r["feature"]


@test
def langplus_story_rtl_page_layout(browser, base):
    r = _run(browser, base, r"""
      const out = {}; wipe('he');
      const he = { version: 1, language: { code: 'he', en: 'Hebrew', own: 'עברית', dir: 'rtl', voices: ['he-IL', 'he'] },
        animals: { frog: { t: 'הצפרדע', tr: 'ha-tsfardea', en: 'the frog', g: 'f' }, bat: { t: 'העטלף', tr: 'ha-atalef', en: 'the bat', g: 'm' } },
        groups: [{ id: 'clothes', en: 'Clothes' }, { id: 'actions', en: 'Actions' }],
        words: [{ id: 'sunhat', group: 'clothes', t: 'כובע שמש', tr: 'kova shemesh', en: 'a sun hat', icon: 'animal:frog:6' },
                { id: 'hops', group: 'actions', t: 'קופץ', tr: 'kofets', tf: 'קופצת', trf: 'kofetset', en: 'hops', icon: 'animal:frog:1' }],
        moods: { sunny: { t: 'יש שמש.', tr: 'Yesh shemesh.', en: 'It is sunny.' } },
        phrases: [{ id: 'wears', t: '{animal} עם {clothes}.', tr: '{animal} im {clothes}.', en: '{animal} is wearing {clothes}.' },
                  { id: 'does', t: '{animal} {action}.', tr: '{animal} {action}.', en: '{animal} {action}.' },
                  { id: 'here', t: '{animal} כאן.', tr: '{animal} kan.', en: '{animal} is here.' }] };
      const hx = Cx.makeContext({ code: 'he', content: he, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog', 'bat'], speech: null });
      const s = Sy.buildStory(hx, { moveOf: (id) => 'w:hops' });
      out.does = [s.pages[3].t, s.pages[3].tr, s.pages[3].lines[0].tokens.map((x) => x.t), s.pages[3].lines[0].tokens.map((x) => x.key)];
      const s2 = Sy.buildStory(Cx.makeContext({ code: 'he', content: he, rand, weather: { mood: 'sunny', isDay: true }, animalsToday: ['bat', 'frog'], speech: null }), { moveOf: () => 'w:hops' });
      out.masculine = s2.pages[3].t;
      hx.moveOf = () => 'w:hops';
      const host = document.createElement('div'); document.body.appendChild(host);
      const un = Sy.default.mount(host, hx);
      const page = () => { const line = host.querySelector('.lp-story-line'); return {
        id: host.querySelector('.lp-story-text').dataset.lpStoryPage, line: [line.getAttribute('lang'), line.getAttribute('dir')],
        words: Array.from(host.querySelectorAll('.lp-story-word')).map((b) => b.textContent), wordDir: host.querySelector('.lp-story-word').getAttribute('dir'),
        tr: host.querySelector('.lp-story-tr') && host.querySelector('.lp-story-tr').textContent }; };
      out.first = page();
      out.frame = [host.querySelector('.lp-story').getAttribute('dir'), host.querySelector('.lp-dots').getAttribute('dir'), host.querySelectorAll('.lp-dots li').length,
        getComputedStyle(host.querySelector('.lp-story-line')).direction, getComputedStyle(host.querySelector('.lp-story-nav')).direction];
      const words = host.querySelectorAll('.lp-story-word');
      out.order = words[0].getBoundingClientRect().left > words[1].getBoundingClientRect().left;   // the first word is on the right
      host.querySelector('[data-lp-story-nav="next"]').click(); host.querySelector('[data-lp-story-nav="next"]').click();
      out.wears = page();
      host.querySelector('[data-lp-story-nav="next"]').click(); out.doesPage = page();
      un(); out.gone = host.children.length; host.remove(); wipe('he'); return out;""")
    assert r["does"] == ["הצפרדע קופצת.", "Ha-tsfardea kofetset.", ["הצפרדע", "קופצת."], ["a:frog", "w:hops"]], \
        f"beside a feminine animal the action takes its feminine form: {r['does']}"
    assert r["masculine"] == "העטלף קופץ.", r["masculine"]
    assert r["first"] == {"id": "here", "line": ["he", "rtl"], "words": ["הצפרדע", "כאן."], "wordDir": "rtl", "tr": "Ha-tsfardea kan."}, \
        f"Hebrew words are in reading order, marked he and right to left: {r['first']}"
    assert r["frame"] == ["ltr", "ltr", 5, "rtl", "ltr"], f"only the words run right to left; the dots and buttons do not: {r['frame']}"
    assert r["order"] is True, "the first Hebrew word sits to the right of the second"
    assert r["wears"]["id"] == "wears" and r["wears"]["words"] == ["הצפרדע", "עם", "כובע", "שמש."], r["wears"]
    assert r["doesPage"]["id"] == "does" and r["doesPage"]["words"] == ["הצפרדע", "קופצת."] and r["doesPage"]["tr"] == "Ha-tsfardea kofetset.", r["doesPage"]
    assert r["gone"] == 0


@test
def langplus_story_authored_story_validation(browser, base):
    r = _run(browser, base, r"""
      const out = {}; wipe('zz');
      const good = { id: 'rainyday', title: { t: 'Un día de lluvia', en: 'A rainy day' }, pages: [
        { t: 'La rana lleva un sombrero.', en: 'The frog is wearing a sun hat.', say: 'la RA-na YE-va un som-BRE-ro', picture: 'animal:frog:6', words: ['w:sunhat'] },
        { t: '¡Adiós, sol!', en: 'Goodbye, sun!', words: ['w:bye', 'w:sun', 'w:red'] }] };
      const stories = [good,
        { id: 'badword', pages: [{ t: 'Hola.', words: ['w:nothing'] }] },
        { id: 'animalword', pages: [{ t: 'Hola.', words: ['a:frog'] }] },
        { id: 'empty', pages: [] },
        { pages: [{ t: 'Hola.' }] },
        { id: 'blank', pages: [{ t: '   ' }] },
        { id: 'pic', pages: [{ t: 'Hola.', picture: 'photo.png' }] },
        { id: 'rainyday', pages: [{ t: 'Otra vez.' }] },
        'nonsense', null];
      const ctx = makeCtx({ plus: { version: 1, code: 'zz', stories } });
      out.problems = stories.map((s) => Sy.validateStory(ctx, s));
      const list = Sy.authoredStories(ctx); out.ids = list.map((s) => s.id);
      const s = list[0]; out.title = s.title; out.keys = s.keys;
      out.p1 = [s.pages[0].t, s.pages[0].en, s.pages[0].say, s.pages[0].picture, s.pages[0].lines[0].tokens.map((x) => x.key), s.pages[0].show];
      out.p2 = [s.pages[1].lines[0].tokens.map((x) => x.key), s.pages[1].words, s.pages[1].show, s.pages[1].picture];
      out.every = list.every((x) => x.pages.every((p) => p.words.every((k) => !!ctx.get(k))));
      out.noPlus = [Sy.authoredStories(makeCtx()).length, Sy.authoredStories(makeCtx({ plus: { code: 'zz', stories: 'oops' } })).length];
      // With a story of its own the language gets a list to choose from; "Back" on the first page returns to it.
      const host = document.createElement('div'); document.body.appendChild(host);
      const un = Sy.default.mount(host, ctx);
      out.menu = Array.from(host.querySelectorAll('[data-lp-story-pick]')).map((b) => [b.dataset.lpStoryPick, b.lastElementChild.textContent]);
      host.querySelector('[data-lp-story-pick="rainyday"]').click();
      const back = host.querySelector('[data-lp-story-nav="back"]');
      out.reader = [host.querySelector('.lp-title').textContent, host.querySelector('.lp-title bdi') && host.querySelector('.lp-title bdi').lang,
        Array.from(host.querySelectorAll('.lp-story-word')).map((b) => b.textContent), back.hidden, back.textContent, host.querySelectorAll('.lp-dots li').length];
      out.guide = [host.querySelector('.lp-story-guidebtn').hidden, host.querySelector('.lp-story-guide').hidden];
      host.querySelector('.lp-story-guidebtn').click(); out.guide.push(host.querySelector('.lp-story-guide').hidden, host.querySelector('.lp-story-guide').textContent);
      back.click(); out.again = host.querySelectorAll('[data-lp-story-pick]').length;
      un(); host.remove(); wipe('zz'); return out;""")
    p = r["problems"]
    assert p[0] == [], f"the good story has nothing wrong: {p[0]}"
    assert p[1] == ["page 1 uses a word that is not in the language file: w:nothing"], p[1]
    assert p[2] == ["page 1 uses a word that is not in the language file: a:frog"], p[2]
    assert p[3] == ["the story has no pages"], p[3]
    assert p[4] == ["the story has no id"], p[4]
    assert p[5] == ["page 1 has no words in the language"], p[5]
    assert p[6] == ["page 1 has a picture the app does not have"], p[6]
    assert p[8] == ["the story is not an object"] and p[9] == ["the story is not an object"], p[8:]
    assert r["ids"] == ["rainyday"], f"only stories whose every word exists are shown, and an id only once: {r['ids']}"
    assert r["title"] == {"t": "Un día de lluvia", "en": "A rainy day"} and r["keys"] == ["w:sunhat", "w:bye", "w:sun", "w:red"], (r["title"], r["keys"])
    assert r["p1"] == ["La rana lleva un sombrero.", "The frog is wearing a sun hat.", "la RA-na YE-va un som-BRE-ro", "animal:frog:6",
                       [None, None, None, "w:sunhat", "w:sunhat"], ["w:sunhat"]], r["p1"]
    assert r["p2"][0] == ["w:bye", "w:sun"] and r["p2"][1] == ["w:bye", "w:sun", "w:red"], f"words are found in the sentence, also without their 'el': {r['p2']}"
    assert r["p2"][2] == ["w:red", "w:bye", "w:sun"] and r["p2"][3] is None, f"a word that is not in the sentence is still shown: {r['p2']}"
    assert r["every"] is True and r["noPlus"] == [0, 0], (r["every"], r["noPlus"])
    assert r["menu"] == [["today", "Today's story"], ["rainyday", "Un día de lluvia"]], r["menu"]
    assert r["reader"] == ["Un día de lluvia", "zz", ["La", "rana", "lleva", "un", "sombrero."], False, "Stories", 2], r["reader"]
    assert r["guide"] == [False, True, False, "la RA-na YE-va un som-BRE-ro"], f"with no voice the page has a sound guide a grown-up can read: {r['guide']}"
    assert r["again"] == 2, "Back on the first page goes to the list of stories"


@test
def langplus_story_seen_once_per_page_view_then_two_questions(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const calls = [], out = {};
      const store = { ...St, record: (c, k, o) => { calls.push([k, o.result]); return St.record(c, k, o); } };
      let closed = 0; const ctx = makeCtx({ store, close: () => { closed++; } });
      const host = document.createElement('div'); document.body.appendChild(host);
      let un = Sy.default.mount(host, ctx);
      const $ = (q) => host.querySelector(q), next = () => $('[data-lp-story-nav="next"]').click(), word = (i) => host.querySelectorAll('.lp-story-word')[i];
      out.start = [$('.lp-story-text').dataset.lpStoryPage, calls.slice(), $('.lp-replay').hidden, $('[data-lp-story-nav="back"]').hidden, $('.lp-peektext').hidden, $('[data-lp-story-self]').hidden];
      word(0).click(); word(0).click(); word(1).click(); $('.lp-replay').click(); await wait(30);     // tapping and hearing again saves nothing more
      out.tapped = [calls.length, $('.lp-story-card').dataset.lpKey, $('.lp-story-card .lp-t').textContent, word(1).getAttribute('aria-pressed'), word(0).getAttribute('lang')];
      $('.lp-peek').click(); out.peek = [$('.lp-peektext').hidden, $('.lp-peektext').textContent, $('.lp-peek').getAttribute('aria-expanded')];
      next(); out.mood = [$('.lp-story-text').dataset.lpStoryPage, calls.slice(1), $('.lp-peektext').hidden];
      word(0).click(); out.plainWord = [calls.length, $('.lp-story-card').textContent, $('.lp-story-card').dataset.lpKey || null];
      next(); out.wears = [calls.slice(2), Array.from(host.querySelectorAll('[data-lp-show]')).map((x) => x.dataset.lpShow), !!$('[data-lp-show] .lp-pic')];
      word(3).click(); out.wearsTap = [calls.length, $('.lp-story-card').dataset.lpKey];
      $('[data-lp-story-nav="back"]').click(); next(); out.backAndForth = calls.length;                 // a page seen again in the same reading is not saved twice
      next(); next(); out.all = calls.slice(); out.last = [$('.lp-story-text').dataset.lpStoryPage, $('[data-lp-story-nav="next"]').textContent];
      out.boxes = ['a:frog', 'm:sunny', 'w:sunhat', 'w:hops', 'a:bat', 'w:hi'].map((k) => St.item('zz', k).b);
      // The end: two picture questions, scored in the ordinary way.
      next();
      out.run = [!!$('.lp-run'), !!$('.lp-story-text'), $('.lp-run .lp-title').textContent, $('.lp-choiceround').dataset.lpKey, host.querySelectorAll('.lp-run .lp-dots li').length];
      $('[data-lp-pick="a:frog"]').click(); $('[data-lp-next="round"]').click(); await wait(20);
      out.second = $('.lp-choiceround').dataset.lpKey;
      $('[data-lp-pick="w:sunhat"]').click(); $('[data-lp-next="round"]').click(); await wait(20);
      out.scored = calls.slice(7); out.end = [!!$('[data-lp-endcard]'), $('.lp-endtitle').textContent];
      $('[data-lp-end="again"]').click();
      out.again = [!!$('.lp-run'), $('.lp-story-text').dataset.lpStoryPage, host.querySelectorAll('.lp-story').length];
      $('.lp-close').click(); out.closed = closed;
      un(); un(); out.gone = host.children.length;
      // "I'll read it myself" is offered once a word of the story is well known, and the choice is kept.
      put('zz', { 'w:sunhat': { b: 3, due: Date.now() + 9e9 } });
      un = Sy.default.mount(host, makeCtx());
      const self = $('[data-lp-story-self]'); out.self = [self.hidden, self.getAttribute('aria-pressed')];
      self.click(); out.self.push(self.getAttribute('aria-pressed'), St.settings()[Sy.SELF_SETTING]);
      un(); host.remove(); wipe('zz'); return out;""")
    assert r["start"] == ["here", [["a:frog", "seen"]], True, True, True, True], f"the first page saves its animal once; nothing to hear with no voice: {r['start']}"
    assert r["tapped"] == [1, "a:frog", "la rana", "true", "zz"], f"tapping a word shows its card and saves nothing more: {r['tapped']}"
    assert r["peek"] == [False, "The frog is here.", "true"], r["peek"]
    assert r["mood"] == ["mood", [["m:sunny", "seen"]], True], f"the peek closes again on the next page: {r['mood']}"
    assert r["plainWord"] == [2, "Hace", None], r["plainWord"]
    assert r["wears"] == [[["a:frog", "seen"], ["w:sunhat", "seen"]], ["w:sunhat"], True], r["wears"]
    assert r["wearsTap"] == [4, "w:sunhat"], r["wearsTap"]
    assert r["backAndForth"] == 4, f"going back and forth saves nothing twice: {r['backAndForth']}"
    assert r["all"] == [["a:frog", "seen"], ["m:sunny", "seen"], ["a:frog", "seen"], ["w:sunhat", "seen"], ["a:frog", "seen"], ["w:hops", "seen"], ["a:bat", "seen"]], \
        f"'seen' once for each item on each page: {r['all']}"
    assert r["last"] == ["friend", "The end"], r["last"]
    assert r["boxes"] == [1, 1, 1, 1, 1, 0], f"a word that was only looked at is in box 1: {r['boxes']}"
    assert r["run"] == [True, False, "Who was it? What was it?", "a:frog", 2], r["run"]
    assert r["second"] == "w:sunhat", r["second"]
    assert r["scored"] == [["a:frog", "right"], ["w:sunhat", "right"]], f"the two questions are saved as answers: {r['scored']}"
    assert r["end"] == [True, "You helped 2 plants grow"], r["end"]
    assert r["again"] == [False, "here", 1], f"'Again' tells the story again: {r['again']}"
    assert r["closed"] == 1 and r["gone"] == 0, (r["closed"], r["gone"])
    assert r["self"] == [False, "false", "true", True], r["self"]


@test
def langplus_story_spoken_text_and_word_positions(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); const out = {};
      const s = Sy.buildStory(makeCtx({ weather: { mood: 'cloudy', isDay: true } })), sp = Sy.spokenOf(s.pages[0]);
      out.spoken = [sp.text, sp.starts];
      out.at = [0, 5, 7, 14, 18, 19, 100, -1, NaN].map((c) => Sy.tokenAt(sp.starts, c));
      out.stress = Sy.spokenOf({ lines: [{ tokens: [{ t: 'приве\u0301т', key: null }] }, { tokens: [{ t: '¡Hola!', key: null }] }] }).text;
      out.empty = [Sy.spokenOf(null).text, Sy.tokenAt([], 3)];
      wipe('zz'); return out;""")
    assert r["spoken"] == ["Hola. La rana está aquí.", [0, 6, 9, 14, 19]], r["spoken"]
    assert r["at"] == [0, 0, 1, 3, 3, 4, 4, -1, -1], f"a place in the spoken text gives the word on screen: {r['at']}"
    assert r["stress"] == "привет. ¡Hola!", f"stress marks are not given to the voice, and a full stop is not added twice: {r['stress']}"
    assert r["empty"] == ["", -1], r["empty"]


@test
def langplus_story_tile_opens_todays_story(browser, base):
    """The real thing: Spanish, the sample weather, today's animals. The tile is there, the story has three to six
    pages of Spanish words, and closing it brings the Language Animals screen back."""
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = ['story'];")
    try:
        p = s.open()
        p.click("#openLanguage")
        p.wait_for_function("document.getElementById('laRoot').dataset.ready === '1' && window.__wfLangPlus && window.__wfLangPlus().ready", timeout=30000)
        st = p.evaluate("window.__wfLangPlus()")
        assert st["code"] == "es" and st["features"] == ["story"], st
        assert p.evaluate("document.querySelector('#laPlusRoot [data-lp-feature=\"story\"] .lp-tiletitle').textContent") == "Story time"
        p.click('#laPlusRoot [data-lp-feature="story"]')
        r = p.evaluate("""() => { const root = document.querySelector('#laPlusRoot .lp-story'); return {
          open: window.__wfLangPlus().open, hidden: document.getElementById('laRoot').hidden, pages: root.querySelectorAll('.lp-dots li').length,
          words: root.querySelectorAll('.lp-story-word').length, langs: Array.from(new Set(Array.from(root.querySelectorAll('.lp-story-word')).map((b) => b.lang))),
          small: Array.from(root.querySelectorAll('button')).filter((b) => !b.hidden && b.getBoundingClientRect().height < 44).length,
          english: root.querySelector('.lp-peektext').hidden, picture: !!root.querySelector('.lp-story-page .lp-pic') }; }""")
        assert r["open"] == "story" and r["hidden"] is True, r
        assert 3 <= r["pages"] <= 6 and r["words"] >= 2 and r["langs"] == ["es"], r
        assert r["small"] == 0, f"every button is big enough to tap: {r}"
        assert r["english"] is True and r["picture"] is True, f"English only on a peek; every page has a picture: {r}"
        pages = r["pages"]
        for _ in range(pages - 1):
            p.click('#laPlusRoot [data-lp-story-nav="next"]')
        assert p.evaluate("document.querySelector('#laPlusRoot [data-lp-story-nav=\"next\"]').textContent") == "The end"
        p.click("#laPlusRoot .lp-close")
        closed = p.evaluate("({ root: document.getElementById('laRoot').hidden, open: window.__wfLangPlus().open, story: document.querySelectorAll('#laPlusRoot .lp-story').length })")
        assert closed == {"root": False, "open": None, "story": 0}, closed
        s.assert_no_console_errors(allow=("Failed to load resource",))  # Spanish may have no plus file yet
    finally:
        s.close()
