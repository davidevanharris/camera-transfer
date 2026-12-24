"""Language Animals levels 3 to 6 in the scripts added with zh, hi, ar, bn, id, ur, de, ja, pcm, arz, mr, vi, te, ha, tr
(js/langplus/adv/core.js; framework answerRules.byLanguage and fileShape.fieldNotes tok, kana, chars).
The pure functions are imported inside the app's own page, as in test_langplus_advanced.py.
Run through tests/run_all.py (picked up by its test_langplus_*.py rule):
    python3 tests/run_all.py langplus_adv_scripts"""
import json

from harness import test, Session, ROOT

FRAMEWORK = json.loads((ROOT / "data" / "lang" / "advanced-framework.json").read_text(encoding="utf-8"))
NEW = ["zh", "hi", "ar", "bn", "id", "ur", "de", "ja", "pcm", "arz", "mr", "vi", "te", "ha", "tr"]
PRELUDE = r"""
  const u = (p) => new URL(p, document.baseURI).href;
  const A = await import(u('js/langplus/adv/core.js'));
  const tr = (accept, given, code) => A.checkAnswer({ type: 'translate', prompt: 'x', accept }, given, code);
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
def langplus_adv_scripts_framework(browser, base):
    """Every new language is in the framework with its levels, notes for each grammar point it has, form keys and an
    answer rule; Nigerian Pidgin and Egyptian Arabic stop at level 4 and say why."""
    langs = FRAMEWORK["languages"]
    for c in NEW:
        assert c in langs, c
        want = [3, 4] if c in ("pcm", "arz") else [3, 4, 5, 6]
        assert langs[c]["levels"] == want, (c, langs[c]["levels"])
        assert c in FRAMEWORK["formKeys"], c
        assert c in FRAMEWORK["answerRules"]["byLanguage"], c
        for L in FRAMEWORK["levels"]:
            if L["level"] in want:
                for g in L["grammar"]:
                    assert g["notes"].get(c, "").strip(), (c, g["id"])
    for c in ("pcm", "arz"):
        assert langs[c].get("why") and langs[c].get("afterLevel4"), c


@test
def langplus_adv_scripts_levels(browser, base):
    """offeredLevels without a framework: pcm and arz stop at 4, the others go to 6."""
    r = _run(browser, base, r"""
      return { pcm: A.offeredLevels('gr', 'pcm', null), arz: A.offeredLevels('gr', 'arz', null), zh: A.offeredLevels('gr', 'zh', null),
        file: A.checkLevelFile({ version: 1, level: 5, code: 'pcm', units: [] }, 'pcm', 5, null).ok };
    """)
    assert r["pcm"] == [1, 2, 3, 4] and r["arz"] == [1, 2, 3, 4], r
    assert r["zh"] == [1, 2, 3, 4, 5, 6], r
    assert r["file"] is False, r


@test
def langplus_adv_scripts_answers(browser, base):
    """The answer rules of each script: what counts as the same, what is a slip ("helped"), and what is never folded."""
    r = _run(browser, base, r"""
      const cases = [
        [['我们去森林。'], '我们 去 森林', 'zh', 'right'],
        [['ＡＢＣ１２'], 'abc12', 'ja', 'right'],
        [['カメ'], 'かめ', 'ja', 'helped'],
        [['が'], 'か', 'ja', 'judge'],
        [['كَتَبَ'], 'كتب', 'ar', 'right'],
        [['مدرسة'], 'مدرسه', 'ar', 'helped'],
        [['أكل'], 'اكل', 'ar', 'helped'],
        [['أكل'], 'اكل', 'arz', 'right'],
        [['کتاب'], 'كتاب', 'ur', 'right'],
        [['٣'], '3', 'ar', 'right'],
        [['ज़रूरी'], 'जरूरी', 'hi', 'right'],
        [['किताब'], 'कीताब', 'hi', 'judge'],
        [['hòa bình'], 'hoà bình', 'vi', 'right'],
        [['Việt Nam'], 'viet nam', 'vi', 'helped'],
        [['İstanbul'], 'istanbul', 'tr', 'right'],
        [['ılık'], 'ilik', 'tr', 'helped'],
        [['die Straße'], 'die strasse', 'de', 'helped'],
        [['Müll'], 'muell', 'de', 'helped'],
        [['ɗan'], 'dan', 'ha', 'helped'],
        [['ƙasa'], 'ƙasa', 'ha', 'right'],
      ];
      return { got: cases.map(([a, g, c, want]) => ({ a, g, c, want, got: tr(a, g, c).result })),
        viNote: tr(['đi'], 'di', 'vi').note, trLower: A.normalise('IŞIK', 'tr'),
        ends: [A.normalise('ما اسمك؟', 'ar'), A.normalise('यह घर है।', 'hi'), A.normalise('یہ گھر ہے۔', 'ur')],
        diff: A.firstDifference('किताब', 'कीताब', 'hi') };
    """)
    for c in r["got"]:
        assert c["got"] == c["want"], c
    assert r["viNote"] == "Check the tone marks.", r["viNote"]
    assert r["trLower"] == "ışık", r["trLower"]
    assert r["ends"] == ["ما اسمك", "यह घर है", "یہ گھر ہے"], r["ends"]
    assert r["diff"]["at"] == 0 and r["diff"]["got"].startswith("कि") and r["diff"]["want"].startswith("की"), r["diff"]


@test
def langplus_adv_scripts_reader(browser, base):
    """Spaceless text: the text's own tok list is used when it joins exactly; otherwise the longest known words;
    a tap finds the word; Japanese words are also found by their kana."""
    r = _run(browser, base, r"""
      const words = (x) => x.map((t) => t.text);
      const idx = A.wordIndex([{ code: 'zh', level: 3, units: [{ words: [{ id: 'w1', t: '森林', en: 'forest' }] }] }]);
      const g = A.glossAt({ body: ['我们去森林。'] }, 0, 4, idx, 'zh');
      const idxj = A.wordIndex([{ code: 'ja', level: 3, units: [{ words: [{ id: 'j1', t: '森', kana: 'もり', en: 'forest' }] }] }]);
      const gj = A.glossAt({ body: ['もりに行きました。'] }, 0, 0, idxj, 'ja');
      return { own: words(A.tokens('我们去森林。', 'zh', ['我们', '去', '森林', '。'])),
        cut: words(A.tokens('我们去森林。', 'zh', null, new Set(['我们', '森林']))),
        bad: words(A.tokens('我们去森林。', 'zh', ['我们', '去'], new Set(['森林']))),
        latin: words(A.tokens('Wir gehen in den Wald.', 'de')),
        g: g && { id: g.word.id, start: g.start, end: g.end }, gj: gj && gj.word.id };
    """)
    assert r["own"] == ["我们", "去", "森林"], r["own"]
    assert r["cut"] == ["我们", "去", "森林"], r["cut"]
    assert r["bad"] == ["我", "们", "去", "森林"], r["bad"]
    assert r["latin"] == ["Wir", "gehen", "in", "den", "Wald"], r["latin"]
    assert r["g"] == {"id": "w1", "start": 3, "end": 5}, r["g"]
    assert r["gj"] == "j1", r["gj"]


@test
def langplus_adv_scripts_desk_and_drills(browser, base):
    """The writing desk counts characters in Chinese and Japanese; form labels; reorder joins without spaces;
    no voice drills in languages without a voice."""
    r = _run(browser, base, r"""
      const m = A.mirror('森林很大。我们去森林。', { chars: [5, 20], look: { words: ['森林'] } }, 'zh');
      const units = Array.from({ length: 10 }, (_, i) => ({ id: `l3u${String(i + 1).padStart(2, '0')}`, drills: i ? [] : [{ type: 'dictation', t: 'x' }] }));
      return { m: [m.count, m.place, m.unit, m.used, m.sentences],
        labels: [A.formLabel('past.3nm', 'te'), A.formLabel('aux', 'de'), A.formLabel('gen.s', 'de'), A.formLabel('imp.aap', 'hi'), A.formLabel('mw', 'zh')],
        reorder: A.checkAnswer({ type: 'reorder', tokens: ['我们', '去', '森林'], accept: [[0, 1, 2]] }, [0, 1, 2], 'zh').show,
        voice: ['ha', 'pcm', 'arz'].map((c) => A.checkLevelFile({ version: 1, level: 3, code: c, units }, c, 3, null).ok),
        asked: A.formDrills({ id: 'v', t: '食べる', pos: 'v', forms: { group: 'ichidan', masu: '食べます' } }, 'ja', null).map((d) => d.key) };
    """)
    assert r["m"] == [9, "within", "chars", ["森林"], 2], r["m"]
    assert r["labels"] == ["past, she or it", "helping verb (haben or sein)", "genitive singular", "imperative, aap (polite you)", "measure word"], r["labels"]
    assert r["reorder"] == "我们去森林", r["reorder"]
    assert r["voice"] == [False, False, False], r["voice"]
    assert r["asked"] == ["masu"], r["asked"]
