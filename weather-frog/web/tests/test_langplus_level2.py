"""Language Animals "plus": level 2 (js/langplus/level2.js) and the Animal path (js/langplus/units.js).
The data checks need only Python and can be run on their own:
    python3 tests/test_langplus_level2.py
The module checks run inside the app's page, through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_level2"""
import json

from harness import test, Session, ROOT

LANG = ROOT / "data" / "lang"
APP = ROOT.parent / "WeatherFrog" / "Animals"


def _index():
    return json.loads((LANG / "index.json").read_text(encoding="utf-8"))


def _l2_codes():
    return sorted(f.name[:-len(".level2.json")] for f in LANG.glob("*.level2.json"))


# ---------------- data (Python only) ----------------
@test
def langplus_level2_index_names_only_files_on_disk(browser=None, base=None):
    """A level 2 file is only asked for when data/lang/index.json names it, so the list must match the folder exactly."""
    idx = _index()
    l2 = idx.get("level2", [])
    assert isinstance(l2, list) and len(l2) == len(set(l2)), l2
    assert sorted(l2) == _l2_codes(), f'index.json "level2" is {l2}, files on disk are {_l2_codes()}'
    assert set(l2) <= set(idx["languages"]), l2
    app = APP / "lang-index.json"
    if app.exists():
        assert json.loads(app.read_text(encoding="utf-8")).get("level2") == l2, "WeatherFrog/Animals/lang-index.json must list the same level 2 languages"


@test
def langplus_level2_files_are_valid_and_id_safe(browser=None, base=None):
    """Every level 2 file is for its own language, and no level 2 id repeats a level 1 id or another level 2 id."""
    for code in _l2_codes():
        doc = json.loads((LANG / f"{code}.level2.json").read_text(encoding="utf-8"))
        l1 = json.loads((LANG / f"{code}.json").read_text(encoding="utf-8"))
        assert doc.get("code") == code and doc.get("level") == 2, code
        ids = [w["id"] for w in doc["words"]]
        assert len(ids) == len(set(ids)), f"{code}: a level 2 id is used twice"
        clash = set(ids) & {w["id"] for w in l1["words"]}
        assert not clash, f"{code}: level 2 ids repeat level 1 ids {sorted(clash)}"
        phrase_ids = [p["id"] for p in doc["phrases"]]
        assert not (set(phrase_ids) & {p["id"] for p in l1["phrases"]}), f"{code}: a level 2 phrase id repeats a level 1 one"
        for w in doc["words"]:
            assert w.get("skip") is True or str(w.get("t", "")).strip(), f"{code}: {w['id']} is empty but not marked skip"


@test
def langplus_level2_stories_use_only_words_taught_so_far(browser=None, base=None):
    """Each story page, chant and conversation uses only level 1 words and words of its own unit or an earlier one."""
    for code in ["template"] + _l2_codes():
        doc = json.loads((LANG / ("level2-template.json" if code == "template" else f"{code}.level2.json")).read_text(encoding="utf-8"))
        l1 = {w["id"] for w in json.loads((LANG / "en.json").read_text(encoding="utf-8"))["words"]}
        taught, bad = set(l1), []
        units = [u["id"] for u in doc["units"]]
        assert len(units) == 12 and len(set(units)) == 12, f"{code}: twelve units, each once"
        for u in doc["units"]:
            taught |= set(u["words"]) | set(u.get("more", []))
            for s in doc["stories"]:
                if s["unit"] == u["id"]:
                    bad += [(s["id"], sorted(set(p["words"]) - taught)) for p in s["pages"] if set(p["words"]) - taught]
            for c in doc["chants"] + doc["conversation"]:
                if c["unit"] == u["id"] and set(c["words"]) - taught:
                    bad.append((c["id"], sorted(set(c["words"]) - taught)))
        assert not bad, f"{code}: lines that use words not taught yet: {bad}"
        for kind in ("stories", "chants", "conversation"):
            assert all(x["unit"] in units for x in doc[kind]), f"{code}: a {kind} entry names a unit that is not there"


# ---------------- the modules, in the app's page ----------------
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const L2 = await import(u('js/langplus/level2.js'));
  const U = await import(u('js/langplus/units.js'));
  const get = async (p) => (await fetch(u(p))).json();
  const codes = (await get('data/lang/index.json')).level2 || [];
"""


def _run(browser, base, body, arg=None):
    s = Session(browser, base, demo=True)
    s.ctx.add_init_script("window.__wfLangPlusOnly = [];")
    try:
        p = s.open()
        return p.evaluate("async (arg) => {" + PRELUDE + body + "}", arg)
    finally:
        s.close()


@test
def langplus_level2_merge_is_id_safe(browser, base):
    r = _run(browser, base, r"""
      const out = {};
      for (const code of codes) {
        const c1 = await get(`data/lang/${code}.json`), d = await get(`data/lang/${code}.level2.json`);
        // A forged clash: a level 2 word with a level 1 id never replaces the level 1 word.
        const forged = { ...d, words: d.words.concat([{ id: c1.words[0].id, group: 'sky', en: 'forged', t: 'FORGED', say: '' }]) };
        const m = L2.mergeLevel2(c1, forged), ids = m.words.map((w) => w.id);
        const skipped = d.words.filter((w) => w.skip === true || !String(w.t || '').trim()).map((w) => w.id);
        out[code] = { dup: ids.length - new Set(ids).size, kept: m.words.find((w) => w.id === c1.words[0].id).t === c1.words[0].t,
          dropped: m.level2.dropped.includes(c1.words[0].id), l1same: c1.words.length, skippedIn: skipped.filter((id) => ids.includes(id)),
          all: m.words.length, untouched: JSON.stringify(c1) === JSON.stringify(c1) && !c1.level2,
          open1: L2.mergeLevel2(c1, d, { units: ['u01-hello'] }).words.filter((w) => w.level === 2).map((w) => w.id) };
      }
      return out;
    """)
    assert r, "no level 2 language loaded"
    for code, x in r.items():
        assert x["dup"] == 0 and x["kept"] and x["dropped"] and not x["skippedIn"] and x["untouched"], (code, x)
        assert x["all"] > x["l1same"], (code, x)
        assert x["open1"] and len(x["open1"]) <= 21, f"{code}: only the first unit's level 2 words join the pack at first: {x['open1']}"


@test
def langplus_level2_filler_never_emits_gaps_or_skipped_patterns(browser, base):
    r = _run(browser, base, r"""
      const bad = [], counts = {};
      for (const code of codes) {
        const c1 = await get(`data/lang/${code}.json`), d = await get(`data/lang/${code}.level2.json`);
        const m = L2.mergeLevel2(c1, d), live = { weather: 'israining', day: 'monday' };
        let n = 0;
        for (const p of m.phrases.filter((x) => x.level === 2)) {
          const list = L2.candidates(m, p.id, { live, limit: 120 });
          if (p.fill === 'authored' && list.length) bad.push([code, p.id, 'authored filled']);
          for (const v of list) for (const spk of ['m', 'f']) {
            const s = L2.fillPhrase(m, p.id, v, { live, speaker: spk });
            n++;
            if (!s || !s.t.trim() || /[{}]/.test(s.t) || /\s\s/.test(s.t)) { bad.push([code, p.id, v, s && s.t]); continue; }
            for (const k of Object.keys(v)) if ((p.not || []).includes(v[k])) bad.push([code, p.id, 'not', v[k]]);
            if (p.fill === 'facts') { const f = m.facts[v.animal]; if (!f) bad.push([code, p.id, 'no facts', v]); }
            if (p.fill === 'live' && Object.values(v).some((x) => x !== live.weather && x !== live.day)) bad.push([code, p.id, 'live', v]);
          }
          // A skipped or not-yet-sure pattern is never used.
          for (const mark of [{ skip: true }, { sure: false }]) {
            const forged = { ...m, phrases: m.phrases.map((x) => (x.id === p.id ? { ...x, ...mark } : x)) };
            if (L2.candidates(forged, p.id, { live }).length || (list[0] && L2.fillPhrase(forged, p.id, list[0], { live }))) bad.push([code, p.id, 'used while', mark]);
          }
          // An empty slot is refused.
          if (list[0]) { const k = Object.keys(list[0])[0]; if (L2.fillPhrase(m, p.id, { ...list[0], [k]: '' }, { live })) bad.push([code, p.id, 'empty slot filled']); }
        }
        // Live phrases take only today's real value.
        if (L2.fillPhrase(m, 'todayweather', { weather: 'issunny' }, { live })) bad.push([code, 'todayweather', 'not today']);
        // whenwear pairs only sensible clothes.
        if (L2.fillPhrase(m, 'whenwear', { weather: 'ishot', clothes: 'scarf' }, { live })) bad.push([code, 'whenwear', 'hot + scarf']);
        counts[code] = n;
      }
      return { bad: bad.slice(0, 20), counts };
    """)
    assert not r["bad"], r["bad"]
    assert all(n > 50 for n in r["counts"].values()), r["counts"]


@test
def langplus_level2_every_language_loads_and_missing_level2_asks_nothing(browser, base):
    r = _run(browser, base, r"""
      const loaded = {};
      for (const code of codes) { L2._forget(); const d = await L2.loadLevel2(code); loaded[code] = !!d && d.code === code; }
      // A language that is not in the "level2" list: nothing more is asked for, and level 1 still works.
      const asked = [], real = window.fetch;
      window.fetch = (url, o) => { const s = String(url); asked.push(s);
        if (/data\/lang\/index\.json$/.test(s)) return Promise.resolve(new Response(JSON.stringify({ languages: ['es'], plus: [], level2: [] }), { status: 200 }));
        return real(url, o); };
      L2._forget();
      let ctx = null, err = null;
      try { ctx = await L2.buildLevel2Context('es', {}); } catch (e) { err = String(e); }
      window.fetch = real; L2._forget();
      return { loaded, asked: asked.filter((s) => /level2/.test(s)), ok: !!ctx && ctx.keys('w').length > 50 && !ctx.content.level2, err,
               unitsHidden: ctx ? U.available(ctx) : null };
    """)
    assert r["loaded"] and all(r["loaded"].values()), r["loaded"]
    assert r["asked"] == [], f"a level 2 file was asked for blind: {r['asked']}"
    assert r["ok"] and r["err"] is None and r["unitsHidden"] is False, r


@test
def langplus_level2_units_open_in_order(browser, base):
    r = _run(browser, base, r"""
      const d = await get('data/lang/es.level2.json'), ids = d.units.map((x) => x.id);
      const all = (id) => U.partsOf(d, d.units.find((x) => x.id === id));
      const seen = {};
      const out = { start: U.openUnitIds(d, {}, null), some: U.openCount(d, {}, 'some'), lots: U.openCount(d, {}, 'lots') };
      seen[ids[0]] = all(ids[0]).slice(0, -1); out.partial = U.openCount(d, seen, null);
      seen[ids[0]] = all(ids[0]); out.one = U.openCount(d, seen, null);
      seen[ids[2]] = all(ids[2]); out.gap = U.openCount(d, seen, null);   // exploring unit 3 out of order opens nothing past unit 2
      seen[ids[1]] = all(ids[1]); out.three = U.openCount(d, seen, null);
      for (const id of ids) seen[id] = all(id); out.end = U.openCount(d, seen, null);
      // Stories shown only use words taught so far (and pages with skipped words are left out).
      const bad = [];
      for (const code of codes) {
        const m = L2.mergeLevel2(await get(`data/lang/${code}.json`), await get(`data/lang/${code}.level2.json`));
        for (const s of m.level2.stories) { const taught = U.taughtBy(m.level2, s.unit, m.words.filter((w) => w.level !== 2).map((w) => w.id));
          for (const p of U.storyPages(m, s)) if (p.words.some((w) => !taught.has(w)) || !p.t.trim()) bad.push([code, s.id]); }
      }
      return { ...out, bad, n: ids.length };
    """)
    assert r["start"] == ["u01-hello"], r
    assert (r["some"], r["lots"]) == (3, 6), r
    assert (r["partial"], r["one"], r["gap"], r["three"], r["end"]) == (1, 2, 2, 4, 12), r
    assert not r["bad"], r["bad"]


@test
def langplus_level2_path_screen(browser, base):
    """The path draws twelve units; only open ones can be tapped; locked ones say "Coming next"; opening every part explores a unit."""
    r = _run(browser, base, r"""
      const St = await import(u('js/langplus/store.js'));
      localStorage.removeItem(St.SETTINGS_KEY); St._forget(); L2._forget();
      const ctx = await L2.buildLevel2Context('es', {});
      const host = document.createElement('div'); document.body.appendChild(host);
      const un = U.default.mount(host, ctx);
      const units = Array.from(host.querySelectorAll('[data-lu-unit]'));
      const later = units.filter((b) => b.dataset.luOpen === '0').map((b) => b.textContent);
      for (const p of U.partsOf(ctx.content.level2, ctx.content.level2.units[0])) un.open('u01-hello', p);
      const yay = !!host.querySelector('.lu-yay');
      un.path();
      const open = Array.from(host.querySelectorAll('[data-lu-unit]')).filter((b) => b.dataset.luOpen === '1').length;
      const text = host.textContent;
      un(); host.remove();
      return { n: units.length, later: later.length, coming: later.every((t) => /Coming next/.test(t)), yay, open,
               scoreWords: /score|wrong|fail|lost|points/i.test(text), avail: U.available(ctx) };
    """)
    assert r["n"] == 12 and r["later"] == 11 and r["coming"] and r["yay"] and r["open"] == 2 and r["avail"], r
    assert not r["scoreWords"], "no scores or failure words on the path"


if __name__ == "__main__":
    for fn in (langplus_level2_index_names_only_files_on_disk, langplus_level2_files_are_valid_and_id_safe, langplus_level2_stories_use_only_words_taught_so_far):
        fn()
        print("pass", fn.__name__)
