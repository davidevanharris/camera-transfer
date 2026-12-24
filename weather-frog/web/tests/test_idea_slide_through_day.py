"""Slide through the day: a sun (a moon at night) on an arc above the scene shows each hour of today, then drifts back to now."""
import re
from harness import test, Session, ROOT
from test_batch4 import demo, SNAP

SLIDE = "window.__wfDaySlide()"
NOW_HOUR = 14   # the fixtures are pinned to 2:20 PM in Portland; daylight there is 7 AM to 5 PM


def hour_x(p, i):
    """Where hour i sits across the page, worked out the way the slider does it."""
    box = p.locator("#daySlide").bounding_box()
    st = p.evaluate(SLIDE)
    return box["x"] + st["pad"] + i / (st["hours"] - 1) * (box["width"] - 2 * st["pad"]), box["y"] + box["height"] / 2


def grab(p):
    st = p.evaluate(SLIDE)
    x, y = hour_x(p, st["at"])
    p.mouse.move(x, y)
    p.mouse.down()


def drag_to(p, i):
    x, y = hour_x(p, i)
    p.mouse.move(x, y, steps=4)


def home(p):
    p.wait_for_function("() => !window.__wfDaySlide().sliding && !window.__wfDaySlide().dragging", timeout=10000)


@test
def day_slider_sits_above_the_scene_at_now(browser, base):
    """The sun waits at this hour, the label says "Now" and the temperature, and the slider is clear of the landscape."""
    s = Session(browser, base, places=["pdx"], day=20803, manual_clock=True)
    p = s.open()
    st = p.evaluate(SLIDE)
    assert st["shown"] and st["hours"] == 24 and st["now"] == NOW_HOUR and st["at"] == NOW_HOUR, st
    assert not st["sliding"] and not st["night"], st
    assert re.fullmatch(r"Now · -?\d+°", st["label"]), st["label"]
    assert st["label"] == "Now · " + p.inner_text("#temp").strip(), (st["label"], p.inner_text("#temp"))
    assert p.inner_text("#daySlideLabel") == st["label"]
    thumb = p.locator("#daySlideThumb")
    assert thumb.get_attribute("role") == "slider" and thumb.get_attribute("aria-label") == "Slide through the day"
    assert thumb.get_attribute("aria-valuenow") == str(NOW_HOUR) and thumb.get_attribute("aria-valuemax") == "23"
    assert re.fullmatch(r"Now, -?\d+ degrees", thumb.get_attribute("aria-valuetext")), thumb.get_attribute("aria-valuetext")
    tb = thumb.bounding_box()
    assert tb["width"] >= 44 and tb["height"] >= 44, tb
    # Outside the scene's touch area: the whole slider ends above the landscape and starts below the header words.
    sl, land, meta = p.locator("#daySlide").bounding_box(), p.locator("#land").bounding_box(), p.locator("#meta").bounding_box()
    assert sl["y"] + sl["height"] <= land["y"] + 0.5, (sl, land)
    assert sl["y"] >= meta["y"] + meta["height"] - 0.5, (sl, meta)
    assert tb["y"] + tb["height"] <= land["y"] + 0.5 and tb["y"] >= sl["y"] - 0.5, (tb, sl, land)
    # The arc is low at both ends of the day and highest in the middle.
    ys = p.evaluate("""async () => { const m = await import('./js/slide-through-day.js'); return [0, 6, 12, 18, 23].map(i => m.arcPoint(i, 24, 358).y); }""")
    assert ys[0] == ys[4] and ys[1] < ys[0] and ys[2] < ys[1] and ys[3] < ys[4], ys
    assert "js/slide-through-day.js" in (ROOT / "sw.js").read_text(encoding="utf-8")
    s.assert_no_console_errors()
    s.close()


@test
def day_slider_drag_shows_each_hour_then_drifts_back(browser, base):
    """Dragging shows that hour's sky, light, temperature and clothes; the animals stay; letting go goes back to now."""
    s = Session(browser, base, places=["pdx"], day=20803, manual_clock=True)
    p = s.open()
    before = p.evaluate(SNAP)
    temp_now, wear_now, title_now = p.inner_text("#temp"), p.inner_text("#wear"), p.inner_text("#h-wear")
    assert title_now == "What to wear now"
    assert not p.evaluate("document.getElementById('landPic').classList.contains('night')")
    grab(p)
    drag_to(p, 19)   # 7 PM: dark
    st = p.evaluate(SLIDE)
    assert st["at"] == 19 and st["sliding"] and st["dragging"] and st["night"], st
    assert re.fullmatch(r"7 PM · -?\d+°", st["label"]), st["label"]
    assert st["label"] == "7 PM · " + p.inner_text("#temp").strip()
    assert p.evaluate("document.getElementById('landPic').classList.contains('night')"), "the light did not change"
    assert p.evaluate("document.getElementById('daySlide').classList.contains('night')"), "the sun did not become a moon"
    assert p.inner_text("#h-wear") == "What to wear at 7 PM"
    assert re.fullmatch(r"7 PM, -?\d+ degrees", p.get_attribute("#daySlideThumb", "aria-valuetext"))
    assert not p.locator("#preview").is_visible(), "the hourly strip's own 'Back to now' line showed"
    # An hour changes the weather in the picture, never the animals or where they stand.
    mid = p.evaluate(SNAP)
    assert mid["key"] == before["key"] and [a["id"] for a in mid["animals"]] == [a["id"] for a in before["animals"]]
    assert [a["x"] for a in mid["animals"]] == [a["x"] for a in before["animals"]], "the animals moved"
    # The scene's mood is the one the forecast gives for that hour.
    want = p.evaluate("""async () => { const st = await import('./js/state.js'), b = await import('./js/brain.js'), d = await import('./js/slide-through-day.js');
      const w = st.currentWeather(), h = d.dayHours(w)[19]; return b.moodFor(h, w.units); }""")
    assert mid["mood"] == want, (mid["mood"], want)
    drag_to(p, 9)   # 9 AM: light again, earlier today
    st = p.evaluate(SLIDE)
    assert st["at"] == 9 and not st["night"] and st["label"].startswith("9 AM · "), st
    assert not p.evaluate("document.getElementById('landPic').classList.contains('night')")
    assert p.inner_text("#h-wear") == "What to wear at 9 AM"
    drag_to(p, 0)
    assert p.evaluate(SLIDE)["at"] == 0 and p.evaluate(SLIDE)["label"].startswith("12 AM · ")
    # Letting go: it drifts back by itself, an hour at a time, and ends at now with everything as it was.
    p.mouse.up()
    first = p.evaluate(SLIDE)
    assert first["sliding"] and not first["dragging"] and first["at"] < NOW_HOUR, first   # still on its way, not jumped
    home(p)
    st = p.evaluate(SLIDE)
    assert st["at"] == NOW_HOUR and st["label"].startswith("Now · ") and not st["night"], st
    assert p.inner_text("#temp") == temp_now and p.inner_text("#h-wear") == title_now and p.inner_text("#wear") == wear_now
    after = p.evaluate(SNAP)
    assert after["mood"] == before["mood"] and after["key"] == before["key"]
    assert not p.evaluate("document.getElementById('landPic').classList.contains('night')")
    s.assert_no_console_errors()
    s.close()


@test
def day_slider_leaves_the_scene_touches_alone(browser, base):
    """A drag on the slider is not a secret spot, not a tap on an animal and not a swipe to the next place."""
    s = Session(browser, base, places=["pdx", "denver"], day=20803, manual_clock=True)
    p = s.open()
    place = p.inner_text("#placeName")
    before = p.evaluate(SNAP)
    grab(p)
    drag_to(p, 2)
    drag_to(p, 22)
    p.mouse.up()
    home(p)
    after = p.evaluate(SNAP)
    assert p.inner_text("#placeName") == place, "the slider changed the place"
    assert after["found"] == before["found"] and after["cmd"] == before["cmd"], "the slider reached a secret spot"
    assert [a["x"] for a in after["animals"]] == [a["x"] for a in before["animals"]], "the animals went somewhere"
    assert not p.locator("dialog[open]").count(), "the slider opened a card"
    s.close()


@test
def day_slider_works_from_the_keyboard(browser, base):
    """Arrow keys move an hour, Home and End go to the ends of today, Escape goes back to now, and so does leaving it."""
    s = Session(browser, base, places=["pdx"], day=20803, manual_clock=True)
    p = s.open()
    p.focus("#daySlideThumb")
    p.keyboard.press("ArrowRight")
    p.keyboard.press("ArrowRight")
    st = p.evaluate(SLIDE)
    assert st["at"] == NOW_HOUR + 2 and st["sliding"] and st["label"].startswith("4 PM · "), st
    assert p.evaluate("document.activeElement.id") == "daySlideThumb", "the slider lost the keyboard"
    assert p.get_attribute("#daySlideThumb", "aria-valuenow") == str(NOW_HOUR + 2)
    p.keyboard.press("ArrowLeft")
    assert p.evaluate(SLIDE)["at"] == NOW_HOUR + 1
    p.keyboard.press("End")
    assert p.evaluate(SLIDE)["at"] == 23 and p.evaluate(SLIDE)["label"].startswith("11 PM · ")
    p.keyboard.press("ArrowRight")
    assert p.evaluate(SLIDE)["at"] == 23, "it left today"
    p.keyboard.press("Home")
    assert p.evaluate(SLIDE)["at"] == 0
    p.keyboard.press("Escape")
    st = p.evaluate(SLIDE)
    assert st["at"] == NOW_HOUR and not st["sliding"] and st["label"].startswith("Now · "), st
    p.keyboard.press("ArrowLeft")
    assert p.evaluate(SLIDE)["sliding"]
    p.evaluate("document.getElementById('daySlideThumb').blur()")
    home(p)
    assert p.evaluate(SLIDE)["at"] == NOW_HOUR
    s.assert_no_console_errors()
    s.close()


@test
def day_slider_is_calm_when_motion_is_reduced_or_still(browser, base):
    """Reduce Motion or a still scene: the hour still shows in words and light, and letting go is simply back at now."""
    for kw in ({"reduced": True}, {"extra_storage": {"wf-calm": True}}):
        s = Session(browser, base, places=["pdx"], day=20803, manual_clock=True, **kw)
        p = s.open()
        before = p.evaluate(SNAP)
        grab(p)
        drag_to(p, 20)
        st = p.evaluate(SLIDE)
        assert st["at"] == 20 and st["label"].startswith("8 PM · ") and st["night"], (kw, st)
        mid = p.evaluate(SNAP)
        assert [(a["x"], a["lift"], a["airborne"]) for a in mid["animals"]] == [(a["x"], a["lift"], a["airborne"]) for a in before["animals"]], (kw, "the animals moved")
        p.mouse.up()
        st = p.evaluate(SLIDE)   # no drifting: it is already there
        assert st["at"] == NOW_HOUR and not st["sliding"] and st["label"].startswith("Now · "), (kw, st)
        assert p.evaluate(SNAP)["mood"] == before["mood"]
        s.close()


@test
def day_slider_in_the_demo_and_before_a_forecast(browser, base):
    """The sample day has a slider too (a moon for the clear-night sample); with no place there is none."""
    s, p = demo(browser, base, 20803)
    st = p.evaluate(SLIDE)
    assert st["shown"] and st["hours"] == 24 and st["now"] == 14 and not st["night"], st
    grab(p)
    drag_to(p, 21)
    st = p.evaluate(SLIDE)
    assert st["at"] == 21 and st["night"] and st["label"].startswith("9 PM · "), st
    assert p.evaluate(SNAP)["mood"] == "clearNight" or p.evaluate("document.getElementById('landPic').classList.contains('night')")
    p.mouse.up()
    home(p)
    assert p.evaluate(SNAP)["mood"] == "sunny"
    s.close()
    s, p = demo(browser, base, 20803, mood="clearNight")
    st = p.evaluate(SLIDE)
    assert st["shown"] and st["now"] == 22 and st["night"] and st["label"].startswith("Now · "), st
    s.close()
    s = Session(browser, base, geo="denied")
    p = s.open(wait_forecast=False)
    p.wait_for_selector("#welcome:not([hidden])")
    assert p.evaluate(SLIDE)["shown"] is False and not p.locator("#daySlide").is_visible()
    s.close()
