"""Language Animals, said honestly (js/language-honesty.js).
Each language file may carry a top-level "reviewed": true or false (absent means false). Until speakers of a language
have read it, the screen says so in one calm line under the language chooser; a word the translators were not sure of
("sure": false, in the Belize Kriol file) carries a small dotted mark that reads "still being checked".
The data check can be run on its own:  python3 tests/test_language_honesty.py"""
import json

from harness import test, ROOT
from test_language import _session, _open, _view

LANG = ROOT / "data" / "lang"
APP_DATA = ROOT.parent / "WeatherFrog" / "Animals"
NOTICE = "These words have not yet been checked by speakers of {}. Tell a grown-up if something looks wrong."
MARK = "still being checked"


def _codes():
    return json.load(open(LANG / "index.json", encoding="utf-8"))["languages"]


def _doc(code):
    return json.load(open(LANG / f"{code}.json", encoding="utf-8"))


@test
def honesty_every_language_file_says_if_it_was_reviewed(browser=None, base=None):
    problems = []
    for code in _codes():
        d = _doc(code)
        if not isinstance(d.get("reviewed"), bool):
            problems.append(f"{code}: \"reviewed\" must be true or false, found {d.get('reviewed')!r} (run tools/add_reviewed_flag.py)")
        app = APP_DATA / f"lang-{code}.json"
        if app.exists() and app.read_bytes() != (LANG / f"{code}.json").read_bytes():
            problems.append(f"{code}: the web and iPhone copies differ")
        # "sure" is only ever a plain true or false, wherever it appears.
        entries = list(d["animals"].values()) + d["groups"] + d["words"] + list(d["moods"].values()) + d["phrases"]
        bad = [e.get("id") or e.get("en") for e in entries if "sure" in e and not isinstance(e["sure"], bool)]
        if bad:
            problems.append(f"{code}: \"sure\" is not true or false on {bad[:5]}")
    assert not problems, "\n  ".join(problems)
    # The script that makes the review sheets and the README for reviewers are there.
    assert (ROOT / "tools" / "make_review_sheets.py").exists()


@test
def honesty_line_names_the_language_until_it_is_reviewed(browser, base):
    s = _session(browser, base)
    p = _open(s)
    codes = p.evaluate("window.__wfLanguage().languages")
    assert codes, "no languages loaded"
    for code in codes:
        d = _doc(code)
        if p.evaluate("window.__wfLanguage().code") != code:
            p.click(f"#laRoot [data-la-lang={code}]")
            p.wait_for_function(f"window.__wfLanguage().code === {json.dumps(code)}")
        line = p.locator("#laNotChecked")
        if d.get("reviewed") is True:
            assert line.count() == 0, f"{code} is reviewed, but the line still shows"
            continue
        assert line.count() == 1, f"{code}: the 'not yet checked' line is missing"
        assert line.inner_text().strip() == NOTICE.format(d["language"]["en"]), (code, line.inner_text())
        assert line.is_visible()
        # It sits straight after the chooser, before the four part buttons, and stays on every part.
        assert p.evaluate("(() => { const n = document.getElementById('laNotChecked'), v = document.querySelector('#laRoot .la-views'); return !!(n.compareDocumentPosition(v) & Node.DOCUMENT_POSITION_FOLLOWING); })()"), code
    for name in ("cards", "match", "mine", "today"):
        _view(p, name)
        assert p.locator("#laNotChecked").count() == 1, name
    # Calm: plain text, no link, no button, not an alert.
    assert p.locator("#laNotChecked a, #laNotChecked button").count() == 0
    assert p.get_attribute("#laNotChecked", "role") is None
    s.assert_no_console_errors()
    s.close()


@test
def honesty_line_goes_once_a_language_is_reviewed(browser, base):
    s = _session(browser, base)
    reviewed = dict(_doc("es"), reviewed=True)
    s.ctx.route("**/data/lang/es.json", lambda r: r.fulfill(status=200, body=json.dumps(reviewed, ensure_ascii=False), headers={"Content-Type": "application/json"}))
    # A file that does not say at all counts as not reviewed.
    silent = {k: v for k, v in _doc("fr").items() if k != "reviewed"}
    s.ctx.route("**/data/lang/fr.json", lambda r: r.fulfill(status=200, body=json.dumps(silent, ensure_ascii=False), headers={"Content-Type": "application/json"}))
    p = _open(s)
    assert p.evaluate("window.__wfLanguage().code") == "es"
    assert p.locator("#laNotChecked").count() == 0, "Spanish was marked reviewed, but the line still shows"
    p.click("#laRoot [data-la-lang=fr]")
    p.wait_for_function("window.__wfLanguage().code === 'fr'")
    assert p.inner_text("#laNotChecked").strip() == NOTICE.format("French")
    s.close()


@test
def honesty_unsure_kriol_words_carry_a_dotted_mark(browser, base):
    kriol = _doc("bzj")
    unsure = [w for w in kriol["words"] if w.get("sure") is False]
    if not unsure:
        return  # every Kriol word has been confirmed: nothing to mark
    s = _session(browser, base)
    p = _open(s)
    # Spanish has no unsure entries, so no marks anywhere on its cards.
    _view(p, "cards")
    p.click("#laRoot [data-la-group=clothes]")
    assert p.locator("#laRoot .la-unsure").count() == 0
    p.click("#laRoot [data-la-lang=bzj]")
    p.wait_for_function("window.__wfLanguage().code === 'bzj'")
    _view(p, "cards")
    group = unsure[0]["group"]
    p.click(f"#laRoot [data-la-group={group}]")
    words = [w for w in kriol["words"] if w["group"] == group]
    marked = p.evaluate("[...document.querySelectorAll('#laRoot .la-card')].filter((c) => c.querySelector('.la-unsure')).map((c) => c.dataset.laCard)")
    assert marked == [w["id"] for w in words if w.get("sure") is False], marked
    mark = p.locator(f"#laRoot [data-la-card={unsure[0]['id']}] .la-unsure")
    assert mark.get_attribute("aria-label") == MARK and mark.get_attribute("role") == "img"
    assert mark.is_visible()
    style = mark.evaluate("(e) => { const c = getComputedStyle(e); return [c.borderTopStyle, parseFloat(c.width), c.pointerEvents]; }")
    assert style[0] == "dotted" and style[1] <= 20 and style[2] == "none", style
    # The mark never gets in the way of turning the card over.
    p.click(f"#laRoot [data-la-flip={unsure[0]['id']}]")
    assert p.get_attribute(f"#laRoot [data-la-flip={unsure[0]['id']}]", "data-la-side") == "en"
    # Animal names that are still being checked carry it on Today as well.
    _view(p, "today")
    shown = p.evaluate("[...document.querySelectorAll('#laRoot .la-animal')].map((a) => [a.dataset.laAnimal, !!a.querySelector('.la-aname .la-unsure')])")
    assert shown and all(has == (kriol["animals"][aid].get("sure") is False) for aid, has in shown), shown
    s.assert_no_console_errors()
    s.close()


if __name__ == "__main__":
    honesty_every_language_file_says_if_it_was_reviewed()
    print("Every language file says whether it has been reviewed.")
