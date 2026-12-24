"""Animal voices (js/voice.js): a tapped animal calls once and its mouth or throat follows the recording's loudness;
nobody calls by itself with the scene still or gentle; two animals never call at once; an animal without a recording
moves and asks for no sound; "Animal sounds" switched off asks for no sound; the same day and the same steps give the
same voice timeline; the credits in Settings match the index; and the index, its copy in the iPhone app and every
listed recording are really there.

The engine tests bring their own small index (window.__wfVoice.setIndex) and a silent sound, so they do not depend on
the real recordings and nothing is fetched. The tests that read the real web/sounds/index.json are skipped, with a
clear message, while that file is not there yet."""
import json

from harness import test, Session, Skip, ROOT
from test_batch4 import demo, SNAP, TRACE

REAL = {"extra_storage": {"wf-speed": 1}}   # count in real engine seconds
DAY = 20820                                  # three glass frogs: frogs call with the mouth shut and the throat sac pulsing
FROGS = ["glass-balionotus", "glass-nouns", "glass-mashpi"]
TAP_DELAY = 0.5                              # voice.js TAP_DELAY: the tap's jump comes first
AUTO_GAP = 12                                # voice.js AUTO_GAP
APP = ROOT.parent / "WeatherFrog" / "Animals"
# 1.5 s of sound: loud for 0.3 s, silent for 0.3 s, three times over (one value every 20 ms).
ENV = ([0.8] * 15 + [0.0] * 15) * 2 + [0.8] * 15
SECONDS = 1.5
USE = """(index) => { const v = window.__wfVoice; v.config({ url: () => v.silence() }); return v.setIndex(index); }"""
REQUESTS = "window.__wfVoice.requests"


def index_for(ids, standin=()):
    return {"version": 1, "none": [], "needsOwner": [], "sounds": {i: {
        "file": f"{i}.m4a", "seconds": SECONDS, "env": ENV, "pitch": 900, "what": "croak", "credit": f"Recordist of {i}",
        "licence": "CC BY 4.0", "source": "Test Sound Library", "url": "https://example.invalid/" + i, "standin": i in standin} for i in ids}}


def start(browser, base, ids=FROGS, standin=(), **kw):
    """The demo scene for DAY with the test's own index in place before anything is touched."""
    opts = dict(REAL); opts.update(kw)
    s, p = demo(browser, base, DAY, **opts)
    assert p.evaluate(USE, index_for(ids, standin)) is True
    return s, p


def tap(p, aid):
    p.locator(f'#animals .critter[data-id="{aid}"]').dispatch_event("pointerdown")


def animal(snap, aid):
    return next(a for a in snap["animals"] if a["id"] == aid)


RUN = "([n, dt]) => { for (let i = 0; i < n; i++) window.__wfClock.step(dt); return window.__wfScene(); }"


def run(p, seconds, dt=0.5):
    """Steps the scene on and returns the last snapshot."""
    return p.evaluate(RUN, [int(round(seconds / dt)), dt])


def no_overlap(log):
    """Every call starts after the one before it has ended."""
    return all(b["at"] >= a["at"] + a["seconds"] - 1e-6 for a, b in zip(log, log[1:]))


@test
def voice_tap_raises_one_event_and_the_throat_follows_the_sound(browser, base):
    s, p = start(browser, base)
    p.evaluate("window.__wfClock.step(0.1)")
    before = p.evaluate(SNAP)
    assert [a["id"] for a in before["animals"]] == FROGS
    assert before["voice"]["count"] == 0 and before["voice"]["calling"] is None
    assert all(a["voice"] == {"on": False, "open": 0, "sac": 0, "level": 0, "t": 0, "kind": "frog"} for a in before["animals"]), before["animals"][0]["voice"]
    tap(p, FROGS[0])
    booked = p.evaluate(SNAP)
    assert booked["voice"]["waiting"] == FROGS[0] and booked["voice"]["count"] == 0, "the call waits for the tap's jump"
    assert p.evaluate(REQUESTS) == [], "no sound before the call starts"
    tr = p.evaluate(TRACE, [int((TAP_DELAY + SECONDS + 0.2) / 0.02), 0.02])
    mine = [animal(x, FROGS[0])["voice"] for x in tr]
    calling = [v for v in mine if v["on"]]
    assert calling, "the tapped frog never called"
    t_start = next(x["t"] for x in tr if x["voice"]["calling"] == FROGS[0]) - before["t"]
    assert TAP_DELAY - 0.03 <= t_start <= TAP_DELAY + 0.06, t_start
    # The throat sac swells in the loud parts and sinks in the silent ones; the mouth stays shut all the way through.
    def sac(lo, hi):
        got = [v["sac"] for v in calling if lo <= v["t"] < hi]
        assert got, (lo, hi)
        return got
    assert min(sac(0.15, 0.27)) > 0.8 and min(sac(0.75, 0.87)) > 0.8 and min(sac(1.35, 1.47)) > 0.8, "loud: the sac is full"
    assert max(sac(0.5, 0.57)) < 0.3 and max(sac(1.1, 1.17)) < 0.3, "silent: the sac has sunk"
    assert all(v["open"] == 0 for v in mine), "a frog calls with its mouth shut"
    # Nobody else moved a throat, and exactly one event and one sound request came of it.
    for other in FROGS[1:]:
        assert all(animal(x, other)["voice"]["level"] == 0 for x in tr), other
    after = run(p, 3)
    v = after["voice"]
    assert v["count"] == 1 and v["calling"] is None and v["waiting"] is None, v
    ev = v["log"][0]
    assert ev["id"] == FROGS[0] and ev["why"] == "tap" and ev["sound"] is True and ev["recorded"] is True and ev["seconds"] == SECONDS, ev
    assert animal(after, FROGS[0])["voice"] == {"on": False, "open": 0, "sac": 0, "level": 0, "t": 0, "kind": "frog"}, "back to rest"
    reqs = p.evaluate(REQUESTS)
    assert len(reqs) == 1 and reqs[0]["id"] == FROGS[0] and reqs[0]["why"] == "tap", reqs
    s.close()


@test
def voice_sound_file_is_named_after_the_animal(browser, base):
    """On the web a recording is sounds/<animal id>.m4a (the engine's event carries the address)."""
    s, p = demo(browser, base, DAY, **REAL)
    assert p.evaluate("(i) => window.__wfVoice.setIndex(i)", index_for(FROGS)) is True
    p.evaluate("window.__wfVoice.config({ hidden: () => true })")   # nothing is fetched or played: only the request is looked at
    assert p.evaluate("window.__wfVoice.callOut(1)") is True
    snap = p.evaluate(SNAP)
    assert snap["voice"]["log"][0]["file"] == f"sounds/{FROGS[1]}.m4a", snap["voice"]["log"]
    reqs = p.evaluate(REQUESTS)
    assert len(reqs) == 1 and reqs[0]["skipped"] == "hidden" and reqs[0]["played"] is False, "a hidden page plays nothing"
    s.close()


@test
def voice_never_two_calls_at_once(browser, base):
    s, p = start(browser, base)
    p.evaluate("window.__wfClock.step(0.1)")
    tap(p, FROGS[0]); tap(p, FROGS[1])           # the second tap finds a call already booked
    assert p.evaluate("window.__wfVoice.callOut(2)") is False, "a quiz may not talk over it either"
    snap = run(p, 4, 0.1)
    assert [e["id"] for e in snap["voice"]["log"]] == [FROGS[0]], snap["voice"]["log"]
    # A quiz asks by place in the cast or by id: it starts at once, and a second ask is refused until it ends.
    assert p.evaluate("window.__wfVoice.callOut(2)") is True
    now = p.evaluate(SNAP)
    assert now["voice"]["calling"] == FROGS[2] and now["voice"]["log"][-1]["why"] == "ask"
    assert p.evaluate(f"window.__wfVoice.callOut('{FROGS[1]}')") is False
    assert p.evaluate("window.__wfVoice.callOut('no-such-animal')") is False
    # Five minutes of the scene by itself: animals call now and then, never over each other, and never sooner
    # than AUTO_GAP seconds after the call before.
    snap = run(p, 300)
    log = snap["voice"]["log"]
    autos = [e for e in log if e["why"] == "auto"]
    assert autos, "nobody called by itself in five minutes"
    assert no_overlap(log), log
    for a, b in zip(log, log[1:]):
        if b["why"] == "auto":
            assert b["at"] >= a["at"] + a["seconds"] + AUTO_GAP - 0.05, (a, b)
    assert all(e["sound"] and e["id"] in FROGS for e in autos)
    assert len(p.evaluate(REQUESTS)) == len(log), "one sound request per call"
    s.close()


@test
def voice_no_automatic_calls_when_gentle_and_a_smaller_movement_on_tap(browser, base):
    """Reduce Motion: nobody calls by itself; a tap plays the sound with a much smaller movement."""
    s, p = start(browser, base, reduced=True)
    snap = run(p, 300)
    assert snap["voice"]["count"] == 0 and snap["voice"]["log"] == [], snap["voice"]["log"]
    assert p.evaluate(REQUESTS) == []
    tap(p, FROGS[0])
    tr = p.evaluate(TRACE, [int((TAP_DELAY + SECONDS + 0.2) / 0.02), 0.02])
    top = max(animal(x, FROGS[0])["voice"]["sac"] for x in tr)
    assert 0.1 < top <= 0.31, top
    v = tr[-1]["voice"]
    assert v["count"] == 1 and v["log"][0]["sound"] is True
    assert len(p.evaluate(REQUESTS)) == 1, "the sound is still asked for"
    s.close()


@test
def voice_still_scene_plays_the_sound_without_any_movement(browser, base):
    """Still: the engine is not asked at all. A tap asks for the sound and nothing moves; nobody calls by itself."""
    s, p = start(browser, base, extra_storage={"wf-speed": 1, "wf-calm": True})
    p.evaluate("window.__wfClock.step(30)")
    assert p.evaluate(SNAP)["voice"]["count"] == 0 and p.evaluate(REQUESTS) == []
    tap(p, FROGS[0])
    reqs = p.evaluate(REQUESTS)
    assert len(reqs) >= 1 and reqs[0]["id"] == FROGS[0] and reqs[0]["why"] == "tap", reqs
    p.evaluate("window.__wfClock.step(2)")
    snap = p.evaluate(SNAP)
    assert snap["voice"]["count"] == 0 and snap["voice"]["calling"] is None and snap["voice"]["waiting"] is None, snap["voice"]
    assert all(a["voice"]["level"] == 0 and not a["voice"]["on"] for a in snap["animals"]), "nothing moves when the scene is still"
    s.close()


@test
def voice_without_a_recording_moves_but_asks_for_no_sound(browser, base):
    s, p = start(browser, base, ids=[FROGS[1]])     # only the second frog has a recording
    p.evaluate("window.__wfClock.step(0.1)")
    tap(p, FROGS[0])
    tr = p.evaluate(TRACE, [int((TAP_DELAY + 2) / 0.02), 0.02])
    assert max(animal(x, FROGS[0])["voice"]["sac"] for x in tr) > 0.5, "it still goes through the motions of a call"
    ev = tr[-1]["voice"]["log"][0]
    assert ev["id"] == FROGS[0] and ev["sound"] is False and ev["recorded"] is False and ev["file"] is None, ev
    assert p.evaluate(REQUESTS) == [], "no sound was asked for"
    # Left alone, only the frog with a recording ever calls by itself.
    snap = run(p, 300)
    autos = [e for e in snap["voice"]["log"] if e["why"] == "auto"]
    assert autos and all(e["id"] == FROGS[1] for e in autos), autos
    assert all(r["id"] == FROGS[1] for r in p.evaluate(REQUESTS))
    s.close()


@test
def voice_switch_off_asks_for_no_sound(browser, base):
    s, p = start(browser, base, extra_storage={"wf-speed": 1, "wf-animal-sounds": False})
    p.evaluate("window.__wfClock.step(0.1)")
    tap(p, FROGS[0])
    snap = run(p, 4, 0.1)
    ev = snap["voice"]["log"][0]
    assert ev["id"] == FROGS[0] and ev["sound"] is False and ev["recorded"] is True, ev
    snap = run(p, 200)
    assert snap["voice"]["count"] == 1, "nobody calls by itself with the sounds switched off"
    assert p.evaluate(REQUESTS) == []
    # The switch in Settings says so, and turning it back on is kept and takes effect at the next call.
    p.click("#t-places"); p.click("#openSettings")
    sw = p.locator("#animalSounds")
    assert sw.get_attribute("role") == "switch" and not sw.is_checked()
    assert "Animal sounds" in p.locator("#voiceSetting").text_content()
    sw.check()
    assert p.evaluate("JSON.parse(localStorage.getItem('wf-animal-sounds'))") is True
    p.click("#settingsBack"); p.click("#t-forecast")
    assert p.evaluate("window.__wfVoice.callOut(0)") is True
    assert p.evaluate(SNAP)["voice"]["log"][-1]["sound"] is True
    assert len(p.evaluate(REQUESTS)) == 1
    s.close()


@test
def voice_switch_is_on_by_default(browser, base):
    s = Session(browser, base, demo=True)
    p = s.open()
    p.click("#t-places"); p.click("#openSettings")
    assert p.locator("#animalSounds").is_checked(), "Animal sounds is on until somebody turns it off"
    assert p.evaluate("(async () => (await import('./js/state.js')).S.sounds)()") is True
    p.locator("#animalSounds").uncheck()
    assert p.evaluate("JSON.parse(localStorage.getItem('wf-animal-sounds'))") is False
    assert p.evaluate("(async () => (await import('./js/state.js')).S.sounds)()") is False
    s.close()


@test
def voice_timeline_is_the_same_for_the_same_day_and_steps(browser, base):
    def timeline():
        s, p = start(browser, base)
        p.evaluate("window.__wfClock.step(0.1)")
        tap(p, FROGS[1])
        trace = p.evaluate(TRACE, [40, 0.1])
        log = run(p, 300)["voice"]["log"]
        mouths = [[animal(x, i)["voice"]["sac"] for i in FROGS] for x in trace]
        s.close()
        return [(e["id"], e["at"], e["why"], e["sound"], e["seconds"]) for e in log], mouths
    a, b = timeline(), timeline()
    assert a[0] and a[0][0][2] == "tap" and len(a[0]) > 1, a[0]
    assert a == b, "the same day and the same steps must give the same calls and the same throats"


@test
def voice_credits_in_settings_match_the_index(browser, base):
    """Every recording is credited in Settings: recordist, licence and source as plain text, stand-ins marked."""
    s, p = start(browser, base, standin=[FROGS[2]])
    index = index_for(FROGS, standin=[FROGS[2]])
    p.click("#t-places"); p.click("#openSettings")
    p.wait_for_function(f"document.querySelectorAll('#voiceCreditList p').length === {len(FROGS)}")
    lines = {el.get_attribute("data-sound"): el.text_content() for el in p.locator("#voiceCreditList p").all()}
    names = p.evaluate("(async () => { const a = await import('./js/animals.js'); return Object.fromEntries(a.ANIMALS.map((x) => [x.id, x.common])); })()")
    assert set(lines) == set(index["sounds"])
    for i, e in index["sounds"].items():
        line = lines[i]
        assert line.startswith(names[i]) and e["credit"] in line and e["licence"] in line and e["source"] in line, line
        assert ("close relative" in line) == bool(e["standin"]), line
        assert "http" not in line, "credits are plain text: no addresses"
    assert p.locator("#voiceCredits a").count() == 0, "no links in a children's app"
    assert "Animal sounds" in p.locator("#voiceCredits").text_content()
    s.close()


def real_index():
    path = ROOT / "sounds" / "index.json"
    if not path.exists():
        raise Skip("web/sounds/index.json is not there yet (the recordings are still being fetched): nothing to check")
    return path, json.loads(path.read_text(encoding="utf-8"))


@test
def voice_real_credits_match_the_real_index(browser, base):
    _, index = real_index()
    sounds = {i: e for i, e in index.get("sounds", {}).items() if e.get("off") is not True}   # a recording that is off is not credited
    if not sounds:
        raise Skip("web/sounds/index.json lists no recordings yet")
    s = Session(browser, base, demo=True)
    p = s.open()
    p.click("#t-places"); p.click("#openSettings")
    p.wait_for_function(f"document.querySelectorAll('#voiceCreditList p').length === {len(sounds)}")
    lines = {el.get_attribute("data-sound"): " ".join(el.text_content().split()) for el in p.locator("#voiceCreditList p").all()}
    assert set(lines) == set(sounds)
    for i, e in sounds.items():
        for key in ("credit", "licence", "source"):
            want = " ".join(str(e.get(key) or "").split()).rstrip(".")
            assert want and want in lines[i], (i, key, lines[i])
        note = " ".join(str(e.get("note") or "").split()).rstrip(".")
        assert not note or lines[i].endswith(note + "."), (i, "the note ends the line", lines[i])
        assert ("close relative" in lines[i]) == bool(e.get("standin")), lines[i]
    assert p.locator("#voiceCredits a").count() == 0
    s.close()


@test
def voice_index_copy_and_recordings_are_all_there(browser=None, base=None):
    path, index = real_index()
    copy = APP / "sounds-index.json"
    assert copy.exists(), "WeatherFrog/Animals/sounds-index.json is missing (copy web/sounds/index.json there)"
    assert path.read_bytes() == copy.read_bytes(), "web/sounds/index.json and WeatherFrog/Animals/sounds-index.json differ"
    known = {a["id"] for a in json.loads((ROOT / "data" / "animals.json").read_text(encoding="utf-8"))}
    sounds = index.get("sounds")
    assert isinstance(sounds, dict), "index.json needs a sounds object"
    for i, e in sounds.items():
        assert i in known, f"{i} is not one of the animals"
        web, app = ROOT / "sounds" / f"{i}.m4a", APP / f"snd-{i}.m4a"
        assert web.exists() and web.stat().st_size > 0, f"missing recording web/sounds/{i}.m4a"
        assert app.exists(), f"missing recording WeatherFrog/Animals/snd-{i}.m4a"
        assert web.read_bytes() == app.read_bytes(), f"the two copies of {i}'s recording differ"
        env = e.get("env")
        assert isinstance(env, list) and len(env) >= 2 and all(isinstance(x, (int, float)) and 0 <= x <= 1 for x in env), f"{i}: env must be loudness values from 0 to 1"
        assert max(env) > 0, f"{i}: the envelope is silent"
        assert isinstance(e.get("seconds"), (int, float)) and e["seconds"] > 0, f"{i}: seconds"
        assert len(env) * 0.02 <= e["seconds"] + 0.5, f"{i}: the envelope ({len(env) * 0.02:.2f} s) runs on after the recording ({e['seconds']} s) has ended"
        for key in ("credit", "licence", "source"):
            assert str(e.get(key) or "").strip(), f"{i}: every recording must be credited ({key} is empty)"
    none = index.get("none", [])
    assert set(none) <= known and not (set(none) & set(sounds)), "none lists animals without a recording"
    extra = {f.name for f in (ROOT / "sounds").glob("*.m4a")} - {f"{i}.m4a" for i in sounds}
    assert not extra, f"recordings that the index does not list (and so are not credited): {sorted(extra)}"


@test
def voice_note_is_credited_and_an_off_recording_is_silent_and_hidden(browser, base):
    """The index's "note" ends a recording's credit line. "off": true switches a recording off: the animal only
    moves, no sound is asked for, it never calls by itself, and its credit is not listed."""
    s, p = demo(browser, base, DAY, **REAL)
    index = index_for(FROGS)
    index["sounds"][FROGS[0]]["note"] = "  Wild frog, recorded in South Australia. "
    index["sounds"][FROGS[1]]["off"] = True
    index["sounds"][FROGS[1]]["note"] = "An adult's call."
    index["sounds"][FROGS[2]]["off"] = False
    assert p.evaluate(USE, index) is True
    p.evaluate("window.__wfClock.step(0.1)")
    tap(p, FROGS[1])
    snap = run(p, 4, 0.1)
    ev = snap["voice"]["log"][0]
    assert ev["id"] == FROGS[1] and ev["sound"] is False and ev["recorded"] is False and ev["file"] is None, ev
    assert p.evaluate(REQUESTS) == [], "a recording that is switched off is never asked for"
    snap = run(p, 300)
    assert all(e["id"] != FROGS[1] for e in snap["voice"]["log"][1:]), "an animal whose recording is off never calls by itself"
    assert all(r["id"] != FROGS[1] for r in p.evaluate(REQUESTS))
    p.click("#t-places"); p.click("#openSettings")
    p.wait_for_function("document.querySelectorAll('#voiceCreditList p').length === 2")
    lines = {el.get_attribute("data-sound"): " ".join(el.text_content().split()) for el in p.locator("#voiceCreditList p").all()}
    assert set(lines) == {FROGS[0], FROGS[2]}, lines
    assert lines[FROGS[0]].endswith("Source: Test Sound Library. Wild frog, recorded in South Australia."), lines[FROGS[0]]
    assert lines[FROGS[2]].endswith("Source: Test Sound Library."), "no note: the line is as it was"
    assert "adult" not in p.locator("#voiceCredits").text_content(), "a recording that is off is not credited"
    s.close()


@test
def voice_iphone_page_asks_the_app_and_plays_nothing_itself(browser, base):
    """The iPhone app's page (js/ios-scene.js) makes no audio element: it posts { type: "voice", id, file, seconds }
    to the app when a call starts and { type: "voiceStop" } when the call is cut short."""
    s = Session(browser, base)
    p = s.page
    s.ctx.add_init_script("window.__audioMade = 0; (() => { const A = window.Audio; if (!A) return;"
                          " window.Audio = function (...a) { window.__audioMade++; return new A(...a); }; window.Audio.prototype = A.prototype; })();")
    # In the app the page is one packed script; here the same code is loaded as modules.
    p.route("**/scene.bundle.js", lambda route: route.fulfill(status=200, content_type="text/javascript",
            body="import('./js/ios-scene.js').then(() => { window.__wfIosReady = true; });"))
    p.goto(base.split("?")[0].rstrip("/") + "/ios-scene.html", timeout=90000)
    p.wait_for_function("window.__wfIosReady === true && !!window.WFScene", timeout=90000)
    SET = "(o) => window.WFScene.set(Object.assign({ day: %d, mood: 'sunny', night: false, speed: 1, calm: false, style: 'storybook' }, o))" % DAY
    p.evaluate(SET, {})
    p.wait_for_function("!!(window.__wfScene && window.__wfScene() && window.__wfScene().animals.length)", timeout=90000)
    ids = [a["id"] for a in p.evaluate("window.__wfScene().animals")]
    p.evaluate("(i) => window.WFScene.sounds(i)", index_for(ids))
    p.evaluate("document.body.dispatchEvent(new Event('pointerdown', { bubbles: true }))")   # the first touch: on the web this wakes an audio element
    # One call, then the sounds are switched off in the middle of it (all in one go, well inside the call's 1.5 s).
    got = p.evaluate("""(set) => { const before = (window.__wfPosted || []).length, ok = window.WFScene.callOut(0);
        const mid = (window.__wfPosted || []).slice(before); eval(set)({ sounds: false });
        return { ok, mid, after: (window.__wfPosted || []).slice(before + mid.length) }; }""", SET)
    assert got["ok"] is True
    assert got["mid"] == [{"type": "voice", "id": ids[0], "file": f"snd-{ids[0]}.m4a", "seconds": SECONDS}], got["mid"]
    assert {"type": "voiceStop"} in got["after"], got["after"]
    reqs = p.evaluate(REQUESTS)
    assert len(reqs) == 1 and reqs[0]["id"] == ids[0] and reqs[0]["played"] is True and reqs[0]["skipped"] is None, reqs
    assert p.evaluate("window.__wfVoice.hasElement") is False and p.evaluate("window.__audioMade") == 0, "the iPhone page must not make an audio element"
    assert p.locator("audio, video").count() == 0
    # With the sounds off a call still moves the animal, and the app is asked for nothing.
    p.evaluate("window.__wfVoice.stop()")
    n = p.evaluate("window.__wfPosted.length")
    p.wait_for_function("window.__wfScene().voice.calling === null && window.__wfScene().voice.waiting === null", timeout=30000)
    assert p.evaluate("window.WFScene.callOut(1)") is True
    assert all(m["type"] != "voice" for m in p.evaluate("window.__wfPosted")[n:])
    assert p.evaluate("window.__audioMade") == 0
    s.close()


@test
def voice_sound_index_flag_matches_the_files(browser=None, base=None):
    """js/data/sounds.js says whether there is a list of recordings to fetch, so a site without one never asks for it
    (a file that is not there is an error in the browser's console). The recordings are kept for offline use one by
    one as they are played (sw.js), not with the app's own files."""
    import re
    text = (ROOT / "js" / "data" / "sounds.js").read_text(encoding="utf-8")
    m = re.search(r'^export const SOUND_INDEX = (null|"([^"]*)");', text, re.M)
    assert m, "js/data/sounds.js must say: export const SOUND_INDEX = \"sounds/index.json\"; (or null)"
    there = (ROOT / "sounds" / "index.json").exists()
    if there:
        assert m.group(2) == "sounds/index.json", "web/sounds/index.json is there: SOUND_INDEX must name it"
    else:
        assert m.group(1) == "null", "web/sounds/index.json is not there: SOUND_INDEX in js/data/sounds.js must be null"
    sw = (ROOT / "sw.js").read_text(encoding="utf-8")
    shell = re.findall(r'"([^"]+)"', re.search(r"const SHELL = \[(.*?)\];", sw, re.S).group(1))
    assert not [f for f in shell if f.startswith("sounds/")], "recordings are kept as they are played, not with the shell"
    assert 'const SOUNDS = "wf-sounds-' in sw and "k !== SOUNDS" in sw, "sw.js keeps the recordings in their own cache across updates"


if __name__ == "__main__":
    try:
        voice_sound_index_flag_matches_the_files()
        voice_index_copy_and_recordings_are_all_there()
        print("ok")
    except Skip as e:
        print("skipped:", e)
