"""Batch 3 tests: smoother rain radar, temperature / wind / air-quality map layers, "Meet today's animals",
the Learn more screen and its data rules, and the kid-friendly words."""
import json, re
from harness import test, Session, tile_body

GRID = lambda s: [u for u in s.api.requests if "open-meteo.com" in u and "," in u.split("latitude=")[-1].split("&")[0]]


def open_radar(p):
    p.click("#t-radar")
    p.wait_for_function("document.getElementById('radarSlider').max === '12'")
    p.wait_for_function("document.getElementById('mapLoading').hidden")


def pick(p, layer):
    p.evaluate("document.getElementById('radarMsg').textContent = ''")
    p.click(f"#layerPicker [data-layer={layer}]")
    if layer != "rain":
        p.wait_for_function("/^(Showing|Sample data)/.test(document.getElementById('radarMsg').textContent)", timeout=8000)


def painted(p):
    """Share of canvas pixels that are not transparent."""
    return p.evaluate("""(() => { const c = document.getElementById('fieldCanvas'); if (!c || !c.isConnected) return 0;
      const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data; let n = 0;
      for (let i = 3; i < d.length; i += 4) if (d[i] > 0) n++; return n / (d.length / 4); })()""")


# ---------------- 1. Rain radar, smoother ----------------
@test
def radar_loading_preload_and_fade(browser, base):
    s = Session(browser, base, places=["pdx"])
    s.api.hold.add("tilecache.rainviewer.com")
    p = s.open()
    p.click("#t-radar")
    p.wait_for_function("document.getElementById('radarSlider').max === '12'")
    # Until the first frame's tiles arrive: a clear loading state, on the map and for screen readers.
    assert p.locator("#mapLoading").is_visible() and p.inner_text("#mapLoading") == "Loading radar…"
    assert p.inner_text("#radarMsg") == "Loading radar…"
    assert p.get_attribute("#map", "aria-busy") == "true"
    s.shot("60-radar-loading")
    # Every frame has its own tile layer from the start (preloaded), all at zero opacity but the latest.
    info = p.evaluate("""(async () => { const r = await import('./js/radar.js'); const out = [];
      r.radarMap().eachLayer(l => { if (l.options.className === 'rframe') out.push([l.options.opacity, l.options.maxNativeZoom]); }); return out; })()""")
    assert len(info) == 13 and [o for o, _ in info].count(0.7) == 1 and all(z == 7 for _, z in info), info
    s.api.hold.discard("tilecache.rainviewer.com")
    for r in s.api.held:
        r.fulfill(status=200, body=tile_body("tilecache.rainviewer.com"), headers={"Content-Type": "image/png", "Access-Control-Allow-Origin": "*"})
    s.api.held.clear()
    p.wait_for_function("document.getElementById('mapLoading').hidden")
    assert p.get_attribute("#map", "aria-busy") == "false"
    assert p.inner_text("#radarMsg").startswith("Rain radar for the past 2 hours")
    p.wait_for_function("(async () => (await import('./js/radar.js')).radarState().loaded === 13)()")
    # Cross-fade of about 250 ms between frames.
    fade = p.evaluate("getComputedStyle(document.querySelector('#map .rframe')).transitionDuration")
    assert fade == "0.25s", fade
    s.assert_no_console_errors()
    s.close()
    # None with reduced motion, or with "Keep the scene still".
    for kw in ({"reduced": True}, {"extra_storage": {"wf-calm": True}}):
        s = Session(browser, base, places=["pdx"], **kw)
        p = s.open(); open_radar(p)
        fade = p.evaluate("getComputedStyle(document.querySelector('#map .rframe')).transitionDuration")
        assert fade == "0s", (kw, fade)
        s.close()


@test
def radar_steady_timing_hold_and_hidden_pause(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open(); open_radar(p)
    p.wait_for_function("(async () => (await import('./js/radar.js')).radarState().loaded === 13)()")
    p.evaluate("""window.__steps = []; new MutationObserver(() => window.__steps.push([performance.now(), document.getElementById('radarSlider').value]))
      .observe(document.getElementById('radarTime'), {childList: true, characterData: true, subtree: true});""")
    p.fill("#radarSlider", "10")
    p.click("#radarPlay")
    assert p.get_attribute("#radarPlay", "aria-label") == "Pause radar loop"
    p.wait_for_timeout(3600)
    steps = p.evaluate("window.__steps")
    vals = [v for _, v in steps]
    i11, i12, i0 = vals.index("11"), vals.index("12"), vals.index("0")
    gap = lambda a, b: steps[b][0] - steps[a][0]
    assert 400 < gap(i11, i12) < 800, gap(i11, i12)          # steady frame time (about 550 ms)
    assert 1500 < gap(i12, i0) < 2200, gap(i12, i0)          # a longer hold on the newest frame
    # Hidden tab: the loop pauses, then carries on when the tab comes back.
    p.evaluate("Object.defineProperty(document, 'hidden', {configurable: true, get: () => true}); document.dispatchEvent(new Event('visibilitychange'))")
    st = p.evaluate("(async () => (await import('./js/radar.js')).radarState())()")
    assert not st["playing"], st
    v0 = p.input_value("#radarSlider"); p.wait_for_timeout(900)
    assert p.input_value("#radarSlider") == v0
    p.evaluate("Object.defineProperty(document, 'hidden', {configurable: true, get: () => false}); document.dispatchEvent(new Event('visibilitychange'))")
    assert p.evaluate("(async () => (await import('./js/radar.js')).radarState().playing)()")
    # Panning: exactly one frame is showing at any time, so nothing flickers.
    p.evaluate("(async () => { const r = await import('./js/radar.js'); r.radarMap().panBy([120, 60], {animate: false}); })()")
    ops = p.evaluate("[...document.querySelectorAll('#map .rframe')].map(l => l.style.opacity)")
    assert ops.count("0.7") == 1 and len(ops) == 13, ops
    p.click("#radarPlay")
    assert p.get_attribute("#radarPlay", "aria-label") == "Play radar loop"
    s.assert_no_console_errors()
    s.close()


# ---------------- 2. Map layers ----------------
@test
def layer_picker_keyboard_and_aria(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open(); open_radar(p)
    assert p.get_attribute("#layerPicker", "role") == "radiogroup" and p.get_attribute("#layerPicker", "aria-label")
    names = p.eval_on_selector_all("#layerPicker [role=radio]", "els => els.map(e => [...e.childNodes].filter(n => !(n.getAttribute && n.getAttribute('aria-hidden'))).map(n => n.textContent).join('').trim())")
    assert names == ["Rain", "Temperature", "Wind", "Air quality"], names
    checked = lambda: p.eval_on_selector_all("#layerPicker [role=radio]", "els => els.map(e => e.getAttribute('aria-checked') + e.tabIndex)")
    assert checked() == ["true0", "false-1", "false-1", "false-1"], checked()
    sizes = p.eval_on_selector_all("#layerPicker [role=radio]", "els => els.map(e => [e.offsetWidth, e.offsetHeight])")
    assert all(w >= 44 and h >= 44 for w, h in sizes), sizes
    p.focus("#layerPicker [data-layer=rain]")
    p.keyboard.press("ArrowRight")
    assert p.evaluate("document.activeElement.dataset.layer") == "temp"
    assert checked() == ["false-1", "true0", "false-1", "false-1"], checked()
    p.wait_for_function("/^Showing/.test(document.getElementById('radarMsg').textContent)")
    assert p.get_attribute("#map", "aria-label") == "Map of temperature"
    assert not p.locator("#rainRow").is_visible() and p.locator("#fieldInfo").is_visible()
    p.keyboard.press("End")
    assert p.evaluate("document.activeElement.dataset.layer") == "air"
    p.keyboard.press("ArrowRight")
    assert p.evaluate("document.activeElement.dataset.layer") == "rain"
    assert p.locator("#rainRow").is_visible() and not p.locator("#fieldInfo").is_visible()
    # Back on rain, the radar is shown again and the drawn layer is gone.
    ops = p.evaluate("[...document.querySelectorAll('#map .rframe')].map(l => l.style.opacity)")
    assert ops.count("0.7") == 1, ops
    assert not p.locator("#map canvas.wf-field").count()
    p.keyboard.press("ArrowLeft")
    assert p.evaluate("document.activeElement.dataset.layer") == "air"
    s.assert_no_console_errors()
    s.close()


@test
def layers_draw_legends_and_here(browser, base):
    s = Session(browser, base, places=["pdx"], width=390)
    p = s.open(); open_radar(p)
    expect = {
        "temp": (r"^Here: \d+°$", ["Freezing", "32°F", "Cool", "Warm", "Hot", "Very hot", "104°F", "Blue is cold. Red is hot."]),
        "wind": (r"^Here: \d+ mph, (calm|a light breeze|breezy|windy|very windy|stormy winds)$", ["Calm", "Light breeze", "Breezy", "Windy", "Very windy", "mph", "Arrows show where the wind is going."]),
        "air": (r"^Here: air quality \d+, (Good|Moderate|Unhealthy for sensitive groups|Unhealthy|Very unhealthy|Hazardous)$",
                ["Good", "Moderate", "Unhealthy for sensitive groups", "Unhealthy", "Very unhealthy", "Hazardous", "0–50", "301+", "Good: great air for playing outside."]),
    }
    for k, (here, words) in expect.items():
        pick(p, k)
        share = painted(p)
        assert share > 0.9, (k, share)
        here_text = p.inner_text("#layerHere")
        assert re.match(here, here_text), (k, here_text)
        leg = p.inner_text("#layerLegend")
        for w in words:
            assert w in leg, (k, w, leg)
        assert p.inner_text("#layerRange").startswith("On this map:"), p.inner_text("#layerRange")
        # The canvas sits in Leaflet's overlay pane, so it moves with the map.
        assert p.evaluate("document.getElementById('fieldCanvas').parentElement.classList.contains('leaflet-overlay-pane')")
        s.shot(f"61-radar-{k}-390")
    # Temperature and wind share one request; air quality has its own. Both ask for 48 points at once.
    g = GRID(s)
    assert len(g) == 2, g
    for u in g:
        q = u.split("?", 1)[1]
        lat = q.split("latitude=")[1].split("&")[0].split(",")
        assert len(lat) == 48, len(lat)
    assert "current=temperature_2m,wind_speed_10m,wind_direction_10m" in g[0] and "temperature_unit=fahrenheit" in g[0] and "wind_speed_unit=mph" in g[0]
    assert "air-quality-api.open-meteo.com" in g[1] and "current=us_aqi" in g[1]
    credit = p.inner_text(".rcredit")
    assert "Temperature, wind and air quality: Open-Meteo (CC BY 4.0)" in credit and "RainViewer" in credit, credit
    assert "Open-Meteo" in p.inner_text(".leaflet-control-attribution")
    # The functions behind the words.
    w = p.evaluate("""(async () => { const r = await import('./js/radar.js'), f = await import('./js/radarfield.js');
      return [r.windWords(1, 'imperial'), r.windWords(8, 'imperial'), r.windWords(15, 'imperial'), r.windWords(25, 'imperial'), r.windWords(40, 'imperial'), r.windWords(60, 'imperial'),
              f.aqiCat(41)[2], f.aqiCat(51)[2], f.aqiCat(120)[2], f.aqiCat(180)[2], f.aqiCat(250)[2], f.aqiCat(400)[2],
              f.parseGrid('wx', {current: {temperature_2m: 5, wind_speed_10m: 3, wind_direction_10m: 90}}, 48).length]; })()""")
    assert w == ["calm", "a light breeze", "breezy", "windy", "very windy", "stormy winds", "Good", "Moderate", "Unhealthy for sensitive groups", "Unhealthy", "Very unhealthy", "Hazardous", 48], w
    s.assert_no_console_errors()
    s.close()
    s = Session(browser, base, places=["pdx"], width=1180, height=820)
    p = s.open(); open_radar(p)
    for k in ("temp", "wind", "air"):
        pick(p, k)
        assert painted(p) > 0.9
        s.shot(f"62-radar-{k}-1180")
    s.close()


@test
def layer_units_switch(browser, base):
    s = Session(browser, base, places=["pdx"], units="imperial")
    p = s.open(); open_radar(p)
    pick(p, "temp")
    assert "32°F" in p.inner_text("#layerLegend") and "°C" not in p.inner_text("#layerLegend")
    p.click("#t-places"); p.click("#openSettings")
    p.check("input[name=units][value=metric]")
    p.click("#t-radar")
    p.wait_for_function("document.getElementById('layerLegend').innerText.includes('0°C')", timeout=8000)
    leg = p.inner_text("#layerLegend")
    assert "Freezing 0°C" in leg and "Very hot 40°C" in leg and "°F" not in leg, leg
    assert any("temperature_unit=celsius" in u and "wind_speed_unit=kmh" in u for u in GRID(s)), GRID(s)
    pick(p, "wind")
    assert "km/h" in p.inner_text("#layerLegend") and re.search(r"km/h", p.inner_text("#layerHere"))
    s.assert_no_console_errors()
    s.close()


@test
def layer_failure_and_retry(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open(); open_radar(p)
    s.api.fail.add("grid")
    p.click("#layerPicker [data-layer=temp]")
    p.wait_for_selector("#radarMsg >> text=Couldn't load this map layer.")
    btn = p.locator("#radarMsg [data-retry=field]")
    assert btn.inner_text() == "Try again"
    assert p.locator("#map .leaflet-tile-loaded").count() > 0  # the base map still works
    assert not p.locator("#map canvas.wf-field").count()
    p.click("#map .leaflet-control-zoom-in")  # and can still be used
    s.api.fail.clear()
    # Zooming asks for the layer again, so on a quick machine it may already be back before the button is tapped.
    try:
        btn.click(timeout=3000)
    except Exception:
        assert not btn.count(), "the button is there but cannot be tapped"
    p.wait_for_function("/^Showing/.test(document.getElementById('radarMsg').textContent)", timeout=8000)
    assert painted(p) > 0.9
    s.assert_no_console_errors(allow=("Failed to load resource",))
    s.close()


@test
def layer_cache_and_debounce(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open(); open_radar(p)
    pick(p, "temp")
    n0 = len(GRID(s))
    pick(p, "wind")  # same request as temperature: answered from the cache
    assert len(GRID(s)) == n0
    home = p.evaluate("(async () => { const m = (await import('./js/radar.js')).radarMap(); const c = m.getCenter(); return [c.lat, c.lng, m.getZoom()]; })()")
    # Several quick moves make one request, after the map has been still for 600 ms.
    p.evaluate("(async () => { const m = (await import('./js/radar.js')).radarMap(); m.panBy([200, 0], {animate: false}); m.panBy([200, 0], {animate: false}); m.panBy([200, 0], {animate: false}); })()")
    p.wait_for_timeout(300)
    assert len(GRID(s)) == n0, "no request before the map has been still for 600 ms"
    p.wait_for_function(f"/^Showing/.test(document.getElementById('radarMsg').textContent)")
    p.wait_for_timeout(700)
    assert len(GRID(s)) == n0 + 1, GRID(s)
    # Panning back to where it was asks nothing new.
    p.evaluate(f"(async () => {{ const m = (await import('./js/radar.js')).radarMap(); m.setView([{home[0]}, {home[1]}], {home[2]}, {{animate: false}}); }})()")
    p.wait_for_timeout(1000)
    assert len(GRID(s)) == n0 + 1, GRID(s)
    assert painted(p) > 0.9
    s.assert_no_console_errors()
    s.close()


@test
def layer_demo_mode_makes_no_request(browser, base):
    s = Session(browser, base, demo=True)
    p = s.open(); open_radar(p)
    s.api.requests.clear()
    for k in ("temp", "wind", "air"):
        pick(p, k)
        assert p.inner_text("#radarMsg") == "Sample data, not real measurements."
        assert painted(p) > 0.9
    assert not [u for u in s.api.requests if "open-meteo" in u], s.api.requests
    s.assert_no_console_errors()
    s.close()


# ---------------- 3. Meet today's animals and Learn more ----------------
RENDER_MEET = """(async () => { const a = await import('./js/animals.js'), l = await import('./js/learn.js');
  l.resetMeet(); l.renderMeet(['panda-red', 'alala', 'glass-nouns'].map(id => a.SPECIES.find(s => s.id === id)), 'rainy'); })()"""
ANIMALS_JSON = {a["id"]: a for a in json.load(open(__import__("harness").ROOT / "data" / "animals.json", encoding="utf-8"))}


@test
def meet_card(browser, base):
    s = Session(browser, base, places=["pdx"], day=20803)
    p = s.open()
    ids = p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.dataset.id)")
    rows = p.locator("#meetList .meetrow")
    assert rows.count() == len(ids)
    names = rows.locator(".mname").all_inner_texts()
    for aid in ids:
        a = ANIMALS_JSON[aid]
        assert any(a["common"] in t and a["latin"] in t for t in names), (aid, names)
    # The koalas' records have a statusLabel: it replaces the status name.
    assert rows.nth(0).locator(".status").inner_text().endswith(ANIMALS_JSON[ids[0]]["statusLabel"])
    assert p.locator("#forecastBody > *").first.get_attribute("id") in ("meetCard", "status", "welcome") or p.evaluate(
        "[...document.querySelectorAll('#forecastBody > [id]')].map(e => e.id).filter(id => !['favs'].includes(id))[0]") == "meetCard"
    # A status badge in words plus dots, the sentence as plain text (word for word, no extra quotation marks) and its source link.
    p.evaluate(RENDER_MEET)
    r0 = rows.nth(0)
    red = ANIMALS_JSON["panda-red"]
    assert r0.locator(".status").inner_text().endswith("Endangered")
    assert r0.locator(".sdots").get_attribute("aria-hidden") == "true" and r0.locator(".sdots").inner_text() == "●●●○○"
    assert p.locator("#meetList .sampletag").count() == 0 and "Sample" not in p.inner_text("#meetList")
    assert r0.locator(".mq").inner_text() == red["homeSentence"], r0.locator(".mq").inner_text()
    assert red["quote"] in r0.locator(".mq").inner_text()
    assert r0.locator("blockquote").count() == 0
    src = r0.locator(".msrc a")
    assert src.get_attribute("href") == red["quoteUrl"] and red["quoteSource"] in src.inner_text() and r0.locator(".msrc").inner_text().startswith("Source: " + red["quoteSource"])
    assert rows.nth(1).locator(".status").inner_text().endswith("Extinct in the Wild")
    assert rows.nth(2).locator(".status").inner_text().endswith("Scientists recommend Endangered; not yet officially listed")
    assert rows.nth(2).locator(".sdots").inner_text() == "●●●○○"
    p.locator("#meetCard").scroll_into_view_if_needed()
    s.shot("63-meet-390")
    # Keyboard: Learn more opens the screen; Escape brings focus back to the button.
    btn = rows.nth(0).locator("[data-learn]")
    assert btn.get_attribute("aria-label") == "Learn more about the Himalayan red panda" and btn.inner_text() == "Learn more"
    btn.focus(); p.keyboard.press("Enter")
    p.wait_for_selector("dialog#sheet.learnsheet[open]")
    assert p.inner_text("#sheetTitle") == "Himalayan red panda"
    p.keyboard.press("Escape")
    p.wait_for_function("document.activeElement.dataset.learn === 'panda-red'")
    s.assert_no_console_errors()
    s.close()
    s = Session(browser, base, places=["pdx"], width=1180, height=820)
    p = s.open(); p.evaluate(RENDER_MEET)
    p.locator("#meetCard").scroll_into_view_if_needed()
    s.shot("64-meet-1180")
    s.close()


@test
def learn_more_screen(browser, base):
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    red = ANIMALS_JSON["panda-red"]
    # No record has photos yet. For this test only, give the red panda two that load and one that is missing.
    p.evaluate("""(async () => { const c = await import('./js/conservation.js'); const r = c.recordFor('panda-red');
      const ph = (src, title) => ({src, title, author: 'Test author', license: 'CC BY 4.0', licenseUrl: 'https://creativecommons.org/licenses/by/4.0/', page: 'https://commons.wikimedia.org/wiki/File:Test.jpg'});
      r.photos = [ph('icons/icon-512.png', 'Test photo 1'), ph('icons/icon-192.png', 'Test photo 2'), ph('photos/missing-for-test.png', 'Missing photo')]; })()""")
    p.click("#t-places"); p.click("#openSettings")
    p.click('#library [data-animal="panda-red"]')
    p.wait_for_selector("dialog#sheet.learnsheet[open]")
    body = p.locator("#sheetBody")
    # Full screen on a phone, large type.
    assert p.evaluate("Math.round(document.getElementById('sheet').getBoundingClientRect().width)") == 390
    assert p.evaluate("parseFloat(getComputedStyle(document.querySelector('#sheetBody .learn p')).fontSize)") >= 18
    assert "Ailurus fulgens" in body.inner_text() and body.locator(".aname .sr").text_content().startswith("Himalayan red panda")
    assert body.locator(".asprite").get_attribute("aria-label").startswith("Cartoon of a Himalayan red panda")
    assert body.locator(".agroup").inner_text() == "Himalayan forest"
    assert body.locator(".lstatus .status").inner_text().endswith("Endangered")
    assert "very high chance of disappearing from the wild" in body.locator(".lstatus").inner_text()
    assert body.locator(".lstatus a").get_attribute("href") == red["statusUrl"]
    assert red["learnMore"] in body.inner_text()
    assert "Climate change is one of several dangers for this animal." in body.locator(".climate").inner_text()
    assert not body.locator("#h-people").count(), "no people text for the red panda"
    # Real photos: up to 3, lazy, fixed boxes, alt text, credit and licence links, and a calm message when one fails.
    figs = body.locator(".photos figure")
    assert figs.count() == 3
    assert body.locator(".photos img").evaluate_all("els => els.every(i => i.loading === 'lazy' && i.alt)")
    ratios = body.locator(".pbox").evaluate_all("els => els.map(e => e.getBoundingClientRect().height / e.getBoundingClientRect().width)")
    assert all(abs(r - 0.75) < 0.01 for r in ratios), ratios
    cap = figs.nth(0).locator("figcaption")
    assert "Photo: Test author, CC BY 4.0" in cap.inner_text().replace("\n", " ").replace(" (opens in a new tab after a grown-up check)", "")
    assert cap.locator("a").nth(0).get_attribute("href") == "https://commons.wikimedia.org/wiki/File:Test.jpg"
    assert cap.locator("a").nth(1).get_attribute("href") == "https://creativecommons.org/licenses/by/4.0/"
    p.locator("#h-photos").scroll_into_view_if_needed()
    body.locator(".photos li:nth-child(3) .pbox").scroll_into_view_if_needed()
    p.wait_for_function("document.querySelectorAll('#sheetBody .pbox.failed').length === 1", timeout=5000)
    assert figs.nth(2).locator(".pfail").inner_text() == "Photo couldn't load"
    assert p.inner_text("#h-where") == "Where this comes from"
    assert body.locator(".srclist a").evaluate_all("els => els.map(e => e.getAttribute('href'))") == [x["url"] for x in red["sources"]]
    todo = body.locator(".todo li").all_inner_texts()
    assert len(todo) == 3 and "tell someone" in todo[0] and "grown-up" in todo[1] and "nature" in todo[2], todo
    # The six natural behaviours come last, with short labels and the record's words (without the artist's frame notes).
    last = p.evaluate("[...document.querySelector('#sheetBody .learn').children].slice(-1).map(e => e.getAttribute('aria-labelledby'))")
    assert last == ["h-behave"], last
    assert body.locator(".outfits").count() == 0
    labs = body.locator(".behaviours .blab b").all_inner_texts()
    assert labs == ["Resting", "Moving", "Moving", "Eating", "Its special thing", "Sleeping"], labs
    words = body.locator(".behaviours .blab").all_inner_texts()
    assert all("frame" not in w for w in words), words
    assert red["behaviours"][3][1:] in words[3], (red["behaviours"][3], words[3])
    pos = body.locator(".behaviours .bthumb").evaluate_all("els => els.map(e => e.style.backgroundPosition)")
    assert pos == ["0% 0%", "25% 0%", "50% 0%", "75% 0%", "100% 0%", "0% 100%"], pos
    s.shot("65-learn-390-top")
    p.locator("#h-photos").scroll_into_view_if_needed(); s.shot("66-learn-390-photos")
    p.locator("#h-behave").scroll_into_view_if_needed(); s.shot("67-learn-390-behaviours")
    from test_app import A11Y
    issues = p.evaluate(A11Y)
    assert not issues, issues
    p.keyboard.press("Escape")
    p.wait_for_function("document.activeElement.dataset.animal === 'panda-red'")
    # An animal with no photos hides "Real photos"; an animal with a people text shows it with its source.
    p.click('#library [data-animal="golden"]'); p.wait_for_selector("dialog#sheet[open]")
    assert not body.locator("#h-people").count()
    # Real photos show with who took them and the licence; every link out goes through the grown-up check.
    assert body.locator("#h-photos").count() == 1 and body.locator(".photos li").count() == 3
    cap = body.locator(".photos figcaption").first.inner_text()
    assert "Photo: Brian Gratwicke" in cap and "CC BY 2.0" in cap, cap
    assert body.locator(".lstatus .status").inner_text().endswith("Critically Endangered")
    p.keyboard.press("Escape")
    p.click('#library [data-animal="glass-manduriacu"]'); p.wait_for_selector("dialog#sheet[open]")
    assert not body.locator("#h-photos").count()
    p.keyboard.press("Escape")
    pyg = ANIMALS_JSON["sloth-pygmy"]
    p.click('#library [data-animal="sloth-pygmy"]'); p.wait_for_selector("dialog#sheet[open]")
    assert p.inner_text("#h-people") == "People and this animal"
    assert pyg["indigenous"] in body.locator("[aria-labelledby=h-people]").inner_text()
    assert body.locator("[aria-labelledby=h-people] a").get_attribute("href") == pyg["indigenousUrl"]
    p.keyboard.press("Escape")
    # EW status line, and every climate line.
    p.click('#library [data-animal="alala"]'); p.wait_for_selector("dialog#sheet[open]")
    assert "Extinct in the Wild" in body.locator(".lstatus").inner_text() and "no longer lives free in nature" in body.locator(".lstatus").inner_text()
    p.keyboard.press("Escape")
    html = p.evaluate("""(async () => { const c = await import('./js/conservation.js'), l = await import('./js/learn.js'), a = await import('./js/animals.js');
      const s = a.SPECIES.find(x => x.id === 'koala-nsw'), r = c.recordFor('koala-nsw'), keep = r.climate, out = [];
      for (const k of ['main', 'one of several', 'not a main threat', 'unclear']) { r.climate = k; out.push(l.learnHTML(s, 'sunny')); }
      r.climate = keep; return out; })()""")
    assert "Climate change is one of the main dangers for this animal." in html[0]
    assert "Climate change is one of several dangers for this animal." in html[1]
    assert "Climate change is not the main danger for this animal; the bigger problems are described above." in html[2]
    assert "Scientists are still studying how climate change affects this animal." in html[3]
    # The statusLabel replaces the status name on this screen too.
    p.click('#library [data-animal="glass-mashpi"]'); p.wait_for_selector("dialog#sheet[open]")
    assert body.locator(".lstatus .status").inner_text().endswith("Scientists recommend Endangered; not yet officially listed")
    s.assert_no_console_errors(allow=("Failed to load resource",))
    s.close()
    s = Session(browser, base, places=["pdx"], width=1180, height=820)
    p = s.open()
    p.click("#t-places"); p.click("#openSettings")
    p.click('#library [data-animal="sloth-pygmy"]'); p.wait_for_selector("dialog#sheet[open]")
    p.wait_for_timeout(300)
    s.shot("68-learn-1180")
    s.close()


@test
def conservation_records_follow_the_rules(browser, base):
    """Every animal's record comes from data/animals.json, unchanged, and follows the rules."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    recs = p.evaluate("(async () => { const c = await import('./js/conservation.js'), a = await import('./js/animals.js'); return a.ANIMALS.map(x => [x.id, c.recordFor(x.id), c.wordCount(c.recordFor(x.id).learnMore)]); })()")
    assert len(recs) == 32
    for aid, r, words in recs:
        assert r == ANIMALS_JSON[aid], f"{aid}: the app's data differs from data/animals.json (run tools/build_data.py)"
        assert words <= 75, f"{aid}: learnMore has {words} words (most allowed: 75)"
        assert r["status"] in ("NT", "VU", "EN", "CR", "EW"), aid
        assert r["climate"] in ("main", "one of several", "not a main threat", "unclear"), aid
        assert r["homeSentence"] and r["quoteSource"] and r["quoteUrl"].startswith("https://"), aid
        assert r["quote"] in r["homeSentence"], aid
        assert 0 < len(r["quote"].split()) < 15, f"{aid}: the quote must be under 15 words"
        assert r["common"] and r["latin"], f"{aid}: every animal has a common and a Latin name"
        assert 0 <= len(r["photos"]) <= 3, aid
        for ph in r["photos"]:
            assert all(ph.get(k) for k in ("src", "title", "author", "license", "licenseUrl", "page")), (aid, ph)
        assert r["indigenous"] is None or r["indigenousUrl"].startswith("https://"), aid
        for src in r["sources"]:
            # Two IUCN links in the data are http:// (noted in the batch 4 report); they still show as links.
            assert src["title"] and src["url"].startswith(("https://", "http://")), aid
        assert "Sample" not in r["homeSentence"] and "example.org" not in json.dumps(r), aid
    # The old sample records and the "Sample text" tag are gone.
    js = (__import__("harness").ROOT / "js" / "conservation.js").read_text() + (__import__("harness").ROOT / "js" / "learn.js").read_text()
    assert "sample" not in js.lower(), "no sample records or sample tag left"
    # The word counter itself: 76 words must fail.
    assert p.evaluate("(async () => (await import('./js/conservation.js')).wordCount(Array(76).fill('word').join(' ')))()") == 76
    s.close()


# ---------------- 4. Kid-friendly words ----------------
@test
def kid_friendly_words(browser, base):
    s = Session(browser, base, places=["denver"])
    p = s.open()
    card = p.locator(".alertcard").first
    assert card.locator(".kidline").inner_text() == "There is an official weather alert. Ask a grown-up to read it with you."
    card.click(); p.wait_for_selector("dialog#sheet[open]")
    first = p.locator("#sheetBody > *").first
    assert first.inner_text() == "There is an official weather alert. Ask a grown-up to read it with you."
    # The official wording is still there, word for word.
    raw = json.load(open(__import__("harness").FIX / "alerts-denver.json"))["features"][0]["properties"]
    assert raw["headline"] in p.inner_text("#sheetBody")
    p.keyboard.press("Escape")
    assert "UV tells you how strong the sun is." in p.inner_text("#uvCard")
    tiles = p.inner_text("#tiles")
    for phrase in ("How strong the sun is.", "How far you can see.", "How much rain or snow is expected today.", "How clean the air is"):
        assert phrase in tiles, phrase
    whole = p.evaluate("document.body.innerText").lower()
    for word in ("precipitation", "visibility is low", "suggestions from the forecast only"):
        assert word not in whole, word
    s.assert_no_console_errors()
    s.close()


@test
def batch3_accessibility(browser, base):
    from test_app import A11Y, _ratio
    s = Session(browser, base, places=["pdx"], width=390)
    p = s.open()
    p.evaluate(RENDER_MEET)
    issues = [f"forecast: {i}" for i in p.evaluate(A11Y)]
    open_radar(p)
    for k in ("rain", "temp", "wind", "air"):
        pick(p, k)
        issues += [f"radar {k}: {i}" for i in p.evaluate(A11Y)]
    assert not issues, "\n".join(issues[:12])
    # Status badges: white text on each colour passes AA.
    cols = p.evaluate("""(() => ['NT','VU','EN','CR','EW'].map(k => { const e = document.createElement('span'); e.className = 'status st-' + k; document.body.appendChild(e);
      const c = getComputedStyle(e).backgroundColor; e.remove(); return c.match(/\\d+/g).slice(0, 3).map(Number); }))()""")
    for c in cols:
        assert _ratio(c, [255, 255, 255]) >= 4.5, c
    s.assert_no_console_errors()
    s.close()


# ---------------- 5. Same rules and words as the iPhone app (fixes ported from the Swift app) ----------------
@test
def iphone_rules_in_code(browser, base):
    """Grown-up gate questions, headline rules, what to wear and bring, visibility, polar days and mid-sentence days."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    r = p.evaluate("""async () => {
      const G = await import('./js/gate.js'), B = await import('./js/brain.js'), P = await import('./js/planner.js'), U = await import('./js/util.js');
      const out = {};
      out.q = [G.question(7, 6), G.question(23, 7), G.question(12, 9), G.question(29, 3)];
      out.probs = Array.from({ length: 600 }, () => G.randomProblem());
      out.rest = [G.TRIES_BEFORE_REST, G.REST_SECONDS, G.RESTING, G.WRONG];
      // Mood: feels-like temperature, and hot or cold before windy.
      out.mood = [B.moodFor({ code: 3, temp: 40, feels: 30, wind: 30, isDay: true }, 'imperial'),
                  B.moodFor({ code: 0, temp: 86, feels: 91, wind: 25, isDay: true }, 'imperial'),
                  B.moodFor({ code: 0, temp: 60, feels: 60, wind: 25, isDay: true }, 'imperial'),
                  B.moodFor({ code: 0, temp: 2, feels: -3, wind: 10, isDay: true }, 'metric')];
      const W = (code, rain) => ({ source: 'sample', units: 'imperial', offset: 0, alerts: [], hourly: [], daily: [],
        current: { time: 0, code, temp: 50, feels: 50, wind: 5, isDay: true },
        minutely: [0, 1, 2, 3].map((i) => ({ time: i * 900e3, precip: rain ? 0.05 : 0 })) });
      out.headline = { freezing: B.verdict(W(66, true), 0), drizzle: B.verdict(W(56, false), 0), storm: B.verdict(W(95, true), 0),
        rain: B.verdict(W(63, true), 0), cloudy: B.verdict(W(3, false), 0), alert: B.KID_ALERT_LINE };
      // What to wear (a walk adds 4°F of exertion).
      const H = (t, o) => Object.assign({ time: t * 3600e3, temp: 60, feels: 60, pop: 5, code: 1, wind: 4, gusts: 6, uv: 1, isDay: true }, o);
      const walk = P.act('walk');
      out.wear = { hot: P.outfit(walk, H(9, { feels: 86 }), 'imperial'), warm: P.outfit(walk, H(9, { feels: 80 }), 'imperial'),
        cool: P.outfit(walk, H(9, { feels: 36 }), 'imperial'), frozen: P.outfit(walk, H(9, { feels: 10 }), 'imperial'),
        icy: P.outfit(walk, H(9, { feels: 30, code: 66, pop: 90 }), 'imperial') };
      const when = (h) => h.time / 3600e3 + ":00";
      out.bring = {
        storm: P.bringLater(H(9), [H(12, { code: 95, pop: 90 })], 'imperial', when),
        icy: P.bringLater(H(9, { feels: 34 }), [H(12, { code: 67, pop: 80, feels: 33 })], 'imperial', when),
        drizzleThenRain: P.bringLater(H(9, { code: 51, pop: 60 }), [H(12, { code: 63, pop: 85 }), H(13, { code: 65, pop: 90 })], 'imperial', when),
        rain: P.bringLater(H(9), [H(12, { code: 63, pop: 85 }), H(13, { code: 63, pop: 90 })], 'imperial', when),
        stormNow: P.bringLater(H(9, { code: 95, pop: 90 }), [H(12, { code: 95, pop: 90 })], 'imperial', when),
      };
      out.vis = [U.visText(5280 * 3, 'imperial'), U.visText(5280 * 12, 'imperial'), U.visText(16000, 'metric'), U.visText(1800, 'metric')];
      const day = Date.UTC(2026, 11, 21);
      out.sun = [B.hasSunTimes({ sunrise: day + 7 * 3600e3, sunset: day + 16 * 3600e3 }), B.hasSunTimes({ sunrise: day, sunset: day }),
                 B.hasSunTimes({ sunrise: 0, sunset: 0 }), B.hasSunTimes({ sunrise: null, sunset: null }), B.hasSunTimes(undefined)];
      out.mid = ['Today', 'Tonight', 'Tomorrow', 'Thu'].map(U.midSentence);
      return out;
    }""")
    assert r["q"] == ["What is seven times six?", "What is twenty-three times seven?", "What is twelve times nine?", "What is twenty-nine times three?"], r["q"]
    assert all(13 <= a <= 29 and a % 10 != 0 and 6 <= b <= 9 for a, b in r["probs"]), "two digits (never a round ten) times 6 to 9"
    assert len({a for a, _ in r["probs"]}) >= 12 and len({b for _, b in r["probs"]}) == 4
    assert r["rest"] == [3, 30, "Too many tries. Wait a little, then ask a grown-up.", "Not quite. Ask a grown-up to help."], r["rest"]
    assert r["mood"] == ["cold", "hot", "windy", "cold"], r["mood"]
    h = r["headline"]
    assert h["freezing"] == h["drizzle"] == "Freezing rain. Paths and steps may be icy, so walk carefully.", h
    assert h["storm"].startswith("Thunderstorms nearby."), h["storm"]
    assert h["rain"].startswith("Rain for at least the next"), h["rain"]
    assert h["cloudy"].startswith("Gray clouds. No rain right now."), h["cloudy"]
    assert h["alert"] == "There is an official weather alert. Ask a grown-up to read it with you."
    w = r["wear"]
    assert w["hot"][:2] == ["Light, cool top and shorts", "Water to drink"], w["hot"]
    assert w["warm"][0] == "Light, cool top and shorts" and "Water to drink" not in w["warm"], w["warm"]
    assert w["cool"][0] == "Jacket or fleece over a long-sleeve shirt", w["cool"]
    assert w["frozen"][0] == "Very warm coat, warm layers underneath, hat, gloves and warm boots", w["frozen"]
    assert "Waterproof jacket and boots with a good grip" in w["icy"] and not any("Rain jacket" in x for x in w["icy"]), w["icy"]
    b = r["bring"]
    assert "Thunderstorms possible around 12:00: plan to be indoors then" in b["storm"] and not any("umbrella" in x for x in b["storm"]), b["storm"]
    assert "Boots with a good grip: freezing rain around 12:00" in b["icy"], b["icy"]
    assert "A rain jacket and rain boots: heavier rain around 12:00" in b["drizzleThenRain"], b["drizzleThenRain"]
    assert "Rain boots: it could get very wet" in b["rain"], b["rain"]
    assert not any("Thunderstorms" in x for x in b["stormNow"]), b["stormNow"]
    assert r["vis"] == ["3.0 mi", "12 mi", "16 km", "1.8 km"], r["vis"]
    assert r["sun"] == [True, False, False, False, False], r["sun"]
    assert r["mid"] == ["today", "tonight", "tomorrow", "Thu"], r["mid"]
    s.assert_no_console_errors()
    s.close()


@test
def iphone_rules_on_screen(browser, base):
    """Polar days, trace snow, the plan footer, Settings words, search failure, and every way out behind the gate."""
    s = Session(browser, base, places=["pdx"])
    s.ctx.add_init_script("window.__opened = []; window.open = (...a) => { window.__opened.push(a); return null; };")
    p = s.open()
    tiles = p.evaluate("""async () => {
      const F = await import('./js/forecast.js'), St = await import('./js/state.js'), B = await import('./js/brain.js');
      const w = St.currentWeather(), now = B.nowOf(w), ti = B.todayIndex(w, now), out = {};
      const keep = w.daily.map((d) => [d.sunrise, d.sunset, d.snowSum]);
      // A polar day: the feed gives the same time for sunrise and sunset.
      w.daily.forEach((d) => { d.sunrise = d.date; d.sunset = d.date; });
      F.renderBody(w); out.polar = document.getElementById('tiles').innerText;
      w.daily.forEach((d, i) => { d.sunrise = keep[i][0]; d.sunset = keep[i][1]; });
      // Trace snow is not shown; real snow is.
      w.daily.forEach((d) => { d.snowSum = 0.04; });
      F.renderBody(w); out.trace = [document.getElementById('snowCard').hidden, document.getElementById('days').innerText];
      out.traceSheet = F.daySheet(w, ti).body;
      w.daily[ti].snowSum = 0.3;
      F.renderBody(w); out.snow = document.getElementById('snowCard').hidden;
      w.daily.forEach((d, i) => { d.snowSum = keep[i][2]; });
      F.renderBody(w); out.normal = document.getElementById('tiles').innerText;
      return out;
    }""")
    for word in ("Sunrise", "Sunset", "Golden hour", "Blue hour", "12:00 AM"):
        assert word not in tiles["polar"], (word, tiles["polar"])
    assert "Golden hour" in tiles["normal"] and ("Sunset" in tiles["normal"] or "Sunrise" in tiles["normal"])
    assert tiles["trace"][0] is True and "0.0 in" not in tiles["trace"][1], tiles["trace"]
    assert "of snow" not in tiles["traceSheet"]
    assert tiles["snow"] is False
    # The plan footer: "For today at 3 PM", never "For Today 3 PM".
    p.click("#t-plan"); p.click("#planList .actrow >> nth=0"); p.wait_for_selector("#leavingAt")
    p.select_option("#leavingAt", "2")
    foot = p.inner_text("#planDetail .groupfoot")
    assert re.match(r"^For (today|tonight|tomorrow) at \d{1,2} (AM|PM): ", foot), foot
    # Settings words.
    p.click("#t-places"); p.click("#openSettings")
    st = p.inner_text("#tab-settings")
    for phrase in ("animals that live there, or once did", "Weather Frog uses these free sources. Official warnings are only for places in the United States.",
                   "Real photos of the animals come from Wikimedia Commons when you open Learn more.", "A check mark shows the animals you have met."):
        assert phrase in st, phrase
    assert "tick" not in st.lower() and "colour" not in p.content().lower()
    # Search: a failure says so; shortening the text clears "Searching…".
    p.click("#settingsBack")
    s.api.fail.add("geocode")
    p.fill("#searchInput", "Lisbon"); p.click("#searchForm button[type=submit]")
    p.wait_for_function("/Can't search right now/.test(document.getElementById('searchResults').textContent)")
    assert p.inner_text("#searchResults") == "Can't search right now. Check your internet connection."
    s.api.fail.discard("geocode")
    p.fill("#searchInput", "Lisbon"); p.click("#searchForm button[type=submit]"); p.fill("#searchInput", "L")
    p.wait_for_timeout(600)
    assert p.inner_text("#searchResults").strip() == "", p.inner_text("#searchResults")
    # The gate: a question in words, and a rest after three wrong answers.
    p.click("#t-forecast")
    p.click("#credit a >> nth=0"); p.wait_for_selector("dialog#gate[open]")
    q = p.inner_text("label.gateq")
    assert re.match(r"^What is (twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty(-[a-z]+)?) times (three|four|five|six|seven|eight|nine)\?$", q), q
    for i in range(3):
        p.fill("#gateAnswer", "1"); p.keyboard.press("Enter")
        if i < 2:
            assert p.inner_text("#gateMsg") == "Not quite. Ask a grown-up to help."
    assert p.inner_text("#gateMsg") == "Too many tries. Wait a little, then ask a grown-up."
    assert p.is_disabled("#gateGo")
    # Even the right answer opens nothing while it rests, and closing and opening again does not skip the rest.
    words = p.evaluate("""async () => { const G = await import('./js/gate.js'); const m = {}; for (let n = 0; n < 100; n++) m[G.words(n)] = n; return m; }""")
    a, b = p.inner_text("#gateQ").split(" times ")
    p.fill("#gateAnswer", str(words[a] * words[b])); p.keyboard.press("Enter")
    assert p.evaluate("window.__opened.length") == 0
    p.click("#gateCancel"); p.click("#credit a >> nth=0"); p.wait_for_selector("dialog#gate[open]")
    assert p.is_disabled("#gateGo") and "Too many tries" in p.inner_text("#gateMsg")
    p.click("#gateCancel")
    # Middle click, the right-click menu and dragging a link out are caught too.
    caught = p.evaluate("""() => { const a = document.querySelector('#credit a');
      const ctx = new MouseEvent('contextmenu', { bubbles: true, cancelable: true }); a.dispatchEvent(ctx);
      const drag = new Event('dragstart', { bubbles: true, cancelable: true }); a.dispatchEvent(drag);
      const mid = new MouseEvent('auxclick', { bubbles: true, cancelable: true, button: 1 }); a.dispatchEvent(mid);
      return [ctx.defaultPrevented, drag.defaultPrevented, mid.defaultPrevented, document.getElementById('gate').open]; }""")
    assert caught == [True, True, True, True], caught
    p.click("#gateCancel")
    assert p.evaluate("window.__opened.length") == 0 and len(s.ctx.pages) == 1
    s.assert_no_console_errors(allow=("Failed to load resource", "ERR_FAILED"))
    s.close()


@test
def saved_forecast_follows_the_place(browser, base):
    """A saved forecast belongs to where it was fetched: a place that moved never shows the old town's numbers."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    # The same place id ("My location" keeps one id), now somewhere else, while the internet is down.
    p.evaluate("""localStorage.setItem('wf-places', JSON.stringify([{ id: 'p5391959', name: 'My location', region: '', lat: 39.7392, lon: -104.9847, cc: 'US' }]))""")
    s.api.fail.add("all")
    p.reload()
    p.wait_for_function("/Couldn't get the forecast|No internet/.test(document.getElementById('status').textContent)")
    st = p.inner_text("#status")
    assert "Couldn't get the forecast" in st and "No internet." not in st, st
    s.assert_no_console_errors(allow=("Failed to load resource", "ERR_INTERNET_DISCONNECTED", "ERR_FAILED"))
    s.close()
