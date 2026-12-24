"""Language Animals: the content files (data/lang/<code>.json) and the screen (js/language.js).
Spanish is the reference file: every other language listed in data/lang/index.json must carry the same animal, word,
mood and phrase ids. Speech is stubbed (no sound, no real voices); the game is seeded with ?seed= so it repeats.
The data checks can also be run on their own:  python3 tests/test_language.py"""
import json, re

from harness import test, Session, ROOT

LANG = ROOT / "data" / "lang"
# Every language the app knows, by number of speakers (web/js/langplus/script.js NAMES has the same order).
SPEAKER_ORDER = ["en", "zh", "hi", "es", "ar", "fr", "bn", "pt", "ru", "id", "ur", "de", "ja", "pcm", "arz", "mr", "vi", "te", "ha", "tr", "it", "he", "bzj"]
RTL_CODES = {"he", "ar", "arz", "ur"}          # written right to left
VOICELESS_CODES = {"bzj", "pcm", "arz", "ha"}  # no computer voice on any device
ANIMALS = json.load(open(ROOT / "data" / "animals.json", encoding="utf-8"))
GROUPS = ["weather", "clothes", "actions", "colours", "numbers", "body", "nature", "hello"]
# Word ids the screen itself asks for: what the animals wear, and how each kind of animal moves.
NEEDED_WORDS = {"sunhat", "leafumbrella", "scarf", "nightcap"} | {"hops", "climbs", "walks", "runs", "flies", "slithers"}
NEEDED_PHRASES = {"wears", "does", "here", "almost", "yes"}
NOUN_GROUPS = {"weather", "clothes", "body", "nature"}
ICON = re.compile(r"^(animal:[a-z0-9-]+(:[0-9])?|land:[a-z0-9-]+|wx:(sun|moon|star|cloud|rain|snow|wind|storm|fog|rainbow|hot|cold)|swatch:#[0-9a-fA-F]{6}|dots:([1-9]|10)|pic:[a-z]+)$")


def _index():
    return json.load(open(LANG / "index.json", encoding="utf-8"))["languages"]


def _doc(code):
    path = LANG / f"{code}.json"
    assert path.exists(), f"language file missing: web/data/lang/{code}.json (it is listed in web/data/lang/index.json)"
    return json.load(open(path, encoding="utf-8"))


def _mood_ids():
    """Every scene mood the app uses, read from the code: the sample weather table and the scene's own order."""
    data = (ROOT / "js" / "data.js").read_text(encoding="utf-8")
    table = data[data.index("export const MOODS = {"):]
    table = table[:table.index("\n};")]
    ids = set(re.findall(r"^\s+(\w+): \{ label:", table, re.M))
    order = re.search(r"export const MOOD_ORDER = \[(.*?)\]", (ROOT / "js" / "animals.js").read_text(encoding="utf-8")).group(1)
    ids |= set(re.findall(r'"(\w+)"', order))
    assert len(ids) >= 10, ids
    return ids


ES = _doc("es")
SPEECH_STUB = """(() => { window.__spoken = [];
  const voices = %s.map((lang) => ({ lang, name: 'Test ' + lang, default: false, localService: true, voiceURI: lang }));
  Object.defineProperty(window, 'speechSynthesis', { configurable: true, value: {
    getVoices: () => voices, speak: (u) => window.__spoken.push({ text: u.text, lang: u.lang, voice: u.voice && u.voice.lang }),
    cancel() {}, addEventListener() {}, removeEventListener() {} } });
  window.SpeechSynthesisUtterance = function (text) { this.text = text; };
})()"""
NO_SPEECH = "(() => { try { delete window.speechSynthesis; } catch (e) {} Object.defineProperty(window, 'speechSynthesis', { configurable: true, value: undefined }); })()"
STATE = "window.__wfLanguage()"


def _session(browser, base, voices=("en-US",), seed=None, **kw):
    s = Session(browser, base, demo=True, **kw)
    if voices is not None:
        s.ctx.add_init_script(SPEECH_STUB % json.dumps(list(voices)))
    if seed is not None:
        s.url += f"&seed={seed}"
    return s


def _open(s):
    p = s.open()
    p.click("#openLanguage")
    p.wait_for_selector("#laRoot[data-ready='1']", timeout=20000)
    return p


def _view(p, name):
    p.click(f"#laRoot [data-la-view={name}]")
    p.wait_for_selector(f"#laBody[data-la-view={name}]")


# ---------------- The content files ----------------
@test
def language_spanish_file_is_complete(browser=None, base=None):
    d = ES
    lang = d["language"]
    assert lang["code"] == "es" and lang["dir"] == "ltr" and lang["voices"][:2] == ["es-MX", "es-US"] and lang["voices"][-1] == "es", lang
    ids = [a["id"] for a in ANIMALS]
    assert len(ids) == 32
    missing = [i for i in ids if i not in d["animals"]]
    assert not missing, f"animals with no Spanish entry: {missing}"
    assert set(d["animals"]) == set(ids), f"Spanish entries for animals the app does not have: {sorted(set(d['animals']) - set(ids))}"
    for i, a in d["animals"].items():
        assert all(isinstance(a.get(k), str) and a[k].strip() for k in ("t", "en", "kind", "say")), (i, a)
        assert re.match(r"^(el|la|los|las) ", a["t"]), f"{i}: a Spanish animal name starts with its article: {a['t']!r}"
        assert re.search(r"[A-ZÁÉÍÓÚÑ]{2,}", a["say"]), f"{i}: the say guide marks the stressed syllable in capitals: {a['say']!r}"
    assert [g["id"] for g in d["groups"]] == GROUPS
    assert all(g.get("t") and g.get("en") for g in d["groups"])
    seen = set()
    for w in d["words"]:
        assert all(isinstance(w.get(k), str) and w[k].strip() for k in ("id", "t", "en", "group", "say")), w
        assert w["group"] in GROUPS, w
        assert w["id"] not in seen, f"word id used twice: {w['id']}"
        seen.add(w["id"])
        # Every word has a picture (tests/test_langpics.py checks that each one can be shown): none is a letter tile.
        assert isinstance(w.get("icon"), str) and ICON.match(w["icon"]), w
        if w["icon"] and w["icon"].startswith("animal:"):
            assert w["icon"].split(":")[1] in ids, w
        if w["icon"] and w["icon"].startswith("land:"):
            assert (ROOT / "sprites" / f"land-{w['icon'].split(':')[1]}.webp").exists(), w
    for g in GROUPS:
        n = sum(w["group"] == g for w in d["words"])
        assert 8 <= n <= 12, f"group {g} has {n} words (8 to 12 wanted)"
    assert NEEDED_WORDS <= seen, f"words the screen needs are missing: {sorted(NEEDED_WORDS - seen)}"
    moods = _mood_ids()
    assert set(d["moods"]) == moods, f"moods: missing {sorted(moods - set(d['moods']))}, extra {sorted(set(d['moods']) - moods)}"
    assert all(m.get("t") and m.get("en") for m in d["moods"].values())
    # The weather verbs: hace / está / hay, each where Spanish uses it.
    assert d["moods"]["sunny"]["t"] == "Hace sol." and d["moods"]["windy"]["t"] == "Hace viento." and d["moods"]["cloudy"]["t"] == "Está nublado."
    assert d["moods"]["foggy"]["t"] == "Hay niebla." and d["moods"]["stormy"]["t"] == "Hay tormenta."
    ph = {p["id"]: p for p in d["phrases"]}
    assert NEEDED_PHRASES <= set(ph), sorted(NEEDED_PHRASES - set(ph))
    assert "{animal}" in ph["wears"]["t"] and "{clothes}" in ph["wears"]["t"] and "{animal}" in ph["does"]["t"] and "{action}" in ph["does"]["t"]
    assert "{word}" in ph["almost"]["t"] and ph["almost"]["t"].startswith("¡Casi!")
    assert all(p.get("t") and p.get("en") for p in d["phrases"])


@test
def language_files_all_match_spanish(browser=None, base=None):
    """Every language in index.json has a file with the same ids as Spanish, its own code, and text for every entry."""
    codes = _index()
    # In order of number of speakers, the first eight always there; the newer languages once their files exist.
    assert [c for c in SPEAKER_ORDER if c in codes] == codes, codes
    assert {"en", "es", "fr", "pt", "ru", "it", "he", "bzj"} <= set(codes), codes
    problems = []
    for code in codes:
        if not (LANG / f"{code}.json").exists():
            problems.append(f"{code}: file missing (web/data/lang/{code}.json)")
            continue
        try:
            d = _doc(code)
        except ValueError as e:
            problems.append(f"{code}: not valid JSON ({e})")
            continue
        lang = d.get("language") or {}
        if lang.get("code") != code:
            problems.append(f"{code}: language.code is {lang.get('code')!r}")
        if lang.get("dir") not in ("ltr", "rtl") or (code in RTL_CODES) != (lang.get("dir") == "rtl"):
            problems.append(f"{code}: language.dir is {lang.get('dir')!r}")
        if not (lang.get("en") and lang.get("own") and isinstance(lang.get("voices"), list)):
            problems.append(f"{code}: language needs en, own and a voices list")
        if code in VOICELESS_CODES and lang.get("voices"):
            problems.append(f"{code}: this language has no computer voice anywhere; its voices list must be empty")
        if code != "en" and any(str(v).lower().startswith("en") for v in lang.get("voices") or []):
            problems.append(f"{code}: an English voice must never read this language")
        pairs = [("animals", set(ES["animals"]), set(d.get("animals") or {})),
                 ("groups", {g["id"] for g in ES["groups"]}, {g.get("id") for g in d.get("groups") or []}),
                 ("words", {w["id"] for w in ES["words"]}, {w.get("id") for w in d.get("words") or []}),
                 ("moods", set(ES["moods"]), set(d.get("moods") or {})),
                 ("phrases", {p["id"] for p in ES["phrases"]}, {p.get("id") for p in d.get("phrases") or []})]
        for what, want, got in pairs:
            if want != got:
                problems.append(f"{code}: {what} differ from Spanish (missing {sorted(want - got)}, extra {sorted(x for x in got - want if x)})")
        es_words = {w["id"]: w for w in ES["words"]}
        for w in d.get("words") or []:
            ref = es_words.get(w.get("id"))
            if not (w.get("t") and w.get("en")):
                problems.append(f"{code}: word {w.get('id')} needs t and en")
            if ref and (w.get("group") != ref["group"] or w.get("icon") != ref["icon"]):
                problems.append(f"{code}: word {w.get('id')} must keep the Spanish file's group and icon")
        entries = list((d.get("animals") or {}).values()) + list((d.get("moods") or {}).values()) + list(d.get("phrases") or []) + list(d.get("groups") or [])
        if any(not (isinstance(x, dict) and x.get("t") and x.get("en")) for x in entries):
            problems.append(f"{code}: every animal, group, mood and phrase needs t and en")
        es_ph = {p["id"]: p for p in ES["phrases"]}
        for p in d.get("phrases") or []:
            ref = es_ph.get(p.get("id"))
            if ref and set(re.findall(r"\{\w+\}", p.get("t", ""))) != set(re.findall(r"\{\w+\}", ref["t"])):
                problems.append(f"{code}: phrase {p.get('id')} must use the same placeholders as Spanish")
    assert not problems, "language files:\n  " + "\n  ".join(problems)


# ---------------- The screen ----------------
@test
def language_section_opens_and_closes(browser, base):
    s = _session(browser, base)
    p = s.open()
    assert p.locator("#openLanguage").is_visible() and "Language Animals" in p.inner_text("#openLanguage")
    assert p.locator("[role=tab]").count() == 4  # a screen opened from Forecast, not a fifth tab
    p.click("#openLanguage")
    p.wait_for_selector("#laRoot[data-ready='1']", timeout=20000)
    assert p.locator("#tab-language").is_visible() and not p.locator("#tab-forecast").is_visible()
    assert p.inner_text("#h-language") == "Language Animals"
    assert p.evaluate("document.activeElement.id") == "h-language"
    st = p.evaluate(STATE)
    assert st["loaded"] and st["code"] == "es" and "es" in st["languages"], st
    assert p.get_attribute("#laRoot", "data-lang") == "es"
    assert [b.inner_text() for b in p.locator("#laRoot .la-view").all()] == ["Today", "Word cards", "Match it", "My words"]
    for name in ("cards", "match", "mine", "today"):
        _view(p, name)
        assert p.get_attribute(f"#laRoot [data-la-view={name}].la-view", "aria-pressed") == "true"
    p.keyboard.press("Escape")
    assert p.locator("#tab-forecast").is_visible() and p.evaluate("document.activeElement.id") == "openLanguage"
    p.click("#openLanguage"); p.click("#languageBack")
    assert p.locator("#tab-forecast").is_visible()
    s.assert_no_console_errors()
    s.close()


@test
def language_today_uses_live_weather_and_animals(browser, base):
    s = _session(browser, base, day=20803)  # Gum tree forest: the New South Wales and Queensland koalas
    p = _open(s)
    assert p.inner_text("#laWeather .la-t") == "Hace sol."
    assert "It is sunny." in p.inner_text("#laWeather")
    rows = p.locator("#laRoot .la-animal")
    assert [r.get_attribute("data-la-animal") for r in rows.all()] == ["koala-nsw", "koala-qld"]
    first = rows.first.inner_text()
    assert "El koala de Nueva Gales del Sur" in first and "New South Wales koala" in first and "Phascolarctos cinereus" in first
    assert rows.first.locator("i[lang=la]").count() == 1
    # Sunny: the scene's animals wear a sun hat, and the sentence says so.
    assert rows.first.locator("[data-la-phrase=wears] .la-t").inner_text() == "El koala de Nueva Gales del Sur lleva un sombrero."
    assert "The New South Wales koala is wearing a sun hat." in first
    wear = {"sunny": "un sombrero", "hot": "un sombrero", "rainy": "un paraguas de hoja", "stormy": "un paraguas de hoja", "snowy": "una bufanda", "cold": "una bufanda", "clearNight": "un gorro de dormir"}
    for mood in sorted(_mood_ids()):
        p.click(f"[data-mood={mood}]")
        p.wait_for_selector(f"#laWeather[data-la-mood={mood}]", timeout=10000)
        assert p.inner_text("#laWeather .la-t") == ES["moods"][mood]["t"], mood
        assert ES["moods"][mood]["en"] in p.inner_text("#laWeather"), mood
        line = p.locator("#laRoot .la-animal").first.locator(".la-says .la-t").inner_text()
        if mood in wear:
            assert line == f"El koala de Nueva Gales del Sur lleva {wear[mood]}.", (mood, line)
        else:  # cloudy, foggy, windy: nothing on its head, so the sentence says what a koala does
            assert line == "El koala de Nueva Gales del Sur trepa.", (mood, line)
    s.assert_no_console_errors()
    s.close()


@test
def language_today_lifelike_animals_wear_nothing(browser, base):
    s = _session(browser, base, day=20801, extra_storage={"wf-art": "photo"})  # Patagonian steppe: the mara
    p = _open(s)
    assert p.locator("#laRoot .la-animal [data-la-phrase=wears]").count() == 0
    assert p.locator("#laRoot .la-animal [data-la-phrase=does] .la-t").inner_text() == "La mara patagónica corre."
    s.close()


@test
def language_today_without_weather_still_shows_animals(browser, base):
    s = Session(browser, base, places=[])
    s.ctx.add_init_script(SPEECH_STUB % '["en-US"]')
    p = s.open(wait_forecast=False)
    p.wait_for_function("typeof window.__wfLanguage === 'function'", timeout=60000)
    p.click("#openLanguage")
    p.wait_for_selector("#laRoot[data-ready='1']", timeout=20000)
    assert p.locator("#laNoWeather").is_visible() and p.locator("#laWeather").count() == 0
    assert p.locator("#laRoot .la-animal").count() >= 1
    s.close()


@test
def language_word_cards_flip(browser, base):
    s = _session(browser, base)
    p = _open(s)
    _view(p, "cards")
    groups = p.locator("#laRoot .la-group")
    assert [g.get_attribute("data-la-group") for g in groups.all()] == GROUPS
    assert "El tiempo" in groups.first.inner_text() and "Weather" in groups.first.inner_text()
    p.click("#laRoot [data-la-group=weather]")
    words = [w for w in ES["words"] if w["group"] == "weather"]
    assert p.locator("#laRoot .la-card").count() == len(words)
    card = p.locator("#laRoot [data-la-flip=sun]")
    assert card.get_attribute("data-la-side") == "t" and "el sol" in card.inner_text() and "the sun" not in card.inner_text()
    assert card.locator(".la-t[lang=es]").inner_text() == "el sol"
    assert "el SOL" in card.inner_text()  # the say guide for a grown-up
    card.click()
    assert card.get_attribute("data-la-side") == "en" and "the sun" in card.inner_text() and "el sol" not in card.inner_text()
    assert "the sun" in p.inner_text("#laLive")
    card.press("Enter")  # keyboard works too
    assert card.get_attribute("data-la-side") == "t" and "el sol" in card.inner_text()
    assert p.evaluate("document.activeElement.dataset.laFlip") == "sun"
    # Colours are swatches and numbers are dots: no new picture files.
    p.click("#laRoot .la-backgroups"); p.click("#laRoot [data-la-group=colours]")
    assert p.locator("#laRoot .la-card .la-swatch").count() == sum(w["group"] == "colours" for w in ES["words"])
    p.click("#laRoot .la-backgroups"); p.click("#laRoot [data-la-group=numbers]")
    assert p.locator("#laRoot [data-la-flip=seven] .la-dots i").count() == 7
    pics = p.evaluate("[...document.querySelectorAll('#tab-language [style*=\"url(\"]')].map(e => e.style.backgroundImage)")
    assert all("sprites/" in u for u in pics), pics
    assert p.locator("#tab-language img").count() == 0
    s.assert_no_console_errors()
    s.close()


@test
def language_match_has_no_score_and_always_moves_on(browser, base):
    banned = re.compile(r"score|point|streak|timer|seconds|wrong|incorrect|fail|lives|level|\d", re.I)
    runs = []
    for attempt in range(2):
        s = _session(browser, base, seed=7)
        p = _open(s)
        _view(p, "match")
        asked = []
        for i in range(12):
            r = p.evaluate(STATE)["round"]
            asked.append(r["word"])
            assert len(r["choices"]) == 3 and len(set(r["choices"])) == 3 and r["word"] in r["choices"] and r["picked"] is None, r
            assert p.locator("#laRoot .la-choice").count() == 3 and p.locator("#laNext").count() == 0
            word = next(w for w in ES["words"] if w["id"] == r["word"])
            # A choice is its picture and nothing else. No English to read (the game would test English reading), and
            # never a letter tile (it would show the word's first letter). The only text in a choice is for a screen
            # reader, and it is the Spanish word, marked as Spanish.
            chosen = [next(w for w in ES["words"] if w["id"] == c) for c in r["choices"]]
            assert p.locator("#laRoot .la-choice .la-enword").count() == 0 and p.locator("#laRoot .la-choice .la-letter").count() == 0, f"round {i}"
            assert p.locator("#laRoot .la-choice > .la-pic").count() == 3
            assert len({c["icon"] for c in chosen}) == 3, f"round {i}: two choices share a picture: {[c['icon'] for c in chosen]}"
            for c in chosen:
                button = f"#laRoot [data-la-pick={c['id']}]"
                assert p.evaluate("(sel) => document.querySelector(sel).textContent.trim()", button) == c["t"], f"round {i}: {c['id']} shows more than its picture"
                assert p.locator(f"{button} .la-t.sr[lang=es]").count() == 1
                size = p.evaluate("(sel) => { const b = document.querySelector(sel + ' .la-pic').getBoundingClientRect(); return [Math.round(b.width), Math.round(b.height)]; }", button)
                assert size[0] == size[1] and size[0] >= 72, f"round {i}: the picture for {c['id']} is {size}"
            assert p.inner_text("#laPrompt .la-t") == word["t"]
            say = p.inner_text("#laPrompt .la-sayguide") if p.locator("#laPrompt .la-sayguide").count() else ""
            text = p.inner_text("#laBody").replace(say, "")
            assert not banned.search(text), f"round {i}: {banned.search(text).group(0)!r} in {text!r}"
            right = i % 2 == 0
            pick = r["word"] if right else next(c for c in r["choices"] if c != r["word"])
            p.click(f"#laRoot [data-la-pick={pick}]")
            fb = p.inner_text("#laFeedback")
            if right:
                assert "¡Muy bien!" in fb, fb
            elif word["group"] in NOUN_GROUPS:  # a tap on another picture just shows the right one
                assert fb.startswith("¡Casi!") and word["t"] in fb, fb   # "¡Casi! La respuesta es: ..."
            else:  # "Almost! It is ..." fits only a thing: a verb, greeting, colour or number is shown on its own
                assert fb.startswith(word["t"]) and "Casi" not in fb and word["en"] in fb, fb
                assert "is-right" in p.get_attribute(f"#laRoot [data-la-pick={r['word']}]", "class")
            assert p.locator("#laFeedback .la-t[lang=es]").count() == 1
            assert not banned.search(p.inner_text("#laFeedback")), fb
            # Only now does each picture get its English name.
            assert p.locator("#laRoot .la-choice .la-enword").all_inner_texts() == [c["en"] for c in chosen], f"round {i}"
            # A second tap changes nothing; the only way on is "Next word", and it always works.
            assert p.evaluate("document.activeElement.id") == "laNext"
            # Once a round is answered the choices say so (aria-disabled), so the tap is forced: Playwright will not
            # click a control that is marked disabled, but a child's finger can still land on it.
            assert p.locator("#laRoot .la-choice[aria-disabled=true]").count() == 3, "an answered round marks its three choices as done"
            p.click(f"#laRoot [data-la-pick={r['choices'][0]}]", force=True)
            assert p.evaluate(STATE)["round"]["picked"] == pick
            p.click("#laNext")
            after = p.evaluate(STATE)["round"]
            assert after["no"] == r["no"] + 1 and after["picked"] is None and after["word"] != r["word"], (r, after)
        runs.append(asked)
        s.assert_no_console_errors()
        s.close()
    assert runs[0] == runs[1], "the same ?seed= must ask the same words in the same order"


@test
def language_strings_carry_lang_and_dir(browser, base):
    s = _session(browser, base, voices=("es-MX",), day=20803)
    p = _open(s)
    spanish = {a["t"] for a in ES["animals"].values()} | {w["t"] for w in ES["words"]} | {m["t"] for m in ES["moods"].values()} | {g["t"] for g in ES["groups"]}
    spanish -= {"no"}  # also an English word
    # Every text node that is exactly a Spanish string from the file must sit inside an element marked lang="es".
    find = """(list) => { const want = new Set(list.map(x => x.toLowerCase())), bad = []; const w = document.createTreeWalker(document.getElementById('tab-language'), NodeFilter.SHOW_TEXT);
      while (w.nextNode()) { const t = w.currentNode.textContent.trim(); if (t && want.has(t.toLowerCase()) && !w.currentNode.parentElement.closest('[lang=es]')) bad.push(t); } return bad; }"""
    for name in ("today", "cards", "match", "mine"):
        _view(p, name)
        if name == "cards":
            assert p.evaluate(find, sorted(spanish)) == []
            p.click("#laRoot [data-la-group=clothes]")
            p.click("#laRoot [data-la-flip=scarf]"); p.click("#laRoot [data-la-flip=scarf]")
        if name == "match":
            p.click("#laRoot .la-choice >> nth=0")
        assert p.locator("#laRoot .la-t").count() > 0 or name == "mine"
        assert p.locator("#laRoot .la-t:not([lang=es])").count() == 0 and p.locator("#laRoot .la-t:not([dir=ltr])").count() == 0, name
        assert p.evaluate(find, sorted(spanish)) == [], name
    assert p.locator("#laRoot .la-speak [lang=es]").count() == p.locator("#laRoot .la-speak").count()
    assert p.get_attribute("html", "lang") == "en"  # the page itself stays English, left to right
    s.close()


@test
def language_speaker_only_with_a_voice_of_that_language(browser, base):
    # 1. Only an English voice: no speaker anywhere, and nothing is ever spoken.
    s = _session(browser, base, voices=("en-US", "en-GB"), seed=3)
    p = _open(s)
    for name in ("today", "cards", "match"):
        _view(p, name)
        if name == "cards":
            p.click("#laRoot [data-la-group=weather]")
        assert p.locator("#laRoot .la-speak").count() > 0 and p.locator("#laRoot .la-speak:visible").count() == 0, name
    p.click("#laRoot .la-choice >> nth=0"); p.click("#laNext")
    assert p.evaluate("window.__spoken") == []
    assert p.locator("#laRoot .la-sayguide:visible").count() > 0  # the say guide is there instead
    s.close()
    # 2. No speechSynthesis at all.
    s = _session(browser, base, voices=None)
    s.ctx.add_init_script(NO_SPEECH)
    p = _open(s)
    _view(p, "cards"); p.click("#laRoot [data-la-group=weather]")
    assert p.locator("#laRoot .la-speak:visible").count() == 0
    p.click("#laRoot [data-la-flip=sun]")
    s.assert_no_console_errors()
    s.close()
    # 3. Spanish voices: es-MX is chosen before es-ES, and the word is spoken in it.
    s = _session(browser, base, voices=("en-US", "es-ES", "es-MX"), seed=3)
    p = _open(s)
    _view(p, "cards"); p.click("#laRoot [data-la-group=weather]")
    assert p.locator("#laRoot .la-speak:visible").count() == p.locator("#laRoot .la-card").count()
    p.click("#laRoot [data-la-card=sun] .la-speak")
    assert p.evaluate("window.__spoken") == [{"text": "el sol", "lang": "es-MX", "voice": "es-MX"}]
    box = p.locator("#laRoot [data-la-card=sun] .la-speak").bounding_box()
    assert box["width"] >= 44 and box["height"] >= 44, box
    _view(p, "match")  # the word is spoken when the round appears
    spoken = p.evaluate("window.__spoken")
    assert spoken[-1]["lang"] == "es-MX" and spoken[-1]["text"] == p.inner_text("#laPrompt .la-t")
    s.close()
    # 4. Only a generic Spanish voice: the "es" fallback accepts it.
    s = _session(browser, base, voices=("fr-FR", "es-AR"))
    p = _open(s)
    p.click("#laWeather ~ .la-speak")
    assert p.evaluate("window.__spoken") == [{"text": "Hace sol.", "lang": "es-AR", "voice": "es-AR"}]
    s.close()


@test
def language_my_words_persist_and_clear(browser, base):
    s = _session(browser, base, voices=("es-MX",))
    p = _open(s)
    _view(p, "mine")
    assert p.locator("#laMineEmpty").is_visible()
    _view(p, "cards"); p.click("#laRoot [data-la-group=weather]")
    p.click("#laRoot [data-la-flip=moon]")               # flipped
    p.click("#laRoot [data-la-card=rain] .la-speak")      # heard
    _view(p, "mine")
    assert [e.get_attribute("data-la-mine") for e in p.locator("#laMine .la-mineitem").all()] == ["w:moon", "w:rain"]
    assert "la luna" in p.inner_text("#laMine") and "the moon" in p.inner_text("#laMine")
    assert p.evaluate("JSON.parse(localStorage.getItem('wf-lang-words'))") == {"es": ["w:moon", "w:rain"]}
    # Still there after the page is loaded again.
    p.reload()
    p.wait_for_function("() => { const v = document.getElementById('verdict'); return v && !/Loading/.test(v.textContent); }", timeout=60000)
    p.click("#openLanguage"); p.wait_for_selector("#laRoot[data-ready='1']")
    _view(p, "mine")
    assert p.locator("#laMine .la-mineitem").count() == 2
    # A grown-up clears it in Settings: two taps, so one stray tap clears nothing.
    p.click("#t-places"); p.click("#openSettings")
    p.click("#laClearWords")
    assert p.evaluate("localStorage.getItem('wf-lang-words')") is not None and "again" in p.inner_text("#laClearWords")
    p.click("#laClearWords")
    assert p.evaluate("localStorage.getItem('wf-lang-words')") is None
    assert "empty" in p.inner_text("#laClearNote")
    p.click("#t-forecast"); p.click("#openLanguage"); _view(p, "mine")
    assert p.locator("#laMineEmpty").is_visible() and p.locator("#laMine").count() == 0
    s.assert_no_console_errors()
    s.close()


@test
def language_section_has_no_links_and_asks_nothing_outside(browser, base):
    s = _session(browser, base, voices=("es-MX",), seed=5)
    p = s.open()
    before = len(s.api.requests)
    p.click("#openLanguage"); p.wait_for_selector("#laRoot[data-ready='1']")
    for name in ("today", "cards", "match", "mine"):
        _view(p, name)
        if name == "cards":
            p.click("#laRoot [data-la-group=nature]"); p.click("#laRoot [data-la-flip=tree]")
        if name == "match":
            p.click("#laRoot .la-choice >> nth=1"); p.click("#laNext")
        assert p.locator("#tab-language a").count() == 0, name
        assert p.locator("#tab-language [href], #tab-language [target], #tab-language form, #tab-language input").count() == 0, name
    p.wait_for_timeout(300)
    assert s.api.requests[before:] == [], s.api.requests[before:]
    src = (ROOT / "js" / "language.js").read_text(encoding="utf-8")
    assert not re.search(r"https?://", src) and set(re.findall(r"fetch\(|getJSON\(([^)]*)\)", src)) <= {"", '"data/lang/index.json"', "`data/lang/${c}.json`", "url"}
    s.close()


@test
def language_chooser_switches_every_language_on_offer(browser, base):
    s = _session(browser, base, voices=("en-US",), day=20803)
    p = _open(s)
    offered = p.evaluate(STATE)["languages"]
    on_disk = [c for c in _index() if (LANG / f"{c}.json").exists()]
    assert offered == on_disk, (offered, on_disk)  # a language with no file is simply not offered
    if len(offered) < 2:
        assert p.locator("#laRoot .la-lang").count() == 0
        s.close()
        return
    assert [b.get_attribute("data-la-lang") for b in p.locator("#laRoot .la-lang").all()] == offered
    assert p.get_attribute("#laRoot [data-la-lang=es]", "aria-pressed") == "true"
    # Spanish is shown first (whatever the index order): visit every other language, then come back to Spanish,
    # so each click really changes the language (a tap on the language already shown changes nothing).
    for code in [c for c in offered if c != "es"] + ["es"]:
        d = _doc(code)
        p.click(f"#laRoot [data-la-lang={code}]")
        p.wait_for_selector(f"#laRoot[data-lang={code}]")
        btn = p.locator(f"#laRoot [data-la-lang={code}]")
        assert btn.get_attribute("aria-pressed") == "true" and d["language"]["own"] in btn.inner_text() and d["language"]["en"] in btn.inner_text()
        assert btn.bounding_box()["height"] >= 44
        for name in ("today", "cards", "match", "mine"):
            _view(p, name)
            if name == "cards":
                p.click("#laRoot [data-la-group=weather]")
                assert p.inner_text("#laRoot [data-la-flip=sun] .la-t") == next(w["t"] for w in d["words"] if w["id"] == "sun")
                if any(w.get("tr") for w in d["words"]):
                    assert p.locator("#laRoot .la-card .la-tr").count() > 0, code
                p.click("#laRoot [data-la-flip=sun]")
                p.click("#laRoot .la-backgroups")
            if name == "today":
                assert p.inner_text("#laWeather .la-t") == d["moods"]["sunny"]["t"], code
            assert p.locator(f"#laRoot .la-t:not([lang={code}])").count() == 0, (code, name)
            assert p.locator(f"#laRoot .la-t:not([dir={d['language']['dir']}])").count() == 0, (code, name)
        assert code == "en" or p.locator("#laRoot .la-speak:visible").count() == 0, code  # only an English voice on this device
        assert p.evaluate("document.documentElement.dir") in ("", "ltr")
        assert p.evaluate("localStorage.getItem('wf-lang')") == json.dumps(code)
    # My words is kept per language, and the choice is remembered.
    words = p.evaluate("JSON.parse(localStorage.getItem('wf-lang-words'))")
    assert set(words) == set(offered) and all(v == ["w:sun"] for v in words.values()), words
    last = offered[-1]
    p.click(f"#laRoot [data-la-lang={last}]")
    p.reload()
    p.wait_for_function("() => { const v = document.getElementById('verdict'); return v && !/Loading/.test(v.textContent); }", timeout=60000)
    p.click("#openLanguage"); p.wait_for_selector("#laRoot[data-ready='1']")
    assert p.get_attribute("#laRoot", "data-lang") == last
    s.assert_no_console_errors()
    s.close()


@test
def language_hebrew_actions_agree_with_the_animal(browser=None, base=None):
    """The file side of the rule: every Hebrew animal says whether it is "m" or "f", and every action has both forms."""
    if not (LANG / "he.json").exists():
        raise AssertionError("language file missing: web/data/lang/he.json")
    d = _doc("he")
    bad = [i for i, a in d["animals"].items() if a.get("g") not in ("m", "f")]
    assert not bad, f'he: animals without "g": "m" or "f": {bad}'
    assert {a["g"] for a in d["animals"].values()} == {"m", "f"}
    for w in d["words"]:
        if w["group"] == "actions":
            assert all(w.get(k) for k in ("tf", "trf", "sayf")), f"he: action {w['id']} needs tf, trf and sayf"


@test
def language_sentences_agree_and_start_with_a_capital(browser, base):
    """Hebrew: a feminine animal takes the feminine verb. Every language: a sentence that opens with the animal's
    name (stored lower case, with its article) starts with a capital letter where the script has capitals."""
    s = _session(browser, base, voices=("en-US",), day=20805)  # Thailand: the painted bat and the king cobra
    p = _open(s)
    offered = p.evaluate(STATE)["languages"]
    p.click("[data-mood=cloudy]")  # nothing on their heads: the sentence says what each animal does
    p.wait_for_selector("#laWeather[data-la-mood=cloudy]", timeout=10000)
    moves = {"bat-painted": "flies", "snake-kingcobra": "slithers"}
    for code in offered:
        d = _doc(code)
        if code != p.get_attribute("#laRoot", "data-lang"):
            p.click(f"#laRoot [data-la-lang={code}]")
            p.wait_for_selector(f"#laRoot[data-lang={code}]")
        pat = next(x for x in d["phrases"] if x["id"] == "does")
        for aid, wid in moves.items():
            a, w = d["animals"][aid], next(x for x in d["words"] if x["id"] == wid)
            fem = a.get("g") == "f"
            want = pat["t"].replace("{animal}", a["t"]).replace("{action}", w["tf"] if fem and w.get("tf") else w["t"])
            want = want[0].upper() + want[1:] if pat["t"].startswith("{animal}") else want
            got = p.inner_text(f"#laRoot [data-la-animal={aid}] [data-la-phrase=does] .la-t")
            assert got == want, (code, aid, got, want)
            if pat["t"].startswith("{animal}") and a["t"][0].upper() != a["t"][0].lower():
                assert got[0] == a["t"][0].upper() and got[0] != a["t"][0], (code, aid, got)
            if code == "he" and w.get("tf"):
                assert (w["tf"] in got) == fem and (fem or w["t"] in got), (aid, got)
                if pat.get("tr") and a.get("tr"):
                    tr = p.inner_text(f"#laRoot [data-la-animal={aid}] [data-la-phrase=does] .la-tr")
                    assert (w["trf"] if fem else w["tr"]) in tr, (aid, tr)
            if code == "en":  # the interface is English already: the English line is not printed a second time
                assert p.locator(f"#laRoot [data-la-animal={aid}] [data-la-phrase=does] .la-en").count() == 0
                continue
            en = p.inner_text(f"#laRoot [data-la-animal={aid}] [data-la-phrase=does] .la-en")
            assert en[0].isupper() and en.endswith(w["en"] + "."), (code, aid, en)
    if "he" in offered:  # both kinds of animal were on screen, so both verb forms were checked
        he = _doc("he")
        assert {he["animals"][a]["g"] for a in moves} == {"m", "f"}, "pick a test day with one masculine and one feminine Hebrew animal"
    s.assert_no_console_errors()
    s.close()


@test
def language_missing_file_is_not_offered(browser, base):
    s = _session(browser, base)
    # The second language's file fails to load, and a third answers with something that is not a language file.
    s.ctx.route("**/data/lang/pt.json", lambda r: r.fulfill(status=404, body="not found"))
    s.ctx.route("**/data/lang/fr.json", lambda r: r.fulfill(status=200, body='{"language":{"code":"xx"}}', headers={"Content-Type": "application/json"}))
    p = _open(s)
    st = p.evaluate(STATE)
    assert "pt" not in st["languages"] and "fr" not in st["languages"] and st["languages"][0] == "en" and "es" in st["languages"] and st["code"] == "es", st   # the rest keep the order of the index (speakers)
    assert p.locator("#laRoot [data-la-lang=pt], #laRoot [data-la-lang=fr]").count() == 0
    assert p.inner_text("#laWeather .la-t") == "Hace sol."
    s.close()


@test
def language_fits_a_small_phone_and_respects_reduced_motion(browser, base):
    s = _session(browser, base, voices=("es-MX",), width=320, height=640, reduced=True, seed=2)
    p = _open(s)
    for name in ("today", "cards", "match", "mine"):
        _view(p, name)
        if name == "cards":
            p.click("#laRoot [data-la-group=actions]")
        if name == "match":
            p.click("#laRoot .la-choice >> nth=0")
        over = p.evaluate("document.documentElement.scrollWidth - document.documentElement.clientWidth")
        assert over <= 0, f"{name}: the page is {over}px wider than a 320px screen"
        small = p.evaluate("[...document.querySelectorAll('#tab-language button')].filter(b => b.offsetParent !== null).map(b => { const r = b.getBoundingClientRect(); return [b.className || b.id, Math.round(r.width), Math.round(r.height)]; }).filter(x => x[1] < 44 || x[2] < 44)")
        assert small == [], f"{name}: touch targets under 44px: {small}"
        moving = p.evaluate("[...document.querySelectorAll('#tab-language *')].filter(e => { const c = getComputedStyle(e); return (c.animationName && c.animationName !== 'none') || parseFloat(c.transitionDuration) > 0; }).length")
        assert moving == 0, f"{name}: {moving} elements still animate with reduced motion"
        s.shot(f"language-320-{name}")
    s.assert_no_console_errors()
    s.close()


@test
def language_asks_for_no_file_that_is_missing(browser, base):
    """Opening Language Animals in every language on offer, with the games under it, asks for nothing that is not
    there. An optional file (a game in js/langplus, a <code>.plus.json) is asked for only when a list names it:
    a missing file is a "404" line in the browser console even when the code copes with it."""
    s = _session(browser, base, voices=("en-US",), day=20803)
    failed = []
    s.page.on("response", lambda r: r.status >= 400 and r.url.startswith(base.split("?")[0].rsplit("/", 1)[0]) and failed.append(f"{r.status} {r.url}"))
    s.page.on("requestfailed", lambda r: r.url.startswith("http://127.0.0.1") and failed.append(f"failed {r.url}"))
    p = _open(s)
    offered = p.evaluate(STATE)["languages"]
    assert offered == [c for c in _index() if (LANG / f"{c}.json").exists()], offered
    for code in offered[1:] + offered[:1] if len(offered) > 1 else offered:
        if len(offered) > 1:
            p.click(f"#laRoot [data-la-lang={code}]")
        p.wait_for_selector(f"#laRoot[data-lang={code}]")
        # The games load after the words: wait until the tiles for this language are in place.
        p.wait_for_function("(c) => window.__wfLangPlus && window.__wfLangPlus().ready && window.__wfLangPlus().code === c", arg=code, timeout=30000)
        for name in ("today", "cards", "match", "mine"):
            _view(p, name)
        p.wait_for_timeout(200)
        assert failed == [], f"{code}: Language Animals asked for files that are not there: {failed}"
    st = p.evaluate("window.__wfLangPlus()")
    assert len(st["features"]) >= 1, f"the games listed in js/langplus/registry.js did not load: {st}"
    s.assert_no_console_errors()
    s.close()


if __name__ == "__main__":
    language_spanish_file_is_complete()
    try:
        language_files_all_match_spanish()
        print("Every language file matches the Spanish one.")
    except AssertionError as e:
        print(e)
    print("The Spanish file is complete.")


# ---------------- Writing systems of the newer languages (web/js/langplus/script.js) ----------------
def _node(script):
    """Runs an ES module snippet in Node from web/js/langplus and gives back what it printed as JSON."""
    import shutil, subprocess
    from harness import Skip
    node = shutil.which("node")
    if not node:
        raise Skip("node is not installed")
    out = subprocess.run([node, "--input-type=module", "-e", script], cwd=str(ROOT / "js" / "langplus"), capture_output=True, text=True, timeout=60)
    assert out.returncode == 0, out.stderr
    return json.loads(out.stdout)


@test
def language_scripts_letters_are_grapheme_clusters(browser=None, base=None):
    """A letter tile is what a reader sees as one letter: a Devanagari, Bengali or Telugu letter with its vowel sign
    and any consonant joined by a virama, an Arabic letter with its vowel marks, one Chinese character, one kana.
    The same with Intl.Segmenter and with the fallback for older browsers."""
    r = _node("""
      import * as S from './script.js';
      const words = { hi: 'क्षमा', hi2: 'बिल्ली', bn: 'বিড়াল', te: 'పిల్లి', ar: 'قِطَّة', zh: '小猫', ja: 'ねこ', vi: 'Tiếng', es: 'niño' };
      const out = {};
      for (const [k, w] of Object.entries(words)) out[k] = { seg: S.graphemes(w), old: S.graphemes(w, { fallback: true }) };
      out.plainAr = S.plainLetter('قِ'); out.plainHi = S.plainLetter('कि');
      console.log(JSON.stringify(out));""")
    want = {"hi": ["क्ष", "मा"], "hi2": ["बि", "ल्ली"], "te": ["పి", "ల్లి"], "ar": ["قِ", "طَّ", "ة"], "zh": ["小", "猫"], "ja": ["ね", "こ"], "vi": ["T", "i", "ế", "n", "g"], "es": ["n", "i", "ñ", "o"]}
    for k, letters in want.items():
        assert r[k]["seg"] == letters and r[k]["old"] == letters, (k, r[k], letters)
    assert len(r["bn"]["seg"]) == 3 and r["bn"]["seg"] == r["bn"]["old"], r["bn"]
    assert r["plainAr"] == "ق" and r["plainHi"] == "कि", (r["plainAr"], r["plainHi"])


@test
def language_scripts_words_without_spaces(browser=None, base=None):
    """Chinese and Japanese are cut at the content's own words, never one character at a time or by spaces alone;
    punctuation stays on its word. Other languages are cut at spaces."""
    r = _node("""
      import * as S from './script.js';
      console.log(JSON.stringify({
        zh: S.words('小猫戴着帽子。', 'zh', ['小猫', '帽子']),
        zhNone: S.words('小猫戴着帽子。', 'zh', []),
        ja: S.words('ねこ が いる。', 'ja', []),
        es: S.words('El gato lleva un sombrero.', 'es', ['gato']),
        join: [S.joiner('zh'), S.joiner('ja'), S.joiner('hi')] }));""")
    assert r["zh"] == ["小猫", "戴着", "帽子。"], r["zh"]
    assert r["zhNone"] == ["小猫戴着帽子。"], r["zhNone"]
    assert r["ja"] == ["ねこ", "が", "いる。"], r["ja"]
    assert r["es"] == ["El", "gato", "lleva", "un", "sombrero."], r["es"]
    assert r["join"] == ["", "", " "], r["join"]


@test
def language_scripts_direction_voices_and_order(browser=None, base=None):
    """Right to left: Hebrew, Arabic, Egyptian Arabic, Urdu. No voice anywhere: Belize Kriol, Nigerian Pidgin,
    Egyptian Arabic, Hausa. The table of names is in order of speakers, like index.json, and every listed file exists."""
    r = _node("""
      import * as S from './script.js';
      console.log(JSON.stringify({ order: Object.keys(S.NAMES), rtl: Object.keys(S.NAMES).filter(S.isRTL),
        voiceless: Object.keys(S.NAMES).filter(S.isVoiceless), empty: Object.keys(S.VOICES).filter((c) => !S.VOICES[c].length),
        own: Object.fromEntries(Object.entries(S.NAMES).map(([c, n]) => [c, n.own])) }));""")
    assert r["order"] == SPEAKER_ORDER, r["order"]
    assert set(r["rtl"]) == RTL_CODES, r["rtl"]
    assert set(r["voiceless"]) == VOICELESS_CODES == set(r["empty"]), (r["voiceless"], r["empty"])
    assert r["own"]["zh"] == "中文" and r["own"]["ar"] == "العربية" and r["own"]["pcm"] == "Naijá" and r["own"]["tr"] == "Türkçe", r["own"]
    codes = _index()
    assert [c for c in SPEAKER_ORDER if c in codes] == codes, f"index.json must list languages in order of speakers: {codes}"
    missing = [c for c in codes if not (LANG / f"{c}.json").exists()]
    assert not missing, f"index.json lists languages whose file does not exist yet: {missing}"
    # The iPhone app has the same lists (Core/LanguagePack.swift, LangScript).
    swift = (ROOT.parent / "WeatherFrog" / "Core" / "LanguagePack.swift").read_text(encoding="utf-8")
    for line in ('static let voiceless: Set<String> = ["bzj", "pcm", "arz", "ha"]', 'static let rightToLeft: Set<String> = ["he", "ar", "arz", "ur", "fa", "yi"]',
                 'static let withoutSpaces: Set<String> = ["zh", "ja"]'):
        assert line in swift, f"LanguagePack.swift LangScript must keep: {line}"
    m = re.search(r"static let speakerOrder = \[(.*?)\]", swift, re.S)
    assert m and re.findall(r'"([a-z]+)"', m.group(1)) == SPEAKER_ORDER, "LangScript.speakerOrder must be the same order as SPEAKER_ORDER"


@test
def language_scripts_beats_only_where_letters_tell(browser=None, base=None):
    """The rhythm check counts beats from the spelling only where the letters tell: one per Chinese character, one
    per kana, one per Vietnamese word; for Arabic, Urdu, Devanagari, Bengali, Telugu and kanji it gives no number
    (the "say it like this" guide is used instead), never a made-up one."""
    r = _node("""
      import { expected } from '../pronounce.js';
      const t = [['小猫', 'zh'], ['ねこ', 'ja'], ['猫', 'ja'], ['con mèo', 'vi'], ['Katze', 'de'], ['kedi', 'tr'], ['बिल्ली', 'hi'], ['قطة', 'ar'], ['పిల్లి', 'te']];
      console.log(JSON.stringify(t.map(([w, c]) => [expected(w, c).syllables, expected(w, c).source]).concat([[expected('बिल्ली', 'hi', { say: 'BIL-lee' }).syllables, 'guide']])));""")
    assert [x[0] for x in r] == [2, 2, None, 2, 2, 2, None, None, None, 2], r
    assert r[2][1] == "none" and r[6][1] == "none", r
