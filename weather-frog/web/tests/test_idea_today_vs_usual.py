"""Today versus the usual. Under "14 days" the Forecast screen says, for example,
"Today's high is 16°. The usual for this week is about 9°. Warmer than usual." with two small bars and the small
print "Usual means the average of the last 10 years."
The usual comes from Open-Meteo's past weather (archive-api.open-meteo.com): ten small requests, one 15-day window
around today's date for each of the last ten years, averaged on the device and kept for 7 days for each place.
It takes about 3 °C (5 °F) before the words say warmer or cooler; otherwise "About the same as usual."
If anything fails, the lines are simply not there. The words never say anything about the climate.
The words come from js/today-vs-usual.js (the iPhone app has the same words in Core/TodayVsUsual.swift).
The fixture answers are in usual_fixture.py."""
import json, time
from urllib.parse import urlparse, parse_qs
from harness import test, Session, NOW_MS, PLACES
from test_app import FAILED_LOAD

LIB = "import('./js/today-vs-usual.js')"
DAY = 86400000
PDX_TODAY = 1797321600000     # local midnight in Portland on 15 December 2026 (the fixtures' today)
KEY = "wf-usual:" + PLACES["pdx"]["id"]
NOTE = "Usual means the average of the last 10 years."


def story(p, today, usual_c, units):
    return p.evaluate(LIB + f".then(m => m.usualStory({json.dumps(today)}, {json.dumps(usual_c)}, {json.dumps(units)}))")


def archive(s):
    return [u for u in s.api.requests if "//archive-api.open-meteo.com/" in u]


def wait_for_asks(s, p, n=10, seconds=15):
    """Waits until the page has asked for n windows of past weather."""
    end = time.time() + seconds
    while len(archive(s)) < n and time.time() < end:
        p.wait_for_timeout(50)
    assert len(archive(s)) >= n, archive(s)


def line(p):
    p.wait_for_selector("#usualBox:not([hidden]) .usualline", timeout=20000)
    return p.inner_text("#usualBox .usualline")


@test
def idea_today_vs_usual_words(browser, base):
    """The sentences for warmer, cooler and about the same, in both unit settings, and the sums behind them."""
    s = Session(browser, base, demo=True)
    p = s.open()
    st = story(p, 14, 9, "metric")
    assert st["kind"] == "warmer" and st["today"] == 14 and st["usual"] == 9, st
    assert st["lines"] == ["Today's high is 14°.", "The usual for this week is about 9°.", "Warmer than usual."], st
    assert st["text"] == "Today's high is 14°. The usual for this week is about 9°. Warmer than usual.", st
    assert st["note"] == NOTE and st["source"] == "Past weather: Open-Meteo.", st
    st = story(p, 4, 9, "metric")
    assert st["kind"] == "cooler" and st["lines"][2] == "Cooler than usual.", st
    # About 3 °C before it says warmer or cooler: 2 apart is "about the same", 3 apart is not.
    assert story(p, 11, 9, "metric")["lines"] == ["Today's high is 11°.", "The usual for this week is about 9°.", "About the same as usual."]
    assert story(p, 7, 9, "metric")["kind"] == "same"
    assert story(p, 9, 9, "metric")["kind"] == "same"
    assert story(p, 12, 9, "metric")["kind"] == "warmer"
    assert story(p, 6, 9, "metric")["kind"] == "cooler"
    # The numbers on screen decide, so the words always agree with them: 11.6 shows as 12, 9.4 shows as 9.
    assert story(p, 11.6, 9.4, "metric")["kind"] == "warmer"
    assert story(p, 11.4, 8.6, "metric")["kind"] == "same"
    # In °F the usual (kept in °C) is converted, and it takes about 5 °F: 9 °C is 48 °F.
    st = story(p, 61, 9, "imperial")
    assert st["kind"] == "warmer" and st["usual"] == 48 and st["text"] == "Today's high is 61°. The usual for this week is about 48°. Warmer than usual.", st
    assert story(p, 52, 9, "imperial")["kind"] == "same"
    assert story(p, 53, 9, "imperial")["kind"] == "warmer"
    assert story(p, 44, 9, "imperial")["kind"] == "same"
    assert story(p, 43, 9, "imperial")["kind"] == "cooler"
    assert story(p, -8, -2, "metric")["text"] == "Today's high is -8°. The usual for this week is about -2°. Cooler than usual."
    assert p.evaluate(LIB + ".then(m => [m.usualThreshold('metric'), m.usualThreshold('imperial'), m.USUAL_YEARS, m.USUAL_KEEP_MS])") == [3, 5, 10, 7 * DAY]
    # Nothing to say without both numbers.
    assert story(p, None, 9, "metric") is None and story(p, 14, None, "metric") is None
    # Always "about", short sentences, and never a word about the climate, records or health.
    for st in (story(p, 14, 9, "metric"), story(p, 4, 9, "metric"), story(p, 10, 9, "metric"), story(p, 90, 20, "imperial")):
        assert "about" in st["text"].lower(), st
        for text in st["lines"] + [st["note"], st["source"]]:
            assert 10 <= len(text) <= 60 and text[-1] == "." and "  " not in text, text
            assert not any(w in text.lower() for w in ("climate", "warming", "record", "danger", "safe", "health", "normal")), text
    # The ten windows: the same date in each of the last ten years, 7 days each side, in the place's own date.
    wins = p.evaluate(LIB + f".then(m => m.usualWindows({PDX_TODAY}, -28800))")
    assert [w["year"] for w in wins] == list(range(2025, 2015, -1)), wins
    assert wins[0] == {"year": 2025, "start": "2025-12-08", "end": "2025-12-22"} and wins[9] == {"year": 2016, "start": "2016-12-08", "end": "2016-12-22"}, wins
    # Late evening in Portland is already the next day in UTC: the window still follows the place's date.
    late = p.evaluate(LIB + f".then(m => m.usualWindows({PDX_TODAY + 23 * 3600000}, -28800))")
    assert late[0]["start"] == "2025-12-08", late
    # New Year: the window crosses into the next year. 29 February: the years without one use 1 March.
    assert p.evaluate(LIB + ".then(m => m.usualWindows(Date.UTC(2027, 0, 2), 0)[0])") == {"year": 2026, "start": "2025-12-26", "end": "2026-01-09"}
    assert p.evaluate(LIB + ".then(m => m.usualWindows(Date.UTC(2028, 1, 29), 0).slice(0, 2))") == [
        {"year": 2027, "start": "2027-02-22", "end": "2027-03-08"}, {"year": 2026, "start": "2026-02-22", "end": "2026-03-08"}]
    assert p.evaluate(LIB + ".then(m => m.usualWindows(null, 0))") == []
    # The request: past weather only, two numbers a day, in °C, the place rounded to two decimals.
    url = p.evaluate(LIB + ".then(m => m.usualURL({lat: 45.5152, lon: -122.6784}, {start: '2025-12-08', end: '2025-12-22'}))")
    u = urlparse(url); q = {k: v[0] for k, v in parse_qs(u.query).items()}
    assert u.netloc == "archive-api.open-meteo.com" and u.path == "/v1/archive", url
    assert q == {"latitude": "45.52", "longitude": "-122.68", "start_date": "2025-12-08", "end_date": "2025-12-22",
                 "daily": "temperature_2m_max,temperature_2m_min", "timezone": "auto", "temperature_unit": "celsius"}, q
    # The average: every year counts the same; all ten are needed, each with at least 8 days of highs.
    avg = """m => { const yr = (hi, lo, n = 15) => ({ daily: { temperature_2m_max: Array(n).fill(hi), temperature_2m_min: Array(n).fill(lo) } });
      const ten = Array.from({ length: 10 }, (_, i) => yr(5 + i, i));
      const holes = ten.map((a, i) => i ? a : { daily: { temperature_2m_max: [1, null, 1, 1, null, 1, 1, 1, 1, 1], temperature_2m_min: [null] } });
      return [m.averageUsual(ten), m.averageUsual(ten.slice(1)), m.averageUsual(ten.map((a, i) => i ? a : yr(5, 0, 7))), m.averageUsual(holes),
        m.averageUsual(ten.map((a, i) => i ? a : {})), m.averageUsual(null), m.averageUsual([])]; }"""
    out = p.evaluate(LIB + ".then(" + avg + ")")
    assert out[0] == {"hi": 9.5, "lo": 4.5}, out
    assert out[1] is None and out[2] is None and out[4] is None and out[5] is None and out[6] is None, out
    assert out[3] == {"hi": 9.1, "lo": None}, out      # 8 days of highs are enough; the lows may be missing
    # The bars: equal numbers are two half bars; the warmer one is longer; never off the track.
    bars = p.evaluate(LIB + ".then(m => [m.usualBar(9, 9, 'metric'), m.usualBar(14, 9, 'metric'), m.usualBar(40, -20, 'metric'), m.usualBar(59, 50, 'imperial')])")
    assert bars[0] == {"today": 0.5, "usual": 0.5} and bars[1] == {"today": 0.625, "usual": 0.375}, bars
    assert bars[2] == {"today": 1, "usual": 0.08} and bars[3] == {"today": 0.625, "usual": 0.375}, bars
    # A saved usual is used for 7 days, for the same spot, and never one from the future.
    fresh = f"""m => {{ const pl = {{ id: 'x', lat: 45.52, lon: -122.68 }}, now = {NOW_MS}, s = (o) => ({{ at: now - 86400000, lat: 45.52, lon: -122.68, hi: 9, ...o }});
      return [m.usualFresh(s({{}}), pl, now), m.usualFresh(s({{ at: now - 7 * 86400000 + 1000 }}), pl, now), m.usualFresh(s({{ at: now - 7 * 86400000 }}), pl, now),
        m.usualFresh(s({{ at: now + 60000 }}), pl, now), m.usualFresh(s({{ lat: 46.1 }}), pl, now), m.usualFresh(s({{ hi: null }}), pl, now), m.usualFresh(null, pl, now)]; }}"""
    assert p.evaluate(LIB + ".then(" + fresh + ")") == [True, True, False, False, False, False, False]
    s.assert_no_console_errors()
    s.close()


@test
def idea_today_vs_usual_on_the_forecast(browser, base):
    """The lines, the bars and the small print sit under '14 days'; ten small requests, then none for 7 days."""
    s = Session(browser, base, places=["pdx"], units="metric")
    p = s.open()
    assert line(p) == "Today's high is 16°. The usual for this week is about 9°. Warmer than usual."
    assert p.get_attribute("#usualBox", "data-kind") == "warmer"
    # Right under the "warmer than yesterday" line, inside the 14 days card.
    assert p.evaluate("document.getElementById('compareLine').nextElementSibling.id") == "usualBox"
    assert p.evaluate("!!document.getElementById('usualBox').closest('#daysCard')")
    assert p.inner_text("#usualBox .usualnote") == NOTE + " Past weather: Open-Meteo."
    # Two bars, named and numbered; today's is the longer one. One picture for a screen reader.
    rows = p.evaluate("[...document.querySelectorAll('#usualBox .usualrow')].map(r => [r.children[0].textContent, r.querySelector('.uval').textContent, parseFloat(r.querySelector('.ufill').style.width)])")
    assert [r[:2] for r in rows] == [["Today", "16°"], ["Usual", "9°"]], rows
    assert rows[0][2] > rows[1][2] > 0 and rows[0][2] <= 100, rows
    assert abs(rows[0][2] + rows[1][2] - 100) < 0.2, rows
    assert p.get_attribute("#usualBox .usualbars", "role") == "img"
    assert p.get_attribute("#usualBox .usualbars", "aria-label") == "Today 16°. Usual about 9°."
    assert p.locator("#usualBox a, #usualBox button, #usualBox [href]").count() == 0   # nothing to tap, no way out of the app
    # Ten requests: one 15-day window for each of the last ten years, around today's date in Portland.
    asked = [{k: v[0] for k, v in parse_qs(urlparse(u).query).items()} for u in archive(s)]
    assert len(asked) == 10, asked
    assert sorted(q["start_date"] for q in asked) == [f"{y}-12-08" for y in range(2016, 2026)], asked
    assert sorted(q["end_date"] for q in asked) == [f"{y}-12-22" for y in range(2016, 2026)], asked
    assert all(q["daily"] == "temperature_2m_max,temperature_2m_min" and q["temperature_unit"] == "celsius" and q["latitude"] == "45.52"
               and q["longitude"] == "-122.68" and set(q) == {"latitude", "longitude", "start_date", "end_date", "daily", "timezone", "temperature_unit"} for q in asked), asked
    # Kept on the device for this place.
    saved = p.evaluate(f"JSON.parse(localStorage.getItem({json.dumps(KEY)}))")
    assert saved["hi"] == 9 and saved["lo"] == 3 and saved["at"] >= NOW_MS and abs(saved["lat"] - 45.5152) < 0.01, saved
    # Drawing the card again (Show 14 days) asks for nothing new and keeps the lines.
    p.click("#moreDays")
    assert line(p).endswith("Warmer than usual.") and len(archive(s)) == 10
    # Opening the app again uses the saved usual: no request to the past weather service.
    s.api.requests.clear()
    s.open()
    assert line(p) == "Today's high is 16°. The usual for this week is about 9°. Warmer than usual."
    p.wait_for_timeout(300)
    assert archive(s) == [], archive(s)
    # The data credit still names Open-Meteo.
    assert "Open-Meteo" in p.inner_text("#credit")
    s.assert_no_console_errors()
    s.close()


@test
def idea_today_vs_usual_in_fahrenheit(browser, base):
    """With °F on screen the usual is shown in °F too (the saved number stays in °C)."""
    s = Session(browser, base, places=["pdx"], units="imperial")
    p = s.open()
    assert line(p) == "Today's high is 61°. The usual for this week is about 48°. Warmer than usual."
    assert all("temperature_unit=celsius" in u for u in archive(s)) and len(archive(s)) == 10
    assert p.evaluate(f"JSON.parse(localStorage.getItem({json.dumps(KEY)})).hi") == 9
    s.assert_no_console_errors()
    s.close()


@test
def idea_today_vs_usual_cooler_and_same(browser, base):
    """A higher usual gives 'Cooler than usual.'; a close one gives 'About the same as usual.'"""
    s = Session(browser, base, places=["pdx"], units="metric")
    s.api.usual = {"hi": 22.0, "lo": 12.0}
    p = s.open()
    assert line(p) == "Today's high is 16°. The usual for this week is about 22°. Cooler than usual."
    assert p.get_attribute("#usualBox", "data-kind") == "cooler"
    rows = p.evaluate("[...document.querySelectorAll('#usualBox .ufill')].map(e => parseFloat(e.style.width))")
    assert rows[0] < rows[1], rows
    s.assert_no_console_errors()
    s.close()
    s = Session(browser, base, places=["pdx"], units="metric")
    s.api.usual = {"hi": 14.0, "lo": 6.0}
    p = s.open()
    assert line(p) == "Today's high is 16°. The usual for this week is about 14°. About the same as usual."
    assert p.get_attribute("#usualBox", "data-kind") == "same"
    s.assert_no_console_errors()
    s.close()


@test
def idea_today_vs_usual_saved_for_seven_days(browser, base):
    """A usual saved 6 days ago is used as it is; one saved 8 days ago is worked out again."""
    pl = PLACES["pdx"]
    kept = {"at": NOW_MS - 6 * DAY, "lat": pl["lat"], "lon": pl["lon"], "hi": 20, "lo": 11}
    s = Session(browser, base, places=["pdx"], units="metric", extra_storage={KEY: kept})
    p = s.open()
    assert line(p) == "Today's high is 16°. The usual for this week is about 20°. Cooler than usual."
    p.wait_for_timeout(300)
    assert archive(s) == [], archive(s)
    s.assert_no_console_errors()
    s.close()
    old = dict(kept, at=NOW_MS - 8 * DAY)
    s = Session(browser, base, places=["pdx"], units="metric", extra_storage={KEY: old})
    p = s.open()
    assert line(p) == "Today's high is 16°. The usual for this week is about 9°. Warmer than usual."
    assert len(archive(s)) == 10
    assert p.evaluate(f"JSON.parse(localStorage.getItem({json.dumps(KEY)})).at") >= NOW_MS
    s.assert_no_console_errors()
    s.close()
    # A usual saved for another spot under the same name ("My location" after a journey) is not used.
    moved = dict(kept, lat=38.72, lon=-9.13)
    s = Session(browser, base, places=["pdx"], units="metric", extra_storage={KEY: moved})
    p = s.open()
    assert line(p) == "Today's high is 16°. The usual for this week is about 9°. Warmer than usual."
    assert len(archive(s)) == 10
    s.close()


@test
def idea_today_vs_usual_hidden_on_any_failure(browser, base):
    """No answer, one missing year, or answers with too few days: the lines are not there, and nothing else changes."""
    for flag in ("usual", "usual-one", "usual-gaps"):
        s = Session(browser, base, places=["pdx"], units="metric")
        s.api.fail.add(flag)
        p = s.open()
        wait_for_asks(s, p)
        p.wait_for_timeout(400)
        assert not p.locator("#usualBox").is_visible(), flag
        assert p.inner_text("#usualBox") == "" and p.get_attribute("#usualBox", "data-kind") is None, flag
        assert p.evaluate(f"localStorage.getItem({json.dumps(KEY)})") is None, flag
        # The rest of the card is as it was, with no message about a problem.
        assert "warmer than yesterday" in p.inner_text("#compareLine"), flag
        assert p.locator("#days .day").count() == 10, flag
        assert "usual" not in p.inner_text("#daysCard").lower(), flag
        # Drawing the card again straight away does not ask ten more times.
        p.click("#moreDays")
        p.wait_for_timeout(300)
        assert len(archive(s)) == 10, (flag, len(archive(s)))
        assert not p.locator("#usualBox").is_visible(), flag
        s.assert_no_console_errors(allow=FAILED_LOAD)
        s.close()


@test
def idea_today_vs_usual_sample_data_never_asks(browser, base):
    """The demo (sample data), and a first forecast that could not be fetched, show no usual and ask for none."""
    s = Session(browser, base, demo=True)
    p = s.open()
    p.wait_for_timeout(300)
    assert p.locator("#usualBox").count() == 0 or not p.locator("#usualBox").is_visible()
    assert not s.api.requests, s.api.requests
    s.assert_no_console_errors()
    s.close()
    s = Session(browser, base, places=["pdx"], units="metric")
    s.api.fail.add("forecast")
    p = s.open()
    p.wait_for_timeout(400)
    assert p.locator("#usualBox").count() == 0 or not p.locator("#usualBox").is_visible()
    assert archive(s) == [], archive(s)
    s.close()


@test
def idea_today_vs_usual_follows_the_place(browser, base):
    """Each place has its own usual; the last place's lines never sit under the new place's name."""
    s = Session(browser, base, places=["pdx", "lisbon"], units="metric", touch=True)
    p = s.open()
    assert line(p).startswith("Today's high is 16°.")
    s.api.usual = {"hi": 15.0, "lo": 9.0}
    s.api.requests.clear()
    p.evaluate("""() => { const el = document.getElementById('scene');
      const ev = (type, x) => el.dispatchEvent(new PointerEvent(type, {clientX: x, clientY: 300, pointerType: 'touch', bubbles: true}));
      ev('pointerdown', 300); ev('pointerup', 120); }""")
    p.wait_for_function("document.getElementById('placeName').textContent === 'Lisbon'")
    p.wait_for_function("/about 15°/.test(document.getElementById('usualBox').textContent)", timeout=20000)
    asked = [{k: v[0] for k, v in parse_qs(urlparse(u).query).items()} for u in archive(s)]
    assert len(asked) == 10 and all(q["latitude"] == "38.72" and q["longitude"] == "-9.13" for q in asked), asked
    keys = p.evaluate("Object.keys(localStorage).filter(k => k.startsWith('wf-usual:')).sort()")
    assert keys == sorted(["wf-usual:" + PLACES["pdx"]["id"], "wf-usual:" + PLACES["lisbon"]["id"]]), keys
    s.assert_no_console_errors()
    s.close()
