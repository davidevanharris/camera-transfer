"""Pretend Weather: five picture buttons and a day/night switch change the picture (sky, weather, what the animals
wear). The forecast numbers never change, a "Pretend" banner stays up, and one tap, leaving the Forecast screen or
reopening the app brings the real weather back."""
from harness import test, Session
from test_app import visible_text

KINDS = [("sun", "Sun", "sunny"), ("rain", "Rain", "rainy"), ("snow", "Snow", "snowy"), ("wind", "Wind", "windy"), ("storm", "Storm", "stormy")]
TAIL = "The numbers still show the real weather."
# Everything on the Forecast screen that comes from the forecast. Pretending must leave every bit of it alone.
NUMBERS = """() => ['temp', 'verdict', 'meta', 'hdrSummary', 'alerts', 'wear', 'next2', 'strip', 'days', 'uv', 'tiles', 'credit']
  .map((id) => id + '=' + document.getElementById(id).innerHTML).join('\\n')"""
MOOD = "window.__wfScene().mood"
PRETEND = "window.__wfPretend()"


def pick(p, kind, mood):
    p.click(f"#pretendPanel [data-pretend={kind}]")
    p.wait_for_function(f"window.__wfScene().mood === '{mood}'")


@test
def pretend_weather_changes_the_picture_and_never_the_numbers(browser, base):
    """Each picture button changes the scene's weather; the temperature, the words and every card stay as they were."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    real, numbers = p.evaluate(MOOD), p.evaluate(NUMBERS)
    animals = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.dataset.id)")
    assert p.evaluate(PRETEND) is None
    assert p.locator("#pretendOpen").is_visible() and visible_text(p, "#pretendOpen").endswith("Pretend")
    assert not p.locator("#pretendPanel").is_visible() and not p.locator("#pretendBar").is_visible()
    # Opening the picture buttons changes nothing by itself.
    p.click("#pretendOpen")
    assert p.get_attribute("#pretendOpen", "aria-expanded") == "true" and p.locator("#pretendPanel").is_visible()
    assert "The real forecast stays the same." in visible_text(p, "#pretendHelp")
    assert p.evaluate(MOOD) == real and p.evaluate(PRETEND) is None and not p.locator("#pretendBar").is_visible()
    names = p.eval_on_selector_all("#pretendPanel [data-pretend]", "els => els.map(e => e.textContent.replace(/[^A-Za-z]/g, ''))")
    assert names == [k[1] for k in KINDS], names
    sizes = p.eval_on_selector_all("#pretendPanel button", "els => els.map(e => { const r = e.getBoundingClientRect(); return [r.width, r.height]; })")
    assert len(sizes) == 7 and all(w >= 44 and h >= 44 for w, h in sizes), sizes   # five pictures, Day and Night
    for kind, _, mood in KINDS:
        pick(p, kind, mood)
        assert p.evaluate(PRETEND) == {"kind": kind, "night": False, "mood": mood}
        assert p.locator("#pretendBar").is_visible()
        assert visible_text(p, "#pretendText") == f"Pretend {kind}. {TAIL}", visible_text(p, "#pretendText")
        pressed = p.eval_on_selector_all("#pretendPanel [data-pretend][aria-pressed=true]", "els => els.map(e => e.dataset.pretend)")
        assert pressed == [kind], pressed
        assert p.evaluate(NUMBERS) == numbers, f"pretend {kind} changed the forecast on screen"
        # The day's animals stay; only the weather around them changes.
        assert p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.dataset.id)") == animals
    s.shot("idea-pretend-weather-storm")
    # One tap brings the real weather back, and the banner goes.
    p.click("#pretendBack")
    p.wait_for_function(f"window.__wfScene().mood === '{real}'")
    assert p.evaluate(PRETEND) is None
    assert not p.locator("#pretendBar").is_visible() and not p.locator("#pretendPanel").is_visible()
    assert p.get_attribute("#pretendOpen", "aria-expanded") == "false"
    assert p.evaluate("document.activeElement.id") == "pretendOpen"
    assert p.evaluate(NUMBERS) == numbers
    assert not p.evaluate("document.getElementById('scene').classList.contains('pretendnight')")
    s.assert_no_console_errors()
    s.close()


@test
def pretend_weather_day_and_night_switch(browser, base):
    """Night dims the picture; pretend sun at night is a clear night with a moon. The switch alone starts with sun."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    numbers = p.evaluate(NUMBERS)
    p.click("#pretendOpen")
    assert p.get_attribute("#pretendPanel [data-pretend-night='0']", "aria-pressed") == "true"
    # Night on its own: pretend sun at night, so the tap always shows something.
    p.click("#pretendPanel [data-pretend-night='1']")
    p.wait_for_function("window.__wfScene().mood === 'clearNight'")
    assert p.evaluate(PRETEND) == {"kind": "sun", "night": True, "mood": "clearNight"}
    assert visible_text(p, "#pretendText") == f"Pretend sun at night. {TAIL}"
    assert p.locator("#skyObjects .moon").count() == 1 and p.locator("#skyObjects .sun").count() == 0
    assert p.evaluate("document.getElementById('landPic').classList.contains('night')")
    assert not p.evaluate("document.getElementById('scene').classList.contains('pretendnight')")   # a clear night has its own dark sky
    # Rain keeps the night: the sky and the landscape are dimmed.
    pick(p, "rain", "rainy")
    assert p.evaluate(PRETEND) == {"kind": "rain", "night": True, "mood": "rainy"}
    assert visible_text(p, "#pretendText") == f"Pretend rain at night. {TAIL}"
    assert p.evaluate("document.getElementById('scene').classList.contains('pretendnight')")
    assert p.evaluate("document.getElementById('landPic').classList.contains('night')")
    assert p.get_attribute("#pretendPanel [data-pretend-night='1']", "aria-pressed") == "true"
    # Back to day: the same rain in daylight.
    p.click("#pretendPanel [data-pretend-night='0']")
    p.wait_for_function("!document.getElementById('landPic').classList.contains('night')")
    assert p.evaluate(PRETEND) == {"kind": "rain", "night": False, "mood": "rainy"}
    assert visible_text(p, "#pretendText") == f"Pretend rain. {TAIL}"
    assert not p.evaluate("document.getElementById('scene').classList.contains('pretendnight')")
    assert p.locator("#skyObjects .moon").count() == 0
    assert p.evaluate(NUMBERS) == numbers
    s.assert_no_console_errors()
    s.close()


@test
def pretend_weather_ends_when_you_leave_or_reopen(browser, base):
    """Another tab, another place or opening the app again all bring the real weather back. Nothing is saved."""
    s = Session(browser, base, places=["pdx", "lisbon"])
    p = s.open()
    real = p.evaluate(MOOD)
    p.click("#pretendOpen")
    pick(p, "snow", "snowy")
    # Leaving the Forecast screen ends it.
    p.click("#t-plan")
    assert p.evaluate(PRETEND) is None
    p.click("#t-forecast")
    p.wait_for_function(f"window.__wfScene().mood === '{real}'")
    assert not p.locator("#pretendBar").is_visible() and not p.locator("#pretendPanel").is_visible()
    # Another place ends it too: its picture shows its own weather.
    p.click("#pretendOpen")
    pick(p, "storm", "stormy")
    p.click("#nextPlace")
    p.wait_for_function("document.getElementById('placeName').textContent.includes('Lisbon')")
    assert p.evaluate(PRETEND) is None and not p.locator("#pretendBar").is_visible()
    # Nothing about pretending is kept on the device, so a fresh start shows the real weather.
    p.click("#prevPlace")
    p.wait_for_function("document.getElementById('placeName').textContent.includes('Portland')")
    if not p.locator("#pretendPanel").is_visible():
        p.click("#pretendOpen")
    pick(p, "wind", "windy")
    assert not p.evaluate("Object.keys(localStorage).some((k) => /pretend/i.test(k) || /pretend/i.test(localStorage.getItem(k)))")
    p.reload()
    p.wait_for_function("() => { const v = document.getElementById('verdict'); return v && !/Loading/.test(v.textContent) && window.__wfScene(); }", timeout=30000)
    assert p.evaluate(PRETEND) is None and not p.locator("#pretendBar").is_visible() and not p.locator("#pretendPanel").is_visible()
    s.assert_no_console_errors()
    s.close()


@test
def pretend_weather_waits_for_a_forecast_and_works_when_still(browser, base):
    """With no place there is nothing to pretend over. A still scene and Reduce Motion still change the picture."""
    s = Session(browser, base, geo="denied")
    p = s.open(wait_forecast=False)
    p.wait_for_selector("#welcome:not([hidden])")
    assert not p.locator("#pretendOpen").is_visible()
    s.close()
    for kw in ({"reduced": True}, {"extra_storage": {"wf-calm": True}}):
        s = Session(browser, base, places=["pdx"], **kw)
        p = s.open()
        numbers = p.evaluate(NUMBERS)
        p.click("#pretendOpen")
        pick(p, "snow", "snowy")
        assert visible_text(p, "#pretendText") == f"Pretend snow. {TAIL}"
        assert p.evaluate(NUMBERS) == numbers
        p.click("#pretendBack")
        assert p.evaluate(PRETEND) is None
        s.assert_no_console_errors()
        s.close()


@test
def pretend_weather_wording_is_the_same_on_the_iphone(browser, base):
    """The iPhone screen (WeatherFrog/UI/PretendWeatherView.swift) uses the same words and the same scene moods."""
    from harness import ROOT
    swift = (ROOT.parent / "WeatherFrog" / "UI" / "PretendWeatherView.swift").read_text(encoding="utf-8")
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    got = p.evaluate("""async () => { const m = await import('./js/pretend-weather.js');
      return { help: m.PRETEND_HELP, back: m.PRETEND_BACK, names: m.PRETEND_KINDS.map((k) => k[1]),
        words: m.PRETEND_KINDS.flatMap((k) => [m.pretendWords(k[0], false), m.pretendWords(k[0], true)]),
        moods: m.PRETEND_KINDS.flatMap((k) => [m.pretendMood(k[0], false), m.pretendMood(k[0], true)]) }; }""")
    assert got["moods"] == ["sunny", "clearNight", "rainy", "rainy", "snowy", "snowy", "windy", "windy", "stormy", "stormy"], got["moods"]
    assert got["words"][0] == f"Pretend sun. {TAIL}" and got["words"][9] == f"Pretend storm at night. {TAIL}"
    for text in [got["help"], got["back"], TAIL, '"Pretend"', '"Day"', '"Night"'] + [f'"{n}"' for n in got["names"]]:
        assert text in swift, f"the iPhone screen does not say: {text}"
    s.close()
