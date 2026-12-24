"""'What is it doing?' captions: when an animal starts to eat, sleep or do its special move, its name tag gains a
short line that says what it is doing, and a polite live line says it for screen readers. The words come from
js/data/doing.js (one line for each of the 32 animals and each of the three things). An animal shown as one whole
photograph cannot show the action, so it gets no caption.
Scene time is stepped with window.__wfClock (no sleeping)."""
import re
from harness import test, Session
from test_batch4 import demo, ANIMALS, BY_ID

THREE = ("eat", "special", "sleep")
WORDS = "import('./js/data/doing.js').then(m => m.DOING)"
# Steps the scene and notes, for every animal, what the engine says, what its name tag shows and what the live line says.
WATCH = """([n, dt]) => { const out = []; for (let k = 0; k < n; k++) { window.__wfClock.step(dt);
  const live = document.getElementById('doingLive');
  out.push({ live: live ? live.textContent : '', animals: window.__wfScene().animals.map((a) => {
    const tag = document.querySelector(`#tags .tag[data-card="${a.id}"]`), line = tag.querySelector('.doing'), box = tag.getBoundingClientRect(), scene = document.getElementById('scene').getBoundingClientRect();
    return { id: a.id, index: a.index, state: a.state, doing: a.doing, caption: a.caption, trick: a.trick, airborne: a.airborne, hidden: a.hidden, text: line.textContent,
      shown: getComputedStyle(line).display !== 'none', h: tag.offsetHeight, w: tag.offsetWidth, inside: box.left >= scene.left - 0.5 && box.right <= scene.right + 0.5 }; }) }); }
  return out; }"""


def short(name):
    """The name as a tag shows it: 'Painted bat (painted woolly bat)' is 'Painted bat'."""
    return re.sub(r"\s*\([^)]*\)\s*", " ", name).strip()


def check_frames(frames, words, photo=False):
    """Every frame: the engine, the tag and the words agree. Returns the set of things that were captioned."""
    seen = set()
    for fr in frames:
        for a in fr["animals"]:
            assert a["doing"] in (None,) + THREE, a
            if a["doing"]:
                assert not photo, a
                assert a["state"] == a["doing"] and not a["airborne"] and a["trick"] is None, a
                assert a["caption"] == words[a["id"]][a["doing"]] and a["text"] == a["caption"] and a["shown"], a
                seen.add(a["doing"])
            else:
                assert a["caption"] == "" and a["text"] == "" and not a["shown"], a
                # A drawn or jointed animal that is eating, asleep or doing its special move always has its caption,
                # unless a secret spot's show is playing, it is in the air or it is out of sight in hide and seek.
                if not photo and a["state"] in THREE:
                    assert a["airborne"] or a["trick"] is not None or a["hidden"], a
            assert a["inside"], a
    return seen


@test
def idea_doing_captions_words(browser, base):
    """Every animal has its own three short lines, in plain words that read on after its name."""
    s, p = demo(browser, base, 20800)
    words = p.evaluate(WORDS)
    assert set(words) == set(BY_ID), (sorted(set(words) - set(BY_ID)), sorted(set(BY_ID) - set(words)))
    for a in ANIMALS:
        assert a["common"] and a["latin"], a["id"]   # the tag keeps both names above the caption
        w = words[a["id"]]
        assert set(w) == set(THREE), (a["id"], sorted(w))
        for k in THREE:
            t = w[k]
            assert 8 <= len(t) <= 40, (a["id"], k, t)
            assert t[0].islower() and t[-1].isalpha() and t == t.strip() and "  " not in t, (a["id"], k, t)
            assert not re.search(r"\d|movement frame|\(|\)", t), (a["id"], k, t)   # not the picture descriptions
    lib = "import('./js/doing-captions.js')"
    assert p.evaluate(lib + ".then(m => m.doingCaption('panda-giant', 'eat'))") == words["panda-giant"]["eat"]
    assert p.evaluate(lib + ".then(m => [m.doingCaption('panda-giant', 'hop'), m.doingCaption('panda-giant', 'rest'), m.doingCaption('panda-giant', null), m.doingCaption('nobody', 'eat')])") == ["", "", "", ""]
    assert p.evaluate(lib + ".then(m => [m.doingLine('Giant panda', 'sitting up to munch bamboo'), m.doingLine('Giant panda', '')])") == ["Giant panda: sitting up to munch bamboo.", ""]
    s.assert_no_console_errors()
    s.close()


@test
def idea_doing_captions_on_the_tag(browser, base):
    """The caption is the third line of the animal's name tag while it eats or does its special move, and goes
    again afterwards. The tag is measured again each time, so it is placed by its real size."""
    seen = set()
    for day in (20800, 20803, 20820, 20805):   # one glass frog; two koalas; three glass frogs; a bat and a cobra
        s, p = demo(browser, base, day)
        words = p.evaluate(WORDS)
        assert p.get_attribute("#tags", "aria-hidden") == "true"
        frames = p.evaluate(WATCH, [900, 0.1])
        got = check_frames(frames, words)
        assert got, f"day {day}: nothing was captioned in 90 seconds"
        seen |= got
        # The tag is a line taller with its caption than without.
        for aid in {a["id"] for a in frames[0]["animals"]}:
            mine = [a for fr in frames for a in fr["animals"] if a["id"] == aid]
            with_line, without = [a["h"] for a in mine if a["doing"]], [a["h"] for a in mine if not a["doing"]]
            if with_line and without:
                assert min(with_line) > max(without), (aid, min(with_line), max(without))
        # What the scene places the tags by is what the tags really measure now.
        sizes = p.evaluate("import('./js/scene.js').then(m => ({ kept: m.sceneNow().tagSizes, real: [...document.querySelectorAll('#tags .tag')].map(t => [t.offsetWidth, t.offsetHeight]) }))")
        assert sizes["kept"] == sizes["real"], sizes
        s.assert_no_console_errors()
        s.close()
    assert {"eat", "special"} <= seen, seen


@test
def idea_doing_captions_sleep_at_night(browser, base):
    """On a clear night the animals nap, and the tag says so in that animal's own words."""
    s, p = demo(browser, base, 20803, mood="clearNight")
    words = p.evaluate(WORDS)
    frames = p.evaluate(WATCH, [900, 0.1])
    assert "sleep" in check_frames(frames, words)
    naps = {a["text"] for fr in frames for a in fr["animals"] if a["doing"] == "sleep"}
    assert naps <= {words[i]["sleep"] for i in ("koala-nsw", "koala-qld")} and naps, naps
    s.close()


@test
def idea_doing_captions_live_line(browser, base):
    """Screen readers hear 'Name: what it is doing.' from a polite live line: only for the first animal of a group,
    not more often than every six seconds, and never over a secret spot's own words."""
    s, p = demo(browser, base, 20803)   # two koalas: the second one copies the first
    words = p.evaluate(WORDS)
    frames = p.evaluate(WATCH, [900, 0.1])
    lead = BY_ID[frames[0]["animals"][0]["id"]]
    allowed = {""} | {f"{short(lead['common'])}: {words[lead['id']][k]}." for k in THREE}
    said = [(i, fr["live"]) for i, fr in enumerate(frames) if fr["live"] != (frames[i - 1]["live"] if i else "")]
    assert said, "nothing was said in 90 seconds"
    assert all(text in allowed for _, text in said), said
    spoken = [x for x in said if x[1]]   # (the line is emptied when the animal stops, which reads nothing out)
    assert all(b[0] - a[0] >= 59 for a, b in zip(spoken, spoken[1:])), spoken   # six seconds apart (0.1 s steps)
    # The very first caption of the first animal is said at once.
    first = next(i for i, fr in enumerate(frames) if fr["animals"][0]["doing"])
    a = frames[first]["animals"][0]
    assert said[0] == (first, f"{short(lead['common'])}: {a['caption']}."), (said[0], first, a)
    assert p.evaluate("(() => { const e = document.getElementById('doingLive'); return [e.getAttribute('aria-live'), e.getBoundingClientRect().width <= 1.5]; })()") == ["polite", True]
    # A secret spot has its own words: for four seconds after it nothing else is said, and its line is left alone.
    p.evaluate("import('./js/scene.js').then(m => m.sendTo(1))")
    before = p.evaluate("document.getElementById('doingLive').textContent")
    after = p.evaluate(WATCH, [39, 0.1])
    assert all(fr["live"] in ("", before) for fr in after), (before, [fr["live"] for fr in after])
    p.wait_for_function("document.getElementById('spotsLive').textContent.startsWith('You found a secret spot')")
    s.assert_no_console_errors()
    s.close()


@test
def idea_doing_captions_reduced_motion(browser, base):
    """A device set to reduce motion still gets the words: they are words only, with nothing that moves or flashes."""
    s, p = demo(browser, base, 20800, reduced=True)
    words = p.evaluate(WORDS)
    frames = p.evaluate(WATCH, [900, 0.1])
    assert check_frames(frames, words)
    assert p.evaluate("(() => { const st = getComputedStyle(document.querySelector('#tags .tag .doing')); return [st.transitionDuration, st.animationName]; })()") == ["0s", "none"]
    s.close()


@test
def idea_doing_captions_not_for_a_whole_photograph(browser, base):
    """Lifelike: an animal whose jointed parts cannot be loaded is one whole photograph. It cannot show eating or
    its special move, so its tag never says it does. The jointed lifelike animal does get its captions."""
    s, p = demo(browser, base, 20806)
    p.evaluate("import('./js/scene.js').then(m => m.setArtStyle('photo'))")
    p.wait_for_function("window.__wfScene().set === 'photo' && window.__wfScene().puppets.length === 1")
    words = p.evaluate(WORDS)
    assert check_frames(p.evaluate(WATCH, [900, 0.1]), words)
    s.close()
    s = Session(browser, base, demo=True, day=20806, manual_clock=True)
    s.ctx.route("**/sprites/photo-*-parts.webp", lambda r: r.abort("failed"))
    p = s.open()
    p.evaluate("import('./js/scene.js').then(m => m.setArtStyle('photo'))")
    p.wait_for_function("window.__wfScene().set === 'photo' && window.__wfScene().puppets.length === 0 && window.__wfScene().photos.length === 1", timeout=20000)
    frames = p.evaluate(WATCH, [900, 0.1])
    assert check_frames(frames, words, photo=True) == set()
    assert {"eat", "special"} & {a["state"] for fr in frames for a in fr["animals"]}, "the photograph never ate or did its special move"
    assert all(fr["live"] == "" for fr in frames), {fr["live"] for fr in frames}
    s.close()
