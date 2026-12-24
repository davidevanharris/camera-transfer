"""Weather Frog web tests. Run with: python3 tests/run_all.py  (optionally: a name filter, e.g. `python3 tests/run_all.py layout`)."""
import json, os, re, socket, urllib.request
from pathlib import Path
from harness import test, Session, Skip, SHOTS, ROOT, NOW_MS

FAILED_LOAD = ("Failed to load resource",)
# A fingerprint of the animal canvas (every byte) and how many of its pixels have ink. Same picture, same fingerprint.
SCENE_CANVAS = """() => { const c = document.getElementById('critterCanvas'); if (!c) return null; const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data;
  let h = 2166136261, ink = 0; for (let i = 0; i < d.length; i++) h = Math.imul(h ^ d[i], 16777619) >>> 0; for (let i = 3; i < d.length; i += 4) if (d[i]) ink++; return [h, ink]; }"""
SCENE_NOW = "(() => { const s = window.__wfScene(); return s && {t: s.t, a: s.animals.map(a => [a.id, a.x, a.state, a.lift])}; })()"


def visible_text(page, sel):
    return page.locator(sel).inner_text()


# ---------------- First run, places ----------------
@test
def first_load_location_denied(browser, base):
    s = Session(browser, base, geo="denied")
    p = s.open(wait_forecast=False)
    p.wait_for_selector("#welcome:not([hidden]) .welcome")
    # First run: the one-time welcome (three lines and two buttons).
    assert "Welcome to Weather Frog" in visible_text(p, "#welcome")
    assert "goes only to the weather services" in visible_text(p, "#welcome")
    s.shot("01-first-run")
    p.click("#welcome [data-action=locate]")
    p.wait_for_selector("#welcome [role=alert]")
    assert "No place yet" in visible_text(p, "#welcome")
    assert "Location is turned off" in visible_text(p, "#welcome")
    assert p.evaluate("JSON.parse(localStorage.getItem('wf-places') || '[]').length") == 0
    # No weather request should have been made without a place.
    assert not [u for u in s.api.requests if "open-meteo" in u], s.api.requests
    s.shot("02-location-denied")
    s.assert_no_console_errors()
    s.close()


@test
def location_granted(browser, base):
    s = Session(browser, base, geo="granted")
    p = s.open(wait_forecast=False)
    p.click("#welcome [data-action=locate]")
    p.wait_for_function("document.getElementById('placeName').textContent === 'My location'")
    s.page.wait_for_function("!/Loading|Updating/.test(document.getElementById('status').textContent) && /Rain/.test(document.getElementById('verdict').textContent)")
    assert "Rain starting in about" in visible_text(p, "#verdict"), visible_text(p, "#verdict")
    s.assert_no_console_errors()
    s.close()


@test
def search_and_add_place(browser, base):
    s = Session(browser, base)
    p = s.open(wait_forecast=False)
    p.click("#welcome [data-action=search]")
    assert p.locator("#tab-places").is_visible()
    assert p.evaluate("document.activeElement.id") == "searchInput"
    p.fill("#searchInput", "zzzz")
    p.press("#searchInput", "Enter")
    p.wait_for_selector("#searchResults >> text=No places match")
    p.fill("#searchInput", "Denver")
    p.press("#searchInput", "Enter")
    p.wait_for_selector("#searchResults [data-add]")
    assert p.locator("#searchResults [data-add]").count() == 2
    assert "Colorado, United States" in visible_text(p, "#searchResults")
    s.shot("03-search-results")
    p.click("#searchResults [data-add='0']")
    p.wait_for_function("document.getElementById('placeName').textContent === 'Denver'")
    p.wait_for_function("/Winter Storm Warning/.test(document.getElementById('verdict').textContent)")
    assert p.locator("#tab-forecast").is_visible()
    assert p.locator(".alertcard").count() == 1
    assert p.locator("#snowCard").is_visible(), "snow card should show for a snowy forecast"
    assert re.search(r"Snowing now\. About [\d.]+ in over the next 3 days", visible_text(p, "#snow")), visible_text(p, "#snow")
    assert "in" in visible_text(p, "#days")  # snow amounts in the 14-day list
    s.shot("04-denver-snow-alert")
    s.shot("04b-denver-full", full=True)
    p.click(".alertcard")
    p.wait_for_selector("dialog#sheet[open]")
    assert "Total snow accumulations" in visible_text(p, "#sheetBody")
    assert "What to do" in visible_text(p, "#sheetBody")
    s.shot("05-alert-sheet")
    p.keyboard.press("Escape")
    p.wait_for_selector("dialog#sheet:not([open])", state="attached")
    places = p.evaluate("JSON.parse(localStorage.getItem('wf-places'))")
    assert [x["name"] for x in places] == ["Denver"], places
    assert any("api.weather.gov/alerts/active?point=39.7" in u for u in s.api.requests)
    s.assert_no_console_errors()
    s.close()


@test
def places_reorder_delete_switch_compare(browser, base):
    s = Session(browser, base, places=["pdx", "denver", "lisbon"])
    p = s.open()
    assert p.locator("#nextPlace").is_visible()
    p.click("#nextPlace")
    p.wait_for_function("document.getElementById('placeName').textContent === 'Denver'")
    p.click("#prevPlace")
    p.wait_for_function("document.getElementById('placeName').textContent === 'Portland'")
    p.click("#t-places")
    names = lambda: p.eval_on_selector_all("#placeList [data-sel] b", "els => els.map(e => e.textContent)")
    assert names() == ["Portland", "Denver", "Lisbon"]
    p.click("[aria-label='Move Lisbon up']")
    assert names() == ["Portland", "Lisbon", "Denver"]
    assert p.evaluate("document.activeElement.getAttribute('aria-label')") in ("Move Lisbon up", "Move Lisbon down")
    p.click("[aria-label='Move Portland down']")
    assert names() == ["Lisbon", "Portland", "Denver"]
    p.click("[aria-label='Remove Denver']")
    assert names() == ["Lisbon", "Portland"]
    stored = p.evaluate("JSON.parse(localStorage.getItem('wf-places')).map(x => x.name)")
    assert stored == ["Lisbon", "Portland"], stored
    # Compare
    p.click("#cmpGo")
    p.wait_for_selector("table.cmp")
    t = visible_text(p, "table.cmp")
    assert "Lisbon" in t and "Portland" in t and "High / low today" in t
    s.shot("06-places-compare")
    # Pick a place
    p.click("#placeList [data-sel='0']")
    p.wait_for_function("document.getElementById('placeName').textContent === 'Lisbon'")
    assert p.locator("#tab-forecast").is_visible()
    s.assert_no_console_errors()
    s.close()


@test
def swipe_between_places(browser, base):
    s = Session(browser, base, places=["pdx", "lisbon"], touch=True)
    p = s.open()
    p.evaluate("""() => { const el = document.getElementById('scene');
      const ev = (type, x) => el.dispatchEvent(new PointerEvent(type, {clientX: x, clientY: 300, pointerType: 'touch', bubbles: true}));
      ev('pointerdown', 300); ev('pointerup', 120); }""")
    p.wait_for_function("document.getElementById('placeName').textContent === 'Lisbon'")
    s.assert_no_console_errors()
    s.close()


# ---------------- Forecast content ----------------
@test
def forecast_us_with_nulls(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    v = visible_text(p, "#verdict")
    assert v.startswith("Rain starting in about"), v
    assert "warmer than yesterday" in visible_text(p, "#compareLine")
    assert p.locator("#strip .hour").count() == 24
    assert p.locator("#days .day").count() == 10
    p.click("#moreDays")
    assert p.locator("#days .day").count() == 14
    assert p.get_attribute("#moreDays", "aria-expanded") == "true"
    tiles = visible_text(p, "#tiles")
    for word in ["Air quality", "UV index", "Wind", "Humidity", "Visibility", "Pressure", "Sunset", "Rain today", "Golden hour", "Blue hour", "Moon", "Pollen"]:
        assert word in tiles, word
    assert "Pollen forecasts cover Europe only" in tiles
    # pressure_msl is null in the fixture: it must show a dash, not NaN or null
    assert "NaN" not in tiles and "null" not in tiles and "undefined" not in tiles
    body = visible_text(p, "#forecastBody")
    assert "NaN" not in body and "undefined" not in body
    assert p.locator("#next2 .bars").count() == 1
    assert "UV 3 or more from" in visible_text(p, "#uv") or "UV stays low" in visible_text(p, "#uv")
    assert not p.locator("#snowCard").is_visible()
    assert "Open-Meteo" in visible_text(p, "#credit")
    n = p.locator("#animals .critter").count()
    assert 1 <= n <= 3, n
    s.shot("07-forecast-pdx")
    s.shot("07b-forecast-pdx-full", full=True)
    s.assert_no_console_errors()
    s.close()


@test
def non_us_place_has_no_alert_request(browser, base):
    s = Session(browser, base, places=["lisbon"], units="metric")
    p = s.open()
    assert not [u for u in s.api.requests if "weather.gov" in u], "NWS must only be asked about US places"
    tiles = visible_text(p, "#tiles")
    assert "Pollen" in tiles and "Grass low" in tiles, tiles
    assert p.locator(".alertcard").count() == 0
    assert "Clear skies tonight." in visible_text(p, "#verdict"), visible_text(p, "#verdict")
    assert "Official warnings are only for places in the United States." in visible_text(p, "#credit")
    assert "km/h" in tiles
    s.shot("08-lisbon-night")
    s.assert_no_console_errors()
    s.close()


@test
def unit_switch(browser, base):
    s = Session(browser, base, places=["pdx"], units="imperial")
    p = s.open()
    assert visible_text(p, "#temp") == "60°"
    assert "mph" in visible_text(p, "#tiles")
    p.click("#t-places")
    p.click("#openSettings")
    p.check("input[value=metric]")
    p.click("#t-forecast")
    p.wait_for_function("document.getElementById('temp').textContent === '16°'")
    assert "km/h" in visible_text(p, "#tiles")
    assert any("temperature_unit=celsius" in u and "wind_speed_unit=kmh" in u and "precipitation_unit=mm" in u for u in s.api.requests)
    assert p.evaluate("JSON.parse(localStorage.getItem('wf-units'))") == "metric"
    s.assert_no_console_errors()
    s.close()


@test
def hourly_scrub_and_day_sheet(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    before = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.dataset.id)")
    p.click("#strip .hour[data-i='5']")
    assert p.locator("#preview").is_visible()
    assert "Showing Today 7 PM" in visible_text(p, "#previewText"), visible_text(p, "#previewText")
    assert p.get_attribute("#strip .hour[data-i='5']", "aria-pressed") == "true"
    after = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.dataset.id)")
    assert after == before and 1 <= len(after) <= 3, (before, after)  # an hour changes the weather, not the animals
    p.keyboard.press("ArrowRight")
    assert p.get_attribute("#strip .hour[data-i='6']", "aria-pressed") == "true"
    assert p.evaluate("document.activeElement.dataset.i") == "6"
    s.shot("09-scrub-preview")
    # Drag across the chart
    p.evaluate("document.getElementById('strip').scrollLeft = 0")
    p.locator("#chart").scroll_into_view_if_needed()
    box = p.locator("#chart").bounding_box()
    p.mouse.move(box["x"] + 58 * 2 + 10, box["y"] + 40)
    p.mouse.down()
    p.mouse.move(box["x"] + 58 * 3 + 10, box["y"] + 40)
    p.mouse.up()
    assert p.get_attribute("#strip .hour[data-i='3']", "aria-pressed") == "true"
    p.click("#previewBack")
    assert not p.locator("#preview").is_visible()
    # Day sheet
    p.click("#days .day >> nth=2")
    p.wait_for_selector("dialog#sheet[open]")
    assert p.locator("#sheetBody table.hrs tbody tr").count() == 24
    s.shot("10-day-sheet")
    p.click("#sheetClose")
    s.assert_no_console_errors()
    s.close()


# ---------------- Tabs ----------------
@test
def each_tab(browser, base):
    s = Session(browser, base, places=["pdx", "lisbon"])
    p = s.open()
    assert p.locator("[role=tab]").count() == 4
    for tab, check in [("plan", "#planList h1"), ("radar", "#map"), ("places", "#tab-places h1"), ("settings", "#tab-settings h1"), ("forecast", "#verdict")]:
        if tab == "settings":
            p.click("#openSettings")
        else:
            p.click(f"#t-{tab}")
        assert p.locator(f"#tab-{tab}").is_visible(), tab
        assert p.get_attribute(f"#t-{'places' if tab == 'settings' else tab}", "aria-selected") == "true"
        assert p.locator(check).is_visible(), check
        if tab == "radar":
            p.wait_for_selector("#map .leaflet-tile-loaded", timeout=8000)
            p.wait_for_function("document.getElementById('radarSlider').max === '12'")
            ops = p.evaluate("[...document.querySelectorAll('#map .leaflet-layer')].map(l => l.style.opacity)")
            assert ops.count("0.7") == 1 and len(ops) == 14, ops  # base map + 13 radar frames, latest shown
            assert "RainViewer" in visible_text(p, ".leaflet-control-attribution") and "OpenStreetMap" in visible_text(p, ".leaflet-control-attribution")
            p.click("#radarPlay")
            assert p.get_attribute("#radarPlay", "aria-label") == "Pause radar loop"
            p.wait_for_timeout(1300)
            p.click("#radarPlay")
            p.fill("#radarSlider", "3")
            assert p.get_attribute("#radarSlider", "aria-valuetext")
        s.shot(f"11-tab-{tab}")
    # Keyboard: arrows move between tabs
    p.focus("#t-forecast")
    p.keyboard.press("ArrowRight")
    assert p.evaluate("document.activeElement.id") == "t-plan"
    assert p.locator("#tab-plan").is_visible()
    lib = p.locator("#library [data-animal]").count()
    assert lib == 32, lib
    s.assert_no_console_errors()
    s.close()


@test
def radar_failures(browser, base):
    s = Session(browser, base, places=["pdx"])
    s.api.fail.update({"leaflet"})
    p = s.open()
    p.click("#t-radar")
    p.wait_for_selector("#radarMsg >> text=Couldn't load the map")
    s.api.fail.clear()
    s.api.fail.add("radar")
    p.click("#radarMsg [data-retry]")
    p.wait_for_selector("#radarMsg >> text=Couldn't load the rain radar. The map still works")
    assert p.locator("#map .leaflet-tile-loaded").count() > 0
    s.api.fail.clear()
    p.click("#radarMsg [data-retry]")
    p.wait_for_function("document.getElementById('radarSlider').max === '12'")
    s.assert_no_console_errors(allow=FAILED_LOAD + ("integrity", "leaflet"))
    s.close()


@test
def plan_detail_and_favourites(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    p.click("#t-plan")
    s.shot("12-plan-list", full=True)
    if p.locator("#showAllActs").count():
        p.click("#showAllActs")
    assert p.locator("#planList .actrow").count() == 26
    p.click("#planList .actrow[data-act=walk]")
    assert p.locator("#planDetail").is_visible()
    assert p.evaluate("document.activeElement.id") == "planTitle"
    d = visible_text(p, "#planDetail")
    for part in ["Best time", "Best times", "Best day this week", "Hour by hour", "What to wear and bring", "Leaving at", "These are ideas from the forecast"]:
        assert part in d, part
    s.shot("13-plan-detail", full=True)
    p.click("#pinAct")
    assert p.get_attribute("#pinAct", "aria-pressed") == "true"
    p.select_option("#leavingAt", "0")
    assert "For now" in visible_text(p, "#planDetail")
    p.keyboard.press("Escape")
    assert p.locator("#planList").is_visible()
    assert p.evaluate("document.activeElement.dataset.act") == "walk"
    p.click("#t-forecast")
    assert "Walk" in visible_text(p, "#favs")
    assert p.evaluate("JSON.parse(localStorage.getItem('wf-favs'))") == ["walk"]
    p.click("#favs .favrow")
    assert p.locator("#planDetail").is_visible()
    s.assert_no_console_errors()
    s.close()


# ---------------- Failures and offline ----------------
@test
def api_failure_without_cache_shows_sample_and_retry(browser, base):
    s = Session(browser, base, places=["pdx"])
    s.api.fail.add("forecast")
    p = s.open()
    st = visible_text(p, "#status")
    assert "Showing pretend weather for now, not a real forecast" in st, st
    assert "(sample)" in visible_text(p, "#placeName")
    assert p.locator("#days .day").count() == 10  # page is not blank
    s.shot("14-api-failure-sample")
    s.api.fail.clear()
    s.api.fail.add("air")
    p.click("#status [data-action=retry]")
    p.wait_for_function("/Couldn't load air quality/.test(document.getElementById('status').textContent)")
    assert "Couldn't load air quality" in visible_text(p, "#tiles")
    assert visible_text(p, "#placeName") == "Portland"
    s.api.fail.clear()
    p.click("#status [data-action=retry]")
    p.wait_for_function("document.getElementById('status').textContent.trim() === ''")
    s.assert_no_console_errors(allow=FAILED_LOAD)
    s.close()


@test
def alerts_failure_is_reported(browser, base):
    s = Session(browser, base, places=["denver"])
    s.api.fail.add("alerts")
    p = s.open()
    p.wait_for_function("/weather alerts/.test(document.getElementById('status').textContent)")
    assert "Check your local weather service" in visible_text(p, "#status")
    assert p.locator(".alertcard").count() == 0
    s.assert_no_console_errors(allow=FAILED_LOAD)
    s.close()


@test
def offline_uses_cache_with_age(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    # Saved under where the place is and the units, not under its id.
    assert p.evaluate("!!localStorage.getItem('wf-cache:45.52_-122.68-imperial')")
    s.api.fail.add("all")
    p.clock.set_fixed_time(NOW_MS / 1000 + 3 * 3600)
    p.reload()
    p.wait_for_function("/No internet/.test(document.getElementById('status').textContent)")
    assert "No internet. This is the forecast from today at 2:20 PM." in visible_text(p, "#status"), visible_text(p, "#status")
    assert visible_text(p, "#placeName") == "Portland"
    # Hourly strip starts at the present, not when the forecast was saved.
    first = p.get_attribute("#strip .hour[data-i='1']", "aria-label")
    assert "6 PM" in first, first
    s.shot("15-offline-cache")
    s.assert_no_console_errors(allow=FAILED_LOAD)
    s.close()


@test
def service_worker_offline_reload(browser, base):
    s = Session(browser, base, places=["pdx"], sw=True)
    p = s.open()
    # A worker that cannot install never becomes ready: fail in seconds, do not wait for ever.
    assert p.evaluate("Promise.race([navigator.serviceWorker.ready.then(() => true), new Promise((r) => setTimeout(() => r(false), 20000))])"), "the service worker did not install (a file in SHELL missing or unreadable?)"
    p.reload()
    p.wait_for_function("!!navigator.serviceWorker.controller", timeout=10000)
    p.wait_for_selector("#verdict")
    # Visit a sprite so it gets cached at runtime
    p.wait_for_timeout(500)
    s.ctx.unroute("**/*")
    s.ctx.route("**/*", lambda r: r.abort("internetdisconnected") if not r.request.url.startswith("http://127.0.0.1") else r.continue_())
    s.ctx.set_offline(True)
    p.reload()
    p.wait_for_function("/No internet/.test(document.getElementById('status').textContent)", timeout=10000)
    assert visible_text(p, "#placeName") == "Portland"
    # The app keeps two caches: the app itself (replaced by each update) and the drawings (kept across updates).
    caches_now = p.evaluate("caches.keys().then(async ks => Object.fromEntries(await Promise.all(ks.map(async k => [k, (await (await caches.open(k)).keys()).map(r => r.url)]))))")
    cached = [u for urls in caches_now.values() for u in urls]
    assert any(u.endswith("/js/app.js") for u in cached)
    # Every app module must be in the offline shell. Read from sw.js itself, because the worker also saves files as
    # they are used, which would hide a module missing from the list until the first offline start after an update.
    sw_text = (ROOT / "sw.js").read_text(encoding="utf-8")
    shell = set(re.findall(r'"([^"]+)"', re.search(r"const SHELL = \[(.*?)\];", sw_text, re.S).group(1)))
    mods = {f.relative_to(ROOT).as_posix() for f in (ROOT / "js").rglob("*.js")} - {"js/ios-scene.js"}   # the iPhone app's own page
    assert mods <= shell, f"missing from the offline shell in sw.js: {sorted(mods - shell)}"
    assert all((ROOT / f).exists() for f in shell if f != "./"), "sw.js lists a file that does not exist"
    assert any("/sprites/" in u for u in cached), "sprites should be cached after use"
    # Drawings have their own cache, so an app update does not throw them away.
    art = [k for k, urls in caches_now.items() if any("/sprites/" in u for u in urls)]
    assert len(art) == 1 and not any("/js/" in u for u in caches_now[art[0]]), {k: len(v) for k, v in caches_now.items()}
    assert not any("open-meteo" in u or "weather.gov" in u for u in cached), "API responses must not be cached by the service worker"
    s.shot("16-sw-offline")
    s.ctx.set_offline(False)
    s.assert_no_console_errors(allow=FAILED_LOAD + ("ERR_INTERNET_DISCONNECTED",))
    s.close()


@test
def pwa_manifest_and_icons(browser, base):
    s = Session(browser, base)
    p = s.open(wait_forecast=False)
    m = p.evaluate("fetch('manifest.webmanifest').then(r => r.json())")
    assert m["name"] == "Weather Frog" and m["display"] == "standalone" and m["start_url"]
    sizes = {i["sizes"] for i in m["icons"]}
    assert {"192x192", "512x512"} <= sizes
    for i in m["icons"]:
        ok = p.evaluate(f"fetch({json.dumps(i['src'])}).then(r => r.ok && r.headers.get('content-type').includes('png'))")
        assert ok, i["src"]
    assert p.evaluate("!!document.querySelector('link[rel=manifest]')")
    s.close()


# ---------------- Layout ----------------
TAG_CHECK = """() => {
  const scene = document.getElementById('scene').getBoundingClientRect();
  const off = document.getElementById('tags').classList.contains('off');
  if (off && document.querySelectorAll('#meetList li').length < 1) return {issues: ['narrow: no animal list'], over: false};
  const tags = off ? [] : [...document.querySelectorAll('#tags .tag')].map(t => t.getBoundingClientRect());
  const sheet = document.getElementById('fbody').getBoundingClientRect();
  const issues = [];
  const hdr = document.getElementById('hdr').getBoundingClientRect();
  if (window.innerWidth < 900) tags.forEach((a, i) => { if (a.bottom > sheet.top + 0.5) issues.push('tag under the sheet ' + i); });
  tags.forEach((a, i) => { if (a.top < hdr.bottom - 0.5) issues.push('tag over the header ' + i); });
  tags.forEach((a, i) => {
    if (a.left < scene.left - 0.5 || a.right > scene.right + 0.5) issues.push('tag outside scene ' + i);
    tags.forEach((b, j) => { if (j > i && a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom) issues.push('tags overlap ' + i + ',' + j); });
  });
  const over = document.documentElement.scrollWidth > window.innerWidth + 0.5;
  return {issues, over, sw: document.documentElement.scrollWidth, iw: window.innerWidth};
}"""


@test
def layout_widths(browser, base):
    for w in (195, 320, 360, 390, 430, 820, 1180):
        s = Session(browser, base, width=w, height=900 if w < 1000 else 820, demo=True)
        p = s.open()
        for h in range(24):
            r = p.evaluate(TAG_CHECK)
            assert not r["over"], f"{w}px: horizontal overflow {r}"
            assert not r["issues"], f"{w}px hour +{h}: {r['issues']}"
            p.click("#nextHour")
        for mood in ("rainy", "snowy", "clearNight"):
            p.click(f"[data-mood={mood}]")
            assert not p.evaluate(TAG_CHECK)["issues"]
        s.shot(f"20-layout-{w}-demo")
        s.close()
        s = Session(browser, base, width=w, height=900 if w < 1000 else 820, places=["denver", "pdx"])
        p = s.open()
        for tab in ("forecast", "plan", "radar", "places", "settings"):
            p.click("#openSettings") if tab == "settings" else p.click(f"#t-{tab}")
            p.wait_for_timeout(150)
            r = p.evaluate(TAG_CHECK)
            assert not r["over"], f"{w}px {tab}: horizontal overflow {r}"
            if tab == "forecast":
                assert not r["issues"], f"{w}px live: {r['issues']}"
                s.shot(f"21-layout-{w}-forecast")
                if w >= 900:
                    cols = p.evaluate("getComputedStyle(document.getElementById('tab-forecast')).gridTemplateColumns")
                    assert len(cols.split()) == 2, cols
            if tab in ("plan", "places") and w in (195, 320, 1180):
                s.shot(f"22-layout-{w}-{tab}")
        s.assert_no_console_errors()
        s.close()


@test
def no_layout_shift(browser, base):
    s = Session(browser, base, places=["pdx"])
    s.page.add_init_script("""window.__cls = 0; new PerformanceObserver(l => { for (const e of l.getEntries()) if (!e.hadRecentInput) window.__cls += e.value; }).observe({type: 'layout-shift', buffered: true});""")
    p = s.open()
    p.wait_for_timeout(600)
    cls = p.evaluate("window.__cls")
    assert cls < 0.1, f"cumulative layout shift {cls:.3f}"
    s.close()


# ---------------- Accessibility ----------------
A11Y = """() => {
  const vis = el => { const r = el.getBoundingClientRect(); const cs = getComputedStyle(el); return r.width > 0 && r.height > 0 && cs.visibility !== 'hidden' && !el.closest('[hidden]'); };
  const name = el => (el.getAttribute('aria-label') || el.textContent || '').trim() || (el.getAttribute('aria-labelledby') ? document.getElementById(el.getAttribute('aria-labelledby'))?.textContent.trim() : '') || (el.id && document.querySelector('label[for="' + el.id + '"]')?.textContent.trim()) || el.closest('label')?.textContent.trim() || el.title;
  const issues = [];
  document.querySelectorAll('button, [role=tab], a[href], input, select').forEach(el => {
    if (!vis(el)) return;
    if (!name(el) && !(el.type === 'radio' && el.closest('label'))) issues.push('no name: ' + el.outerHTML.slice(0, 80));
    let r = el.getBoundingClientRect();
    if ((el.type === 'radio' || el.type === 'checkbox') && el.closest('label')) r = el.closest('label').getBoundingClientRect();
    const inline = el.tagName === 'A' && el.closest('p, .leaflet-control-attribution');
    if (!inline && (r.width < 43.5 || r.height < 43.5)) issues.push('small target ' + Math.round(r.width) + 'x' + Math.round(r.height) + ': ' + el.outerHTML.slice(0, 80));
  });
  document.querySelectorAll('img').forEach(i => { if (!i.hasAttribute('alt') && !i.closest('.leaflet-pane')) issues.push('img without alt'); });
  return issues;
}"""


@test
def accessibility_names_and_targets(browser, base):
    s = Session(browser, base, places=["denver", "pdx"], width=390)
    p = s.open()
    all_issues = []
    for tab in ("forecast", "plan", "radar", "places", "settings"):
        p.click("#openSettings") if tab == "settings" else p.click(f"#t-{tab}")
        if tab == "radar":
            p.wait_for_selector("#map .leaflet-control-zoom-in")
        if tab == "places":
            p.fill("#searchInput", "Denver"); p.press("#searchInput", "Enter"); p.wait_for_selector("[data-add]")
        all_issues += [f"{tab}: {i}" for i in p.evaluate(A11Y)]
    p.click("#t-plan"); p.click(".actrow[data-act=hike]")
    all_issues += [f"plan detail: {i}" for i in p.evaluate(A11Y)]
    assert not all_issues, "\n".join(all_issues[:12])
    # Landmarks and live regions
    assert p.locator("[role=tablist] [role=tab]").count() == 4
    assert p.locator("#status[aria-live=polite]").count() == 1
    assert p.locator("#announce[aria-live=polite]").count() == 1
    assert re.match(r"^Today's animals come from .+\. (One animal is here|[23] animals are here): .+\. There are 4 secret spots to find in the picture\.$", p.locator("#sceneSummary").text_content()), p.locator("#sceneSummary").text_content()
    # Name tags are hidden from screen readers (the animal buttons carry the names); the header summary is a heading.
    assert p.get_attribute("#tags", "aria-hidden") == "true"
    assert p.locator("h1#hdrSummary").text_content().startswith("Denver: ")
    # Keyboard: skip link is first, focus ring is visible
    p.click("#t-forecast")
    p.reload(); p.wait_for_selector("#strip .hour")
    p.keyboard.press("Tab")
    assert p.evaluate("document.activeElement.className") == "skip"
    assert p.evaluate("getComputedStyle(document.activeElement).outlineStyle") != "none"
    s.assert_no_console_errors()
    s.close()


@test
def reduced_motion_and_dark_mode(browser, base):
    s = Session(browser, base, places=["pdx"], reduced=True, scheme="dark")
    p = s.open()
    # Reduce Motion: the animals are the point of the scene, so they keep moving (only "Keep the scene still" stops
    # them), but nothing decorative in the scene runs a CSS animation.
    p.wait_for_timeout(300)
    a, c = p.evaluate(SCENE_NOW), p.evaluate(SCENE_CANVAS)
    assert c and c[1] > 500, "the animals are drawn"
    p.wait_for_timeout(900)
    assert p.evaluate(SCENE_NOW)["t"] > a["t"], "the animals' clock runs with Reduce Motion on"
    anims = p.evaluate("[...document.querySelectorAll('#animals *')].map(e => getComputedStyle(e).animationName).filter(n => n !== 'none')")
    assert not anims, anims
    p.click("#t-places")
    bg = p.evaluate("getComputedStyle(document.getElementById('tab-places')).backgroundColor")
    assert bg in ("rgb(0, 0, 0)",), bg
    s.shot("23-dark-places")
    p.click("#t-plan")
    s.shot("24-dark-plan")
    s.assert_no_console_errors()
    s.close()


@test
def demo_mode_controls(browser, base):
    s = Session(browser, base, demo=True)
    p = s.open()
    assert p.locator("#demoBar").is_visible()
    assert p.locator("[data-mood]").count() == 10
    p.click("[data-mood=stormy]")
    assert p.locator(".alertcard").count() == 1
    assert not s.api.requests, s.api.requests
    s2 = Session(browser, base, places=["pdx"])
    p2 = s2.open()
    assert not p2.locator("#demoBar").is_visible(), "demo controls must be hidden in the normal app"
    s2.close()
    s.assert_no_console_errors()
    s.close()


# ---------------- Live network (CI only) ----------------
def network_ok():
    try:
        urllib.request.urlopen("https://api.open-meteo.com/v1/forecast?latitude=52.52&longitude=13.41&current=temperature_2m", timeout=6).read()
        return True
    except Exception:
        return False


@test
def live_smoke(browser, base):
    if os.environ.get("WF_SKIP_LIVE") or not network_ok():
        raise Skip("weather APIs not reachable from here")
    s = Session(browser, base, places=["lisbon"], live=True)
    p = s.page
    p.goto(s.url)
    p.wait_for_function("!/Loading|Updating/.test(document.getElementById('status').textContent) && !/Loading/.test(document.getElementById('verdict').textContent)", timeout=30000)
    st = visible_text(p, "#status")
    assert "No internet" not in st and "Couldn't get the forecast" not in st, st
    assert p.locator("#days .day").count() == 10
    p.click("#moreDays")
    assert p.locator("#days .day").count() >= 13
    assert re.match(r"^-?\d+°$", visible_text(p, "#temp")), visible_text(p, "#temp")
    p.click("#t-places"); p.fill("#searchInput", "Denver"); p.press("#searchInput", "Enter")
    p.wait_for_selector("[data-add]", timeout=15000)
    p.click("#t-radar")
    p.wait_for_function("+document.getElementById('radarSlider').max > 0", timeout=20000)
    s.shot("30-live-smoke")
    s.close()


# ---------------- Contrast: every mood, header and cards ----------------
def _lum(rgb):
    def ch(c):
        c /= 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (ch(c) for c in rgb[:3])
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def _ratio(a, b):
    la, lb = sorted((_lum(a), _lum(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


@test
def contrast_all_moods(browser, base):
    """For each of the 10 moods: the background behind the text (median pixel of the element, text is the minority)
    against the text's own colour. WCAG AA needs 4.5:1 for normal text."""
    from PIL import Image
    import io
    s = Session(browser, base, demo=True, reduced=True)
    p = s.open()
    worst = []
    for mood in ["sunny", "clearNight", "cloudy", "foggy", "rainy", "stormy", "snowy", "windy", "hot", "cold"]:
        p.click(f"[data-mood={mood}]")
        p.wait_for_timeout(50)
        for sel in ("#verdict", "#meta", "#placeName", "#h-next2", "#tiles .tile small >> nth=0", "#days .day .lo >> nth=1", ".tag b >> nth=0", ".tag i >> nth=0", "#wear li >> nth=0", "#wearCard .foot"):
            loc = p.locator(sel)
            loc.scroll_into_view_if_needed()
            box = loc.bounding_box()
            if not box or box["width"] < 4:
                continue
            img = Image.open(io.BytesIO(p.screenshot(clip={"x": box["x"], "y": box["y"], "width": box["width"], "height": box["height"]}))).convert("RGB")
            px = list(img.getdata())
            col = p.evaluate("(el) => getComputedStyle(el).color", loc.element_handle())
            fg = tuple(int(x) for x in re.findall(r"[\d.]+", col)[:3])
            # Background = median of the half of the pixels least like the text colour.
            far = sorted(px, key=lambda c: -sum((c[i] - fg[i]) ** 2 for i in range(3)))[: max(1, len(px) // 2)]
            bg = tuple(sorted(c[i] for c in far)[len(far) // 2] for i in range(3))
            worst.append((round(_ratio(fg, bg), 2), mood, sel, bg))
        if mood in ("snowy", "sunny", "hot"):
            p.evaluate("window.scrollTo(0, 0)")
            s.shot(f"25-mood-{mood}")
    worst.sort()
    s.close()
    print("    lowest contrast:", worst[:4])
    assert worst[0][0] >= 4.5, f"lowest contrast: {worst[:3]}"


# ---------------- Planner rules (must match the iPhone app) ----------------
@test
def planner_rules(browser, base):
    s = Session(browser, base, demo=True)
    p = s.open()
    r = p.evaluate("""async () => {
      const P = await import('./js/planner.js');
      const walk = P.act('walk'), out = {};
      const h = (o) => Object.assign({time: 0, code: 1, isDay: true, temp: 61.5, feels: 61.5, pop: 0, precip: 0, wind: 0, gusts: 0, uv: 0}, o);
      out.mid = P.score(walk, h({}), 'imperial').s;                  // middle of 45-78 -> 100
      out.edge = P.score(walk, h({feels: 45}), 'imperial').s;          // edge -> 88
      out.cold = P.score(walk, h({feels: 32.5}), 'imperial');          // 12.5 below -> 50, "Too cold"
      out.run = P.score(P.act('run'), h({feels: 51.5}), 'imperial').s;  // exertion ignored: mid of 38-65 -> 100
      out.uv8 = P.score(walk, h({uv: 8}), 'imperial').s;               // x0.9
      out.uv10 = P.score(walk, h({uv: 10.2}), 'imperial').s;           // x0.8
      out.rain40 = P.score(walk, h({pop: 40}), 'imperial').l;          // 1-.4*.7 = .72 -> "Chance of rain"
      out.rain60 = P.score(walk, h({pop: 60}), 'imperial').l;          // "Rain likely"
      out.ratings = [85, 84, 65, 64, 45, 44].map(v => P.rating(v)[0]);
      // A run of good hours across local midnight is split in two. Offset 0, times in UTC.
      const day = Date.UTC(2026, 11, 15), now = day + 10 * 3600e3;
      const sc = []; for (let k = 20; k < 28; k++) sc.push({time: day + k * 3600e3, s: 90});
      out.split = P.windows(sc, 65, 3, 0).map(w => P.winText(w, 0, now));
      const sc2 = [16, 17, 18].map(k => ({time: day + 24 * 3600e3 + k * 3600e3 + 24*3600e3*0, s: 80}));
      out.tomorrow = P.windows(sc2, 65, 3, 0).map(w => P.winText(w, 0, now));
      out.today = P.winText({start: day + 16 * 3600e3, end: day + 19 * 3600e3}, 0, now);
      out.weekday = P.winText({start: day + 3 * 864e5 + 9 * 3600e3, end: day + 3 * 864e5 + 13 * 3600e3}, 0, now);
      out.caveats = ['beach', 'ski', 'hike', 'walk'].map(P.caveat);
      out.wear = P.outfit(P.act('run'), h({feels: 51.5}), 'imperial')[0];  // 51.5 + 15 exertion = 66.5 -> T-shirt
      return out;
    }""")
    assert r["mid"] == 100 and r["edge"] == 88, r
    assert r["cold"]["s"] == 50 and r["cold"]["l"] == "Too cold", r["cold"]
    assert r["run"] == 100, r["run"]
    assert r["uv8"] == 90 and r["uv10"] == 80, (r["uv8"], r["uv10"])
    assert r["rain40"] == "Chance of rain" and r["rain60"] == "Rain likely", (r["rain40"], r["rain60"])
    assert r["ratings"] == ["Great", "Good", "Good", "Fair", "Fair", "Poor"], r["ratings"]
    assert r["split"] == ["Tonight 8 PM to 12 AM", "Tomorrow 12 AM to 4 AM"], r["split"]
    assert r["tomorrow"] == ["Tomorrow 4 PM to 7 PM"], r["tomorrow"]
    assert r["today"] == "Today 4 PM to 7 PM", r["today"]
    assert re.match(r"^(Mon|Tue|Wed|Thu|Fri|Sat|Sun) 9 AM to 1 PM$", r["weekday"]), r["weekday"]
    assert r["caveats"][0].startswith("This only looks at the air and sky. It doesn't know about water temperature") and "avalanche" in r["caveats"][1] and "higher up a hill" in r["caveats"][2] and r["caveats"][3] is None
    assert r["wear"].startswith("T-shirt with shorts or light pants"), r["wear"]
    s.close()


@test
def plan_sections_and_caveats(browser, base):
    s = Session(browser, base, places=["denver"])
    p = s.open()
    p.click("#t-plan")
    heads = p.eval_on_selector_all("#planList h2.grouphead", "els => els.map(e => e.textContent)")
    assert heads[0].startswith("Good times in") or heads[0] in ("Possible, but not ideal", "Not the weather for"), heads
    assert heads[-1] == "Your own activities", heads
    assert all(h.startswith("Good times in") or h in ("Possible, but not ideal", "Not the weather for") for h in heads[:-1]), heads
    txt = visible_text(p, "#planList")
    assert "to in 2 days" not in txt and "Today 2 PM to tomorrow" not in txt
    if p.locator("#showAllActs").count():
        p.click("#showAllActs")
    p.click("#planList .actrow[data-act=ski]")
    assert "avalanche danger" in visible_text(p, "#planDetail")
    s.shot("26-plan-ski-denver", full=True)
    s.assert_no_console_errors()
    s.close()


@test
def calm_scene_setting(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    # Running: the scene clock moves and the picture changes.
    p.wait_for_function("window.__wfScene() && window.__wfScene().t > 0.5")
    c0 = p.evaluate(SCENE_CANVAS); p.wait_for_timeout(400)
    assert p.evaluate(SCENE_CANVAS) != c0, "the animals move"
    p.click("#t-places"); p.click("#openSettings")
    p.check("#calm")
    assert p.evaluate("document.documentElement.classList.contains('calm')")
    p.click("#settingsBack")
    p.click("#t-forecast")
    # Kept still: nothing moves on the canvas or in the engine.
    p.wait_for_timeout(200)
    a, c = p.evaluate(SCENE_NOW), p.evaluate(SCENE_CANVAS)
    p.wait_for_timeout(600)
    assert p.evaluate(SCENE_NOW) == a and p.evaluate(SCENE_CANVAS) == c, "still"
    p.reload(); p.wait_for_selector("#animals .critter")
    p.wait_for_timeout(400)
    a, c = p.evaluate(SCENE_NOW), p.evaluate(SCENE_CANVAS)
    p.wait_for_timeout(600)
    assert a["t"] == 0 and p.evaluate(SCENE_NOW) == a and p.evaluate(SCENE_CANVAS) == c, "setting should persist"
    s.assert_no_console_errors()
    s.close()


@test
def verdict_above_the_fold(browser, base):
    for w, h in ((320, 568), (360, 640), (390, 844)):
        s = Session(browser, base, places=["pdx"], width=w, height=h)
        p = s.open()
        b = p.locator("#verdict").bounding_box()
        assert b["y"] + b["height"] <= h - 60, f"{w}x{h}: verdict ends at {b['y'] + b['height']}"
        s.shot(f"27-first-screen-{w}x{h}")
        s.close()
