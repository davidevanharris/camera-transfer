"""Language Animals speaking practice (js/speak.js, js/pronounce.js, css/speak.css).
What is checked: the beats worked out from spelling, the rhythm check's star rules, the beat finder on made-up sounds,
that the microphone stays off until a grown-up turns speaking on, that a refused microphone leaves kind words on
screen, and that nothing a child says can leave the device (no speech-to-text API, no request of any kind).
The microphone is never real here: getUserMedia is replaced by the test. The source checks can also be run on their
own:  python3 tests/test_speak.py"""
import json

from harness import test, Session, ROOT

FILES = [ROOT / "js" / "speak.js", ROOT / "js" / "pronounce.js"]
# Ways a page could send or keep a recording. None of them may appear in the two files, not even in a comment.
FORBIDDEN = ["SpeechRecognition", "webkitSpeechRecognition", "fetch(", "XMLHttpRequest", "WebSocket", "sendBeacon", "EventSource",
             "RTCPeerConnection", "MediaRecorder", "indexedDB", "localStorage", "sessionStorage", "document.cookie", "caches."]
UNKIND = ["wrong", "Wrong", "incorrect", "bad", "fail", "error", "Error", "%"]

# word -> beats, a few for each language. Hebrew is given as (word, romanised form).
BEATS = {
    "es": {"rana": 2, "mariposa": 4, "león": 2, "búho": 2, "tortuga": 3, "pájaro": 3, "ciudad": 2, "murciélago": 4, "oso hormiguero": 6},
    "pt": {"sapo": 2, "tartaruga": 4, "coelho": 3, "leão": 2, "água": 2, "papagaio": 4, "rainha": 3, "onça-pintada": 5, "céu": 1},
    "fr": {"grenouille": 2, "tortue": 2, "oiseau": 2, "éléphant": 3, "papillon": 3, "léopard": 3, "l'ours": 1, "chauve-souris": 3},
    "it": {"rana": 2, "farfalla": 3, "leone": 3, "scoiattolo": 4, "giraffa": 3, "zio": 2, "l'orso": 2, "città": 2},
    "ru": {"лягу́шка": 3, "черепа́ха": 4, "ёж": 1, "кот": 1, "бабочка": 3},
    "bzj": {"taiga": 2, "frag": 1, "manki": 2, "snayk": 1, "aligeta": 4, "glaas": 1, "snoa": 1, "klowd": 1, "sebm": 2, "koala": 3, "Victoria": 4},
    "en": {"frog": 1, "turtle": 2, "butterfly": 3, "koala": 3, "giant": 2, "nation": 2, "maned": 1, "headed": 2, "clothes": 1, "foxes": 2,
           "eyes": 1, "flying": 2, "playing": 2, "boa": 2, "boat": 1, "snake": 1, "goodbye": 2},
}
HEBREW = [("צפרדע", "tzfardea", 3), ("חתול", "chatul", 2), ("כלב", "kelev", 2), ("פיל", "pil", 1), ("פעם", "pa'am", 2)]

# Made-up sound: n short hums with quiet between them, plus a little hiss, as a plain array.
BURSTS = """(n, rate, hz) => { const on = 0.16, off = 0.14, lead = 0.3, N = Math.round(rate * (2 * lead + n * on + (n - 1) * off)), s = new Float32Array(N);
  let seed = 1; const hiss = () => { seed = (seed * 16807) % 2147483647; return 0.004 * (seed / 2147483647 - 0.5); };
  for (let i = 0; i < N; i++) { const t = i / rate - lead; let v = hiss();
    if (t >= 0) { const k = Math.floor(t / (on + off)), u = t - k * (on + off); if (k < n && u < on) v += 0.3 * Math.sin(Math.PI * u / on) * Math.sin(2 * Math.PI * hz * i / rate); }
    s[i] = v; }
  return s; }"""

MOUNT = """async (opts) => { const m = await import('./js/speak.js');
  document.getElementById('speakTest')?.remove();
  const host = document.createElement('div'); host.id = 'speakTest';
  host.style.cssText = 'position:fixed;left:0;top:0;right:0;z-index:99999;background:#fff;max-height:100vh;overflow:auto';
  document.body.appendChild(host);
  window.__speak = m; window.__ctl = m.mountSpeakControl(host, opts); return window.__ctl.state(); }"""
WORD = {"text": "tortuga", "say": "tor-TU-ga", "languageCode": "es", "voices": ["es-MX", "es-US", "es"], "dir": "ltr"}
# Stands where the browser's speech-to-text would be, and notes any use of it.
WATCH = "(() => { const f = function () { window.__sttUsed = true; }; window.SpeechRecognition = f; window.webkitSpeechRecognition = f; })()"


def _session(browser, base, speaking=False, **kw):
    s = Session(browser, base, demo=True, extra_storage={"wf-speaking": True} if speaking else None, **kw)
    s.ctx.add_init_script(WATCH)
    return s, s.open()


def check_source():
    for f in FILES:
        text = f.read_text(encoding="utf-8")
        for word in FORBIDDEN:
            assert word not in text, f"{f.name} must not mention {word}: nothing a child says may leave the device or be saved"
    speak = FILES[0].read_text(encoding="utf-8")
    assert "getUserMedia({ audio: true })" in speak and "getTracks().forEach((t) => t.stop())" in speak, "the microphone is opened plainly and let go"
    assert (ROOT / "css" / "speak.css").exists() and 'href="css/speak.css"' in (ROOT / "index.html").read_text(encoding="utf-8")


@test
def speak_source_has_no_way_out(browser, base):
    """The two files never mention speech-to-text, a network call or storage."""
    check_source()


@test
def speak_beats_from_spelling(browser, base):
    """expected(): beats and the strong beat, from the letters, for every language."""
    s, p = _session(browser, base)
    got = p.evaluate("""async ([beats, hebrew]) => { const m = await import('./js/pronounce.js'); const out = { miss: [], he: [] };
      for (const [lang, words] of Object.entries(beats)) for (const [w, n] of Object.entries(words)) { const e = m.expected(w, lang); if (e.syllables !== n) out.miss.push([lang, w, e.syllables, n]); }
      for (const [w, tr, n] of hebrew) { const e = m.expected(w, 'he', tr); if (e.syllables !== n || e.source !== 'romanised') out.he.push([tr, e.syllables, n, e.source]); }
      const st = (w, l, x) => m.expected(w, l, x).stress;
      out.stress = [st('mariposa', 'es'), st('león', 'es'), st('pájaro', 'es'), st('jaguar', 'es'), st('jacaré', 'pt'), st('tatu', 'pt'), st('sapo', 'pt'), st('éléphant', 'fr'), st('лягу́шка', 'ru'), st('бабочка', 'ru')];
      out.points = [m.expected('צְפַרְדֵּעַ', 'he').syllables, m.expected('חָתוּל', 'he').syllables];
      out.unknown = m.expected('כלב', 'he');
      out.guide = m.expected('la rana', 'es', { say: 'la RA-na' });
      out.heGuide = m.expected('הַיָּרֵחַ', 'he', { tr: 'ha-yareakh', say: 'ha-ya-RE-akh' });
      out.sureIt = [m.expected('aquila', 'it').stressSure, m.expected('città', 'it').stressSure];
      out.empty = m.expected('', 'es').syllables; out.nothing = m.expected(null, undefined).syllables;
      return out; }""", [BEATS, HEBREW])
    assert got["miss"] == [], got["miss"]
    assert got["he"] == [], got["he"]
    assert got["stress"] == [3, 2, 1, 2, 3, 2, 1, 3, 2, None], got["stress"]
    assert got["points"] == [3, 2], got["points"]
    # Hebrew with no vowel points and no romanised form: the beats are not known, and the code says so.
    assert got["unknown"]["syllables"] is None and got["unknown"]["source"] == "none", got["unknown"]
    assert got["guide"]["syllables"] == 3 and got["guide"]["stress"] == 2 and got["guide"]["source"] == "guide", got["guide"]
    assert got["heGuide"]["syllables"] == 4 and got["heGuide"]["stress"] == 3, got["heGuide"]
    assert got["sureIt"] == [False, True], "Italian stress without an accent mark is only a guess"
    assert got["empty"] is None and got["nothing"] is None
    s.assert_no_console_errors()
    s.close()


@test
def speak_beats_agree_with_the_word_lists(browser, base):
    """The spelling rules and the hand-written "say" guides in data/lang agree on nearly every word."""
    s, p = _session(browser, base)
    items = []
    for f in sorted((ROOT / "data" / "lang").glob("*.json")):
        d = json.load(open(f, encoding="utf-8"))
        if "language" not in d:
            continue

        def walk(o, code=d["language"]["code"]):
            if isinstance(o, dict):
                if "t" in o and "say" in o and "{" not in str(o["t"]):   # a pattern with a gap has no fixed number of beats
                    items.append([code, o["t"], o.get("tr") or "", o["say"]])
                for v in o.values():
                    walk(v)
            elif isinstance(o, list):
                for v in o:
                    walk(v)
        walk(d)
    if not items:
        s.close()
        return
    r = p.evaluate("""async (items) => { const m = await import('./js/pronounce.js'); const by = {};
      for (const [code, t, tr, say] of items) { const g = m.expected(t, code, { tr, say }).syllables, r = m.expected(t, code, tr).syllables;
        const b = by[code] = by[code] || { n: 0, same: 0, none: 0, far: [] }; b.n++; if (r == null) b.none++; if (g === r) b.same++; else if (r == null || Math.abs(g - r) > 1) b.far.push([t, say, g, r]); }
      return by; }""", items)
    # Only the languages whose spelling rules were tuned word by word are held to this; the newer ones use simple
    # rules (or none) and lean on the written guide.
    tuned = {"en", "es", "fr", "pt", "ru", "it", "he", "bzj", "de", "tr"}
    for code, b in r.items():
        if code not in tuned:
            continue
        if b["none"] == b["n"]:
            continue   # no spelling rules for this script at all: its beats come only from the written guide
        assert b["far"] == [], (code, b["far"][:5])
        assert b["same"] >= 0.8 * b["n"], (code, b)
    s.close()


@test
def speak_rhythm_check_stars(browser, base):
    """compare(): one to three stars from three things only (spoke, beats close, plausible length), and kind words."""
    s, p = _session(browser, base)
    r = p.evaluate("""async () => { const m = await import('./js/pronounce.js');
      const heard = (said, len, spoke = true) => ({ spoke, syllables: said, speakingDuration: len });
      const three = m.expected('tortuga', 'es'), eight = m.expected('la guacamaya roja grande', 'es'), unknown = m.expected('כלב', 'he');
      return { exact: m.compare(three, heard(3, 0.9)), close: m.compare(three, heard(4, 0.9)), far: m.compare(three, heard(7, 0.9)),
        rushed: m.compare(three, heard(3, 0.1)), long: m.compare(three, heard(3, 3.9)), farAndLong: m.compare(three, heard(8, 3.9)),
        quiet: m.compare(three, heard(0, 0, false)), nothing: m.compare(three, null), noWord: m.compare(null, null), empty: m.compare(three, m.analyseSamples(new Float32Array(0), 48000)),
        unknown: m.compare(unknown, heard(2, 0.6)), eight: [eight.syllables, m.closeEnough(eight.syllables), m.compare(eight, heard(7, 2.5)).stars],
        note: m.RHYTHM_NOTE }; }""")
    assert r["exact"]["stars"] == 3 and r["exact"]["notes"][0] == "You said it with 3 beats, just like the word!", r["exact"]
    assert r["exact"]["kind"] == "rhythm-check" and r["exact"]["rhythm"] == 1
    assert r["close"]["stars"] == 3 and r["close"]["beatsMatch"] is False and "I heard 4 beats. The word has 3." in r["close"]["notes"][0]
    assert r["far"]["stars"] == 2 and r["far"]["notes"][-1] == "Listen once more.", r["far"]
    assert r["rushed"]["stars"] == 2 and "slower" in " ".join(r["rushed"]["notes"]), r["rushed"]
    assert r["long"]["stars"] == 2, r["long"]
    assert r["farAndLong"]["stars"] == 1 and r["farAndLong"]["notes"][0].startswith("Nice try!"), r["farAndLong"]
    for k in ("quiet", "nothing", "noWord", "empty"):
        assert r[k]["stars"] == 1 and r[k]["rhythm"] == 0 and "Try once more" in r[k]["notes"][0], (k, r[k])
    assert r["unknown"]["stars"] == 3 and r["unknown"]["wanted"] is None, "a word whose beats are not known is judged on speaking and length only"
    assert r["eight"] == [9, 2, 3], r["eight"]
    every = [n for k in r if isinstance(r[k], dict) for n in r[k]["notes"]]
    assert all(1 <= r[k]["stars"] <= 3 and 0 <= r[k]["rhythm"] <= 1 for k in r if isinstance(r[k], dict)), "never 0 stars"
    assert not any(bad in n for n in every for bad in UNKIND), every
    assert "cannot tell if each sound is right" in r["note"], "the check is named honestly"
    s.close()


@test
def speak_analyse_finds_the_beats(browser, base):
    """analyse(): made-up hums give the right number of beats, the right pitch and length; silence and hiss give none."""
    s, p = _session(browser, base)
    r = p.evaluate("""async () => { const m = await import('./js/speak.js'), P = await import('./js/pronounce.js'); const bursts = %s; const out = { runs: [] };
      for (const [rate, hz] of [[16000, 200], [44100, 330], [48000, 120]]) for (const n of [1, 2, 3, 5]) {
        const samples = bursts(n, rate, hz), a = m.analyse({ samples, sampleRate: rate, duration: samples.length / rate });
        out.runs.push({ rate, hz, n, beats: a.syllables, peaks: a.peaks.length, spoke: a.spoke, pitch: a.pitchMedian, len: a.speakingDuration, segs: a.segments.length, frames: a.envelope.length, total: a.duration }); }
      const quiet = m.analyse({ samples: new Float32Array(16000), sampleRate: 16000 });
      const hiss = new Float32Array(32000); let seed = 7; for (let i = 0; i < hiss.length; i++) { seed = (seed * 16807) %% 2147483647; hiss[i] = (i > 8000 && i < 20000 ? 0.2 : 0.002) * (seed / 2147483647 - 0.5); }
      const noise = m.analyse({ samples: hiss, sampleRate: 16000 });
      out.quiet = [quiet.spoke, quiet.syllables, quiet.peaks.length]; out.noise = [noise.spoke, noise.syllables, noise.voicedSeconds];
      out.none = [m.analyse(null).spoke, m.analyse({ samples: [], sampleRate: 0 }).syllables];
      const three = bursts(3, 16000, 200), a3 = m.analyse({ samples: three, sampleRate: 16000 }), pic = P.picture(P.expected('tortuga', 'es', { say: 'tor-TU-ga' }), a3);
      out.pic = { line: pic.line.length, runs: pic.pitch.length, beats: pic.beats, peaks: pic.peaks.length, label: pic.label,
        inside: [...pic.line, ...pic.peaks, ...pic.pitch.flat()].every((q) => q.x >= 0 && q.x <= 1 && q.y >= 0 && q.y <= 1), empty: P.picture(null, quiet).empty };
      return out; }""" % BURSTS)
    for run in r["runs"]:
        assert run["spoke"] and run["beats"] == run["n"] == run["peaks"] == run["segs"], run
        assert abs(run["pitch"] - run["hz"]) <= 4, run
        want = run["n"] * 0.16 + (run["n"] - 1) * 0.14
        assert abs(run["len"] - want) <= 0.08, (run, want)
        assert abs(run["frames"] - run["total"] * 100) <= 1, "loudness is measured every 10 ms"
    assert r["quiet"] == [False, 0, 0], r["quiet"]
    assert r["noise"][0] is False and r["noise"][1] == 0 and r["noise"][2] == 0, ("a hiss has no pitch, so it is not a voice", r["noise"])
    assert r["none"] == [False, 0]
    pic = r["pic"]
    assert pic["line"] > 20 and pic["runs"] == 3 and pic["peaks"] == 3 and pic["inside"] and pic["empty"], pic
    assert [b["stressed"] for b in pic["beats"]] == [False, True, False], pic["beats"]
    assert "3 beats" in pic["label"]
    s.close()


@test
def speak_off_by_default_shows_no_microphone(browser, base):
    """With speaking off (the default) the control has no microphone button, only listening and a note for grown-ups."""
    s, p = _session(browser, base, width=320, height=700)
    calls = "window.__mic = 0; const real = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices); navigator.mediaDevices.getUserMedia = (c) => { window.__mic++; return real(c); };"
    p.evaluate(f"() => {{ {calls} }}")
    state = p.evaluate(MOUNT, WORD)
    assert state == "off"
    assert p.evaluate("localStorage.getItem('wf-speaking')") in (None, "false")
    assert not p.is_visible("#speakTest .speak-mic"), "no microphone button until a grown-up turns speaking on"
    assert not p.is_visible("#speakTest .speak-result")
    assert p.locator("#speakTest .speak-hear").count() == 1 and p.locator("#speakTest .speak-slow").count() == 1
    assert "A grown-up can turn on speaking in Settings." in p.inner_text("#speakTest .speak-note")
    t = p.locator("#speakTest .speak-text")
    assert t.get_attribute("lang") == "es" and t.get_attribute("dir") == "ltr" and t.inner_text() == "tortuga"
    assert p.locator("#speakTest .speak-status").get_attribute("aria-live") == "polite"
    # Asking for a recording anyway is refused before the microphone is touched.
    r = p.evaluate("async () => { try { await window.__speak.record(); return 'recorded'; } catch (e) { return e.code; } }")
    assert r == "needsGrownUp" and p.evaluate("window.__mic") == 0 and p.evaluate("window.__speak.speakState.state") == "needsGrownUp"
    # Narrow screens: nothing wider than the screen. A language with no voice (Belize Kriol) hides the speakers.
    assert p.evaluate("document.getElementById('speakTest').scrollWidth") <= 320
    p.evaluate(MOUNT, {"text": "taiga", "languageCode": "bzj", "voices": ["en-BZ", "en"]})
    p.wait_for_function("document.querySelector('#speakTest .speak-status').textContent.includes('no voice')", timeout=8000)
    assert not p.is_visible("#speakTest .speak-hear") and not p.is_visible("#speakTest .speak-slow"), "never another language's voice"
    assert p.evaluate("window.__speak.say('taiga', ['bzj'])") is False
    s.assert_no_console_errors()
    s.close()


@test
def speak_setting_needs_a_grown_up(browser, base):
    """The Settings switch turns on only after the grown-up question; turning it off needs none; controls follow it."""
    s, p = _session(browser, base)
    p.evaluate(MOUNT, WORD)
    assert p.locator("#speakSetting #speakingSwitch").count() == 1, "speak.js draws the switch into Settings"
    r = p.evaluate("""() => { const $ = (id) => document.getElementById(id), sw = $('speakingSwitch'), out = {};
      const random = Math.random; Math.random = () => 0;   // the question becomes thirteen times six
      sw.click(); out.afterTap = [sw.checked, $('speakGate').hidden, $('speakGateQ').textContent];
      $('speakGateAnswer').value = '5'; $('speakGateGo').click(); out.wrong = [sw.checked, $('speakGateMsg').textContent, window.__ctl.state()];
      $('speakGateAnswer').value = '78'; $('speakGateGo').click(); Math.random = random;
      out.right = [sw.checked, $('speakGate').hidden, localStorage.getItem('wf-speaking'), window.__ctl.state()];
      sw.click(); out.off = [sw.checked, localStorage.getItem('wf-speaking'), window.__ctl.state(), $('speakGate').hidden];
      return out; }""")
    assert r["afterTap"] == [False, False, "thirteen times six"], r
    assert r["wrong"][0] is False and r["wrong"][1] and r["wrong"][2] == "off", r
    assert r["right"][0] is True and r["right"][1] is True and r["right"][2] == "true" and r["right"][3] in ("ready", "unavailable"), r
    assert r["off"] == [False, "false", "off", True], r
    s.close()


@test
def speak_microphone_refused_stays_friendly(browser, base):
    """Speaking on, but the microphone is refused: the state is "denied" and the words on screen stay kind."""
    s, p = _session(browser, base, speaking=True, width=320, height=700)
    p.evaluate("() => { window.__mic = 0; navigator.mediaDevices.getUserMedia = () => { window.__mic++; return Promise.reject(new DOMException('no', 'NotAllowedError')); }; }")
    state = p.evaluate(MOUNT, WORD)
    assert state == "ready", state
    seen = []
    p.evaluate("() => { window.__states = []; window.__ctl.machine.on((st) => window.__states.push(st)); }")
    mic = p.locator("#speakTest .speak-mic")
    assert mic.is_visible() and mic.inner_text().strip() == "Say it"
    box = mic.bounding_box()
    assert box["height"] >= 56 and box["width"] >= 200, box
    mic.focus()
    p.keyboard.press("Enter")   # works from the keyboard
    p.wait_for_function("document.querySelector('#speakTest .speak').dataset.state === 'denied'", timeout=8000)
    seen = p.evaluate("window.__states")
    assert seen == ["denied"] and p.evaluate("window.__mic") == 1, seen
    words = p.inner_text("#speakTest")
    assert "A grown-up can allow it in the browser" in words and "You can still listen!" in words, words
    assert not any(bad in words for bad in UNKIND), words
    assert mic.is_visible() and not p.is_visible("#speakTest .speak-result"), "the child can try again; no stars for a refusal"
    assert "is not saved or sent anywhere" in p.inner_text("#speakTest .speak-note")
    assert p.evaluate("document.getElementById('speakTest').scrollWidth") <= 320
    # No microphone at all on the device: "unavailable", just as kindly.
    p.evaluate("() => { navigator.mediaDevices.getUserMedia = () => Promise.reject(new DOMException('none', 'NotFoundError')); }")
    mic.click()
    p.wait_for_function("document.querySelector('#speakTest .speak').dataset.state === 'unavailable'", timeout=8000)
    words = p.inner_text("#speakTest")
    assert "You can still listen!" in words and not any(bad in words for bad in UNKIND), words
    assert not p.evaluate("!!window.__sttUsed")
    s.assert_no_console_errors()
    s.close()


@test
def speak_records_on_the_device_only(browser, base):
    """A whole turn with a made-up microphone: listening, a result with stars and the picture, the microphone let go,
    nothing saved, no request made, and the browser's speech-to-text never touched."""
    s, p = _session(browser, base, speaking=True)
    # The "microphone" is three hums made inside the page; no real device or permission is involved.
    p.evaluate("""() => { const ctx = new AudioContext(), out = ctx.createMediaStreamDestination(), osc = ctx.createOscillator(), g = ctx.createGain();
      osc.frequency.value = 220; g.gain.value = 0; osc.connect(g); g.connect(out); osc.start();
      window.__fake = { stream: out.stream, calls: 0 };
      navigator.mediaDevices.getUserMedia = async (c) => { window.__fake.calls++; window.__fake.asked = JSON.stringify(c); await ctx.resume(); const t = ctx.currentTime + 0.4;
        for (let k = 0; k < 3; k++) { g.gain.setTargetAtTime(0.5, t + k * 0.34, 0.015); g.gain.setTargetAtTime(0, t + k * 0.34 + 0.16, 0.015); }
        return out.stream; }; }""")
    p.evaluate(MOUNT, WORD)
    keys = p.evaluate("Object.keys(localStorage).sort()")
    requests = []
    p.on("request", lambda r: requests.append((r.method, r.url, bool(r.post_data))))
    outside = len(s.api.requests)
    p.evaluate("() => { window.__states = []; window.__ctl.machine.on((st) => window.__states.push(st)); }")
    p.click("#speakTest .speak-mic")
    p.wait_for_function("document.querySelector('#speakTest .speak').dataset.state === 'listening'", timeout=8000)
    assert p.inner_text("#speakTest .speak-mic").strip() == "I'm done"
    p.wait_for_function("document.querySelector('#speakTest .speak').dataset.state === 'result'", timeout=15000)
    r = p.evaluate("""() => ({ states: window.__states, asked: window.__fake.asked, calls: window.__fake.calls,
      tracks: window.__fake.stream.getTracks().map((t) => t.readyState), result: window.__ctl.machine.detail,
      stars: document.querySelector('#speakTest .speak-stars').getAttribute('aria-label'), status: document.querySelector('#speakTest .speak-status').textContent,
      label: document.querySelector('#speakTest .speak-pic').getAttribute('aria-label'), keys: Object.keys(localStorage).sort(), stt: !!window.__sttUsed })""")
    assert r["states"] == ["listening", "thinking", "result"], r["states"]
    assert r["calls"] == 1 and json.loads(r["asked"]) == {"audio": True}, "sound only, never the camera"
    assert r["tracks"] and all(t == "ended" for t in r["tracks"]), ("the microphone is let go as soon as the word ends", r["tracks"])
    res = r["result"]
    assert res["spoke"] is True and 1 <= res["said"] <= 5 and res["wanted"] == 3 and 1 <= res["stars"] <= 3, {k: res[k] for k in ("spoke", "said", "wanted", "stars")}
    assert res["analysis"]["duration"] < 4.1, "it stops by itself after the speaking ends, or at four seconds"
    assert r["stars"] == f"{res['stars']} out of 3 stars" and r["status"] == " ".join(res["notes"]) and "picture of your voice" in r["label"]
    assert not any(bad in r["status"] for bad in UNKIND), r["status"]
    for sel in (".speak-pic", ".speak-me", ".speak-again", ".speak-mic"):
        assert p.is_visible(f"#speakTest {sel}"), sel
    assert r["keys"] == keys, "nothing about the recording is saved"
    # The app itself may still fetch one of its own pictures meanwhile; nothing may be sent, and nothing may go outside.
    sent = [q for q in requests if q[0] != "GET" or q[2] or not q[1].startswith(base) or "?" in q[1]]
    assert sent == [] and len(s.api.requests) == outside, ("nothing is sent anywhere", sent)
    assert r["stt"] is False, "the browser's speech-to-text is never used"
    # Taking the control away forgets the recording.
    p.evaluate("window.__ctl.destroy()")
    assert p.locator("#speakTest .speak").count() == 0
    s.assert_no_console_errors()
    s.close()


if __name__ == "__main__":
    check_source()
    print("speak.js and pronounce.js: no speech-to-text, no network call, no storage")
