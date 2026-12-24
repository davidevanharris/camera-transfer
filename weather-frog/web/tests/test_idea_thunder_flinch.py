"""Thunder flinch: in a storm the sky gives one soft brightening now and then, and every animal ducks, then peeks
back up. Never more often than once every 8 seconds, never a strobe, and nothing at all (only words) when the scene
is kept still or the device asks for less motion."""
from harness import test, Session

WORDS = "Rumble! The animals duck, then peek back up."
QUIET_WORDS = "Rumble! The animals hear the thunder."
DT = 0.05
# Steps the scene by hand and notes, at every step, the thunder and whether each animal is flinching.
TRACE = """([n, dt]) => { const out = []; for (let i = 0; i < n; i++) { window.__wfClock.step(dt); const s = window.__wfScene();
  out.push({ t: s.t, th: s.thunder, a: s.animals.map((a) => ({ id: a.id, startled: a.startled, airborne: a.airborne, trick: a.trick, rig: a.rig })) }); } return out; }"""


def storm(browser, base, day=20805, mood="stormy", **kw):
    s = Session(browser, base, demo=True, day=day, manual_clock=True, **kw)
    p = s.open()
    if mood != "sunny":
        p.click(f"[data-mood={mood}]")
        p.wait_for_function(f"window.__wfScene() && window.__wfScene().mood === '{mood}'")
    return s, p


def rumbles(tr):
    """The step numbers at which a new rumble began."""
    return [i for i in range(len(tr)) if tr[i]["th"]["count"] > (tr[i - 1]["th"]["count"] if i else 0)]


@test
def thunder_flinch_rules(browser, base):
    """The numbers on their own: steady, at least 8 s apart, one smooth swell, and silent when hushed."""
    s = Session(browser, base, demo=True)
    p = s.open()
    r = p.evaluate("""async () => {
      const m = await import('./js/thunder-flinch.js');
      const run = (hush, jumpy = 1, seed = 20805) => {
        const mk = (o) => ({ squash: { x: 1, v: 0 }, duck: 0, nod: 0, state: 'rest', airborne: false, trick: null, hung: false, ...o });
        const w = { seed, time: 0, chars: [mk(), mk({ state: 'sleep' }), mk({ hung: true }), mk({ airborne: true })], hush: () => hush };
        const at = [], maxDuck = [0, 0, 0, 0], ever = [false, false, false, false]; let peak = 0, last = 0;
        for (let i = 0; i < 60 * 120; i++) { w.time += 1 / 60; m.thunderTick(w, 1 / 60, jumpy); const f = m.thunderInfo(w);
          if (f.count !== last) { last = f.count; at.push(w.time); }
          peak = Math.max(peak, f.glow); w.chars.forEach((c, k) => { maxDuck[k] = Math.max(maxDuck[k], c.duck); ever[k] = ever[k] || m.startled(c); }); }
        m.thunderCalm(w);
        return { at, maxDuck, ever, peak, quiet: m.thunderInfo(w).quiet, after: w.chars.map((c) => c.duck), still: w.chars.some((c) => m.startled(c)) };
      };
      // A storm that stops and comes straight back (the weather buttons) still waits: never two rumbles close together.
      const flip = () => { const w = { seed: 20805, time: 0, chars: [], hush: () => false }, at = []; let last = 0;
        for (let i = 0; i < 60 * 120; i++) { w.time += 1 / 60; const n = m.thunderInfo(w).count; if (n !== last) { last = n; at.push(w.time); m.thunderTick(w, 1 / 60, 0); }
          m.thunderTick(w, 1 / 60, 1); }
        return at; };
      let turns = 0, prev = 0, dir = 0, top = 0;
      for (let a = 0; a < 3; a += 0.005) { const g = m.glowAt(a), d = Math.sign(g - prev); if (d && d !== dir) { turns++; dir = d; } prev = g; top = Math.max(top, g); }
      return { a: run(false), again: run(false), other: run(false, 1, 20806), flip: flip(), hushed: run(true), fair: run(false, 0), turns, top, end: m.glowAt(3), before: m.glowAt(-1),
               gap: m.GAP, peak: m.GLOW_PEAK, words: [m.WORDS, m.QUIET_WORDS] };
    }""")
    a = r["a"]
    assert r["gap"] == 8 and len(a["at"]) >= 6, a["at"]
    assert all(q - p_ >= 8 for p_, q in zip(a["at"], a["at"][1:])), ("never more often than once every 8 seconds", a["at"])
    assert len(r["flip"]) >= 6 and all(q - p_ >= 8 for p_, q in zip(r["flip"], r["flip"][1:])), ("a storm that comes straight back still waits", r["flip"])
    assert a["at"] == r["again"]["at"], "the same day rumbles at the same moments"
    assert a["at"] != r["other"]["at"], "another day has its own moments"
    # One smooth swell: up once, down once, never brighter than the soft peak.
    assert r["turns"] == 2 and abs(r["top"] - 1) < 0.01 and r["end"] == 0 and r["before"] == 0, r
    assert 0 < r["peak"] <= 0.2, r["peak"]
    # A resting animal ducks; a sleeper only twitches; a hanging bat does not duck; one in the air is left alone.
    assert 0.4 < a["maxDuck"][0] <= 0.6 and 0 < a["maxDuck"][1] <= 0.25 and a["maxDuck"][2] == 0 and a["maxDuck"][3] == 0, a["maxDuck"]
    assert a["ever"] == [True, True, True, False], a["ever"]
    assert a["after"] == [0, 0, 0, 0] and not a["still"], "settling the scene leaves nobody half ducked"
    # Hushed (scene kept still, or reduced motion): the rumbles are counted, as words only. Nothing brightens or ducks.
    h = r["hushed"]
    assert len(h["at"]) >= 6 and h["quiet"] == len(h["at"]) and h["peak"] == 0 and h["maxDuck"] == [0, 0, 0, 0] and h["ever"] == [False] * 4, h
    # No storm, no thunder.
    f = r["fair"]
    assert f["at"] == [] and f["peak"] == 0 and f["ever"] == [False] * 4, f
    assert r["words"] == [WORDS, QUIET_WORDS]
    s.assert_no_console_errors()
    s.close()


@test
def thunder_flinch_in_a_storm(browser, base):
    s, p = storm(browser, base)
    tr = p.evaluate(TRACE, [int(45 / DT), DT])
    at = rumbles(tr)
    assert len(at) >= 2, ("a storm rumbles now and then", [tr[i]["t"] for i in at])
    times = [tr[i]["t"] for i in at]
    assert all(q - p_ >= 8 for p_, q in zip(times, times[1:])), times
    # The brightening really is drawn, softly: never more than a faint wash, and gone again before the next one.
    drawn = [x["th"]["drawn"] for x in tr]
    assert 0.05 < max(drawn) <= 0.2, max(drawn)
    for k, i in enumerate(at):
        end = at[k + 1] if k + 1 < len(at) else len(tr)
        swell = [x["th"]["glow"] for x in tr[i:end]]
        turns, prev, way = 0, 0, 0
        for g in swell:
            d = (g > prev) - (g < prev)
            if d and d != way:
                turns, way = turns + 1, d
            prev = g
        assert turns <= 2, ("one swell, never a flicker", turns)
        assert max(swell) > 0.9 and swell[min(len(swell) - 1, int(2 / DT))] == 0, "it fades away within two seconds"
        # Every animal that was free to (on the ground, not in a trick) flinches a moment after the light.
        for n, a in enumerate(tr[i]["a"]):
            window = [x["a"][n] for x in tr[max(0, i - 1):i + int(0.8 / DT)]]   # (one that was in the air as it began is left alone too)
            if any(w["airborne"] or w["trick"] for w in window):
                continue
            assert any(w["startled"] for w in window), (a["id"], tr[i]["t"])
    assert any(a["startled"] for x in tr for a in x["a"]), "somebody flinched"
    # A flinch is over in a couple of seconds: nobody stays ducked until the next rumble.
    for k, i in enumerate(at[:-1]):
        j = min(at[k + 1] - 1, i + int(3 / DT))
        assert not any(a["startled"] for a in tr[j]["a"]), tr[j]["t"]
    assert p.inner_text("#spotToast") == WORDS
    # The same storm again: the same moments (the engine is steady).
    s2, p2 = storm(browser, base)
    tr2 = p2.evaluate(TRACE, [int(45 / DT), DT])
    assert [tr2[i]["t"] for i in rumbles(tr2)] == times
    s2.close()
    s.assert_no_console_errors()
    s.close()


@test
def thunder_flinch_only_in_storms(browser, base):
    for mood in ("sunny", "rainy"):
        s, p = storm(browser, base, mood=mood)
        tr = p.evaluate(TRACE, [int(30 / DT), DT])
        assert all(x["th"]["count"] == 0 and x["th"]["glow"] == 0 and x["th"]["drawn"] == 0 for x in tr), mood
        assert not any(a["startled"] for x in tr for a in x["a"]), mood
        assert p.locator("#spotToast").count() == 0 or p.inner_text("#spotToast") not in (WORDS, QUIET_WORDS)
        s.close()


@test
def thunder_flinch_is_words_only_with_reduced_motion(browser, base):
    s, p = storm(browser, base, reduced=True)
    tr = p.evaluate(TRACE, [int(45 / DT), DT])
    last = tr[-1]["th"]
    assert last["count"] >= 2 and last["quiet"] == last["count"], last
    assert all(x["th"]["glow"] == 0 and x["th"]["drawn"] == 0 for x in tr), "no brightening"
    assert not any(a["startled"] for x in tr for a in x["a"]), "no ducking"
    assert p.inner_text("#spotToast") == QUIET_WORDS
    s.assert_no_console_errors()
    s.close()


@test
def thunder_flinch_stops_when_the_scene_is_kept_still(browser, base):
    s, p = storm(browser, base)
    # Run on until the middle of a flinch, with the sky still bright.
    hit = p.evaluate("""([dt]) => { for (let i = 0; i < 1200; i++) { window.__wfClock.step(dt); const x = window.__wfScene();
      if (x.thunder.glow > 0.3 && x.animals.some((a) => a.startled)) return x.thunder; } return null; }""", [DT])
    assert hit and hit["drawn"] > 0, hit
    # "Keep the scene still" is switched on (the setting itself is tested elsewhere; here the scene is told directly).
    p.evaluate("""async () => { const st = await import('./js/state.js'), sn = await import('./js/scene.js'); st.S.calm = true; sn.setScene(sn.sceneNow().args); }""")
    now = p.evaluate("window.__wfScene()")
    assert now["thunder"]["glow"] == 0 and now["thunder"]["drawn"] == 0, now["thunder"]
    assert not any(a["startled"] for a in now["animals"]), "nobody is left half ducked"
    tr = p.evaluate(TRACE, [int(30 / DT), DT])
    assert all(x["th"]["count"] == hit["count"] and x["th"]["drawn"] == 0 for x in tr), "kept still: no more rumbles"
    assert not any(a["startled"] for x in tr for a in x["a"])
    s.assert_no_console_errors()
    s.close()
