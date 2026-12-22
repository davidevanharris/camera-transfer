"""Batch 2 tests: animal card, library ticks, what to wear now, day-sheet activities, right-now comparison,
your own activities, forecast order, first-run welcome, stargazing tile, and keyboard use of each."""
import json, re
from harness import test, Session, PLACES

def text(p, sel):
    return p.locator(sel).inner_text()


def focus_id(p):
    return p.evaluate("document.activeElement.id || document.activeElement.dataset.id || document.activeElement.dataset.animal || ''")


# ---------------- 1. Animal card (now the Learn more screen) ----------------
@test
def animal_card(browser, base):
    s = Session(browser, base, places=["pdx"], day=20805)  # Thai forest: painted bat and king cobra
    p = s.open()
    ids = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.dataset.id)")
    assert ids == ["bat-painted", "snake-kingcobra"], ids
    # Tapping the animal itself makes it hop and opens nothing.
    first = p.locator("#animals .critter").first
    first.click(force=True)
    assert "hop" in first.get_attribute("class")
    assert not p.locator("dialog#sheet[open]").count()
    # Tapping a name tag opens the Learn more screen.
    tag = p.locator("#tags .tag").first
    tid = tag.get_attribute("data-card")
    tag.click()
    p.wait_for_selector("dialog#sheet.learnsheet[open]")
    sp = p.evaluate(f"""(async () => {{ const m = await import('./js/animals.js'); return m.SPECIES.find(s => s.id === {json.dumps(tid)}); }})()""")
    assert text(p, "#sheetTitle") == sp["common"]
    body = text(p, "#sheetBody")
    assert sp["latin"] in body, body
    assert p.locator("#sheetBody .aname .sr").text_content().startswith(sp["common"])
    assert text(p, "#sheetBody .agroup") == "Tropical forest, Thailand"
    # The six natural behaviours replace the old outfits grid.
    assert p.locator("#sheetBody .outfits").count() == 0
    assert p.locator("#sheetBody .behaviours li").count() == 6
    # Portland is cloudy now in the fixture: no accessory, the animal is simply resting, as in the scene.
    assert "resting. Learn more" in p.get_attribute("#animals .critter >> nth=0", "aria-label")
    assert p.get_attribute("#sheetBody .asprite", "aria-label").endswith(", resting")
    s.shot("40-animal-card")
    p.keyboard.press("Escape")
    p.wait_for_selector("dialog#sheet:not([open])", state="attached")
    # Keyboard: Tab to an animal and press Enter -> Learn more; Escape -> focus back on the animal.
    crit = p.locator(f'#animals .critter[data-id="{ids[0]}"]')
    crit.focus()
    p.keyboard.press("Enter")
    p.wait_for_selector("dialog#sheet[open]")
    assert crit.get_attribute("aria-label").endswith("Learn more")
    p.keyboard.press("Escape")
    p.wait_for_selector("dialog#sheet:not([open])", state="attached")
    p.wait_for_function(f"document.activeElement.dataset.id === {json.dumps(ids[0])}")
    s.assert_no_console_errors()
    s.close()
    # Very narrow screens list the animals in the sheet; those rows open the screen too.
    s = Session(browser, base, places=["pdx"], width=195, height=700)
    p = s.open()
    p.click("#meetList [data-learn] >> nth=0")
    p.wait_for_selector("dialog#sheet[open]")
    assert p.locator("#sheetBody .behaviours li").count() == 6
    s.assert_no_console_errors()
    s.close()


# ---------------- 2. Animal library with ticks ----------------
@test
def animal_library_met(browser, base):
    s = Session(browser, base, places=["pdx"], day=20803)  # Gum tree forest: two koalas
    p = s.open()
    seen = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.dataset.id)")
    stored = p.evaluate("JSON.parse(localStorage.getItem('wf-met'))")
    assert sorted(stored) == sorted(seen), (stored, seen)
    # Previewing another hour changes the weather, not the animals.
    p.click("#strip .hour[data-i='5']")
    seen2 = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.dataset.id)")
    assert seen2 == seen
    p.click("#t-places"); p.click("#openSettings")
    assert p.locator("#library [data-animal]").count() == 32
    # Grouped by landscape: 20 headings, each animal under the place it lives.
    heads = p.eval_on_selector_all("#library .grouphead", "els => els.map(e => e.textContent)")
    assert len(heads) == 20 and "Gum tree forest, Australia" in heads, heads
    grp = p.evaluate("[...document.querySelectorAll('#library .grouphead')].find(h => h.textContent === 'Gum tree forest, Australia').nextElementSibling.querySelectorAll('[data-animal]').length")
    assert grp == 5, grp
    ticked = p.eval_on_selector_all("#library [data-animal]", "els => els.filter(e => e.querySelector('.met').textContent === '✓').map(e => e.dataset.animal)")
    assert sorted(ticked) == sorted(set(seen)), ticked
    assert re.match(r"You've met \d+ of 32 animals on this device", text(p, "#metCount"))
    first = ticked[0]
    assert p.get_attribute(f'#library [data-animal="{first}"]', "aria-label").endswith(", met")
    # Keyboard: focus a row, Enter opens the screen, Escape returns focus to the row.
    row = p.locator(f'#library [data-animal="{first}"]')
    row.focus()
    p.keyboard.press("Enter")
    p.wait_for_selector("dialog#sheet[open]")
    assert p.locator("#sheetBody .behaviours li").count() == 6
    s.shot("41-library")
    p.keyboard.press("Escape")
    p.wait_for_function(f"document.activeElement.dataset.animal === {json.dumps(first)}")
    s.assert_no_console_errors()
    s.close()
    # Storage that throws must not break anything.
    s = Session(browser, base, places=["pdx"])
    s.ctx.add_init_script("Storage.prototype.setItem = function() { throw new Error('quota'); };")
    p = s.open()
    assert p.locator("#animals .critter").count() >= 1
    s.close()


# ---------------- 3. What to wear now ----------------
@test
def what_to_wear_card(browser, base):
    s = Session(browser, base, places=["pdx"], extra_storage={"wf-favs": ["walk"]})
    p = s.open()
    assert text(p, "#h-wear") == "What to wear now"
    assert text(p, "#wearCard .foot") == "For a walk outside. These are ideas from the forecast."
    # Under the pinned activities.
    order = p.eval_on_selector_all("#forecastBody > *", "els => els.filter(e => !e.hidden).map(e => e.id)")
    assert order.index("favs") + 1 == order.index("wearCard"), order
    items = p.eval_on_selector_all("#wear li", "els => els.map(e => e.textContent.replace('✓', ''))")
    expect = p.evaluate("""(async () => { const P = await import('./js/planner.js'); const B = await import('./js/brain.js'); const S = (await import('./js/state.js')).currentWeather();
      return P.outfit(P.act('walk'), B.upcoming(S, 1)[0], S.units); })()""")
    assert items == expect, (items, expect)
    # Previewing an hour changes the title and uses that hour.
    p.click("#strip .hour[data-i='5']")
    assert text(p, "#h-wear") == "What to wear at 7 PM", text(p, "#h-wear")
    expect5 = p.evaluate("""(async () => { const P = await import('./js/planner.js'); const B = await import('./js/brain.js'); const S = (await import('./js/state.js')).currentWeather();
      return P.outfit(P.act('walk'), B.upcoming(S, 24)[5], S.units); })()""")
    assert p.eval_on_selector_all("#wear li", "els => els.map(e => e.textContent.replace('✓', ''))") == expect5
    assert any("Rain jacket" in x for x in expect5), expect5
    # Keyboard scrub (arrow keys) updates it too.
    p.keyboard.press("ArrowRight")
    assert text(p, "#h-wear") == "What to wear at 8 PM"
    s.shot("42-wear-preview")
    p.click("#previewBack")
    assert text(p, "#h-wear") == "What to wear now"
    s.assert_no_console_errors()
    s.close()


# ---------------- 4. Day sheet: best activities ----------------
@test
def day_sheet_best_activities(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    p.click("#days .day >> nth=1")
    p.wait_for_selector("dialog#sheet[open]")
    assert text(p, "#h-daybest") == "Best activities"
    n = p.locator("#sheetBody .dayact").count()
    assert 1 <= n <= 3, n
    rows = p.eval_on_selector_all("#sheetBody .dayact", "els => els.map(e => e.innerText)")
    for r in rows:
        assert re.search(r"\d{1,2} (AM|PM) to \d{1,2} (AM|PM)", r) and re.search(r"Great|Good|Fair", r), r
    assert p.locator("#sheetBody table.hrs tbody tr").count() == 24
    s.shot("43-day-sheet-best", full=False)
    act_id = p.get_attribute("#sheetBody .dayact >> nth=0", "data-plan-act")
    name = p.locator("#sheetBody .dayact >> nth=0").inner_text().split("\n")[0]
    # Keyboard: focus the first activity and press Enter.
    p.focus("#sheetBody .dayact >> nth=0")
    p.keyboard.press("Enter")
    p.wait_for_selector("#planDetail:not([hidden])")
    assert not p.locator("dialog#sheet[open]").count()
    assert name in text(p, "#planTitle"), (name, text(p, "#planTitle"))
    assert p.evaluate("document.activeElement.id") == "planTitle"
    assert act_id
    s.assert_no_console_errors()
    s.close()


# ---------------- 5. Right now, all places ----------------
def many_places(n):
    base = [PLACES["pdx"], PLACES["denver"], PLACES["lisbon"]]
    out = []
    for i in range(n):
        b = dict(base[i % 3])
        if i >= 3:
            b["id"] = f"{b['id']}-{i}"
            b["name"] = f"{b['name']} {i // 3 + 1}"
            b["lat"] += 0.05 * i
        out.append(b)
    return out


@test
def right_now_all_places(browser, base):
    for n in (1, 2, 8):
        s = Session(browser, base, width=320, height=700, extra_storage={"wf-places": many_places(n), "wf-sel": 0})
        p = s.open()
        p.click("#t-places")
        p.wait_for_function(f"document.querySelectorAll('#rightNow tbody tr').length === {n} && !/Loading/.test(document.getElementById('rightNow').textContent)", timeout=10000)
        rows = p.eval_on_selector_all("#rightNow tbody tr", "els => els.map(e => e.innerText)")
        for r in rows:
            assert re.search(r"-?\d+°", r) and re.search(r"\d+%|–", r), r
        heads = p.eval_on_selector_all("#rightNow thead th", "els => els.map(e => e.textContent)")
        assert heads == ["Place", "Now", "Rain today"], heads
        ov = p.evaluate("""() => { const t = document.querySelector('#rightNow table'), g = document.getElementById('rightNow');
          return {page: document.documentElement.scrollWidth > innerWidth + 0.5, table: t.getBoundingClientRect().right > g.getBoundingClientRect().right + 0.5,
                  cells: [...t.querySelectorAll('th,td')].some(c => c.scrollWidth > c.clientWidth + 1)}; }""")
        assert not any(ov.values()), (n, ov)
        if n == 1:
            assert "Add more places" in text(p, "#rightNow")
        s.shot(f"44-right-now-320-{n}")
        s.assert_no_console_errors()
        s.close()
    # A place whose forecast can't load says so, and never shows sample weather.
    s = Session(browser, base, width=320, height=700, places=["pdx", "lisbon"])
    p = s.open()
    s.api.fail.add("forecast")
    p.click("#t-places")
    p.wait_for_function("!/Loading/.test(document.getElementById('rightNow').textContent)", timeout=10000)
    rows = p.eval_on_selector_all("#rightNow tbody tr", "els => els.map(e => e.innerText)")
    assert re.search(r"\d+°", rows[0]) and "Not available" in rows[1], rows
    s.assert_no_console_errors(allow=("Failed to load resource",))
    s.close()


# ---------------- 6. Your own activities ----------------
@test
def custom_activity(browser, base):
    s = Session(browser, base, places=["pdx"], units="imperial")
    p = s.open()
    p.click("#t-plan")
    # Keyboard only: focus the button, Enter, type, Tab through, Enter to save.
    p.focus("#addCustom")
    p.keyboard.press("Enter")
    p.wait_for_selector("dialog#sheet[open] #customForm")
    assert p.evaluate("document.activeElement.id") == "cName"
    assert "(°F)" in text(p, "#customForm legend >> nth=0")
    p.keyboard.press("Enter")  # empty name -> error
    assert text(p, "#cErr") == "Give the activity a name."
    p.keyboard.type("Evening stroll")
    p.keyboard.press("Tab"); p.keyboard.press("ControlOrMeta+a"); p.keyboard.type("55")
    p.keyboard.press("Tab"); p.keyboard.press("ControlOrMeta+a"); p.keyboard.type("50")
    p.keyboard.press("Enter")
    assert text(p, "#cErr") == "The first temperature must be lower than the second."
    p.fill("#cHi", "70")
    p.check("#customForm input[name=rain][value=lot]")
    p.check("#customForm input[name=day][value=no]")
    s.shot("45-custom-form")
    p.focus("#cHi"); p.keyboard.press("Enter")
    p.wait_for_selector("dialog#sheet:not([open])", state="attached")
    stored = p.evaluate("JSON.parse(localStorage.getItem('wf-custom'))")
    assert len(stored) == 1 and stored[0]["name"] == "Evening stroll" and stored[0]["lo"] == 55 and stored[0]["hi"] == 70 and stored[0]["rain"] == "lot" and stored[0]["day"] is False, stored
    own = text(p, "#planList .group[aria-labelledby=gh-own]")
    assert "Evening stroll" in own and "55° to 70°, rain matters a lot, day or night" in own, own
    cid = stored[0]["id"]
    assert p.evaluate("document.activeElement.dataset.openact") == cid
    # Shown with the others.
    if p.locator("#showAllActs").count():
        p.click("#showAllActs")
    assert p.locator("#planList .actrow").count() == 27
    assert "Your own" in p.locator(f'#planList .actrow[data-act="{cid}"]').inner_text()
    s.shot("46-plan-with-custom", full=True)
    p.click(f'#planList .actrow[data-act="{cid}"]')
    assert "Evening stroll" in text(p, "#planTitle")
    assert "What to wear and bring" in text(p, "#planDetail")
    p.keyboard.press("Escape")
    # Units follow the app setting.
    p.click("#t-places"); p.click("#openSettings"); p.check("input[value=metric]")
    p.click("#t-plan")
    p.wait_for_function("/13° to 21°/.test(document.getElementById('planList').textContent)")
    p.click("#addCustom")
    assert "(°C)" in text(p, "#customForm legend >> nth=0")
    p.click("#sheetClose")
    # Survives a reload, then delete.
    p.reload(); p.wait_for_selector("#strip .hour"); p.click("#t-plan")
    p.focus(f'[data-delcustom="{cid}"]')
    assert p.get_attribute(f'[data-delcustom="{cid}"]', "aria-label") == "Delete Evening stroll"
    p.keyboard.press("Enter")
    assert p.locator(f'[data-act="{cid}"]').count() == 0
    assert p.evaluate("JSON.parse(localStorage.getItem('wf-custom'))") == []
    assert p.evaluate("document.activeElement.id") == "addCustom"
    s.assert_no_console_errors()
    s.close()


# ---------------- 7. Forecast order ----------------
@test
def forecast_order(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    order = lambda: p.eval_on_selector_all("#forecastBody > *", "els => els.map(e => e.id).filter(Boolean)")
    o = order()
    assert o.index("meetCard") < o.index("wearCard") < o.index("next2Card") < o.index("hourlyCard") < o.index("daysCard") < o.index("uvCard"), o
    p.click("#t-places"); p.click("#openSettings")
    names = lambda: p.eval_on_selector_all("#orderList .row", "els => els.map(e => e.textContent)")
    usual = ["Meet today's animals", "Your activities", "What to wear", "Next 2 hours", "Hourly", "14 days", "Details"]
    assert names() == usual, names()
    # Keyboard: move "14 days" to the top with the up button, keeping focus on it.
    p.focus("[aria-label='Move 14 days up']")
    for _ in range(5):
        p.keyboard.press("Enter")
    assert names()[0] == "14 days", names()
    assert p.evaluate("document.activeElement.getAttribute('aria-label')") in ("Move 14 days up", "Move 14 days down")
    p.click("[aria-label='Move Details up']")
    assert names() == ["14 days", "Meet today's animals", "Your activities", "What to wear", "Next 2 hours", "Details", "Hourly"], names()
    assert p.evaluate("JSON.parse(localStorage.getItem('wf-order'))") == ["days", "animals", "favs", "wear", "next2", "details", "hourly"]
    p.reload(); p.wait_for_selector("#strip .hour")
    o = order()
    assert o.index("snowCard") < o.index("daysCard") < o.index("meetCard") < o.index("wearCard") < o.index("next2Card") < o.index("uvCard") < o.index("tiles") < o.index("hourlyCard") < o.index("credit"), o
    s.shot("47-order-days-first")
    p.click("#t-places"); p.click("#openSettings")
    p.click("#orderReset")
    assert names() == usual
    s.assert_no_console_errors()
    s.close()
    # A saved order from before "Meet today's animals" existed gets it at the top.
    s = Session(browser, base, places=["pdx"], extra_storage={"wf-order": ["days", "favs", "wear", "next2", "hourly", "details"]})
    p = s.open()
    o = order()
    assert o.index("meetCard") < o.index("daysCard"), o
    s.close()


# ---------------- 8. First-run welcome ----------------
@test
def first_run_welcome(browser, base):
    s = Session(browser, base, width=320, height=640)
    p = s.open(wait_forecast=False)
    p.wait_for_selector("#welcome:not([hidden]) .welcome.first")
    lines = p.eval_on_selector_all("#welcome .wlines li", "els => els.map(e => e.innerText.trim())")
    assert len(lines) == 4, lines
    assert "real wild place with its animals" in lines[0] and "best times" in lines[1] and "animals that need our help" in lines[2] and "No accounts, ads or tracking" in lines[3], lines
    btns = p.eval_on_selector_all("#welcome button", "els => els.map(e => e.textContent)")
    assert btns == ["Use my location", "Search for a place"], btns
    s.shot("48-welcome-320")
    # Keyboard: Tab to "Search for a place" and press Enter.
    p.focus("#welcome [data-action=search]")
    p.keyboard.press("Enter")
    assert p.evaluate("document.activeElement.id") == "searchInput"
    # Once only: after a reload, the plain "No place yet" card.
    p.reload()
    p.wait_for_selector("#welcome:not([hidden]) .welcome")
    assert p.locator("#welcome .welcome.first").count() == 0
    assert "No place yet" in text(p, "#welcome")
    s.close()
    # Someone who already has places never sees it.
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    assert p.evaluate("JSON.parse(localStorage.getItem('wf-welcomed'))") is True
    assert not p.locator("#welcome").is_visible()
    s.close()


# ---------------- 9. Stargazing and sunset ----------------
@test
def stargazing_and_sunset(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    tiles = text(p, "#tiles")
    # Portland fixture: overcast until 10 PM, clear (15%) from 11 PM.
    assert "Stargazing tonight" in tiles, tiles
    tile = p.locator("#tiles .tile", has_text="Stargazing tonight")
    rating = tile.locator("b").inner_text()
    note = tile.locator("small").inner_text()
    assert rating in ("Good", "Fair"), rating
    assert note.startswith("Clear from 11 PM"), note
    assert ("bright moon" in note) == (rating == "Fair"), (rating, note)
    sunset = p.locator("#tiles .tile", has_text="Sunset").locator("small").inner_text()
    assert sunset.startswith("Cloudy at sunset."), sunset
    r = p.evaluate("""(async () => { const F = await import('./js/forecast.js'); const S = (await import('./js/state.js')).currentWeather();
      const strip = JSON.parse(JSON.stringify(S)); strip.hourly.forEach(h => h.cloud = null);
      const cloudy = JSON.parse(JSON.stringify(S)); cloudy.hourly.forEach(h => h.cloud = 100);
      const now = Math.max(Date.now(), S.current.time);
      return [F.stargazing(strip, now), F.stargazing(cloudy, now)]; })()""")
    assert r[0] is None, "no tile without cloud cover"
    assert r[1] == {"rating": "Poor", "reason": "Too cloudy tonight."}, r[1]
    s.assert_no_console_errors()
    s.close()


# ---------------- Accessibility of the new dialogs and controls ----------------
@test
def batch2_accessibility(browser, base):
    from test_app import A11Y
    s = Session(browser, base, places=["pdx", "denver"], width=320, height=700, extra_storage={"wf-favs": ["walk"],
                "wf-custom": [{"id": "ctest", "name": "Evening stroll", "lo": 55, "hi": 70, "rain": "lot", "day": False}]})
    p = s.open()
    issues = []
    def check(where):
        issues.extend(f"{where}: {i}" for i in p.evaluate(A11Y))
    check("forecast")
    p.locator("#tags .tag").first.click(); p.wait_for_selector("dialog#sheet[open]")
    assert p.evaluate("document.getElementById('sheet').getAttribute('aria-labelledby')") == "sheetTitle"
    check("animal card"); p.keyboard.press("Escape")
    p.click("#days .day >> nth=1"); p.wait_for_selector("dialog#sheet[open]")
    check("day sheet")
    # Tag tap area is at least 44px tall (the visible tag plus its invisible edge).
    p.keyboard.press("Escape")
    h = p.evaluate("(() => { const t = document.querySelector('#tags .tag'), a = getComputedStyle(t, '::after'); return t.getBoundingClientRect().height - parseFloat(a.top) - parseFloat(a.bottom); })()")
    assert h >= 44, h
    p.click("#t-plan"); check("plan")
    p.click("#addCustom"); p.wait_for_selector("#customForm")
    check("custom form")
    labels = p.evaluate("[...document.querySelectorAll('#customForm input')].every(i => i.labels && i.labels.length)")
    assert labels, "every form field has a label"
    p.click("#sheetClose")
    p.click("#t-places"); p.wait_for_function("!/Loading/.test(document.getElementById('rightNow').textContent)")
    check("places")
    p.click("#openSettings"); check("settings")
    assert not issues, "\n".join(issues[:12])
    s.assert_no_console_errors()
    s.close()
