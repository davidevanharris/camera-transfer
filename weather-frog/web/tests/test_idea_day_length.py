"""Day length and seasons, and getting the forecast again by itself when the internet comes back.
The 'Daylight today' card says how long the day is, how that compares with yesterday, which way the days are going,
and one sentence on why (the Earth is tilted). Near the equator it says the days stay about the same; south of the
equator the 'why' names the south half; near the poles, on a day with no sunrise or no sunset, it says so calmly.
The words come from js/day-length.js (the iPhone app has the same words in Core/DayLength.swift).
When the browser says the internet is back, the app asks for a new forecast, at most once every 30 seconds
(js/auto-retry.js)."""
import json
from datetime import datetime, timezone
from harness import test, Session, NOW_MS
from test_app import FAILED_LOAD

LIB = "import('./js/day-length.js')"
DAY = 86400000
D0 = 1797292800000            # midnight UTC on 15 December 2026
JUNE = 1781481600000          # midnight UTC on 15 June 2026


def row(date, hours_up, start=6.0):
    """One daily row: the sun rises `start` hours after midnight and stays up for `hours_up` hours."""
    return {"date": date, "sunrise": date + int(start * 3600e3), "sunset": date + int((start + hours_up) * 3600e3)}


def story(p, today, yesterday, tomorrow, lat):
    args = json.dumps({"today": today, "yesterday": yesterday, "tomorrow": tomorrow, "lat": lat})
    return p.evaluate(LIB + f".then(m => m.dayLengthStory({args}))")


def forecast_requests(s):
    # Only the main forecast request (it alone asks for yesterday too); the same host also serves the small
    # "weather near the animals' home" request, which must not be counted.
    return sum(1 for u in s.api.requests if "//api.open-meteo.com/" in u and "past_days=" in u)


@test
def idea_day_length_words(browser, base):
    """The sentences for every case: longer, shorter, the same, the equator, both hemispheres, missing days."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    assert p.evaluate(LIB + ".then(m => [0, 1, 40, 60, 61, 121, 522, 720, 522.4].map(m.lengthText))") == [
        "0 minutes", "1 minute", "40 minutes", "1 hour", "1 hour 1 minute", "2 hours 1 minute", "8 hours 42 minutes", "12 hours", "8 hours 42 minutes"]
    today = row(D0, 8.7)   # 8 hours 42 minutes
    st = story(p, today, row(D0 - DAY, 8.7 - 1 / 60), row(D0 + DAY, 8.7 + 1 / 60), 45.5)
    assert st["kind"] == "longer" and st["minutes"] == 522 and st["diff"] == 1, st
    assert st["lines"] == ["Today has 8 hours 42 minutes of daylight.", "That is 1 minute more than yesterday.", "The days are getting longer."], st
    assert st["why"] == "Why? The Earth is tilted. Each day, the north half leans a little more toward the sun.", st
    st = story(p, today, row(D0 - DAY, 8.75), None, 45.5)
    assert st["kind"] == "shorter" and st["diff"] == -3, st
    assert st["lines"][1:] == ["That is 3 minutes less than yesterday.", "The days are getting shorter."], st
    assert st["why"] == "Why? The Earth is tilted. Each day, the north half leans a little more away from the sun.", st
    # South of the equator the same change is explained with the south half.
    st = story(p, today, row(D0 - DAY, 8.6), None, -33.9)
    assert st["kind"] == "longer" and st["lines"][1] == "That is 6 minutes more than yesterday.", st
    assert "the south half leans a little more toward the sun" in st["why"] and "north" not in st["why"], st
    st = story(p, today, row(D0 - DAY, 8.8), None, -33.9)
    assert st["kind"] == "shorter" and "the south half leans a little more away from the sun" in st["why"], st
    # The same length as yesterday (around the longest and shortest days).
    st = story(p, today, row(D0 - DAY, 8.7), row(D0 + DAY, 8.8), 45.5)
    assert st["kind"] == "same" and st["lines"][1:] == ["That is about the same as yesterday.", "The days are about the same length right now."], st
    assert st["why"].startswith("Why? The Earth is tilted."), st
    # No yesterday in the feed: no comparison is made up, and tomorrow says which way the days are going.
    st = story(p, today, None, row(D0 + DAY, 8.75), 45.5)
    assert st["kind"] == "longer" and st["diff"] is None and st["lines"] == ["Today has 8 hours 42 minutes of daylight.", "The days are getting longer."], st
    st = story(p, today, None, None, 45.5)
    assert st["kind"] == "same" and st["lines"] == ["Today has 8 hours 42 minutes of daylight."], st
    # Near the equator: about the same, whatever the small change is, north or south of the line.
    for lat in (1.3, -6.2, 0, 9.9, -9.9):
        st = story(p, row(D0, 12.1), row(D0 - DAY, 12.08), row(D0 + DAY, 12.12), lat)
        assert st["kind"] == "equator", (lat, st)
        assert st["lines"] == ["Today has 12 hours 6 minutes of daylight.", "That is about the same as yesterday.", "Near the equator, the days stay about the same all year."], st
        assert st["why"] == "Why? The Earth is tilted, but the middle of the Earth gets nearly the same sunlight all year.", st
    assert story(p, row(D0, 12.1), row(D0 - DAY, 12.0), None, 10.5)["kind"] == "longer"
    # Nothing to say: no forecast day, no latitude, or no sun times away from the poles.
    assert story(p, None, None, None, 45.5) is None
    assert story(p, today, None, None, None) is None
    assert story(p, {"date": D0, "sunrise": None, "sunset": None}, None, None, 45.5) is None
    # Every sentence is short, ends with a full stop or question mark, and makes no health or safety claim.
    for st in (story(p, today, row(D0 - DAY, 8.6), None, 45.5), story(p, today, row(D0 - DAY, 8.8), None, -45.5),
               story(p, row(D0, 12.1), row(D0 - DAY, 12.1), None, 2), story(p, {"date": D0, "sunrise": 0, "sunset": 0}, None, None, 78),
               story(p, {"date": JUNE, "sunrise": 0, "sunset": 0}, None, None, 78)):
        for line in st["lines"] + [st["why"]]:
            assert 10 <= len(line) <= 120 and line[-1] == "." and "  " not in line, line
            assert not any(w in line.lower() for w in ("danger", "safe", "must", "sunscreen", "warning")), line
    s.assert_no_console_errors()
    s.close()


@test
def idea_day_length_polar(browser, base):
    """Near the poles, on a day the sun does not rise or does not set, the card says which, by season and hemisphere."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    none = lambda date: {"date": date, "sunrise": 0, "sunset": 0}
    assert p.evaluate(LIB + f".then(m => [m.sunIsNorth({JUNE}), m.sunIsNorth({D0}), m.sunIsNorth({D0 + 100 * DAY}), m.sunIsNorth({D0 + 120 * DAY})])") == [True, False, True, True]
    st = story(p, none(D0), row(D0 - DAY, 1), None, 78.2)          # Svalbard in December
    assert st["kind"] == "polarNight" and st["minutes"] == 0 and st["diff"] is None, st
    assert st["lines"] == ["The sun does not rise today.", "It stays dark, like one long night."], st
    assert st["why"] == "Why? The Earth is tilted. Right now the north half leans away from the sun, so the far north stays in the dark.", st
    st = story(p, none(JUNE), None, None, 78.2)                    # Svalbard in June
    assert st["kind"] == "polarDay" and st["minutes"] == 1440, st
    assert st["lines"] == ["The sun does not set today.", "It stays light all day and all night."], st
    assert st["why"] == "Why? The Earth is tilted. Right now the north half leans toward the sun, so the far north stays in sunlight.", st
    st = story(p, none(D0), None, None, -77.8)                     # Antarctica in December
    assert st["kind"] == "polarDay" and "the south half leans toward the sun, so the far south stays in sunlight" in st["why"], st
    st = story(p, none(JUNE), None, None, -77.8)
    assert st["kind"] == "polarNight" and "the far south stays in the dark" in st["why"], st
    # A day whose sunrise and sunset are the same moment counts as no sun times too (the existing hasSunTimes check).
    assert story(p, {"date": D0, "sunrise": D0 + 5000, "sunset": D0 + 5000}, None, None, 70)["kind"] == "polarNight"
    # Away from the poles a day with no sun times is missing data, not a polar night: say nothing.
    assert story(p, none(D0), None, None, 59.9) is None
    # The card itself, drawn for a place in the far north: words, a bar that is all dark or all light, no sunrise or sunset times.
    DRAW = LIB + """.then(m => { m.renderDayLength({ daily: [{ date: DATE, sunrise: 0, sunset: 0 }], offset: 3600, place: { lat: 78.2 }, current: { time: DATE + 4e7 }, source: 'sample' }, DATE + 4e7);
      const c = document.getElementById('dayLengthCard'), bar = c.querySelector('.daybar'), lit = bar.querySelector('span');
      return { hidden: c.hidden, kind: c.dataset.kind, text: c.innerText, label: bar.getAttribute('aria-label'), lit: lit.getBoundingClientRect().width / bar.getBoundingClientRect().width, ends: !!c.querySelector('.dayends') }; })"""
    got = p.evaluate(DRAW.replace("DATE", str(D0)))
    assert not got["hidden"] and got["kind"] == "polarNight" and got["label"] == "Dark all day." and got["lit"] < 0.01 and not got["ends"], got
    assert "The sun does not rise today." in got["text"] and "Sunrise" not in got["text"] and "Sunset" not in got["text"], got
    got = p.evaluate(DRAW.replace("DATE", str(JUNE)))
    assert not got["hidden"] and got["kind"] == "polarDay" and got["label"] == "Light all day." and got["lit"] > 0.97 and not got["ends"], got
    # And with nothing to say the card goes away instead of showing an empty box.
    got = p.evaluate(LIB + ".then(m => { m.renderDayLength({ daily: [{ date: %d, sunrise: 0, sunset: 0 }], offset: 0, place: { lat: 40 }, current: { time: %d }, source: 'sample' }, %d); const c = document.getElementById('dayLengthCard'); return [c.hidden, c.innerText.trim() === '' || getComputedStyle(c).display === 'none', c.dataset.kind || null]; })" % (D0, D0, D0))
    assert got == [True, True, None], got
    s.assert_no_console_errors()
    s.close()


@test
def idea_day_length_card(browser, base):
    """The card on the Forecast screen for Portland: the words, the day and night bar, and its place among the cards."""
    for units in ("imperial", "metric"):
        s = Session(browser, base, places=["pdx"], units=units)
        p = s.open()
        card = p.locator("#dayLengthCard")
        assert card.is_visible() and card.get_attribute("data-kind") == "same"
        assert p.inner_text("#h-daylen") == "Daylight today"
        text = card.inner_text()
        # The fixture's sun rises and sets at the same times each day: 7:18 AM to 4:57 PM, 9 hours 39 minutes.
        assert "Today has 9 hours 39 minutes of daylight. That is about the same as yesterday. The days are about the same length right now." in text, text
        assert "Why? The Earth is tilted." in text and "Sunrise 7:18 AM" in text and "Sunset 4:57 PM" in text, text
        bar = p.evaluate("""() => { const b = document.querySelector('#dayLengthCard .daybar'), l = b.querySelector('span'), B = b.getBoundingClientRect(), L = l.getBoundingClientRect();
          return { role: b.getAttribute('role'), label: b.getAttribute('aria-label'), left: (L.left - B.left) / B.width, width: L.width / B.width, h: B.height }; }""")
        assert bar["role"] == "img" and bar["label"] == "Light from 7:18 AM to 4:57 PM. Dark the rest of the day.", bar
        assert abs(bar["left"] - 7.3 / 24) < 0.02 and abs(bar["width"] - 9.65 / 24) < 0.02 and bar["h"] >= 12, bar
        # It belongs to the Details group: after the UV card and before the tiles, wherever Settings puts that group.
        order = p.eval_on_selector_all("#forecastBody > *", "els => els.map(e => e.id).filter(Boolean)")
        assert order.index("uvCard") < order.index("dayLengthCard") < order.index("tiles") < order.index("credit"), order
        # The same numbers as the pure function gives for the rows on screen.
        assert p.evaluate(LIB + ".then(m => m.dayBar({ sunrise: 6 * 3600e3 + 864e5 * 3, sunset: 18 * 3600e3 + 864e5 * 3 }, 0))") == {"left": 0.25, "width": 0.5}
        assert p.evaluate(LIB + ".then(m => m.dayBar({ sunrise: 6 * 3600e3 + 864e5 * 3, sunset: 18 * 3600e3 + 864e5 * 3 }, -7200))") == {"left": 1 / 6, "width": 0.5}
        # A sunset after midnight never runs off the end of the bar.
        late = p.evaluate(LIB + ".then(m => m.dayBar({ sunrise: 2 * 3600e3 + 864e5 * 3, sunset: 25 * 3600e3 + 864e5 * 3 }, 0))")
        assert abs(late["left"] + late["width"] - 1) < 1e-9, late
        # No link leaves the app from this card, and nothing in it moves.
        assert p.locator("#dayLengthCard a").count() == 0
        assert p.evaluate("getComputedStyle(document.querySelector('#dayLengthCard .daybar span')).animationName") == "none"
        s.assert_no_console_errors()
        s.close()
    # A narrow phone: the card stays inside the screen.
    s = Session(browser, base, places=["lisbon"], width=320, height=640)
    p = s.open()
    box = p.locator("#dayLengthCard").bounding_box()
    assert box["x"] >= 0 and box["x"] + box["width"] <= 320.5, box
    s.shot("idea-day-length")
    s.assert_no_console_errors()
    s.close()


@test
def idea_day_length_demo_and_loading(browser, base):
    """The sample weather shows the card too, and it is put away while another place loads."""
    s = Session(browser, base, demo=True)
    p = s.open()
    assert p.locator("#dayLengthCard").is_visible()
    assert "Today has 10 hours of daylight." in p.inner_text("#dayLengthCard")
    s.assert_no_console_errors()
    s.close()
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    assert p.evaluate("import('./js/forecast.js').then(m => { m.renderSkeleton(); return document.getElementById('dayLengthCard').hidden; })") is True
    s.close()


@test
def idea_auto_retry_rules(browser, base):
    """The rule on its own: one try, then none for 30 seconds; and only when the forecast on screen is worth replacing."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    lib = "import('./js/auto-retry.js')"
    assert p.evaluate(lib + ".then(m => m.RETRY_GAP_MS)") == 30000
    assert p.evaluate(lib + ".then(m => [m.mayRetry(1000, null), m.mayRetry(1000, 1000), m.mayRetry(30999, 1000), m.mayRetry(31000, 1000), m.mayRetry(90000, 1000), m.mayRetry(500, 1000)])") == [True, False, False, True, True, True]
    assert p.evaluate(lib + """.then(m => { const now = 1e12, live = { source: 'live', errors: {}, fetchedAt: now - 60e3 };
      return [m.wantsRetry(undefined, now), m.wantsRetry(live, now), m.wantsRetry({ ...live, fetchedAt: now - 16 * 60e3 }, now),
              m.wantsRetry({ ...live, source: 'cache', errors: { forecast: true } }, now), m.wantsRetry({ ...live, source: 'sample', errors: { forecast: true } }, now),
              m.wantsRetry({ ...live, errors: { air: true } }, now)]; })""") == [True, False, True, True, True, False]
    # A connection that comes and goes many times: one try each 30 seconds, and none while nothing is wanted.
    got = p.evaluate(lib + """.then(m => { let t = 0, wanted = true; const calls = []; const back = m.backOnline(() => calls.push(t), () => wanted, () => t);
      const out = [];
      for (t = 0; t <= 95000; t += 5000) out.push(back());
      wanted = false; t = 200000; out.push(back()); wanted = true; out.push(back());
      return { calls, fired: out.filter(Boolean).length, last: out.slice(-2) }; })""")
    assert got["calls"] == [0, 30000, 60000, 90000, 200000] and got["fired"] == 5 and got["last"] == [False, True], got
    s.assert_no_console_errors()
    s.close()


@test
def idea_auto_retry_when_back_online(browser, base):
    """With pretend weather on screen because the forecast could not load, the internet coming back brings the real
    forecast without a tap. Many 'online' events in a row make one request, and no more for 30 seconds."""
    s = Session(browser, base, places=["pdx"])
    s.api.fail.add("forecast")
    p = s.open()
    assert "Showing pretend weather for now" in p.inner_text("#status")
    fire = "() => { for (let i = 0; i < 6; i++) window.dispatchEvent(new Event('online')); }"
    settle = lambda: p.wait_for_function("() => !/Updating|Loading/.test(document.getElementById('status').textContent + document.getElementById('verdict').textContent)", timeout=20000)
    # Still failing: one try for six events, and the calm pretend-weather message stays.
    n0 = forecast_requests(s)
    p.evaluate(fire); p.wait_for_timeout(700); settle()
    n1 = forecast_requests(s)
    assert n1 > n0, (n0, n1)
    per_try = n1 - n0
    p.evaluate(fire); p.wait_for_timeout(700)
    assert forecast_requests(s) == n1, "a second burst inside 30 seconds must not ask again"
    assert "Showing pretend weather for now" in p.inner_text("#status")
    # 10 seconds later: still too soon.
    p.clock.set_fixed_time(datetime.fromtimestamp((NOW_MS + 10_000) / 1000, timezone.utc))
    p.evaluate(fire); p.wait_for_timeout(500)
    assert forecast_requests(s) == n1
    # 31 seconds later the internet really is back: one try, and the real forecast is on screen.
    s.api.fail.clear()
    p.clock.set_fixed_time(datetime.fromtimestamp((NOW_MS + 31_000) / 1000, timezone.utc))
    p.evaluate(fire)
    p.wait_for_function("document.getElementById('placeName').textContent.trim() === 'Portland'", timeout=20000)
    settle()
    n2 = forecast_requests(s)
    assert n2 - n1 == per_try, (n1, n2, per_try)
    assert "pretend" not in p.inner_text("#status")
    assert p.locator("#dayLengthCard").is_visible()
    # A fresh, real forecast is not fetched again just because the connection blinked, even much later.
    p.clock.set_fixed_time(datetime.fromtimestamp((NOW_MS + 120_000) / 1000, timezone.utc))
    p.evaluate(fire); p.wait_for_timeout(600)
    assert forecast_requests(s) == n2
    s.assert_no_console_errors(allow=FAILED_LOAD)
    s.close()


@test
def idea_auto_retry_not_in_demo(browser, base):
    """The demo's sample weather is never swapped for a real request when the connection changes."""
    s = Session(browser, base, demo=True)
    p = s.open()
    n = forecast_requests(s)
    p.evaluate("() => { for (let i = 0; i < 3; i++) window.dispatchEvent(new Event('online')); }")
    p.wait_for_timeout(500)
    assert forecast_requests(s) == n, s.api.requests
    s.assert_no_console_errors()
    s.close()
