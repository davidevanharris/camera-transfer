"""Wind you can see, and the CAMS credit. The Wind tile says what to look for outside (the Beaufort scale in our
own words) and which way the wind is blowing, with an arrow, in both unit systems. At high speeds the words say
only what is seen. Wherever the app lists its data, air quality is credited to CAMS (Copernicus Atmosphere
Monitoring Service) as well as Open-Meteo. The words come from js/wind-you-can-see.js."""
from harness import test, Session
from test_app import visible_text

MOD = "import('./js/wind-you-can-see.js')"
WIND_NOTE = '#tiles .tile:has(h2:text-is("Wind")) small'
CAMS = "Air quality: CAMS (Copernicus Atmosphere Monitoring Service)."


@test
def idea_wind_you_can_see_words(browser, base):
    """The functions behind the words: levels, looks, arrows and the whole note, in mph and km/h."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    looks = p.evaluate(f"{MOD}.then(m => m.WIND_LOOKS)")
    assert len(looks) == 12 and len(set(looks)) == 12, looks
    for line in looks:
        # Short, plain, and only what is seen: nothing that tells anyone what to do, and no alarm.
        assert 3 <= len(line.split()) <= 12 and line[0].isupper() and not line.endswith("."), line
        for word in ("should", "must", "careful", "danger", "indoors", "inside", "avoid", "don't", "do not", "warning", "safe", "hurt", "you need"):
            assert word not in line.lower(), (word, line)
    level = lambda v, u: p.evaluate(f"([v, u]) => {MOD}.then(m => m.windLevel(v, u))", [v, u])
    look = lambda v, u: p.evaluate(f"([v, u]) => {MOD}.then(m => m.windLook(v, u))", [v, u])
    # The first whole speed of each Beaufort level, and the one just below it, in each unit system.
    for units, starts in (("imperial", [1, 4, 8, 13, 19, 25, 32, 39, 47, 55, 64]), ("metric", [1, 6, 12, 20, 29, 39, 50, 62, 75, 89, 103])):
        for i, v in enumerate(starts):
            assert level(v, units) == i + 1, (units, v)
            assert level(v - 1, units) == i, (units, v - 1)
        assert level(0, units) == 0 and level(0.4, units) == 0 and level(400, units) == 11
        assert level(None, units) is None and look(None, units) == ""
    # The words follow the rounded number the tile shows.
    assert level(7.4, "imperial") == 2 and level(7.6, "imperial") == 3
    assert look(9, "imperial") == "Leaves and small twigs keep moving and a light flag flies out"
    assert look(5, "imperial") == look(9, "metric") == "Leaves rustle and you feel it on your face"
    assert look(22, "imperial") == look(35, "metric") == "Small trees sway and little waves form on ponds"
    assert look(0, "metric") == "Smoke goes straight up and leaves stay still"
    assert look(70, "imperial") == "Many trees are blown over"
    # The arrow points the way the wind is going: wind from the west goes to the east.
    arrows = p.evaluate(f"{MOD}.then(m => [0, 45, 90, 135, 180, 225, 270, 315, 350, null].map(d => [m.windArrow(d), m.windFrom(d)]))")
    assert arrows == [["↓", "↓ Blowing from the north"], ["↙", "↙ Blowing from the northeast"], ["←", "← Blowing from the east"],
                      ["↖", "↖ Blowing from the southeast"], ["↑", "↑ Blowing from the south"], ["↗", "↗ Blowing from the southwest"],
                      ["→", "→ Blowing from the west"], ["↘", "↘ Blowing from the northwest"], ["↓", "↓ Blowing from the north"], ["", ""]], arrows
    note = lambda *a: p.evaluate(f"(a) => {MOD}.then(m => m.windNote(...a))", list(a))
    assert note(9, 270, 14, "imperial") == "Leaves and small twigs keep moving and a light flag flies out. → Blowing from the west. Gusts 14 mph."
    assert note(35, 0, 52.4, "metric") == "Small trees sway and little waves form on ponds. ↓ Blowing from the north. Gusts 52 km/h."
    # Still air is not blowing from anywhere. Missing numbers leave their part out and never show as NaN or null.
    assert note(0.3, 270, 2, "imperial") == "Smoke goes straight up and leaves stay still. Gusts 2 mph."
    assert note(12, None, None, "metric") == "Leaves and small twigs keep moving and a light flag flies out."
    assert note(None, 90, None, "imperial") == "← Blowing from the east."
    assert note(None, None, None, "imperial") == ""
    s.assert_no_console_errors()
    s.close()


@test
def idea_wind_you_can_see_tile(browser, base):
    """The Wind tile, in mph and then in km/h, and at a place whose feed has no wind direction."""
    s = Session(browser, base, places=["pdx"], units="imperial")
    p = s.open()
    # The fixture: 9.9 mph from 240 degrees, gusts 16.8 mph.
    assert visible_text(p, '#tiles .tile:has(h2:text-is("Wind")) b') == "10 mph"
    assert visible_text(p, WIND_NOTE) == "Leaves and small twigs keep moving and a light flag flies out. ↗ Blowing from the southwest. Gusts 17 mph."
    # The arrow is a picture: screen readers skip it and read the direction word.
    arrow = p.locator(WIND_NOTE + " .windarrow")
    assert arrow.count() == 1 and arrow.inner_text() == "↗" and arrow.get_attribute("aria-hidden") == "true"
    assert "From the southwest" not in visible_text(p, "#tiles")
    s.shot("idea-wind-you-can-see-imperial")
    p.click("#t-places")
    p.click("#openSettings")
    p.check("input[value=metric]")
    p.click("#t-forecast")
    p.wait_for_function("document.getElementById('temp').textContent === '16°'")
    # The same wind in km/h (15.9, gusts 27.0) gives the same words.
    assert visible_text(p, '#tiles .tile:has(h2:text-is("Wind")) b') == "16 km/h"
    assert visible_text(p, WIND_NOTE) == "Leaves and small twigs keep moving and a light flag flies out. ↗ Blowing from the southwest. Gusts 27 km/h."
    assert p.locator(WIND_NOTE + " .windarrow").count() == 1
    s.assert_no_console_errors()
    s.close()
    s = Session(browser, base, places=["lisbon"], units="metric")
    p = s.open()
    # The fixture: 11.1 km/h, no direction, gusts 18.8 km/h.
    assert visible_text(p, WIND_NOTE) == "Leaves rustle and you feel it on your face. Gusts 19 km/h."
    assert p.locator(WIND_NOTE + " .windarrow").count() == 0
    tiles = visible_text(p, "#tiles")
    assert "NaN" not in tiles and "null" not in tiles and "undefined" not in tiles
    s.assert_no_console_errors()
    s.close()


@test
def idea_wind_you_can_see_windy_day(browser, base):
    """A windy sample day (24 mph from the northeast) says what is seen, and nothing about what to do."""
    s = Session(browser, base, demo=True, units="imperial")
    p = s.open()
    p.click("[data-mood=windy]")
    p.wait_for_function("/Small trees sway/.test(document.getElementById('tiles').textContent)")
    assert visible_text(p, WIND_NOTE).startswith("Small trees sway and little waves form on ponds. ↙ Blowing from the northeast. Gusts ")
    s.assert_no_console_errors()
    s.close()


@test
def idea_wind_you_can_see_cams_credit(browser, base):
    """Air quality is credited to CAMS as well as Open-Meteo, in the same words, wherever the web app lists its data."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    assert p.evaluate(f"{MOD}.then(m => m.CAMS_CREDIT)") == CAMS
    # Under the forecast.
    credit = visible_text(p, "#credit")
    assert CAMS in credit and "Open-Meteo" in credit and "RainViewer" in credit and "US National Weather Service" in credit, credit
    # It is words only: no new link for a child to follow.
    assert p.locator("#credit a").count() == 3
    # Under the map.
    p.click("#t-radar")
    rcredit = p.inner_text(".rcredit")
    assert CAMS in rcredit and "Temperature, wind and air quality: Open-Meteo (CC BY 4.0)" in rcredit, rcredit
    # In Settings, under "Weather data".
    p.click("#t-places")
    p.click("#openSettings")
    assert visible_text(p, "#camsCredit") == CAMS
    line = p.locator("p:has(#camsCredit)").inner_text()
    assert line.startswith("Forecast, air quality and pollen: Open-Meteo, licensed CC BY 4.0."), line
    s.close()
