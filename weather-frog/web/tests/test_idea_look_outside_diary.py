"""Look Outside diary: a card asks "Look out of the window. What do you see?" with five big picture buttons.
The answer stays on the device next to what the forecast said, the last 7 days show in a strip, a difference says
"Forecasts are careful guesses" (never "wrong"), nothing is typed, and a grown-up can clear it in Settings."""
import json
from harness import test, Session

TODAY = "2026-12-15"  # the tests' fixed clock (harness.NOW_MS) in the tests' time zone
KINDS = ["sunny", "cloudy", "rainy", "snowy", "windy"]
WORD = {"sunny": "sun", "cloudy": "clouds", "rainy": "rain", "snowy": "snow", "windy": "wind"}
STORED = "JSON.parse(localStorage.getItem('wf-diary'))"
# What the forecast on screen says, in the diary's own five pictures.
SAID = "(async () => { const D = await import('./js/diary.js'); const S = await import('./js/state.js'); return D.saidFor(S.currentWeather()); })()"
ORDER = "[...document.querySelectorAll('#forecastBody > [id]')].map(e => e.id)"


def text(p, sel):
    return p.locator(sel).inner_text()


def cells(p, row):
    """The picture kinds in one row of the 7-day strip (1 = You saw, 2 = Forecast said), oldest day first."""
    return p.eval_on_selector_all(f"#diaryStrip tbody tr:nth-child({row}) td", "els => els.map(e => e.dataset.kind)")


@test
def look_outside_diary_card(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    assert text(p, "#h-diary") == "Look Outside diary"
    assert text(p, "#diaryQ") == "Look out of the window. What do you see?"
    # Under "Meet today's animals", before the next of the usual cards.
    order = p.evaluate(ORDER)
    assert order.index("meetCard") < order.index("diaryCard") < order.index("favs"), order
    # Five big picture buttons, and nothing to type into.
    assert p.eval_on_selector_all("#diaryBtns button", "els => els.map(e => e.dataset.saw)") == KINDS
    assert p.eval_on_selector_all("#diaryBtns button", "els => els.map(e => e.textContent.replace(/[^A-Za-z]/g, ''))") == ["Sunny", "Cloudy", "Rainy", "Snowy", "Windy"]
    assert all(b["height"] >= 44 and b["width"] >= 44 for b in p.eval_on_selector_all("#diaryBtns button", "els => els.map(e => e.getBoundingClientRect().toJSON())"))
    assert p.locator("#diaryCard input, #diaryCard textarea, #diaryCard select, #diaryCard [contenteditable]").count() == 0
    assert p.locator("#diaryCard a").count() == 0
    assert "stays on this device" in text(p, "#diaryCard .foot")
    # Nothing yet: no words, no button pressed, an empty strip of seven days that ends today.
    assert p.locator("#diaryMsg").is_hidden()
    assert p.locator("#diaryBtns [aria-pressed=true]").count() == 0
    assert p.evaluate("localStorage.getItem('wf-diary')") is None
    heads = p.eval_on_selector_all("#diaryStrip thead th", "els => els.map(e => e.querySelector('[aria-hidden]').textContent)")
    assert len(heads) == 7 and heads[-1] == "Today", heads
    assert cells(p, 1) == [""] * 7 and cells(p, 2) == [""] * 7
    f = p.evaluate(SAID)
    assert f["said"] in KINDS and f["said"] in f["ok"], f
    # A picture that agrees with the forecast.
    same = f["ok"][0]
    p.click(f'#diaryBtns [data-saw="{same}"]')
    assert text(p, "#diaryMsg") == f"You saw {WORD[same]}. The forecast said {WORD[same]} too."
    assert p.get_attribute(f'#diaryBtns [data-saw="{same}"]', "aria-pressed") == "true"
    assert p.locator("#diaryBtns [aria-pressed=true]").count() == 1
    assert p.evaluate(STORED) == {TODAY: {"saw": same, "said": same}}
    assert cells(p, 1)[-1] == same and cells(p, 2)[-1] == same
    # The keyboard focus stays on the picture that was pressed.
    p.focus(f'#diaryBtns [data-saw="{same}"]'); p.keyboard.press("Enter")
    assert p.evaluate("document.activeElement.dataset.saw") == same
    # A picture that differs: the answer changes (one a day), and the words are kind.
    other = next(k for k in KINDS if k not in f["ok"])
    p.click(f'#diaryBtns [data-saw="{other}"]')
    msg = text(p, "#diaryMsg")
    assert msg == f"You saw {WORD[other]}. The forecast said {WORD[f['said']]}. Forecasts are careful guesses.", msg
    assert "wrong" not in text(p, "#diaryCard").lower()
    assert p.evaluate(STORED) == {TODAY: {"saw": other, "said": f["said"]}}
    assert cells(p, 1)[-1] == other and cells(p, 2)[-1] == f["said"]
    assert p.get_attribute("#diaryMsg", "role") == "status"
    # Screen readers get the day and the picture in words.
    assert p.locator("#diaryStrip tbody tr:nth-child(1) td:last-child .sr").text_content() == other.capitalize()
    s.shot("idea-look-outside-diary")
    # It is still there after the page is opened again.
    p.reload()
    p.wait_for_function("document.querySelector('#diaryBtns [aria-pressed=true]')")
    assert p.get_attribute(f'#diaryBtns [data-saw="{other}"]', "aria-pressed") == "true"
    assert text(p, "#diaryMsg") == msg
    s.assert_no_console_errors()
    s.close()


@test
def look_outside_diary_week_and_clear(browser, base):
    seeded = {
        "2026-12-09": {"saw": "rainy", "said": "rainy"},
        "2026-12-11": {"saw": "sunny", "said": "cloudy"},
        "2026-12-14": {"saw": "windy", "said": None},
        "2026-11-30": {"saw": "snowy", "said": "snowy"},       # older than seven days: dropped
        "2026-12-13": {"saw": "a typed word", "said": "x"},    # not one of the five pictures: dropped
    }
    s = Session(browser, base, places=["pdx"], extra_storage={"wf-diary": seeded})
    p = s.open()
    assert cells(p, 1) == ["rainy", "", "sunny", "", "", "windy", ""], cells(p, 1)
    assert cells(p, 2) == ["rainy", "", "cloudy", "", "", "", ""], cells(p, 2)
    assert p.eval_on_selector_all("#diaryStrip tbody th", "els => els.map(e => e.textContent)") == ["You saw", "Forecast said"]
    assert text(p, "#diaryStrip caption") == "Your last 7 days"
    # Today has no answer yet, so no words and no pressed picture.
    assert p.locator("#diaryMsg").is_hidden() and p.locator("#diaryBtns [aria-pressed=true]").count() == 0
    # Answering today keeps the week and drops what is too old or not a picture.
    p.click('#diaryBtns [data-saw="cloudy"]')
    stored = p.evaluate(STORED)
    assert sorted(stored) == ["2026-12-09", "2026-12-11", "2026-12-14", TODAY], stored
    # Settings: the diary follows "Meet today's animals" when the cards are put in another order.
    p.click("#t-places"); p.click("#openSettings")
    p.click("[aria-label=\"Move Meet today's animals down\"]")
    p.wait_for_function(f"(() => {{ const o = {ORDER}; return o.indexOf('favs') < o.indexOf('meetCard') && o.indexOf('meetCard') < o.indexOf('diaryCard') && o.indexOf('diaryCard') < o.indexOf('wearCard'); }})()")
    # Settings: a grown-up can clear it, and is asked first.
    assert text(p, "#gh-diary") == "Look Outside diary"
    assert text(p, "#diaryNote") == "The diary has 4 days in it."
    p.click("#diaryClear")
    assert text(p, "#diaryAsk") == "Clear the diary?"
    assert p.evaluate("document.activeElement.id") == "diaryClearNo"
    p.click("#diaryClearNo")
    assert len(p.evaluate(STORED)) == 4 and p.locator("#diaryAsk").count() == 0
    p.click("#diaryClear"); p.click("#diaryClearYes")
    assert p.evaluate("localStorage.getItem('wf-diary')") is None
    assert text(p, "#diaryNote") == "The diary is empty now."
    assert p.locator("#diaryClear").is_disabled()
    assert p.locator("#diarySettings input, #diarySettings textarea").count() == 0
    # Back on Forecast the strip is empty again and nothing is pressed.
    p.click("#settingsBack"); p.click("#t-forecast")
    assert cells(p, 1) == [""] * 7 and cells(p, 2) == [""] * 7
    assert p.locator("#diaryBtns [aria-pressed=true]").count() == 0 and p.locator("#diaryMsg").is_hidden()
    s.assert_no_console_errors()
    s.close()


@test
def look_outside_diary_rules(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    r = p.evaluate("""(async () => { const D = await import('./js/diary.js');
      const f = (code, isDay, wind) => D.forecastSaid(code, isDay, wind);
      return {
        sunny: f(0, true, 3), partly: f(2, true, 3), cloudy: f(3, true, 3), fog: f(45, true, 0), drizzle: f(53, true, 0),
        rain: f(63, true, 14), storm: f(95, false, 5), snow: f(73, true, 5), breezy: f(0, true, 12), windy: f(3, true, 25),
        clearNight: f(0, false, 2), cloudyNight: f(3, false, 2), rainNight: f(61, false, 2), unknown: f(null, true, 0),
        agree: D.makeEntry('cloudy', f(2, true, 3)), differ: D.makeEntry('rainy', f(0, true, 3)), none: D.makeEntry('rainy', { said: null, ok: [] }),
        bad: D.makeEntry('purple', f(0, true, 3)),
        s1: D.sentence({ saw: 'snowy', said: 'snowy' }), s2: D.sentence({ saw: 'sunny', said: 'rainy' }), s3: D.sentence({ saw: 'windy', said: null }),
        days: D.lastDays(Date.now()).map(D.dayKey), clean: D.clean({ '2026-12-15': { saw: 'sunny', said: 'nope' }, '2026-11-29': { saw: 'sunny' }, x: 3 }, Date.now()),
        noWeather: D.saidFor(null), kinds: D.KINDS.map((k) => k.id), guess: D.GUESS };
    })()""")
    assert r["sunny"] == {"said": "sunny", "ok": ["sunny"]}
    assert r["partly"] == {"said": "sunny", "ok": ["sunny", "cloudy"]}   # a bit of both: either picture agrees
    assert r["cloudy"] == {"said": "cloudy", "ok": ["cloudy"]} and r["fog"]["said"] == "cloudy" and r["unknown"]["said"] == "cloudy"
    assert r["drizzle"]["said"] == "rainy" and r["storm"] == {"said": "rainy", "ok": ["rainy"]}
    assert r["rain"] == {"said": "rainy", "ok": ["rainy", "windy"]}      # rain with a breeze: "windy" agrees too
    assert r["snow"] == {"said": "snowy", "ok": ["snowy"]}
    assert r["breezy"] == {"said": "sunny", "ok": ["sunny", "windy"]}
    assert r["windy"] == {"said": "windy", "ok": ["windy", "cloudy"]}
    # A clear, calm night has no picture among the five: nothing to compare, so never a difference.
    assert r["clearNight"] == {"said": None, "ok": []}
    assert r["cloudyNight"]["said"] == "cloudy" and r["rainNight"]["said"] == "rainy"
    assert r["agree"] == {"saw": "cloudy", "said": "cloudy"}
    assert r["differ"] == {"saw": "rainy", "said": "sunny"}
    assert r["none"] == {"saw": "rainy", "said": None} and r["bad"] is None
    assert r["s1"] == "You saw snow. The forecast said snow too."
    assert r["s2"] == "You saw sun. The forecast said rain. Forecasts are careful guesses."
    assert r["s3"] == "You saw wind."
    assert r["days"] == ["2026-12-09", "2026-12-10", "2026-12-11", "2026-12-12", "2026-12-13", "2026-12-14", TODAY], r["days"]
    assert r["clean"] == {TODAY: {"saw": "sunny", "said": None}}
    assert r["noWeather"] == {"said": None, "ok": []}
    assert r["kinds"] == KINDS and r["guess"] == "Forecasts are careful guesses."
    s.assert_no_console_errors()
    s.close()
