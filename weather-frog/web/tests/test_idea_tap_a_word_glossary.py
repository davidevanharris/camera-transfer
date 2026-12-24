"""Tap-a-word glossary: weather words with a dotted underline on the detail tiles and the animal cards. A tap opens
the sheet with a two-sentence meaning in our own words and today's number as the example. The words are buttons,
never links, and nothing leaves the app. Inside an animal's page the meaning opens under the word instead, so the
page stays where it is. The words come from js/glossary.js (the iPhone app has the same in Core/Glossary.swift)."""
import json
import re
from harness import test, Session, ROOT
from test_app import FAILED_LOAD

LIB = "import('./js/glossary.js')"
IDS = ["humidity", "dew", "uv", "air", "pressure", "radar", "forecast", "endangered", "weather", "climate"]
TITLES = ["Humidity", "Dew point", "UV index", "Air quality", "Pressure", "Radar", "Forecast", "Endangered", "Weather", "Climate"]
FACTS = {"humidity": 81.6, "dew": 44.4, "uv": 1.6, "aqi": 41.7, "pressure": "30.01 inHg", "pop": 35, "hi": 52.4, "lo": 40.6, "temp": 47.5, "endangered": 12}
EXAMPLES = {
    "humidity": "Today the humidity is 82%.",
    "dew": "Today the dew point is 44°.",
    "uv": "Right now the UV index is 2.",
    "air": "Today the air quality number is 42.",
    "pressure": "Right now the pressure is 30.01 inHg.",
    "radar": "Today the chance of rain is 35%.",
    "forecast": "Today's forecast: a high of 52° and a low of 41°.",
    "endangered": "12 of the animals in this app are endangered.",
    "weather": "Right now it is 48° outside.",
    "climate": "Today's high of 52° is weather. Many years of days like today make the climate.",
}
# One tile, found by its title: the big value and the small note under it.
TILE = """(title) => { const t = [...document.querySelectorAll('#tiles .tile')].find((x) => x.querySelector('h2').textContent.trim() === title);
  return t ? { value: t.querySelector('b').textContent.trim(), note: (t.querySelector('small') || {}).textContent || '', word: !!t.querySelector('h2 .gloss') } : null; }"""


def open_word(p, sel):
    """Taps a dotted word and gives back what the sheet says."""
    p.click(sel)
    p.wait_for_selector("#sheet[open]")
    return {"title": p.inner_text("#sheetTitle"), "mean": p.inner_text("#sheetBody .glossmean"),
            "example": p.inner_text("#sheetBody .glossex") if p.locator("#sheetBody .glossex").count() else None}


def example(value, sentence):
    """What the sheet should say for a tile: nothing when the tile shows a dash (the feed has no number)."""
    return None if value == "–" else "For example: " + sentence.format(value)


def hosts(urls):
    from urllib.parse import urlparse
    return {urlparse(u).netloc for u in urls}


def close_sheet(p):
    p.click("#sheetClose")
    p.wait_for_function("!document.getElementById('sheet').open")


@test
def idea_glossary_words(browser, base):
    """The dictionary on its own: ten words, two short sentences each, and one example made from today's numbers."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    got = p.evaluate(LIB + ".then(m => ({ ids: m.GLOSSARY_IDS, all: m.GLOSSARY_IDS.map((id) => m.glossEntry(id, %s)), none: m.GLOSSARY_IDS.map((id) => m.glossEntry(id, {})), missing: m.glossEntry('nope', {}) }))" % json.dumps(FACTS))
    assert got["ids"] == IDS and [e["title"] for e in got["all"]] == TITLES, got["ids"]
    assert got["missing"] is None
    for e in got["all"]:
        assert e["example"] == EXAMPLES[e["id"]], e
        assert len(e["meaning"]) == 2, e
        for line in e["meaning"]:
            # Short, one sentence each, and no health, safety or "you must" wording.
            assert 20 <= len(line) <= 100 and line.endswith(".") and line.count(".") == 1 and "  " not in line, line
            assert not any(w in line.lower() for w in ("dangerous", "unsafe", "must", "should", "sunscreen", "warning", "unhealthy", "burn", "http", "www")), line
    # With no numbers there is no example, and the meaning is still there.
    assert all(e["example"] is None and len(e["meaning"]) == 2 for e in got["none"]), got["none"]
    more = p.evaluate(LIB + """.then(m => ({
      one: m.glossExample('endangered', { endangered: 1 }), zero: m.glossExample('endangered', { endangered: 0 }),
      half: m.glossExample('forecast', { hi: 60 }), climate: m.glossExample('climate', { hi: 60 }),
      broken: [m.glossExample('humidity', { humidity: NaN }), m.glossExample('weather', { temp: Infinity }), m.glossExample('pressure', { pressure: '' })],
      count: m.endangeredCount(), made: m.endangeredCount([{ status: 'EN' }, { status: 'CR' }, { status: 'VU' }, {}, null]),
      empty: m.glossFacts(null), tiles: m.TILE_TERMS, words: m.WORDS_TILE,
      title: [m.glossTitle('Wind'), m.glossTitle('A <b>'), m.glossTitle('Humidity')],
      inText: m.glossIn('Feels <dry>. Dew point 3°. Dew point again.', 'Dew point', 'dew'), plain: m.glossIn('No words here & there.', 'Dew point', 'dew'),
      unknown: m.glossWord('x<y', 'nope'), sheet: m.glossSheet('nope', null) }))""")
    assert more["one"] == "1 of the animals in this app is endangered." and more["zero"] is None, more
    assert more["half"] is None and more["climate"] == "Today's high of 60° is weather. Many years of days like today make the climate.", more
    assert more["broken"] == [None, None, None], more
    assert more["made"] == 2 and more["count"] >= 0 and more["empty"]["endangered"] == more["count"], more
    assert all(more["empty"][k] is None for k in ("humidity", "dew", "uv", "aqi", "pressure", "pop", "hi", "lo", "temp")), more["empty"]
    assert more["tiles"] == {"UV index": "uv", "Air quality": "air", "Humidity": "humidity", "Pressure": "pressure"}, more["tiles"]
    assert more["words"] == ["weather", "climate", "forecast", "radar"]
    # A word is a button, never a link, and anything else in the text is still escaped.
    assert more["title"][0] == "Wind" and more["title"][1] == "A &lt;b&gt;", more["title"]
    assert more["title"][2] == '<button type="button" class="gloss" data-gloss="humidity" aria-haspopup="dialog">Humidity</button>', more["title"]
    assert more["inText"] == 'Feels &lt;dry&gt;. <button type="button" class="gloss" data-gloss="dew" aria-haspopup="dialog">Dew point</button> 3°. Dew point again.', more["inText"]
    assert more["plain"] == "No words here &amp; there." and more["unknown"] == "x&lt;y" and more["sheet"] is None, more
    s.assert_no_console_errors()
    s.close()


@test
def idea_glossary_tiles_open_the_sheet(browser, base):
    """The four tile titles and 'Dew point' are dotted words. Each opens the sheet with its meaning and the tile's own number."""
    for units in ("imperial", "metric"):
        s = Session(browser, base, places=["pdx"], units=units)
        p = s.open()
        words = p.eval_on_selector_all("#tiles .tile:not(.glosswords) .gloss", "els => els.map((e) => [e.dataset.gloss, e.textContent])")
        assert sorted(words) == sorted([["uv", "UV index"], ["air", "Air quality"], ["humidity", "Humidity"], ["dew", "Dew point"], ["pressure", "Pressure"]]), words
        # The other tiles keep plain titles.
        for title in ("Wind", "Visibility", "Moon", "Rain today"):
            t = p.evaluate(TILE, title)
            assert t and not t["word"], (title, t)
        p.wait_for_load_state("networkidle")  # let the other cards finish asking for their own data first
        before = hosts(s.api.requests)
        # UV index
        uv = p.evaluate(TILE, "UV index")
        got = open_word(p, '#tiles [data-gloss="uv"]')
        assert got["title"] == "UV index" and got["mean"] == "The UV index tells you how strong the sunshine is. A bigger number means stronger sun.", got
        assert got["example"] == example(uv["value"], "Right now the UV index is {}."), (got, uv)
        # Closing puts the keyboard back on the word that was tapped.
        close_sheet(p)
        assert p.evaluate("document.activeElement && document.activeElement.dataset.gloss") == "uv"
        # Humidity and the dew point in its note
        hum = p.evaluate(TILE, "Humidity")
        got = open_word(p, '#tiles h2 [data-gloss="humidity"]')
        assert got["title"] == "Humidity" and got["mean"] == "Humidity is how much water is hiding in the air. When the number is high, the air can feel damp and sticky.", got
        assert got["example"] == example(hum["value"], "Today the humidity is {}."), (got, hum)
        close_sheet(p)
        dew = re.search(r"Dew point (\S+°)\.", hum["note"])
        assert dew, hum
        got = open_word(p, '#tiles small [data-gloss="dew"]')
        assert got["title"] == "Dew point" and got["mean"].startswith("The dew point is how cool the air has to get") and got["mean"].endswith("Those drops can become dew on the grass, or fog."), got
        assert got["example"] == f"For example: Today the dew point is {dew.group(1)}.", (got, hum)
        close_sheet(p)
        # Air quality and pressure
        air = p.evaluate(TILE, "Air quality")
        got = open_word(p, '#tiles [data-gloss="air"]')
        assert got["title"] == "Air quality" and got["mean"] == "Air quality tells you how clean the air is. A smaller number means cleaner air.", got
        assert got["example"] == example(air["value"], "Today the air quality number is {}."), (got, air)
        close_sheet(p)
        pr = p.evaluate(TILE, "Pressure")
        assert pr["value"] == "–" or pr["value"].endswith("hPa" if units == "metric" else "inHg"), pr
        got = open_word(p, '#tiles [data-gloss="pressure"]')
        assert got["title"] == "Pressure" and got["mean"] == "Pressure is how hard the air above us presses down. When the number falls, clouds and rain often come along.", got
        assert got["example"] == example(pr["value"], "Right now the pressure is {}."), (got, pr)
        # The sheet is the plain one (not an animal page), has no link in it, and Escape closes it.
        assert "learnsheet" not in (p.get_attribute("#sheet", "class") or "") and p.locator("#sheetBody a").count() == 0
        p.keyboard.press("Escape")
        p.wait_for_function("!document.getElementById('sheet').open")
        # Reading the meanings asked no new place on the internet for anything.
        assert hosts(s.api.requests) <= before, hosts(s.api.requests) - before
        s.assert_no_console_errors()
        s.close()


@test
def idea_glossary_weather_words_tile(browser, base):
    """The last tile has four everyday words: Weather, Climate, Forecast, Radar. Each example uses today's forecast."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    tile = p.locator("#tiles .tile.glosswords")
    assert tile.count() == 1 and p.inner_text("#h-glosswords") == "Weather words"
    assert p.eval_on_selector_all("#tiles .glosswords .gloss", "els => els.map((e) => e.textContent)") == ["Weather", "Climate", "Forecast", "Radar"]
    assert "Tap a word to see what it means." in tile.inner_text()
    want = p.evaluate("Promise.all([" + LIB + ", import('./js/state.js')]).then(([g, st]) => { const f = g.glossFacts(st.currentWeather()); return { f, ex: Object.fromEntries(g.WORDS_TILE.map((id) => [id, g.glossExample(id, f)])) }; })")
    assert all(want["f"][k] is not None for k in ("hi", "lo", "temp", "pop")), want
    hi, lo = p.inner_text("#days .day >> nth=0 >> .hi"), p.inner_text("#days .day >> nth=0 >> .lo")
    assert want["ex"]["forecast"] == f"Today's forecast: a high of {hi} and a low of {lo}.", (want, hi, lo)
    assert re.fullmatch(r"Right now it is -?\d+° outside\.", want["ex"]["weather"]), want
    assert want["ex"]["climate"] == f"Today's high of {hi} is weather. Many years of days like today make the climate.", want
    assert re.fullmatch(r"Today the chance of rain is \d+%\.", want["ex"]["radar"]), want
    means = {"weather": "Weather is what the sky and the air are doing right now. It can change from hour to hour.",
             "climate": "Climate is the kind of weather a place usually has over many years. One day is weather, and many years together are climate.",
             "forecast": "A forecast is a careful guess about the weather that is coming. People make it by measuring the air and using big computers.",
             "radar": "Radar is a tool that looks for rain and snow in the sky. It shows them as colored shapes on a map."}
    for word, title in (("weather", "Weather"), ("climate", "Climate"), ("forecast", "Forecast"), ("radar", "Radar")):
        got = open_word(p, f'#tiles .glosswords [data-gloss="{word}"]')
        assert got == {"title": title, "mean": means[word], "example": "For example: " + want["ex"][word]}, got
        close_sheet(p)
        assert p.evaluate("document.activeElement && document.activeElement.dataset.gloss") == word
    # A keyboard can open a word too.
    p.focus('#tiles .glosswords [data-gloss="radar"]')
    p.keyboard.press("Enter")
    p.wait_for_selector("#sheet[open]")
    assert p.inner_text("#sheetTitle") == "Radar"
    close_sheet(p)
    # The sample weather has the tile and its examples as well.
    s.assert_no_console_errors()
    s.close()
    s = Session(browser, base, demo=True)
    p = s.open()
    hum = p.evaluate(TILE, "Humidity")
    got = open_word(p, '#tiles h2 [data-gloss="humidity"]')
    assert got["example"] == example(hum["value"], "Today the humidity is {}."), (got, hum)
    close_sheet(p)
    assert p.locator("#tiles .glosswords .gloss").count() == 4
    s.assert_no_console_errors()
    s.close()


@test
def idea_glossary_words_do_not_look_like_links(browser, base):
    """Dotted, the colour of the words around them, big enough to tap, real buttons, and never a way out of the app."""
    for scheme, width in (("light", 390), ("dark", 320)):
        s = Session(browser, base, places=["pdx"], scheme=scheme, width=width, height=844 if width > 320 else 640)
        p = s.open()
        looks = p.eval_on_selector_all("#tiles .gloss", """els => els.map((e) => { const cs = getComputedStyle(e), ps = getComputedStyle(e.parentElement), r = e.getBoundingClientRect();
          return { id: e.dataset.gloss, tag: e.tagName, type: e.type, href: e.hasAttribute('href'), inLink: !!e.closest('a'), line: cs.textDecorationLine, style: cs.textDecorationStyle,
            sameColor: cs.color === ps.color, h: r.height, w: r.width, left: r.left, right: r.right, popup: e.getAttribute('aria-haspopup') }; })""")
        assert len(looks) == 9, looks
        for g in looks:
            assert g["tag"] == "BUTTON" and g["type"] == "button" and not g["href"] and not g["inLink"] and g["popup"] == "dialog", g
            assert "underline" in g["line"] and g["style"] == "dotted" and g["sameColor"], g
            assert g["h"] >= 44 and g["left"] >= 0 and g["right"] <= width + 0.5, g
        # The links in the credit line look different: a solid underline.
        link = p.evaluate("(() => { const cs = getComputedStyle(document.querySelector('#credit a')); return [cs.textDecorationLine, cs.textDecorationStyle]; })()")
        assert "underline" in link[0] and link[1] == "solid", link
        # No word is a link, on any card of the Forecast screen.
        assert p.locator("a.gloss, a .gloss, .gloss a, .gloss[href], .gloss[target]").count() == 0
        # The tiles stay inside the screen, and the tile titles did not grow taller because of the bigger tap area.
        heights = p.eval_on_selector_all("#tiles .tile:not(.glosswords) h2", "els => Object.fromEntries(els.map((e) => [e.textContent.trim(), Math.round(e.getBoundingClientRect().height)]))")
        for title in ("UV index", "Humidity", "Pressure"):  # one-line titles, next to the plain one-line "Wind"
            assert abs(heights[title] - heights["Wind"]) <= 8, heights
        box = p.locator("#tiles .glosswords").bounding_box()
        assert box["x"] >= 0 and box["x"] + box["width"] <= width + 0.5, box
        if width == 320:
            p.locator("#tiles .glosswords").scroll_into_view_if_needed()
            s.shot("idea-tap-a-word-glossary")
        # Tapping a word changes no page address and opens no window.
        url, pages = p.url, len(s.ctx.pages)
        open_word(p, '#tiles [data-gloss="pressure"]')
        assert p.url == url and len(s.ctx.pages) == pages
        close_sheet(p)
        s.assert_no_console_errors()
        s.close()


@test
def idea_glossary_no_number_no_example(browser, base):
    """When the air quality number could not load, the word still explains itself, with no made-up example."""
    s = Session(browser, base, places=["pdx"])
    s.api.fail.add("air")
    p = s.open()
    air = p.evaluate(TILE, "Air quality")
    assert air["value"] == "–" and air["word"], air
    got = open_word(p, '#tiles [data-gloss="air"]')
    assert got == {"title": "Air quality", "mean": "Air quality tells you how clean the air is. A smaller number means cleaner air.", "example": None}, got
    close_sheet(p)
    # The other words still have their numbers.
    hum = p.evaluate(TILE, "Humidity")
    got = open_word(p, '#tiles h2 [data-gloss="humidity"]')
    assert got["example"] == example(hum["value"], "Today the humidity is {}."), got
    close_sheet(p)
    s.assert_no_console_errors(allow=FAILED_LOAD)
    s.close()


@test
def idea_glossary_on_animal_cards(browser, base):
    """'Endangered' on a status badge and 'Climate' on an animal's page are dotted words. On the page, the meaning
    opens under the word and the page stays open."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    badge = p.evaluate("""import('./js/learn.js').then(m => ({ en: m.statusBadge({ status: 'EN' }), cr: m.statusBadge({ status: 'CR' }), vu: m.statusBadge({ status: 'VU' }),
      nt: m.statusBadge({ status: 'NT' }), ew: m.statusBadge({ status: 'EW' }), label: m.statusBadge({ status: 'EN', statusLabel: 'Endangered in Canada' }), none: m.statusBadge({ status: 'LC' }) }))""")
    assert '<button type="button" class="gloss" data-gloss="endangered" aria-haspopup="dialog">Endangered</button>' in badge["en"], badge["en"]
    assert '<button type="button" class="gloss" data-gloss="endangered" aria-haspopup="dialog">Critically Endangered</button>' in badge["cr"], badge["cr"]
    for k in ("vu", "nt", "ew", "label"):
        assert "gloss" not in badge[k] and "<button" not in badge[k], (k, badge[k])
    assert "Endangered in Canada" in badge["label"] and badge["none"] == ""
    # A badge on the Forecast screen opens the sheet. Put one there, the way "Meet today's animals" draws it.
    count = p.evaluate(LIB + ".then(m => m.endangeredCount())")
    p.evaluate("import('./js/learn.js').then(m => { const d = document.createElement('div'); d.id = 'glossTestBadge'; d.innerHTML = m.statusBadge({ status: 'EN' }); document.getElementById('meetCard').appendChild(d); })")
    got = open_word(p, "#glossTestBadge .gloss")
    assert got["title"] == "Endangered" and got["mean"] == "Endangered means very few of that kind of animal are left in the wild. Many people are working to help them.", got
    want = None if count < 1 else "For example: 1 of the animals in this app is endangered." if count == 1 else f"For example: {count} of the animals in this app are endangered."
    assert got["example"] == want, (got, count)
    close_sheet(p)
    # An animal's page: "Climate" in "Climate change:" opens its meaning just below, and the page is still the animal's.
    p.click("#meetList [data-learn] >> nth=0")
    p.wait_for_selector("#sheet[open]")
    title = p.inner_text("#sheetTitle")
    word = p.locator("#sheetBody .climate .gloss")
    assert word.count() == 1 and word.inner_text() == "Climate" and p.inner_text("#sheetBody .climate").strip().startswith("🌍 Climate change:")
    word.click()
    note = p.locator("#sheetBody .climate + .glossnote")
    assert note.count() == 1 and note.get_attribute("role") == "note"
    text = note.inner_text()
    assert "Climate. Climate is the kind of weather a place usually has over many years. One day is weather, and many years together are climate." in text, text
    assert "For example: Today's high of " in text, text
    assert p.evaluate("document.getElementById('sheet').open") and p.inner_text("#sheetTitle") == title
    assert "learnsheet" in p.get_attribute("#sheet", "class") and word.get_attribute("aria-expanded") == "true"
    assert note.locator("a").count() == 0
    # A second tap puts the meaning away again.
    word.click()
    assert p.locator("#sheetBody .glossnote").count() == 0 and word.get_attribute("aria-expanded") == "false"
    assert p.evaluate("document.getElementById('sheet').open") and p.inner_text("#sheetTitle") == title
    close_sheet(p)
    s.assert_no_console_errors()
    s.close()


@test
def idea_glossary_wording_is_the_same_on_the_iphone(browser, base):
    """The iPhone dictionary (WeatherFrog/Core/Glossary.swift) has the same words, sentences and example patterns."""
    swift = (ROOT.parent / "WeatherFrog" / "Core" / "Glossary.swift").read_text(encoding="utf-8")
    assert "js/glossary.js" in (ROOT / "sw.js").read_text(encoding="utf-8")
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    got = p.evaluate(LIB + ".then(m => ({ g: m.GLOSSARY, title: m.WORDS_TITLE, hint: m.WORDS_HINT, label: m.EXAMPLE_LABEL, words: m.WORDS_TILE, tiles: Object.keys(m.TILE_TERMS) }))")
    assert list(got["g"].keys()) == IDS
    order = re.search(r"case ([a-z, ]+)\n", swift).group(1).split(", ")
    assert order == IDS, order
    for gid, (title, one, two) in got["g"].items():
        for text in (title, one, two):
            assert f'"{text}"' in swift, f"the iPhone dictionary does not say: {text}"
    for text in (got["title"], got["hint"], got["label"]) + tuple(got["tiles"]):
        assert f'"{text}"' in swift, f"the iPhone dictionary does not say: {text}"
    assert "[.weather, .climate, .forecast, .radar]" in swift and got["words"] == ["weather", "climate", "forecast", "radar"]
    # The example sentences: the fixed words around each number are in the Swift file too.
    for piece in ("Today the humidity is ", "Today the dew point is ", "Right now the UV index is ", "Today the air quality number is ", "Right now the pressure is ",
                  "Today the chance of rain is ", "Today's forecast: a high of ", " and a low of ", "Right now it is ", " outside.",
                  "Today's high of ", " is weather. Many years of days like today make the climate.", "1 of the animals in this app is endangered.", " of the animals in this app are endangered."):
        assert piece in swift, f"the iPhone dictionary does not say: {piece}"
    # The iPhone tiles use the dictionary: the dotted title and the sheet are wired in HomeView.
    home = (ROOT.parent / "WeatherFrog" / "UI" / "HomeView.swift").read_text(encoding="utf-8")
    assert "Glossary.terms(forTile: title)" in home and "GlossaryWordsTile()" in home
    s.close()
