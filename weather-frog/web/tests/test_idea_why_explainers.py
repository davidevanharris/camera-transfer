"""'Why?' explainers: a "Why?" button beside the verdict opens one short answer built from the numbers on the
screen: fog (temperature and dew point), snow instead of rain (freezing), feels colder (wind), hot and sticky
(humidity), windy, and a clear night cooling. The rules and words live in js/why.js (one function, why(w, now)).
When the numbers do not fit a story there is no answer and no button. With an official alert, or freezing rain,
the line beside the button is about that, so there is no "Why?" either."""
import re
from harness import test, Session
from test_batch4 import demo

# Builds a small forecast in the page and asks js/why.js about it. `cur` overrides the current weather;
# `hours` are [temp, dew, isDay] for now and the hours after it.
ASK = """async ([cur, hours, units, alerts]) => {
  const y = await import('./js/why.js'), t0 = 1797373200000;
  const current = Object.assign({ time: t0, temp: 60, feels: 60, humidity: 50, wind: 5, gusts: 8, code: 3, isDay: true, cloud: 50 }, cur);
  const hourly = (hours || [[current.temp, current.temp - 20, current.isDay]]).map((h, i) => ({ time: t0 + i * 3600e3, temp: h[0], dew: h[1], isDay: h[2] }));
  const w = { source: 'sample', units, offset: 0, alerts: alerts ? [{ event: 'Wind Advisory' }] : [], current, hourly, daily: [], minutely: [] };
  return { a: y.why(w), line: y.whyLine(w) };
}"""
# What each demo mood (?demo=1) says, in both sets of units.
MOODS = """async (units) => { const d = await import('./js/data.js'), y = await import('./js/why.js'), out = {};
  for (const mood of Object.keys(d.MOODS)) { const w = d.sampleWeather({ mood, units }); out[mood] = { a: y.why(w), temp: w.current.temp, feels: w.current.feels, wind: w.current.wind }; }
  return out; }"""
DEMO_IDS = {"sunny": None, "clearNight": "night", "cloudy": None, "foggy": "fog", "rainy": None, "stormy": None,
            "snowy": "snow", "windy": "windy", "hot": None, "cold": "colder"}
STATE = """() => { const b = document.getElementById('whyBtn'), t = document.getElementById('whyText'), v = document.getElementById('verdict').getBoundingClientRect(), r = b.getBoundingClientRect();
  return { shown: !b.hidden && getComputedStyle(b).display !== 'none', open: b.getAttribute('aria-expanded'), label: b.textContent.trim(), w: r.width, h: r.height,
    below: r.top >= v.bottom - 1, inside: r.left >= 0 && r.right <= innerWidth, textShown: !t.hidden && getComputedStyle(t).display !== 'none', text: t.textContent,
    links: t.querySelectorAll('a').length, textInside: t.getBoundingClientRect().left >= 0 && t.getBoundingClientRect().right <= innerWidth }; }"""


def ask(p, cur=None, hours=None, units="imperial", alerts=False):
    r = p.evaluate(ASK, [cur or {}, hours, units, alerts])
    a = r["a"]
    if a is None:
        assert r["line"] is None
        return None
    assert r["line"] == a["question"] + " " + a["answer"], r
    check_words(a)
    return a


def check_words(a):
    """Every answer: a question, then a calm answer with real numbers and 'usually' or 'often'."""
    assert set(a) == {"id", "question", "answer"}, a
    assert a["question"].startswith("Why ") and a["question"].endswith("?"), a
    assert re.search(r"\b(usually|often)\b", a["answer"]), a
    assert re.search(r"\d", a["answer"]), a
    assert a["answer"].endswith(".") and "!" not in a["answer"] and "  " not in a["answer"], a
    assert len(a["answer"]) <= 230 and len(a["question"]) <= 50, a
    assert not re.search(r"always|never|danger|must|should|undefined|NaN|null|–", a["question"] + a["answer"]), a


def set_mood(p, mood):
    p.click(f"[data-mood={mood}]")
    p.wait_for_function(f"window.__wfScene() && window.__wfScene().mood === '{mood}'")


@test
def idea_why_explainers_fog_and_snow(browser, base):
    """Fog needs the temperature close to the dew point; snow needs air at or just above freezing."""
    s, p = demo(browser, base, 20800)
    a = ask(p, {"code": 45, "temp": 57}, [[57, 55, True]])
    assert a == {"id": "fog", "question": "Why is it foggy?",
                 "answer": "The air is 57°. At about 55° the water hiding in it turns into tiny drops. When those two numbers are this close, the drops often float low as fog."}, a
    cooled = "The air has cooled to 57°. That is cool enough for the water hiding in it to turn into tiny drops, and those drops often float low as fog."
    assert ask(p, {"code": 48, "temp": 57}, [[57, 57, True]])["answer"] == cooled
    assert ask(p, {"code": 45, "temp": 57}, [[57, 58.4, True]])["answer"] == cooled   # a dew point above the air temperature is shown as the same number
    assert ask(p, {"code": 45, "temp": 57}, [[57, 53, True]])["id"] == "fog"
    assert ask(p, {"code": 45, "temp": 57}, [[57, 52, True]]) is None                 # too far apart: the story does not fit
    assert ask(p, {"code": 45, "temp": 57}, [[57, None, True]]) is None               # no dew point, no story
    assert ask(p, {"code": 3, "temp": 57}, [[57, 56, True]]) is None                  # close numbers but no fog
    assert "At about 12°" in ask(p, {"code": 45, "temp": 14}, [[14, 12, True]], units="metric")["answer"]
    assert ask(p, {"code": 45, "temp": 14}, [[14, 11, True]], units="metric") is None

    a = ask(p, {"code": 73, "temp": 29, "feels": 29})
    assert a == {"id": "snow", "question": "Why is it snowing and not raining?",
                 "answer": "It is 29°, and water freezes at 32°. In air this cold, the water in the clouds usually falls as snowflakes instead of raindrops."}, a
    assert ask(p, {"code": 71, "temp": 34, "feels": 34})["answer"] == "It is 34° down here, just above freezing at 32°. High up in the clouds it is usually colder, so snowflakes often reach the ground before they melt."
    assert ask(p, {"code": 73, "temp": 38, "feels": 38}) is None
    assert ask(p, {"code": 73, "temp": -2, "feels": -2}, units="metric")["answer"].startswith("It is -2°, and water freezes at 0°.")
    assert "just above freezing at 0°" in ask(p, {"code": 85, "temp": 1.4, "feels": 1}, units="metric")["answer"]
    assert ask(p, {"code": 63, "temp": 29, "feels": 29}) is None                      # rain, not snow
    s.assert_no_console_errors()
    s.close()


@test
def idea_why_explainers_feel_and_wind(browser, base):
    """Feels colder needs cool air, a real gap and some wind; hot and sticky needs warm, damp air; windy needs wind."""
    s, p = demo(browser, base, 20800)
    a = ask(p, {"temp": 31, "feels": 25, "wind": 9})
    assert a == {"id": "colder", "question": "Why does it feel colder than 31°?",
                 "answer": "The air is 31°, but it feels like 25°. The wind is blowing at 9 mph, and moving air usually carries warmth away from your skin."}, a
    assert ask(p, {"temp": 31, "feels": 25, "wind": 3}) is None       # hardly any wind to explain it
    assert ask(p, {"temp": 31, "feels": 29, "wind": 9}) is None       # hardly any gap
    assert ask(p, {"temp": 55, "feels": 49, "wind": 10}) is None      # not cool enough
    assert ask(p, {"temp": 31, "feels": None, "wind": 9}) is None
    assert ask(p, {"temp": -1, "feels": -5, "wind": 15}, units="metric")["answer"].startswith("The air is -1°, but it feels like -5°. The wind is blowing at 15 km/h,")
    assert ask(p, {"code": 73, "temp": 38, "feels": 30, "wind": 12})["id"] == "colder"   # snow too warm for its own story still feels cold

    a = ask(p, {"code": 1, "temp": 88, "feels": 95, "humidity": 78})
    assert a == {"id": "sticky", "question": "Why does it feel hot and sticky?",
                 "answer": "The air is holding a lot of water today: the humidity is 78%. Sweat usually dries slowly in damp air, so 88° feels more like 95°."}, a
    assert ask(p, {"temp": 88, "feels": 95, "humidity": 40}) is None
    assert ask(p, {"temp": 88, "feels": 88, "humidity": 78}) is None
    assert ask(p, {"temp": 74, "feels": 78, "humidity": 90}) is None
    assert ask(p, {"temp": 88, "feels": 95, "humidity": None}) is None
    assert ask(p, {"temp": 31, "feels": 35, "humidity": 70}, units="metric")["id"] == "sticky"

    a = ask(p, {"code": 2, "temp": 59, "feels": 53, "wind": 24, "gusts": 38})
    assert a == {"id": "windy", "question": "Why is it windy?",
                 "answer": "Wind is air on the move. It usually flows from where air is squeezed together to where it is spread out. Right now it is moving at 24 mph, with gusts up to 38 mph."}, a
    assert ask(p, {"wind": 24, "gusts": 24})["answer"].endswith("Right now it is moving at 24 mph.")
    assert ask(p, {"wind": 12, "gusts": 31})["answer"].endswith("Right now it is moving at 12 mph, with gusts up to 31 mph.")
    assert ask(p, {"wind": 39, "gusts": 61}, units="metric")["answer"].endswith("Right now it is moving at 39 km/h, with gusts up to 61 km/h.")
    assert ask(p, {"wind": 10, "gusts": 15}) is None
    assert ask(p, {"wind": 30, "gusts": 45}, units="metric") is None   # 30 km/h is a breeze, not a windy day
    assert ask(p, {"temp": 31, "feels": 20, "wind": 26, "gusts": 40})["id"] == "colder"   # cold and windy: the cold comes first, and the wind is its reason
    s.assert_no_console_errors()
    s.close()


@test
def idea_why_explainers_clear_night_and_quiet(browser, base):
    """A clear night answers only when the forecast really cools before morning. Alerts and freezing rain stay quiet."""
    s, p = demo(browser, base, 20800)
    night = {"code": 0, "isDay": False, "temp": 61, "feels": 61, "cloud": 5}
    a = ask(p, night, [[61, 50, False], [58, 50, False], [55, 50, False], [70, 50, True], [40, 50, False]])
    assert a == {"id": "night", "question": "Why does it get cooler on a clear night?",
                 "answer": "There are no clouds tonight to act like a blanket. Warmth from the ground usually drifts up into the sky, so it may cool from 61° to about 55° by morning."}, a
    assert ask(p, night, [[61, 50, False], [60, 50, False], [59, 50, False], [70, 50, True]]) is None   # hardly cools
    assert ask(p, night, [[61, 50, False], [70, 50, True]]) is None                                     # morning is already here
    assert ask(p, dict(night, cloud=80), [[61, 50, False], [55, 50, False]]) is None
    assert ask(p, dict(night, code=3), [[61, 50, False], [55, 50, False]]) is None
    assert ask(p, dict(night, isDay=True), [[61, 50, True], [55, 50, False]]) is None
    assert "from 16° to about 14°" in ask(p, dict(night, temp=16, feels=16), [[16, 9, False], [14, 9, False]], units="metric")["answer"]
    # The line beside the button is then about the alert or the ice, so there is no "Why?".
    assert ask(p, {"code": 73, "temp": 29, "feels": 29}, alerts=True) is None
    assert ask(p, {"wind": 24, "gusts": 38}, alerts=True) is None
    for code in (56, 57, 66, 67):
        assert ask(p, {"code": code, "temp": 31, "feels": 22, "wind": 14}) is None
    assert ask(p, {"temp": None, "feels": None}) is None
    assert ask(p) is None   # an ordinary mild cloudy day has no story
    s.assert_no_console_errors()
    s.close()


@test
def idea_why_explainers_demo_moods(browser, base):
    """Each of the 10 demo moods gives a sensible answer or none, in °F and in °C, with the sample's own numbers."""
    s, p = demo(browser, base, 20800)
    for units in ("imperial", "metric"):
        out = p.evaluate(MOODS, units)
        assert set(out) == set(DEMO_IDS), sorted(out)
        for mood, want in DEMO_IDS.items():
            a = out[mood]["a"]
            assert (a["id"] if a else None) == want, (units, mood, a)
            if not a:
                continue
            check_words(a)
            t = f"{round(out[mood]['temp'] + 1e-9)}°".replace("-0°", "0°")
            assert want == "windy" or t in a["answer"], (units, mood, t, a)   # the windy answer is about speed, not warmth
            if want in ("colder", "windy"):
                assert f"{round(out[mood]['wind'])} {'mph' if units == 'imperial' else 'km/h'}" in a["answer"], (units, mood, a)
    s.assert_no_console_errors()
    s.close()


@test
def idea_why_explainers_button(browser, base):
    """The button sits under the verdict only when there is an answer. A tap opens it, another tap closes it."""
    s, p = demo(browser, base, 20800)
    st = p.evaluate(STATE)
    assert not st["shown"] and not st["textShown"] and st["text"] == "", st   # sunny: no story, no button
    set_mood(p, "snowy")
    st = p.evaluate(STATE)
    assert st["shown"] and st["label"] == "Why?" and st["open"] == "false" and not st["textShown"], st
    assert st["h"] >= 44 and st["w"] >= 44 and st["below"] and st["inside"], st
    want = p.evaluate("Promise.all([import('./js/why.js'), import('./js/state.js')]).then(([y, m]) => y.whyLine(m.currentWeather()))")
    assert want and want.startswith("Why is it snowing and not raining? It is "), want
    p.click("#whyBtn")
    st = p.evaluate(STATE)
    assert st["open"] == "true" and st["textShown"] and st["text"] == want and st["links"] == 0 and st["textInside"], st
    assert p.get_attribute("#whyText", "aria-live") == "polite" and p.get_attribute("#whyBtn", "aria-controls") == "whyText"
    assert p.evaluate("document.querySelector('#whyText strong').textContent") == "Why is it snowing and not raining?"
    s.shot("idea-why-explainers-open")
    p.click("#whyBtn")
    st = p.evaluate(STATE)
    assert st["shown"] and st["open"] == "false" and not st["textShown"] and st["text"] == "", st
    # Open, then other weather: a new answer starts closed, and weather with no story takes the button away.
    p.click("#whyBtn")
    set_mood(p, "cold")
    st = p.evaluate(STATE)
    assert st["shown"] and st["open"] == "false" and not st["textShown"], st
    p.click("#whyBtn")
    assert p.evaluate(STATE)["text"].startswith("Why does it feel colder than "), p.evaluate(STATE)
    set_mood(p, "cloudy")
    st = p.evaluate(STATE)
    assert not st["shown"] and not st["textShown"] and st["text"] == "", st
    set_mood(p, "stormy")   # the sample alert is the headline here
    st = p.evaluate(STATE)
    assert not st["shown"] and not st["textShown"], st
    s.assert_no_console_errors()
    s.close()


@test
def idea_why_explainers_live_forecast(browser, base):
    """With a real (fixture) forecast the button is there exactly when js/why.js has an answer, in a narrow window too."""
    for width, units in ((390, None), (320, "metric")):
        s = Session(browser, base, places=["pdx", "denver", "lisbon"], width=width, units=units)
        p = s.open()
        want = p.evaluate("Promise.all([import('./js/why.js'), import('./js/state.js')]).then(([y, m]) => y.whyLine(m.currentWeather()))")
        st = p.evaluate(STATE)
        assert st["shown"] == (want is not None) and not st["textShown"], (width, want, st)
        if want:
            p.click("#whyBtn")
            st = p.evaluate(STATE)
            assert st["text"] == want and st["textInside"] and st["inside"], (width, want, st)
        s.assert_no_console_errors()
        s.close()
