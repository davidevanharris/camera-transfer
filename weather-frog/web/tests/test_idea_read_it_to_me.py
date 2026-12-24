"""Read it to me: a speaker button by the one-sentence forecast reads the place, the temperature, the frog's
sentence, what to wear and the alert sentence (when there is one). A second tap stops it, and it stops when the
tab or the sheet changes. The same button on Learn more reads the animal's common name and its home sentence;
the Latin name stays on the screen and is never spoken. The words live in js/read-it-to-me.js (spokenForecast,
spokenAnimal, spokenTemp, speakable). Where the device has no voice of its own the buttons stay away.
The voice is replaced by a recorder here, so the tests hear exactly what would be said and nothing makes a sound."""
import re
from harness import test, Session, ROOT

# A recorder in place of the voice: every sentence handed to it, how often it was told to stop, and the sentences
# themselves (so a test can say "the voice has finished"). `voices` is a list of [language, works-on-the-device].
SPEECH_STUB = """(() => { window.__spoken = []; window.__cancels = 0; window.__utter = [];
  const voices = %s.map(([lang, local]) => ({ lang, name: 'Test ' + lang, default: false, localService: local, voiceURI: lang }));
  Object.defineProperty(window, 'speechSynthesis', { configurable: true, value: {
    getVoices: () => voices, speak: (u) => { window.__spoken.push(u.text); window.__utter.push(u); },
    cancel() { window.__cancels++; }, addEventListener() {}, removeEventListener() {} } });
  window.SpeechSynthesisUtterance = function (text) { this.text = text; };
})()"""
NO_SPEECH = "(() => { try { delete window.speechSynthesis; } catch (e) {} Object.defineProperty(window, 'speechSynthesis', { configurable: true, value: undefined }); })()"
LOCAL = '[["en-US", true]]'
KID_ALERT = "There is an official weather alert. Ask a grown-up to read it with you."
BTN = """() => { const b = document.getElementById('readBtn'), r = b.getBoundingClientRect();
  return { shown: !b.hidden && getComputedStyle(b).display !== 'none', label: b.textContent.trim(), speaking: b.dataset.speaking === 'true',
    w: r.width, h: r.height, inside: r.left >= 0 && r.right <= innerWidth }; }"""
SCREEN = """() => ({ place: document.getElementById('placeName').textContent.trim(), temp: document.getElementById('temp').textContent.trim(),
  verdict: document.getElementById('verdict').textContent.trim(), wearTitle: document.getElementById('h-wear').textContent.trim(),
  wear: [...document.querySelectorAll('#wear li')].map((li) => li.lastChild.textContent.trim()) })"""


def session(browser, base, stub=SPEECH_STUB % LOCAL, **kw):
    s = Session(browser, base, **kw)
    s.ctx.add_init_script(stub)
    return s, s.open()


def spoken(p):
    return p.evaluate("window.__spoken")


def check_words(parts):
    """Every spoken sentence: plain words that end with a full stop, with no signs a voice may trip over."""
    for t in parts:
        assert t and t == t.strip() and "  " not in t, parts
        assert re.search(r"[.!?…]$", t), parts
        assert not re.search(r"[°%✓⚠]|undefined|NaN|null|\[object", t), parts


@test
def idea_read_it_to_me_words(browser, base):
    """The sentence builders: temperatures as words ("minus 3 degrees"), signs as words, parts in order, missing parts left out."""
    s, p = session(browser, base, places=["pdx"])
    r = p.evaluate("""async () => { const m = await import('./js/read-it-to-me.js');
      return { temps: [54, -3, 1, -1, 0, -0.4, 31.6, '54°', '−3°', '-12°', '–', '', null].map(m.spokenTemp),
        speak: ['High 61°, low −3°.', 'Rain likely (70%).', 'It is -2° now', '14°C and 57°F', '⚠︎ Wind  Advisory', '5-7° warmer'].map(m.speakable),
        full: m.spokenForecast({ place: 'Oslo', temp: '−3°', verdict: 'Cold and clear, with a high of 1°', wearTitle: 'What to wear now', wear: ['Warm coat, hat and gloves', 'Sunscreen'], alert: true }),
        bare: m.spokenForecast({ place: 'Oslo', temp: '–', verdict: 'Loading forecast…' }),
        none: m.spokenForecast({}), showing: m.spokenForecast({ place: 'Oslo', showing: 'Showing Today 3 PM', temp: 12, verdict: 'Mild.' }),
        animal: m.spokenAnimal('Wood frog', 'Wood frogs live in forests across Canada and Alaska'), noHome: m.spokenAnimal('Wood frog', ''),
        labels: [m.READ_LABEL, m.STOP_LABEL] }; }""")
    assert r["temps"] == ["54 degrees", "minus 3 degrees", "1 degree", "minus 1 degree", "0 degrees", "0 degrees", "32 degrees",
                          "54 degrees", "minus 3 degrees", "minus 12 degrees", None, None, None], r["temps"]
    assert r["speak"] == ["High 61 degrees, low minus 3 degrees.", "Rain likely (70 percent).", "It is minus 2 degrees now",
                          "14 degrees and 57 degrees", "Wind Advisory", "5 to 7 degrees warmer"], r["speak"]
    assert r["full"] == ["Oslo.", "It is minus 3 degrees.", "Cold and clear, with a high of 1 degree.", "What to wear now.",
                         "Warm coat, hat and gloves.", "Sunscreen.", KID_ALERT], r["full"]
    assert r["bare"] == ["Oslo.", "Loading forecast…"], r["bare"]
    assert r["none"] == []
    assert r["showing"] == ["Oslo.", "Showing Today 3 PM.", "It is 12 degrees.", "Mild."], r["showing"]
    assert r["animal"] == ["Wood frog.", "Wood frogs live in forests across Canada and Alaska."], r["animal"]
    assert r["noHome"] == ["Wood frog."]
    assert r["labels"] == ["Read it to me", "Stop reading"]
    for parts in (r["full"], r["showing"], r["animal"]):
        check_words(parts)
    assert "js/read-it-to-me.js" in (ROOT / "sw.js").read_text(encoding="utf-8")
    s.assert_no_console_errors()
    s.close()


@test
def idea_read_it_to_me_forecast_button(browser, base):
    """The button by the verdict reads what the screen says; a second tap stops it; it goes quiet by itself at the end."""
    s, p = session(browser, base, places=["pdx"])
    b = p.evaluate(BTN)
    assert b["shown"] and b["label"] == "Read it to me" and not b["speaking"], b
    assert b["h"] >= 44 and b["w"] >= 44 and b["inside"], b
    assert p.evaluate("window.__wfReadIt()") == {"available": True, "speaking": False, "which": None, "text": "", "parts": [], "last": ""}
    assert spoken(p) == []                                   # never by itself: only when asked

    sc = p.evaluate(SCREEN)
    assert sc["place"] == "Portland" and re.fullmatch(r"-?\d+°", sc["temp"]) and sc["wear"], sc
    p.click("#readBtn")
    n = int(sc["temp"][:-1])
    want = ["Portland.", f"It is {'minus ' if n < 0 else ''}{abs(n)} {'degree' if abs(n) == 1 else 'degrees'}."]
    said = spoken(p)
    assert said[:2] == want, said
    verdict = p.evaluate("async (t) => { const m = await import('./js/read-it-to-me.js'); return m.spokenForecast({ verdict: t })[0]; }", sc["verdict"])
    assert said[2] == verdict and verdict, said
    assert sc["wearTitle"] == "What to wear now" and said[3] == "What to wear now." and len(said) == 4 + len(sc["wear"]), said     # no alert in Portland: nothing after the clothes
    for item, heard in zip(sc["wear"], said[4:]):
        assert heard.rstrip(".") == p.evaluate("async (t) => (await import('./js/read-it-to-me.js')).speakable(t)", item).rstrip("."), (item, heard)
    check_words(said)
    assert KID_ALERT not in said
    st = p.evaluate("window.__wfReadIt()")
    assert st["speaking"] and st["which"] == "forecast" and st["parts"] == said and st["text"] == " ".join(said), st
    b = p.evaluate(BTN)
    assert b["label"] == "Stop reading" and b["speaking"] and b["shown"], b

    # A second tap stops it.
    cancels = p.evaluate("window.__cancels")
    p.click("#readBtn")
    assert p.evaluate("window.__cancels") > cancels
    assert not p.evaluate("window.__wfReadIt().speaking")
    b = p.evaluate(BTN)
    assert b["label"] == "Read it to me" and not b["speaking"], b
    assert len(spoken(p)) == len(said)                       # stopping says nothing new

    # Read again, and let the voice reach the end: the button goes back by itself.
    p.click("#readBtn")
    assert spoken(p)[len(said):] == said
    p.evaluate("() => { const u = window.__utter[window.__utter.length - 2]; if (u.onend) u.onend(); }")   # a middle sentence ending changes nothing
    assert p.evaluate("window.__wfReadIt().speaking")
    p.evaluate("() => window.__utter[window.__utter.length - 1].onend()")
    assert not p.evaluate("window.__wfReadIt().speaking") and p.evaluate(BTN)["label"] == "Read it to me"
    assert p.evaluate("window.__wfReadIt().last") == " ".join(said)

    # Metric: the number spoken is the number shown.
    s.assert_no_console_errors()
    s.close()
    s, p = session(browser, base, places=["lisbon"], units="metric")
    sc = p.evaluate(SCREEN)
    p.click("#readBtn")
    n = int(sc["temp"][:-1])
    assert spoken(p)[:2] == ["Lisbon.", f"It is {'minus ' if n < 0 else ''}{abs(n)} {'degree' if abs(n) == 1 else 'degrees'}."], spoken(p)
    check_words(spoken(p))
    s.assert_no_console_errors()
    s.close()


@test
def idea_read_it_to_me_alert_and_stops(browser, base):
    """With an official alert the last sentence is the alert sentence; a new tab or an opened sheet stops the voice."""
    s, p = session(browser, base, places=["denver"])
    p.wait_for_selector("#alerts .alertcard")
    p.click("#readBtn")
    said = spoken(p)
    assert said[0] == "Denver." and said[-1] == KID_ALERT and said.count(KID_ALERT) == 1, said
    assert "What to wear now." in said, said
    check_words(said)
    assert p.evaluate("window.__wfReadIt().speaking")

    # Opening a sheet (here the alert) stops it.
    cancels = p.evaluate("window.__cancels")
    p.click("#alerts .alertcard")
    p.wait_for_function("document.getElementById('sheet').open")
    p.wait_for_function("!window.__wfReadIt().speaking")
    assert p.evaluate("window.__cancels") > cancels and p.evaluate(BTN)["label"] == "Read it to me"
    p.click("#sheetClose")

    # Another tab stops it.
    p.click("#readBtn")
    assert p.evaluate("window.__wfReadIt().speaking")
    cancels = p.evaluate("window.__cancels")
    p.click("#t-plan")
    p.wait_for_function("!window.__wfReadIt().speaking")
    assert p.evaluate("window.__cancels") > cancels
    p.click("#t-forecast")
    p.wait_for_function("!document.getElementById('readBtn').hidden")
    assert p.evaluate(BTN)["label"] == "Read it to me"

    # Drawing the forecast again (the same place) does not stop a reading.
    p.click("#readBtn")
    p.evaluate("() => { window.dispatchEvent(new Event('resize')); }")
    p.wait_for_timeout(300)
    assert p.evaluate("window.__wfReadIt().speaking")
    p.click("#readBtn")
    assert not p.evaluate("window.__wfReadIt().speaking")
    s.assert_no_console_errors()
    s.close()


@test
def idea_read_it_to_me_learn_more(browser, base):
    """Learn more: the common name and the home sentence are read; the Latin name is on the screen and never spoken."""
    s, p = session(browser, base, places=["pdx"])
    p.locator("#meetList [data-learn]").first.click()
    p.wait_for_function("document.getElementById('sheet').open")
    a = p.evaluate("""async () => { const b = document.querySelector('#sheetBody [data-readit="learn"]'), id = document.querySelector('#meetList [data-learn]').dataset.learn;
      const c = await import('./js/conservation.js'), k = await import('./js/animalcard.js'), sp = k.speciesById(id), r = b.getBoundingClientRect();
      return { common: sp.common, latin: sp.latin, home: c.recordFor(id).homeSentence, label: b.textContent.trim(), h: r.height, w: r.width,
        inside: r.left >= 0 && r.right <= innerWidth, count: document.querySelectorAll('#sheetBody [data-readit]').length,
        latinShown: document.querySelector('#sheetBody .aname i').textContent.trim() }; }""")
    assert a["label"] == "Read it to me" and a["count"] == 1 and a["h"] >= 44 and a["w"] >= 44 and a["inside"], a
    assert a["latinShown"] == a["latin"] and a["home"], a
    p.click('#sheetBody [data-readit="learn"]')
    said = spoken(p)
    assert len(said) == 2 and said[0] == a["common"] + ".", said
    assert said[1].rstrip(".") == p.evaluate("async (t) => (await import('./js/read-it-to-me.js')).speakable(t)", a["home"]).rstrip("."), said
    assert a["latin"] not in " ".join(said), said
    check_words(said)
    st = p.evaluate("window.__wfReadIt()")
    assert st["speaking"] and st["which"] == "learn", st
    assert p.locator('#sheetBody [data-readit="learn"]').inner_text().strip() == "Stop reading"
    assert p.evaluate(BTN)["label"] == "Read it to me"       # the forecast's own button is not the one reading

    # A second tap stops it; closing the sheet stops it too.
    p.click('#sheetBody [data-readit="learn"]')
    assert not p.evaluate("window.__wfReadIt().speaking")
    assert p.locator('#sheetBody [data-readit="learn"]').inner_text().strip() == "Read it to me"
    p.click('#sheetBody [data-readit="learn"]')
    assert p.evaluate("window.__wfReadIt().speaking")
    cancels = p.evaluate("window.__cancels")
    p.click("#sheetClose")
    p.wait_for_function("!window.__wfReadIt().speaking")
    assert p.evaluate("window.__cancels") > cancels
    s.assert_no_console_errors()
    s.close()


@test
def idea_read_it_to_me_no_voice(browser, base):
    """No voice on the device, or only voices that send the words away: no buttons, and nothing breaks."""
    for stub in (NO_SPEECH, SPEECH_STUB % '[["en-US", false], ["fr-FR", true]]'):
        s, p = session(browser, base, stub=stub, places=["pdx"])
        b = p.evaluate(BTN)
        assert not b["shown"], b
        assert not p.evaluate("window.__wfReadIt().available")
        p.locator("#meetList [data-learn]").first.click()
        p.wait_for_function("document.getElementById('sheet').open")
        assert p.locator("#sheetBody [data-readit]").count() == 0
        assert p.locator("#sheetBody .aname i").inner_text().strip()          # the screen itself is all there
        s.assert_no_console_errors()
        s.close()
    # A voice list that has not arrived yet (empty) still shows the button: the device's own voice is used.
    s, p = session(browser, base, stub=SPEECH_STUB % "[]", places=["pdx"])
    assert p.evaluate(BTN)["shown"]
    p.click("#readBtn")
    assert spoken(p)[0] == "Portland."
    s.assert_no_console_errors()
    s.close()


@test
def idea_read_it_to_me_no_forecast(browser, base):
    """With no place there is nothing to read, so there is no button."""
    s = Session(browser, base, places=[])
    s.ctx.add_init_script(SPEECH_STUB % LOCAL)
    p = s.open(wait_forecast=False)
    p.wait_for_function("window.__wfReadIt && document.getElementById('verdict').textContent.includes('See the weather')")
    assert not p.evaluate(BTN)["shown"]
    assert spoken(p) == []
    s.assert_no_console_errors()
    s.close()
