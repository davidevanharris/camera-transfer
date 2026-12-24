"""Language Animals: the stage (js/langplus/stage.js, js/stage-tricks.js, js/stage-page.js).
A short strip of the animated scene sits at the top of every quiz. Right answers climb a ladder of rewards
(hop, flip, special move, a friend joins in, the party, then a conga as an encore); a wrong answer only makes the
animals look toward the right one and quietly starts the ladder again. With the scene kept still nothing moves and a
row of stars is shown instead; "gentle" is hops only.
The stage's world is stepped by hand here (stage.step), so nothing depends on the real clock.
    python3 tests/run_all.py langplus_stage"""
import json

from harness import test, Session

PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const Sg = await import(u('js/langplus/stage.js'));
  const Tr = await import(u('js/stage-tricks.js'));
  const St = await import(u('js/state.js'));
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const host = document.createElement('div');
  host.id = 'stageTestHost'; host.style.cssText = 'position:fixed;left:0;top:0;width:390px;z-index:9999;background:#fff';
  document.body.appendChild(host);
  const mk = (animals, extra = {}) => Sg.mountStage(host, { animals, mood: 'sunny', seed: 20801, ...extra });
  // Steps 0.1 s at a time and keeps what the stage reports after each step.
  const run = (st, seconds) => { const out = []; for (let i = 0; i < Math.round(seconds * 10); i++) { st.step(0.1); out.push(st.info()); } return out; };
  const sawTrick = (frames, id, kind) => frames.some((f) => f.tricks[id] === kind);
  // Steps until `kind` has been seen on `id`, every trick is over, nothing is waiting and nobody is in the air.
  const untilDone = (st, id, kind, limit = 14) => {
    const frames = []; let seen = !kind;
    for (let i = 0; i < limit * 10; i++) {
      st.step(0.1); const f = st.info(); frames.push(f);
      if (kind && f.tricks[id] === kind) seen = true;
      if (seen && f.pending === 0 && Object.values(f.tricks).every((t) => !t) && f.animals.every((a) => !a.airborne)) return { ok: true, frames, seen };
    }
    return { ok: false, frames, seen };
  };
"""


def _run(browser, base, body, arg=None, **kw):
    """Opens the app (sample weather, the scene clock stopped) and runs `body` (JavaScript ending in `return …`)."""
    s = Session(browser, base, demo=True, manual_clock=True, day=20801, **kw)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")  # no game files are asked for here
    try:
        p = s.open()
        out = p.evaluate("async (arg) => {" + PRELUDE + body + "}", arg)
        s.assert_no_console_errors()
        return out
    finally:
        s.close()


@test
def langplus_stage_ladder_levels(browser, base):
    """The level for a run of right answers, and the move each kind of body does (pure functions)."""
    r = _run(browser, base, r"""
      return { levels: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11].map(Tr.ladderLevel), names: Tr.STAGE_LEVELS, fresh: Tr.STAGE_NEW_TRICKS,
        moves: ['quad', 'frog', 'sloth', 'snake', 'bird', 'bat'].map((b) => [Tr.stageMove('flip', b), Tr.stageMove('duet', b), Tr.stageMove('hop', b)]) };
    """)
    assert r["levels"] == [0, 1, 2, 3, 4, 5, 6, 3, 4, 5, 6, 3], r["levels"]
    assert r["names"] == [None, "hop", "flip", "special", "duet", "party", "conga"]
    assert r["fresh"] == ["flip", "duet", "conga", "bow"] and len(r["fresh"]) <= 4
    assert r["moves"] == [["jump and turn", "jump together", "hop"], ["jump and turn", "high jump and splash", "hop"], ["slow turn", "arm wave", "bob"],
                          ["coil and sway", "rear up", "bob"], ["loop the loop", "bob together", "bob"], ["loop", "bob together", "bob"]], r["moves"]


@test
def langplus_stage_right_answers_climb(browser, base):
    """Six right answers in a row: hop, flip, special, duet (a friend joins), party, conga. Each is what really runs."""
    r = _run(browser, base, r"""
      const st = mk(['panda-giant', 'panda-chinese-red']); run(st, 2);
      const out = { steps: [] }; let hero = null, friend = null;
      const strip = host.querySelector('.wf-stage');
      out.dom = { strip: !!strip, canvas: !!strip.querySelector('canvas'), tags: [...strip.querySelectorAll('.wf-stage-tag')].map((t) => t.dataset.id), hidden: strip.getAttribute('aria-hidden'), h: strip.clientHeight };
      for (let n = 1; n <= 6; n++) {
        const kind = st.right(), first = st.info();
        if (!hero) { hero = out.hero = first.hero; friend = out.friend = first.animals.map((a) => a.id).find((id) => id !== hero); }
        const frames = run(st, n === 5 ? 6 : 5.5), mine = (f) => f.animals.find((a) => a.id === hero);
        out.steps.push({ kind, level: first.level, streak: first.streak, last: first.last, move: first.move, friendNamed: first.friend, sparkles: first.sparkles,
          heroTricks: [...new Set(frames.map((f) => f.tricks[hero]).filter(Boolean))], friendTricks: [...new Set(frames.map((f) => f.tricks[friend]).filter(Boolean))],
          lift: Math.max(...frames.map((f) => mine(f).lift)), special: frames.some((f) => mine(f).state === 'special'),
          stars: frames.some((f) => f.bits.includes('star')), props: Math.max(...frames.map((f) => f.props)), domStars: host.querySelectorAll('.wf-stage-stars').length });
      }
      out.scene = window.__wfScene().stage; out.hook = window.__wfStage().level;
      st.unmount(); out.gone = !host.querySelector('.wf-stage') && window.__wfStage() === null;
      return out;
    """)
    assert r["dom"]["strip"] and r["dom"]["canvas"] and sorted(r["dom"]["tags"]) == sorted([r["hero"], r["friend"]]) and r["dom"]["hidden"] == "true", r["dom"]
    assert 110 <= r["dom"]["h"] <= 200, r["dom"]
    s = r["steps"]
    assert [x["kind"] for x in s] == ["hop", "flip", "special", "duet", "party", "conga"], [x["kind"] for x in s]
    assert [x["level"] for x in s] == [1, 2, 3, 4, 5, 6] and [x["streak"] for x in s] == [1, 2, 3, 4, 5, 6]
    assert all(x["last"] == x["kind"] for x in s)
    assert s[0]["lift"] > 0.03 and s[0]["sparkles"] == 1 and not s[0]["heroTricks"], s[0]        # a hop, and the tag sparkles
    assert s[1]["heroTricks"] == ["flip"] and s[1]["lift"] > 0.1 and s[1]["stars"], s[1]         # a jump with a turn
    assert s[1]["move"] == "jump and turn"
    assert s[2]["special"], s[2]                                                                 # its own special behaviour
    assert s[3]["friendNamed"] == r["friend"] and "duet" in s[3]["heroTricks"] and "duet" in s[3]["friendTricks"], s[3]
    assert "party" in s[4]["heroTricks"] and "party" in s[4]["friendTricks"] and s[4]["stars"], s[4]
    assert "conga" in s[5]["heroTricks"] and "conga" in s[5]["friendTricks"], s[5]
    assert all(x["props"] == 0 and x["domStars"] == 0 for x in s), "a hat fell, or stars were shown although the animals may move"
    assert r["scene"]["last"] == "conga" and r["scene"]["level"] == 6 and r["hook"] == 6, r["scene"]   # window.__wfScene().stage reports the stage
    assert r["gone"]


@test
def langplus_stage_wrong_answer_resets_quietly(browser, base):
    """A wrong answer: the ladder goes back to the start, no trick starts, no hat falls and no words appear."""
    r = _run(browser, base, r"""
      const st = mk(['panda-giant', 'panda-chinese-red']); run(st, 2);
      const strip = host.querySelector('.wf-stage'), words = () => strip.textContent;
      const before = words();
      st.right(); run(st, 2); st.right(); run(st, 3);
      const up = st.info();
      const target = document.createElement('button'); target.style.cssText = 'position:fixed;left:300px;top:300px;width:60px;height:40px'; document.body.appendChild(target);
      const said = st.look(target), now = st.info(), frames = run(st, 1.5);
      const next = st.right(), again = st.info();
      target.remove(); st.unmount();
      return { up: [up.level, up.streak], said, now: [now.level, now.streak, now.last, now.looks], tricks: frames.flatMap((f) => Object.values(f.tricks)).filter(Boolean),
        props: Math.max(...frames.map((f) => f.props)), bits: frames.flatMap((f) => f.bits), words: [before, words()], stars: now.stars, next, again: [again.level, again.streak] };
    """)
    assert r["up"] == [2, 2], r["up"]
    assert r["said"] == "look" and r["now"] == [0, 0, "look", 1], r["now"]
    assert r["tricks"] == [] and r["props"] == 0 and r["bits"] == [], r                    # nothing but a glance
    assert r["words"][0] == r["words"][1], "a wrong answer put words on the stage"
    for bad in ("wrong", "Wrong", "oops", "✗", "✕", "try again", "Try again"):
        assert bad not in r["words"][1], bad
    assert r["stars"] == 0 and r["next"] == "hop" and r["again"] == [1, 1], r               # the next right answer starts at the first step


@test
def langplus_stage_still_shows_stars_and_no_motion(browser, base):
    """Kept still: nothing moves, a row of stars drawn in code grows with the run; gentle: hops only."""
    r = _run(browser, base, r"""
      const out = {};
      out.auto = Sg.stageMotion();
      St.S.calm = true; out.calm = Sg.stageMotion(); St.S.calm = false;
      window.__wfStageMotion = 'still';
      let st = mk(['panda-giant', 'panda-chinese-red']);
      const pos = () => JSON.stringify(st.info().animals.map((a) => [a.x, a.lift, a.facing, a.state, a.accessory]));
      const p0 = pos(), t0 = st.info().t;
      out.kinds = [st.right(), st.right(), st.right()];
      run(st, 3);
      const svg = host.querySelectorAll('.wf-stage-stars svg');
      out.still = { stars: st.info().stars, svgs: svg.length, label: host.querySelector('.wf-stage-stars').getAttribute('aria-label'), animated: [...svg].some((x) => x.getAnimations().length > 0),
        moved: pos() !== p0, time: st.info().t - t0, tricks: Object.values(st.info().tricks).filter(Boolean), level: st.info().level, sparkles: st.info().sparkles, calls: st.info().calls };
      out.finish = [st.finish(), st.info().stars];
      out.look = [st.look(0.5), st.info().stars, st.info().level, pos() === p0];
      st.unmount();
      window.__wfStageMotion = 'gentle';
      st = mk(['panda-giant', 'panda-chinese-red']); run(st, 2);
      const kinds = [], tricks = [];
      for (let i = 0; i < 5; i++) { kinds.push(st.right()); tricks.push(...run(st, 2).flatMap((f) => Object.values(f.tricks)).filter(Boolean)); }
      out.gentle = { kinds, tricks, level: st.info().level, end: st.finish(), party: st.info().party, stars: host.querySelectorAll('.wf-stage-stars').length };
      st.unmount(); window.__wfStageMotion = null;
      return out;
    """)
    assert r["auto"] == "full" and r["calm"] == "still", r
    assert r["kinds"] == ["stars", "stars", "stars"], r["kinds"]
    assert r["still"] == {"stars": 3, "svgs": 3, "label": "3 stars", "animated": False, "moved": False, "time": 0, "tricks": [], "level": 3, "sparkles": 0, "calls": 0}, r["still"]
    assert r["finish"] == ["stars", 5] and r["look"] == ["look", 0, 0, True], r
    assert r["gentle"] == {"kinds": ["hop"] * 5, "tricks": [], "level": 5, "end": "hop", "party": False, "stars": 0}, r["gentle"]


@test
def langplus_stage_still_with_reduced_motion(browser, base):
    """A device set to reduce motion counts as still: stars, and nothing moves."""
    r = _run(browser, base, r"""
      const st = mk(['glass-nouns']); const t0 = st.info().t;
      const kind = st.right(); run(st, 1);
      const out = { motion: Sg.stageMotion(), kind, stars: st.info().stars, time: st.info().t - t0 };
      st.unmount(); return out;
    """, reduced=True)
    assert r == {"motion": "still", "kind": "stars", "stars": 1, "time": 0}, r


@test
def langplus_stage_same_seed_same_show(browser, base):
    """The same seed and the same answers give exactly the same movements."""
    r = _run(browser, base, r"""
      const warm = mk(['snake-kingcobra', 'bat-painted']); run(warm, 0.5); warm.unmount(); await wait(400);   // pictures are in the cache
      const show = (seed) => {
        const st = mk(['snake-kingcobra', 'bat-painted'], { seed }), log = [];
        const keep = (frames) => frames.forEach((f) => log.push(f.animals.map((a) => [a.id, +a.x.toFixed(5), +a.lift.toFixed(5), a.facing, a.state, a.trick, a.airborne]).concat([f.bits.length, f.last])));
        keep(run(st, 1));
        for (let n = 1; n <= 6; n++) { st.right(); keep(run(st, 4)); }
        st.look(0.2); keep(run(st, 1)); st.finish(); keep(run(st, 6));
        keep(run(st, 12));   // and left alone: the animals' own ideas are the same too
        st.unmount(); return JSON.stringify(log);
      };
      const a = show(777), b = show(777);
      return { same: a === b, size: a.length, tricks: ['flip', 'duet', 'party', 'conga', 'bow'].filter((k) => a.includes('"' + k + '"')) };
    """)
    assert r["same"], "two runs with the same seed and the same answers differed"
    assert r["size"] > 2000 and r["tricks"] == ["flip", "duet", "party", "conga", "bow"], r   # and the show was a real one


FLYERS = {"bat-painted", "bat-flyingfox", "alala", "sihek"}
CASTS = [["panda-giant", "panda-chinese-red"], ["glass-nouns", "glass-mashpi"], ["sloth-maned", "sloth-southern-maned"],
         ["snake-kingcobra", "bat-painted"], ["bat-flyingfox", "koala-nsw"], ["alala"], ["sihek"]]


@test
def langplus_stage_new_tricks_end_on_the_ground_with_hats_on(browser, base):
    """flip, duet, conga and bow, for every kind of body: afterwards nobody is in the air, everyone is as high as
    before (a bat back at its perch), no hat lies on the ground and every hat that was on is still on."""
    r = _run(browser, base, r"""
      const out = [];
      for (const cast of arg) {
        const st = mk(cast); run(st, 2);
        // Long enough for everyone who wears one to have put a sun hat on (after a quiet moment of rest; never a hanging bat).
        for (let i = 0; i < 400 && !st.info().animals.every((a) => a.accessory || a.rig === 'bat'); i++) st.step(0.1);
        const base0 = st.info(), hero = Tr.stageInfo(st.world).hero || st.world.chars[0].id, row = { cast, body: null, hats: base0.animals.map((a) => a.accessory), steps: [] };
        for (const [what, level, kind] of [['flip', 2, 'flip'], ['duet', 4, 'duet'], ['conga', 6, cast.length > 1 ? 'conga' : 'flip'], ['bow', 0, 'bow']]) {
          const before = st.info();
          const got = level ? st.cheer(level) : st.finish();
          if (!row.body) row.body = st.info().move;
          const d = untilDone(st, hero, kind), end = d.frames[d.frames.length - 1];
          row.steps.push({ what, got, ok: d.ok, seen: d.seen, move: before.move,
            airborne: end.animals.filter((a) => a.airborne).map((a) => a.id),
            lifts: end.animals.map((a, i) => [a.id, +(a.lift - base0.animals[i].lift).toFixed(3)]),
            props: Math.max(...d.frames.map((f) => f.props)), hats: end.animals.map((a) => a.accessory),
            facing: end.animals.map((a) => a.facing), inside: end.animals.every((a) => a.x >= 0 && a.x <= 1) });
        }
        st.unmount(); out.push(row);
      }
      return out;
    """, CASTS)
    assert len(r) == len(CASTS)
    assert any(any(row["hats"]) for row in r), "nobody in any cast had a hat on before the tricks, so the hats were not tested"
    for row in r:
        for s in row["steps"]:
            where = f"{row['cast']} {s['what']}"
            assert s["got"] == ("party" if s["what"] == "bow" else "flip" if s["what"] == "conga" and len(row["cast"]) == 1 else s["what"]), (where, s["got"])
            assert s["seen"], f"{where}: the trick never ran"
            assert s["ok"] and s["airborne"] == [], f"{where}: not everyone came back down: {s}"
            # Walkers end as high as they began (on the ground); a flyer may have settled on another perch.
            assert all(abs(x) < 0.08 for i, x in s["lifts"] if i not in FLYERS), f"{where}: somebody ended higher or lower than it began: {s['lifts']}"
            assert s["props"] == 0, f"{where}: a hat fell"
            assert all(now or not had for had, now in zip(row["hats"], s["hats"])), f"{where}: a hat that was on is off: {row['hats']} -> {s['hats']}"
            assert s["inside"], f"{where}: somebody left the stage"


RUNNER = r"""
  const Cx = await import(u('js/langplus/context.js'));
  const Rn = await import(u('js/langplus/runner.js'));
  const W = (id, t, icon) => ({ id, group: 'g1', t, en: 'en ' + id, say: 'say ' + id, icon });   // icons as in test_langplus_build.py
  const content = { version: 1, language: { code: 'zz', en: 'Test', own: 'Test', dir: 'ltr', voices: ['zz'] },
    animals: { 'panda-giant': { t: 'el panda', en: 'the panda', say: 'el PAN-da' } },
    groups: [{ id: 'g1', t: 'Uno', en: 'One' }],
    words: [W('a1', 'un sombrero', 'animal:golden:6'), W('a2', 'un paraguas', 'animal:glass-manduriacu:7'), W('a3', 'una bufanda', 'animal:panda-red:8'), W('a4', 'un gorro', 'animal:panda-giant:8')],
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } },
    phrases: [{ id: 'almost', t: '¡Casi! Es {word}.', en: 'Almost! It is {word}.' }, { id: 'yes', t: '¡Muy bien!', en: 'Well done!' }] };
  let seed = 7; const rand = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  const ctx = Cx.makeContext({ code: 'zz', content, plus: null, rand, weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['panda-giant'], speech: null });
"""


@test
def langplus_stage_in_the_round_runner(browser, base):
    """The runner shows the stage above its tools, cheers on a right answer and only looks on a wrong one."""
    r = _run(browser, base, RUNNER + r"""
      const rounds = ['w:a1', 'w:a2', 'w:a3'].map((k) => Rn.choiceRound(ctx, k, { prompt: 'picture', answers: 'text', count: 3 })).filter(Boolean);
      const stop = Rn.runRounds(host, ctx, rounds, { title: 'Test', onDone() {}, onClose() {} });
      const root = host.querySelector('.lp-run'), strip = root.querySelector('.wf-stage'), out = { rounds: rounds.length };
      out.place = strip ? [strip.parentNode === root, !!(strip.compareDocumentPosition(root.querySelector('.lp-tools')) & Node.DOCUMENT_POSITION_FOLLOWING)] : null;
      out.tag = strip ? [strip.querySelector('.wf-stage-tag bdi').textContent, strip.querySelector('.wf-stage-tag bdi').lang] : null;
      const key = () => root.querySelector('[data-lp-key]').dataset.lpKey;
      const tap = (k) => root.querySelector(`[data-lp-pick="${k}"]`).click();
      const other = () => [...root.querySelectorAll('[data-lp-pick]')].map((b) => b.dataset.lpPick).find((k) => k !== key());
      tap(key()); out.right1 = [window.__wfStage().level, window.__wfStage().last];
      root.querySelector('[data-lp-next="round"]').click();
      tap(key()); out.right2 = [window.__wfStage().level, window.__wfStage().last];
      root.querySelector('[data-lp-next="round"]').click();
      const k3 = key(); tap(other()); out.wrong = [window.__wfStage().level, window.__wfStage().streak, window.__wfStage().last];
      out.words = strip.textContent;
      tap(k3); out.after = [window.__wfStage().level, window.__wfStage().last];
      stop(); out.gone = !document.querySelector('.wf-stage');
      return out;
    """)
    assert r["rounds"] == 3 and r["place"] == [True, True], r
    assert r["tag"] == ["el panda", "zz"], r["tag"]                 # the name tag is in the language being learned
    assert r["right1"] == [1, "hop"] and r["right2"] == [2, "flip"], r
    assert r["wrong"] == [0, 0, "look"] and r["after"] == [0, "look"], r
    assert r["words"] == "el panda", r["words"]
    assert r["gone"]


@test
def langplus_stage_in_match_it(browser, base):
    """Match it (the first-version game) has the stage too, and it keeps its animals from one word to the next."""
    s = Session(browser, base, demo=True, manual_clock=True, day=20801)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")
    try:
        p = s.open()
        p.click("#openLanguage")
        p.wait_for_selector('#laRoot[data-ready="1"]', timeout=30000)
        p.click('[data-la-view="match"]')
        p.wait_for_selector(".la-match .wf-stage canvas")
        assert p.evaluate("document.querySelector('.la-match').firstElementChild.classList.contains('wf-stage')")
        word = p.evaluate("window.__wfLanguage().round.word")
        p.click(f'[data-la-pick="{word}"]')
        st = p.evaluate("window.__wfStage()")
        assert [st["level"], st["streak"], st["last"]] == [1, 1, "hop"], st
        assert p.evaluate("document.querySelectorAll('.la-match .wf-stage').length") == 1
        p.click("#laNext")
        word = p.evaluate("window.__wfLanguage().round.word")
        p.click(f'[data-la-pick="{word}"]')
        st = p.evaluate("window.__wfStage()")
        assert [st["level"], st["streak"], st["last"]] == [2, 2, "flip"], st      # the same stage: the run carried on
        p.click("#laNext")
        rnd = p.evaluate("window.__wfLanguage().round")
        p.click(f'[data-la-pick="{next(c for c in rnd["choices"] if c != rnd["word"])}"]')
        st = p.evaluate("window.__wfStage()")
        assert [st["level"], st["streak"], st["last"]] == [0, 0, "look"], st
        assert p.evaluate("window.__wfScene().stage.last") == "look"
        p.click('[data-la-view="today"]')
        assert p.evaluate("!document.querySelector('.wf-stage') && window.__wfStage() === null")
        s.assert_no_console_errors()
    finally:
        s.close()


@test
def langplus_stage_ios_page_calls(browser, base):
    """What the iPhone app sends its scene page (WFScene.stage): the same ladder, on the forecast scene's own world."""
    r = _run(browser, base, r"""
      const Pg = await import(u('js/stage-page.js')), Sc = await import(u('js/scene.js'));
      const sc = Sc.sceneNow(), call = (o, flags = {}) => Pg.pageStage(o, sc, flags);
      const out = {};
      out.cheer = call({ seq: 1, act: 'cheer', level: 2, streak: 2, motion: 'full' });
      out.again = call({ seq: 1, act: 'cheer', level: 5, streak: 5, motion: 'full' });     // the same seq: nothing new
      out.look = call({ seq: 2, act: 'look', x: 0.8 });
      out.still = call({ seq: 3, act: 'cheer', level: 4, streak: 4, motion: 'full' }, { still: true });
      out.stars = document.querySelectorAll('#land > .wf-stage-stars svg').length;
      out.reset = call({ seq: 4, act: 'reset' });
      out.starsGone = document.querySelectorAll('#land > .wf-stage-stars').length;
      out.gentle = call({ seq: 5, act: 'cheer', level: 5, streak: 5, motion: 'gentle' });
      out.scene = window.__wfScene().stage.last;
      return out;
    """)
    assert [r["cheer"]["last"], r["cheer"]["level"], r["cheer"]["seq"]] == ["flip", 2, 1], r["cheer"]
    assert [r["again"]["last"], r["again"]["level"]] == ["flip", 2], r["again"]
    assert [r["look"]["last"], r["look"]["level"], r["look"]["streak"]] == ["look", 0, 0], r["look"]
    assert [r["still"]["last"], r["still"]["stars"]] == ["stars", 4] and r["stars"] == 4, r["still"]
    assert r["starsGone"] == 0 and r["gentle"]["last"] == "hop" and r["scene"] == "hop", r
