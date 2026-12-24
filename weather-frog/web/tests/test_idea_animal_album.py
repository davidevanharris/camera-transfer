"""Animal album and secret spot map: every animal that has visited is kept on the device and shown with its
picture and both names (a tap opens Learn more); the others are grey shapes with the wild place they live in.
Under them, every wild place has four dots, one for each secret spot, filled in once found and kept on later days.
Nothing is counted, scored or taken away, and the design demo keeps nothing."""
import json, re
from harness import test, Session
from test_batch4 import demo, ANIMALS, LANDS

SEND = "(n) => import('./js/scene.js').then(m => m.sendTo(n))"
ALBUM = "JSON.parse(localStorage.getItem('wf-album'))"
NONE = "Four secret spots are hiding here."
DOTS = "(id) => [...document.querySelectorAll(`#albumMap [data-land=\"${id}\"] .aldot`)].map(d => d.classList.contains('on'))"
FOUND = "(id) => document.querySelector(`#albumMap [data-land=\"${id}\"] .alfound`).textContent"


def land(lid):
    return next(l for l in LANDS if l["id"] == lid)


def open_album(p):
    p.click("#openAlbum")
    p.wait_for_selector("#tab-album.on")
    return p


@test
def idea_album_shows_met_animals_and_grey_shapes(browser, base):
    """All 32 animals: the ones that have visited with picture, common and Latin name; the rest as grey shapes."""
    s = Session(browser, base, places=["pdx"], day=20803)   # Gum tree forest: koalas
    p = s.open()
    seen = sorted(set(p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.dataset.id)")))
    assert seen, "the day should have animals"
    assert p.inner_text("#openAlbum") == "Animal album"
    open_album(p)
    assert p.evaluate("document.activeElement.id") == "h-album" and p.inner_text("#h-album") == "Animal album"
    # The album belongs to Forecast: that tab stays the chosen one, and the forecast itself is out of the way.
    assert p.get_attribute("#t-forecast", "aria-selected") == "true" and p.is_hidden("#tab-forecast")
    assert p.locator("#albumAnimals > li").count() == 32
    met = sorted(p.eval_on_selector_all("#albumAnimals button[data-album]", "els => els.map(e => e.dataset.album)"))
    assert met == seen, (met, seen)
    assert p.evaluate("window.__wfAlbum().met") == seen
    for aid in seen:
        a = next(x for x in ANIMALS if x["id"] == aid)
        tile = p.locator(f'#albumAnimals [data-album="{aid}"]')
        assert tile.locator(".alname").inner_text() == a["common"] and tile.locator(".allatin").inner_text() == a["latin"], aid
        assert tile.get_attribute("aria-label") == f"{a['common']}, {a['latin']}", aid
        assert f"sprites/{aid}.webp" in tile.locator(".althumb").get_attribute("style"), aid
        assert p.evaluate("(id) => getComputedStyle(document.querySelector(`[data-album=\"${id}\"] .althumb`)).filter", aid) == "none", aid
    # Not met yet: the same picture as a grey shape, no name, and where it lives. It is not a button.
    unmet = p.eval_on_selector_all("#albumAnimals [data-unmet]", "els => els.map(e => [e.dataset.unmet, e.tagName, e.querySelector('.alname').textContent, e.querySelector('.allives').textContent, getComputedStyle(e.querySelector('.althumb')).filter, e.querySelector('.althumb').getAttribute('style')])")
    assert len(unmet) == 32 - len(seen)
    for aid, tag, name, lives, filt, style in unmet:
        a = next(x for x in ANIMALS if x["id"] == aid)
        assert tag == "DIV" and name == "Not met yet", (aid, tag, name)
        assert lives == "Lives in: " + land(a["landscape"])["title"], (aid, lives)
        assert "brightness(0)" in filt and f"sprites/{aid}.webp" in style, (aid, filt, style)
        assert a["common"] not in name + lives, aid
    # Nothing to beat: no counts, no percent, no streaks anywhere on the screen.
    words = p.inner_text("#tab-album")
    assert not re.search(r"\d+ of \d+|\d\s*/\s*\d|%|streak|score", words, re.I), words[:300]
    # A met animal opens the Learn more card; Escape puts the focus back on its picture.
    first = seen[0]
    tile = p.locator(f'#albumAnimals [data-album="{first}"]')
    tile.focus(); p.keyboard.press("Enter")
    p.wait_for_selector("dialog#sheet[open]")
    assert p.inner_text("#sheetTitle") == next(x for x in ANIMALS if x["id"] == first)["common"]
    assert p.locator("#sheetBody .behaviours li").count() == 6
    p.keyboard.press("Escape")
    p.wait_for_function(f"document.activeElement.dataset.album === {json.dumps(first)}")
    # Back to Forecast, with the focus on the button that opened the album.
    p.click("#albumBack")
    assert p.is_visible("#tab-forecast") and p.is_hidden("#tab-album")
    assert p.evaluate("document.activeElement.id") == "openAlbum"
    s.assert_no_console_errors()
    s.close()


@test
def idea_album_keeps_secret_spots_across_days(browser, base):
    """Twenty wild places with four dots each. A dot fills in when its spot is found and is still filled the next day."""
    s = Session(browser, base, places=["pdx"], day=20803)   # Gum tree forest, Australia
    p = s.open()
    p.wait_for_selector("#spots .spot")
    day1 = sorted(set(p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.dataset.id)")))
    for n in (3, 1, 3):   # the same spot twice is kept once
        p.evaluate(SEND, n)
    assert p.evaluate(ALBUM) == {"spots": {"eucalypt": [1, 3]}}
    open_album(p)
    assert p.locator("#albumMap > li").count() == 20
    assert p.eval_on_selector_all("#albumMap .alland", "els => els.map(e => e.textContent)") == [l["title"] for l in LANDS]
    assert p.locator("#albumMap .aldot").count() == 80
    gum = land("eucalypt")
    assert p.evaluate(DOTS, "eucalypt") == [False, True, False, True]
    assert p.evaluate(FOUND, "eucalypt") == f"Found: {gum['spots'][1]['name']}, {gum['spots'][3]['name']}."
    # The dots sit where the spots are in the picture, left to right.
    left = p.eval_on_selector_all('#albumMap [data-land="eucalypt"] .aldot', "els => els.map(e => parseFloat(e.style.left))")
    assert left == [round(sp["x"] * 100, 1) for sp in gum["spots"]], left
    assert "land-eucalypt.webp" in p.get_attribute('#albumMap [data-land="eucalypt"] img', "src")
    others = [l["id"] for l in LANDS if l["id"] != "eucalypt"]
    for lid in others:
        assert p.evaluate(DOTS, lid) == [False] * 4 and p.evaluate(FOUND, lid) == NONE, lid
    assert not re.search(r"\d+ of \d+|%", p.inner_text("#albumMap"))
    # The next day is another wild place. Today's spots start again; the album still has yesterday's.
    # Mountain valley, Costa Rica. Fixed in place, so it wins whichever order the two day scripts run in.
    s.ctx.add_init_script("Object.defineProperty(window, '__wfDay', { value: 20804, writable: false, configurable: false });")
    p.reload()
    p.wait_for_function("window.__wfScene() && window.__wfScene().land === 'costarica'")
    p.wait_for_selector("#spots .spot")
    assert p.evaluate("window.__wfScene().found") == [] and p.inner_text("#spotsLine") == "Secret spots found: 0 of 4"
    p.evaluate(SEND, 0)
    assert p.evaluate(ALBUM) == {"spots": {"eucalypt": [1, 3], "costarica": [0]}}
    assert p.evaluate("window.__wfAlbum().spots") == {"eucalypt": [1, 3], "costarica": [0]}
    day2 = sorted(set(p.eval_on_selector_all("#animals .critter", "els => els.map(e => e.dataset.id)")))
    open_album(p)
    assert p.evaluate(DOTS, "eucalypt") == [False, True, False, True]
    assert p.evaluate(DOTS, "costarica") == [True, False, False, False]
    assert p.evaluate(FOUND, "costarica") == f"Found: {land('costarica')['spots'][0]['name']}."
    # Both days' animals are in the album now.
    met = sorted(p.eval_on_selector_all("#albumAnimals button[data-album]", "els => els.map(e => e.dataset.album)"))
    assert met == sorted(set(day1) | set(day2)), (met, day1, day2)
    s.assert_no_console_errors()
    s.close()


@test
def idea_album_demo_keeps_nothing(browser, base):
    """The design demo is pretend: its animals and spots are not put in the album. The album still opens."""
    s, p = demo(browser, base, 20803)
    p.wait_for_selector("#spots .spot")
    p.evaluate(SEND, 0)
    assert p.evaluate("window.__wfScene().found") == [0]
    assert p.evaluate("localStorage.getItem('wf-album')") is None
    open_album(p)
    assert p.locator("#albumAnimals [data-unmet]").count() == 32 and p.locator("#albumAnimals [data-album]").count() == 0
    assert p.locator("#albumMap .aldot.on").count() == 0
    s.assert_no_console_errors()
    s.close()


@test
def idea_album_rules(browser, base):
    """The small rules behind it (js/album.js), and a device that cannot save: the album still opens."""
    saved = {"spots": {"choco": [2, 2, 0, 9, -1, "1", 1.5], "nowhere": [0], "eucalypt": "all", "costarica": []}, "extra": 1}
    s = Session(browser, base, places=["pdx"], day=20820, extra_storage={"wf-album": saved, "wf-met": ["glass-nouns", 7]})
    p = s.open()
    r = p.evaluate("""import('./js/album.js').then(m => ({
      clean: m.cleanSpots({ spots: { choco: [2, 2, 0, 9, -1, '1', 1.5], nowhere: [0], eucalypt: 'all', costarica: [] } }),
      junk: [m.cleanSpots(null), m.cleanSpots('x'), m.cleanSpots({ spots: [1, 2] }), m.cleanSpots({})],
      kept: m.albumSpots(),
      lives: m.livesIn({ title: 'Cloud forest, Ecuador' }),
      line: [m.foundLine({ spots: [{ name: 'a pond' }, { name: 'a log' }] }, [1, 0]), m.foundLine({ spots: [{ name: 'a pond' }] }, [])],
      note: [m.noteSpot('choco', 0), m.noteSpot('choco', 3), m.noteSpot('choco', 3), m.noteSpot('nowhere', 1), m.noteSpot('choco', 4), m.noteSpot('choco', 1.5)] }))""")
    assert r["clean"] == {"choco": [0, 2]}, r
    assert r["junk"] == [{}, {}, {}, {}], r
    assert r["lives"] == "Lives in: Cloud forest, Ecuador"
    assert r["line"] == ["Found: a pond, a log.", NONE], r
    assert r["note"] == [False, True, False, False, False, False], r
    assert p.evaluate(ALBUM) == {"spots": {"choco": [0, 2, 3]}}
    open_album(p)
    assert p.evaluate(DOTS, "choco") == [True, False, True, True]
    assert p.locator('#albumAnimals [data-album="glass-nouns"]').count() == 1
    s.assert_no_console_errors()
    s.close()
    # Storage that throws must not break anything: a spot still counts today and the album opens.
    s = Session(browser, base, places=["pdx"], day=20803)
    s.ctx.add_init_script("Storage.prototype.setItem = function() { throw new Error('quota'); };")
    p = s.open()
    p.wait_for_selector("#spots .spot")
    p.evaluate(SEND, 2)
    assert p.evaluate("window.__wfScene().found") == [2]
    open_album(p)
    assert p.locator("#albumAnimals > li").count() == 32 and p.locator("#albumMap > li").count() == 20
    assert p.evaluate(DOTS, "eucalypt") == [False, False, True, False]   # remembered while the page is open
    s.assert_no_console_errors()
    s.close()
