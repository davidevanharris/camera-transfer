"""Language Animals "plus", part 15: the grown-up area (js/langplus/grownup.js).
The module is imported inside the app's own page and driven there with a small made-up language, as in
test_langplus_placement.py. Checks: nothing but the multiplication check is on the page until it is answered; the
microphone is off by default and the switch exists only behind the check; the numbers equal store.summary on a
fixture; reset forgets one language only; options persist; no links out; a right-to-left language works.
Run through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_grownup"""
from harness import test, Session

PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const St = await import(u('js/langplus/store.js'));
  const Cx = await import(u('js/langplus/context.js'));
  const G = await import(u('js/langplus/grownup.js'));
  const Gate = await import(u('js/gate.js'));
  const at = (y, m, d, h = 10) => new Date(y, m - 1, d, h, 0, 0, 0).getTime();
  const wipe = (code) => { localStorage.removeItem(St.progressKey(code)); localStorage.removeItem(St.SETTINGS_KEY); St._forget(); };
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const words = [];
  for (let i = 1; i <= 8; i++) words.push({ id: 'w' + i, group: i <= 4 ? 'g1' : 'g2', t: 'palabra' + i, en: 'word ' + i, say: 'say ' + i, icon: 'dots:' + i });
  const mk = (code, dir) => ({ version: 1, language: { code, en: 'Test ' + code, own: 'Test', dir, voices: [code] },
    animals: { frog: { t: 'la rana', en: 'the frog', say: 'la RA-na' } },
    groups: [{ id: 'g1', t: 'Uno', en: 'One' }, { id: 'g2', t: 'Dos', en: 'Two' }], words,
    moods: { sunny: { t: 'Hace sol.', en: 'It is sunny.', say: 'A-se SOL' } }, phrases: [] });
  let closed = 0;
  const makeCtx = (code = 'zz', dir = 'ltr', extra = {}) => Cx.makeContext({ code, content: mk(code, dir), plus: null,
    weather: { mood: 'sunny', isDay: true, tempC: 20 }, animalsToday: ['frog'], speech: null, close: () => { closed++; }, ...extra });
  // Reads the numbers from the question ("What is seven times eight?") and answers it.
  const num = (w) => { for (let n = 0; n < 100; n++) if (Gate.words(n) === w) return n; return -1; };
  const answer = (host, right = true) => {
    const m = /What is ([a-z-]+) times ([a-z-]+)\?/.exec(host.querySelector('#lpgQ').textContent);
    const a = num(m[1]), b = num(m[2]);
    host.querySelector('#lpgAnswer').value = String(right ? a * b : a * b + 1);
    host.querySelector('#lpgGate form').requestSubmit();
  };
"""


def _run(browser, base, body):
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")
    try:
        p = s.open()
        return p.evaluate("async () => {" + PRELUDE + body + "}")
    finally:
        s.close()


@test
def langplus_grownup_gate_first(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); G._gate(true, 0);
      const ctx = makeCtx(), host = document.createElement('div'); document.body.appendChild(host);
      const off = G.default.mount(host, ctx), out = {};
      out.before = { mic: !!host.querySelector('#lpgMic'), sections: host.querySelectorAll('[data-lpg-section]').length,
                     open: host.querySelector('.lpg').dataset.lpgOpen, gate: !!host.querySelector('#lpgGate') };
      out.defaultMic = St.settings().mic;
      answer(host, false); await wait(10);
      out.afterWrong = { mic: !!host.querySelector('#lpgMic'), msg: host.querySelector('#lpgMsg').textContent };
      answer(host, false); answer(host, false); await wait(10);
      out.resting = host.querySelector('#lpgGo').disabled;
      answer(host, true); await wait(10);
      out.stillResting = !!host.querySelector('#lpgMic');
      G._gate(true, 0); off();
      // A fresh visit: the right answer opens the area.
      const host2 = document.createElement('div'); document.body.appendChild(host2);
      const off2 = G.default.mount(host2, ctx);
      answer(host2, true); await wait(10);
      out.after = { mic: !!host2.querySelector('#lpgMic'), checked: host2.querySelector('#lpgMic') && host2.querySelector('#lpgMic').checked,
                    sections: Array.from(host2.querySelectorAll('[data-lpg-section]')).map((s) => s.dataset.lpgSection),
                    gate: !!host2.querySelector('#lpgGate'), links: host2.querySelectorAll('a[href]').length,
                    text: host2.textContent };
      host2.querySelector('#lpgMic').click(); await wait(50);
      out.micOn = St.settings().mic;
      host2.querySelector('#lpgMic').click(); await wait(50);
      out.micOff = St.settings().mic;
      host2.querySelector('#lpgDone').click(); out.closed = closed;
      off2(); out.gone = host2.children.length;
      wipe('zz'); return out;""")
    assert r["before"] == {"mic": False, "sections": 0, "open": "0", "gate": True}, f"only the check before it is answered: {r['before']}"
    assert r["defaultMic"] is False, "the microphone is off by default"
    assert r["afterWrong"]["mic"] is False and r["afterWrong"]["msg"], r["afterWrong"]
    assert r["resting"] is True and r["stillResting"] is False, "three misses: a rest, and no answer opens it meanwhile"
    a = r["after"]
    assert a["mic"] and a["checked"] is False and not a["gate"], a
    assert a["sections"] == ["progress", "mic", "options", "tips", "limits"], a["sections"]
    assert a["links"] == 0, "no links out"
    assert "Let my child practise speaking with the microphone" in a["text"]
    assert "Sounds are checked on this device" in a["text"]
    for bad in ["%", "score", "streak", "you failed"]:
        assert bad not in a["text"].lower(), f"no grades or failure words ({bad})"
    assert r["micOn"] is True and r["micOff"] is False, (r["micOn"], r["micOff"])
    assert r["closed"] >= 1 and r["gone"] == 0, (r["closed"], r["gone"])


@test
def langplus_grownup_numbers_reset_options(browser, base):
    r = _run(browser, base, r"""
      wipe('zz'); wipe('yy'); G._gate(true, 0);
      const ctx = makeCtx(), t = at(2026, 12, 24, 10), out = {};
      St.record('zz', 'w:w1', { skill: 'l', result: 'right', now: t });
      St.record('zz', 'w:w2', { skill: 'l', result: 'wrong', now: t });
      St.record('zz', 'w:w2', { skill: 'l', result: 'wrong', now: t });
      St.record('zz', 'w:w3', { skill: 'r', result: 'wrong', now: t });
      St.place('zz', 'w:w4', 3, t);
      St.record('yy', 'w:w1', { skill: 'l', result: 'right', now: t });
      const rep = G.report(ctx, t), sum = St.summary('zz', G.allKeys(ctx), t);
      out.same = JSON.stringify(rep.summary) === JSON.stringify(sum);
      out.levels = rep.levels; out.sumLevels = sum.levels; out.met = rep.met; out.total = rep.total;
      out.enjoy = rep.enjoy.map((x) => x.key);
      out.others = G.otherLanguages(ctx, t).map((o) => o.code);
      // Options persist.
      const host = document.createElement('div'); document.body.appendChild(host);
      let off = G.default.mount(host, ctx); answer(host, true); await wait(10);
      host.querySelector('#lpg-newPerDay-3').click();
      host.querySelector('#lpg-peek-always').click();
      host.querySelector('#lpg-guide-tap').click();
      host.querySelector('#lpgTricky').click();
      host.querySelector('#lpgPeekAgain').click();
      St._forget();
      const s = St.settings();
      out.opts = [s.newPerDay, s.peek, s.guide, s.tricky, s.placed.zz];
      // Reset: two steps, the second naming the language; only this language is forgotten.
      host.querySelector('#lpgReset').click();
      host.querySelector('#lpgResetYes1').click();
      out.step2 = host.querySelector('[data-lpg-reset-step="2"]').textContent;
      host.querySelector('#lpgResetYes2').click(); await wait(10);
      out.zzAfter = St.summary('zz', G.allKeys(ctx), t).levels;
      out.yyAfter = St.item('yy', 'w:w1').b;
      out.metShown = host.querySelector('[data-lpg-met]').dataset.lpgMet;
      off();
      wipe('zz'); wipe('yy'); return out;""")
    assert r["same"], "the summary is store.summary as it is"
    assert r["levels"] == r["sumLevels"] and r["total"] == 10 and r["met"] == 4, (r["levels"], r["total"], r["met"])
    assert r["enjoy"] == ["w:w2", "w:w3"], f"most help first: {r['enjoy']}"
    assert r["others"] == [], f"only languages named in the app are listed: {r['others']}"
    assert r["opts"] == [3, "always", "tap", True, False], f"options are kept: {r['opts']}"
    assert "Test zz" in r["step2"], r["step2"]
    assert r["zzAfter"] == [10, 0, 0, 0, 0] and r["yyAfter"] >= 1, (r["zzAfter"], r["yyAfter"])
    assert r["metShown"] == "0", "the progress redraws after a reset"


@test
def langplus_grownup_rtl_and_no_voice(browser, base):
    r = _run(browser, base, r"""
      wipe('he'); G._gate(true, 0);
      const ctx = makeCtx('he', 'rtl'), t = at(2026, 12, 24, 10);
      St.record('he', 'w:w1', { skill: 'l', result: 'wrong', now: t });
      const host = document.createElement('div'); document.body.appendChild(host);
      const off = G.default.mount(host, ctx); answer(host, true); await wait(10);
      const w = host.querySelector('[data-lpg-word="w:w1"] bdi');
      const out = { dir: w && w.dir, lang: w && w.lang, mode: host.querySelector('#lpgMode').dataset.lpgMode, hasVoice: ctx.hasVoice };
      off(); wipe('he'); return out;""")
    assert r["dir"] == "rtl" and r["lang"] == "he", r
    assert r["mode"] == "none", f"no speech object: the area still opens and says so: {r}"
