"""Weather near the animals' home right now: one line under "Meet today's animals", for example
"Near the home of the Himalayan red panda in the Himalaya it is 3° and snowing. It is night there. Here it is 16° and cloudy."
Every landscape has a point (lat, lon, one decimal) and a few words for where it is. The app makes one small
Open-Meteo request for that point, keeps the answer for one hour, and shows nothing at all if no answer comes.
Sample data (the demo) never asks. The fixture answers are in fixtures/home-weather.json (see home_fixture.py)."""
import json, re
from urllib.parse import urlparse, parse_qs
from harness import test, Session, ROOT
import home_fixture

LANDS = json.load(open(ROOT / "data" / "landscapes.json", encoding="utf-8"))
ANIMALS = json.load(open(ROOT / "data" / "animals.json", encoding="utf-8"))
LIB = "import('./js/animal-home-weather.js')"
SOURCE = "Weather near the animals' home: Open-Meteo."
SHOWN = "() => window.__wfHomeWeather && window.__wfHomeWeather().shown"
# Day numbers (see test_batch4.PINNED and the turn order): 20814 is the Himalaya with the red panda alone;
# 20803 is the gum tree forest with two koalas.
HIMALAYA, EUCALYPT = 20814, 20803


def home_requests(s):
    out = []
    for u in s.api.requests:
        p = urlparse(u)
        q = {k: v[0] for k, v in parse_qs(p.query).items()}
        if home_fixture.is_home_request(p.netloc, q):
            out.append(q)
    return out


def wait_for_home_request(s, p, n=1):
    for _ in range(200):
        if len(home_requests(s)) >= n:
            return
        p.wait_for_timeout(50)
    raise AssertionError(f"expected {n} home weather request(s), saw {len(home_requests(s))}")


@test
def idea_animal_home_weather_points(browser=None, base=None):
    """Each of the 20 landscapes has a point on the map, rounded to one decimal, and words for where it is."""
    assert len(LANDS) == 20
    for l in LANDS:
        assert isinstance(l.get("lat"), float) and isinstance(l.get("lon"), float), l["id"]
        assert -60 <= l["lat"] <= 60 and -180 <= l["lon"] <= 180, l["id"]
        assert round(l["lat"], 1) == l["lat"] and round(l["lon"], 1) == l["lon"], l["id"]
        assert re.match(r"^(in|on) \S", l.get("near", "")) and not l["near"].endswith("."), l["id"]
    # Spot checks against the place each entry names: hemisphere and rough position.
    by = {l["id"]: l for l in LANDS}
    assert by["himalaya"]["lat"] > 26 and 80 < by["himalaya"]["lon"] < 96
    assert by["patagonia"]["lat"] < -38 and by["patagonia"]["lon"] < -60
    assert by["eucalypt"]["lat"] < -20 and by["eucalypt"]["lon"] > 140
    assert by["palmyra"]["lon"] < -160 and 5 < by["palmyra"]["lat"] < 7
    assert 36 < by["sfpeninsula"]["lat"] < 38.5 and by["sfpeninsula"]["lon"] < -121
    assert 56 < by["roundisland"]["lon"] < 59 and by["roundisland"]["lat"] < -19
    assert len({(l["lat"], l["lon"]) for l in LANDS}) == 20


@test
def idea_animal_home_weather_words(browser, base):
    """The sentence: 'near', whole numbers, plain weather words, day or night there, then here."""
    s = Session(browser, base, demo=True)
    p = s.open()
    r = p.evaluate(LIB + """.then(async (m) => { const a = await import('./js/animals.js');
      const land = (id) => a.landscapeById(id), an = (id) => a.animalById(id);
      return {
        deg: [3.2, 2.5, -2.5, -0.4, 0, -3.6, 79.7, null].map(m.homeDeg),
        sky: [[0, true], [0, false], [1, null], [2, true], [3, true], [45, true], [53, true], [63, false], [81, true], [73, false], [86, true], [95, true], [null, true]].map(([c, d]) => m.skyWord(c, d)),
        names: Object.fromEntries(a.ANIMALS.map((x) => [x.id, m.nameInSentence(x.common)])),
        one: m.homeSentence(land('himalaya'), [an('panda-red')], { temp: 3.2, code: 73, isDay: false }, { temp: 12.4, code: 3, isDay: true }),
        two: m.homeSentence(land('eucalypt'), [an('koala-nsw'), an('koala-qld')], { temp: 26.5, code: 0, isDay: true }, { temp: 15.7, code: 61, isDay: true }),
        noHere: m.homeSentence(land('palmyra'), [an('sihek')], { temp: 28, code: 2, isDay: null }, null),
        hereGap: m.homeSentence(land('hawaii'), [an('alala')], { temp: 19, code: 45, isDay: true }, { temp: null, code: 3, isDay: true }),
        none: [m.homeSentence(land('himalaya'), [an('panda-red')], null, { temp: 1, code: 3 }), m.homeSentence(land('himalaya'), [an('panda-red')], { temp: null, code: 3 }, { temp: 1, code: 3 }),
               m.homeSentence(land('himalaya'), [an('panda-red')], { temp: 3, code: null }, { temp: 1, code: 3 })],
        norm: [m.normaliseHome({ current: { temperature_2m: 3.2, weather_code: 73, is_day: 0, precipitation: 0.4 } }), m.normaliseHome({ current: { temperature_2m: 3.2 } }), m.normaliseHome({}), m.normaliseHome(null),
               m.normaliseHome({ current: { temperature_2m: 20, weather_code: 1 } })],
        fresh: [m.homeFresh({ at: 1000, there: { temp: 1, code: 1 } }, 1000 + m.HOME_TTL - 1), m.homeFresh({ at: 1000, there: { temp: 1, code: 1 } }, 1000 + m.HOME_TTL),
                m.homeFresh({ at: 5000, there: { temp: 1, code: 1 } }, 1000), m.homeFresh(null, 1000), m.homeFresh({ at: 1000 }, 1001)],
        ttl: m.HOME_TTL, source: m.HOME_SOURCE,
        all: a.LANDSCAPES.map((l) => m.homeSentence(l, l.animals.slice(0, 1).map(an), { temp: 20, code: 3, isDay: true }, { temp: 10, code: 3, isDay: true })),
      }; })""")
    assert r["deg"] == ["3°", "3°", "−3°", "0°", "0°", "−4°", "80°", ""], r["deg"]
    assert r["sky"] == ["sunny", "clear", "sunny", "partly cloudy", "cloudy", "foggy", "drizzling", "raining", "raining", "snowing", "snowing", "stormy", "cloudy"], r["sky"]
    assert r["one"] == "Near the home of the Himalayan red panda in the Himalaya it is 3° and snowing. It is night there. Here it is 12° and cloudy."
    assert r["two"] == "Near the home of today's animals in eastern Australia it is 27° and sunny. It is day there. Here it is 16° and raining."
    assert r["noHere"] == "Near the home of the sihek on Palmyra Atoll it is 28° and partly cloudy."
    assert r["hereGap"] == "Near the home of the ʻalalā in Hawaiʻi it is 19° and foggy. It is day there."
    assert r["none"] == ["", "", ""]
    assert r["norm"] == [{"temp": 3.2, "code": 73, "isDay": False, "precip": 0.4}, None, None, None, {"temp": 20, "code": 1, "isDay": None, "precip": None}], r["norm"]
    assert r["fresh"] == [True, False, False, False, False] and r["ttl"] == 3600 * 1000
    assert r["source"] == SOURCE
    # Names inside a sentence: the bracketed second name is left out, a plain first word is lower case, a place name keeps its capital.
    n = r["names"]
    assert set(n) == {a["id"] for a in ANIMALS}
    assert n["panda-giant"] == "giant panda" and n["bat-painted"] == "painted bat" and n["snake-kingcobra"] == "king cobra"
    assert n["koala-joey"] == "koala mother with joey" and n["bat-flyingfox"] == "grey-headed flying-fox" and n["alala"] == "ʻalalā"
    assert n["snake-sfgarter"] == "San Francisco garter snake" and n["capy-guineapig"] == "Santa Catarina's guinea pig" and n["panda-qinling"] == "Qinling panda"
    for a in ANIMALS:
        t = n[a["id"]]
        assert t and "(" not in t and t.lower() == re.sub(r"\s*\([^)]*\)", "", a["common"]).strip().lower(), (a["id"], t)
    # Every landscape makes a whole sentence that starts with "Near" and never talks about danger.
    assert len(r["all"]) == 20
    for t in r["all"]:
        assert t.startswith("Near the home of the ") and " it is 20° and cloudy. It is day there. Here it is 10° and cloudy." in t, t
        assert not re.search(r"danger|threat|risk|because|climate|safe|\d\.\d", t, re.I), t
    s.assert_no_console_errors()
    s.close()


@test
def idea_animal_home_weather_line(browser, base):
    """With a real place: one small request for the landscape's point, the line under the animals, and a saved copy for an hour."""
    s = Session(browser, base, places=["pdx"], units="metric", day=HIMALAYA)
    p = s.open()
    p.wait_for_function(SHOWN)
    want = "Near the home of the Himalayan red panda in the Himalaya it is 3° and snowing. It is night there. Here it is 16° and cloudy."
    assert p.inner_text("#homeWxText") == want
    assert p.evaluate("window.__wfHomeWeather()") == {"shown": True, "text": want, "land": "himalaya"}
    line = p.locator("#homeWx")
    assert line.is_visible() and SOURCE in line.inner_text()
    # It sits inside the "Meet today's animals" card, after the animals, and has no link or button in it.
    assert p.evaluate("(() => { const c = document.getElementById('meetCard'), l = document.getElementById('homeWx'); return l.parentElement === c && !!(document.getElementById('meetList').compareDocumentPosition(l) & 4); })()")
    assert p.locator("#homeWx a, #homeWx button").count() == 0
    assert p.locator("#meetList .meetrow").count() == 1 and "Himalayan red panda" in p.inner_text("#meetList")
    # Exactly one request, for the landscape's point only (one decimal), in the chosen units. Nothing about the person's own place.
    reqs = home_requests(s)
    assert len(reqs) == 1, reqs
    q = reqs[0]
    assert q["latitude"] == "27.1" and q["longitude"] == "88.1" and q["timezone"] == "auto" and q["temperature_unit"] == "celsius", q
    assert q["current"] == "temperature_2m,weather_code,is_day,precipitation"
    assert set(q) == {"latitude", "longitude", "current", "timezone", "temperature_unit", "precipitation_unit"}, q
    # Drawing the Forecast again does not ask again.
    p.evaluate("import('./js/forecast.js').then(async (f) => { const st = await import('./js/state.js'); for (let i = 0; i < 5; i++) f.renderScene(st.currentWeather()); })")
    p.wait_for_timeout(200)
    assert len(home_requests(s)) == 1
    # Opening the app again within the hour uses the saved copy.
    saved = p.evaluate("JSON.parse(localStorage.getItem('wf-home:himalaya-metric'))")
    assert saved["there"] == {"temp": 3.2, "code": 73, "isDay": False, "precip": 0.4} and isinstance(saved["at"], (int, float)), saved
    p.reload()
    p.wait_for_function(SHOWN)
    assert p.inner_text("#homeWxText") == want and len(home_requests(s)) == 1
    # After an hour the saved copy is too old: the app asks once more.
    p.evaluate("(() => { const k = 'wf-home:himalaya-metric', v = JSON.parse(localStorage.getItem(k)); v.at -= 61 * 60 * 1000; localStorage.setItem(k, JSON.stringify(v)); })()")
    p.reload()
    p.wait_for_function(SHOWN)
    wait_for_home_request(s, p, 2)
    assert len(home_requests(s)) == 2 and p.inner_text("#homeWxText") == want
    s.shot("idea-animal-home-weather")
    s.assert_no_console_errors()
    s.close()


@test
def idea_animal_home_weather_several_animals_and_units(browser, base):
    """Two koalas today: 'today's animals'. The numbers follow the chosen units, and a day's other landscape replaces the line."""
    s = Session(browser, base, places=["pdx"], units="imperial", day=EUCALYPT)
    p = s.open()
    p.wait_for_function(SHOWN)
    assert p.inner_text("#homeWxText") == "Near the home of today's animals in eastern Australia it is 80° and sunny. It is day there. Here it is 60° and cloudy."
    q = home_requests(s)[0]
    assert q["latitude"] == "-31.4" and q["longitude"] == "152.9" and q["temperature_unit"] == "fahrenheit", q
    # Another day brings another landscape: the old line goes at once and the new one comes with its own request.
    p.evaluate("""async (d) => { window.__wfDay = d; const f = await import('./js/forecast.js'), st = await import('./js/state.js'); f.renderScene(st.currentWeather()); }""", 20801)
    p.wait_for_function("() => window.__wfHomeWeather().shown && window.__wfHomeWeather().land === 'patagonia'")
    assert p.inner_text("#homeWxText") == "Near the home of the Patagonian mara in Patagonia it is 26° and clear. It is night there. Here it is 60° and cloudy."
    assert len(home_requests(s)) == 2
    # Only the newest answer is kept on the device.
    assert p.evaluate("Object.keys(localStorage).filter((k) => k.startsWith('wf-home:'))") == ["wf-home:patagonia-imperial"]
    s.assert_no_console_errors()
    s.close()


@test
def idea_animal_home_weather_hidden_when_no_answer(browser, base):
    """No answer, or an answer without the numbers: the line is simply not there, and the rest of the Forecast is as usual."""
    for flag in ("home", "home-empty"):
        s = Session(browser, base, places=["pdx"], units="metric", day=HIMALAYA)
        s.api.fail.add(flag)
        p = s.open()
        wait_for_home_request(s, p)
        p.wait_for_timeout(400)
        assert p.evaluate("window.__wfHomeWeather()") == {"shown": False, "text": "", "land": "himalaya"}, flag
        assert not p.locator("#homeWx").is_visible(), flag
        assert p.evaluate("getComputedStyle(document.getElementById('homeWx')).display") == "none"
        assert p.evaluate("localStorage.getItem('wf-home:himalaya-metric')") is None
        # The card is as it was: the animal, its sentence and its button; no error words anywhere on the Forecast.
        assert p.locator("#meetList .meetrow").count() == 1 and p.locator("#meetCard .learnbtn").is_visible()
        assert p.inner_text("#temp") == "16°"
        assert not re.search(r"couldn't|could not|failed|error|try again", p.inner_text("#meetCard"), re.I)
        s.assert_no_console_errors(allow=("Failed to load resource",))
        s.close()


@test
def idea_animal_home_weather_sample_data_never_asks(browser, base):
    """The demo (sample data) and a first run with no place make no request and show no line."""
    s = Session(browser, base, demo=True, day=HIMALAYA)
    p = s.open()
    p.wait_for_timeout(300)
    assert p.evaluate("window.__wfHomeWeather()")["shown"] is False
    assert p.locator("#homeWx").count() == 0 or not p.locator("#homeWx").is_visible()
    assert not s.api.requests, s.api.requests
    s.assert_no_console_errors()
    s.close()
    s = Session(browser, base, day=HIMALAYA)
    p = s.open(wait_forecast=False)
    p.wait_for_selector("#welcome:not([hidden]) .welcome")
    p.wait_for_timeout(300)
    assert p.evaluate("window.__wfHomeWeather()")["shown"] is False
    assert not home_requests(s), s.api.requests
    s.close()
    # A saved forecast shown while the weather service is not answering does not ask either.
    s = Session(browser, base, places=["pdx"], units="metric", day=HIMALAYA)
    s.api.fail.add("forecast")
    p = s.open()
    p.wait_for_timeout(400)
    assert not home_requests(s), s.api.requests
    assert p.evaluate("window.__wfHomeWeather()")["shown"] is False
    s.close()
