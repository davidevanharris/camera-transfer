"""Privacy proof for Language Animals, and the "Privacy and your child" page in Settings.

1. In a real browser: open Language Animals, use the chooser, the word cards, Match it, My words and a few of the
   "plus" games if there are any, and check that EVERY request the page makes is for the app's own files (the same
   origin as the page) and that no cookie is ever written.
2. From the source: nothing under js/langplus, and none of js/language.js, js/language-honesty.js, js/speak.js,
   js/pronounce.js, can talk to anything but the app's own data files (no fetch to another address, no
   XMLHttpRequest, WebSocket, sendBeacon, EventSource or browser speech-to-text).
3. The page of plain words in Settings says what the code does: every outside service the code can reach is named
   there, it has no links, and it claims no certificate.
The source checks can be run on their own:  python3 tests/test_privacy.py"""
import html
import re

from harness import test, ROOT
from test_language import _session, _view

JS = ROOT / "js"
PAGE_TITLE = "Privacy and your child"


def _language_sources():
    files = [JS / "language.js", JS / "language-honesty.js", JS / "speak.js", JS / "pronounce.js"]
    files += sorted((JS / "langplus").rglob("*.js"))
    missing = [str(f.relative_to(ROOT)) for f in files if not f.exists()]
    assert not missing, f"missing: {missing}"
    return files


def _code_only(text):
    """The file without its comments (roughly: enough that a word in a comment is not taken for code)."""
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return re.sub(r"(^|[^:\"'`\\])//[^\n]*", r"\1", text)


# ---------------- 1. In the browser ----------------
@test
def privacy_language_animals_asks_only_for_its_own_files(browser, base):
    s = _session(browser, base, voices=("en-US", "es-MX", "fr-FR", "ru-RU"), seed=7)
    seen = []
    s.ctx.on("request", lambda r: seen.append(r.url))  # every request of every page and worker in this context
    p = s.open()
    p.wait_for_timeout(500)  # let the forecast screen finish its own asking before the count starts
    start, outside_start = len(seen), len(s.api.requests)

    p.click("#openLanguage")
    p.wait_for_selector("#laRoot[data-ready='1']", timeout=20000)
    codes = p.evaluate("window.__wfLanguage().languages")
    assert len(codes) >= 2, codes
    for code in codes:  # the chooser: every language on offer
        if p.evaluate("window.__wfLanguage().code") != code:
            p.click(f"#laRoot [data-la-lang={code}]")
            p.wait_for_function(f"window.__wfLanguage().code === '{code}'")
        _view(p, "today")
        if p.locator("#laRoot .la-speak:visible").count():
            p.click("#laRoot .la-speak:visible >> nth=0")
        _view(p, "cards")  # word cards: open a group, turn a card over and back, hear it
        p.click("#laRoot .la-group >> nth=0")
        p.click("#laRoot .la-flip >> nth=0")
        p.click("#laRoot .la-flip >> nth=0")
        if p.locator("#laRoot .la-card .la-speak:visible").count():
            p.click("#laRoot .la-card .la-speak:visible >> nth=0")
        p.click("#laRoot .la-backgroups")
        _view(p, "match")  # Match it: two rounds
        for _ in range(2):
            p.click("#laRoot .la-choice >> nth=0")
            p.click("#laNext")
        _view(p, "mine")

    # A few of the "plus" games, when there are any. Each is opened and left again; what a game looks like inside is
    # that game's own test's business. Only the requests matter here.
    plus = p.evaluate("typeof window.__wfLangPlus === 'function' ? window.__wfLangPlus() : null")
    opened = []
    if plus and plus.get("features"):
        for fid in plus["features"][:4]:
            tile = p.locator(f"#laPlusRoot [data-lp-feature='{fid}']")
            if not tile.count() or not tile.first.is_visible():
                continue
            tile.first.click()
            p.wait_for_timeout(400)
            opened.append(fid)
            for b in p.locator("#laPlusRoot .lp-game button:visible").all()[:2]:  # a tap or two inside
                try:
                    b.click(timeout=1000)
                except Exception:  # noqa  (a button that went away or is covered is no concern of this test)
                    pass
            p.wait_for_timeout(200)
            # Leave Language Animals and come back, which puts the tiles back.
            p.click("#languageBack")
            p.click("#openLanguage")
            p.wait_for_selector("#laRoot[data-ready='1']", timeout=20000)
            p.wait_for_timeout(300)
    p.wait_for_timeout(500)

    during = seen[start:]
    own = [u for u in during if u.startswith(base)]
    other = [u for u in during if not u.startswith(base) and not u.startswith(("data:", "blob:"))]
    assert other == [], f"Language Animals asked for something that is not the app's own file: {other[:10]}"
    assert s.api.requests[outside_start:] == [], s.api.requests[outside_start:]
    assert any("/data/lang/" in u for u in own), "expected the language files to be asked for (is the count starting too late?)"
    # Every one of the app's own requests is a plain GET for a file: nothing is sent up.
    # (Checked through the URL: no request carries a query made from what the child did.)
    queried = [u for u in own if "?" in u and "/data/" in u]
    assert queried == [], queried

    # No cookie, ever: not in the browser's jar and not visible to the page.
    assert s.ctx.cookies() == [], s.ctx.cookies()
    assert p.evaluate("document.cookie") == ""
    # What is kept is kept in this browser's own storage, under the app's names.
    keys = p.evaluate("Object.keys(localStorage)")
    assert any(k.startswith("wf-lang") for k in keys), keys
    assert all(k.startswith("wf-") for k in keys), [k for k in keys if not k.startswith("wf-")]
    # The microphone was never asked for: speaking practice is off until a grown-up turns it on.
    assert p.evaluate("localStorage.getItem('wf-speaking')") in (None, "false", "0")
    s.assert_no_console_errors()
    print(f"      ({len(own)} requests, all for the app's own files; languages {codes}; plus games opened {opened})", flush=True)
    s.close()


@test
def privacy_page_opens_from_settings_and_has_no_links(browser, base):
    s = _session(browser, base)
    p = s.open()
    p.click("#t-places")
    p.click("#openSettings")
    button = p.locator("#openPrivacy")
    assert button.inner_text().strip() == PAGE_TITLE
    box = button.bounding_box()
    assert box["height"] >= 44, box
    assert not p.evaluate("document.getElementById('privacyPage').open")
    before = len(s.api.requests)
    button.click()
    p.wait_for_function("document.getElementById('privacyPage').open")
    assert p.inner_text("#privacyTitle").strip() == PAGE_TITLE
    text = p.inner_text("#privacyPage")
    for needed in ("no accounts, no ads and no tracking", "What is kept on this device", "What the app asks the internet for",
                   "Open-Meteo", "US National Weather Service", "RainViewer", "The microphone is off",
                   "never saved and never sent anywhere", "voices that are already on this device", "sets no cookies"):
        assert needed in text, f"the page should say: {needed}"
    assert p.locator("#privacyPage a, #privacyPage [href], #privacyPage form, #privacyPage input").count() == 0
    over = p.evaluate("document.documentElement.scrollWidth - document.documentElement.clientWidth")
    assert over <= 0, f"the page is {over}px wider than the screen"
    p.click("#privacyClose")
    p.wait_for_function("!document.getElementById('privacyPage').open")
    assert p.evaluate("document.activeElement && document.activeElement.id") == "openPrivacy"
    # Escape closes it too, and Settings stays where it was.
    button.click()
    p.wait_for_function("document.getElementById('privacyPage').open")
    p.keyboard.press("Escape")
    p.wait_for_function("!document.getElementById('privacyPage').open")
    assert p.locator("#tab-settings").is_visible()
    assert s.api.requests[before:] == [], "reading the privacy page asked the internet for something"
    s.assert_no_console_errors()
    s.close()


# ---------------- 2. From the source ----------------
@test
def privacy_language_code_cannot_talk_to_anything_but_its_own_files(browser=None, base=None):
    problems = []
    for path in _language_sources():
        name = str(path.relative_to(ROOT))
        raw = path.read_text(encoding="utf-8")
        # No web address at all, in code or comment, apart from the fixed name that SVG drawings must carry.
        for m in re.finditer(r"\b(?:https?|wss?|ftp)://[^\s\"'`<>)]*", raw):
            if not m.group(0).startswith("http://www.w3.org/"):
                problems.append(f"{name}: a web address: {m.group(0)[:60]}")
        if re.search(r"[\"'`]//[A-Za-z0-9]", raw):
            problems.append(f"{name}: an address that starts with // (it would leave the app)")
        code = _code_only(raw)
        for word in ("XMLHttpRequest", "WebSocket", "sendBeacon", "EventSource", "SpeechRecognition", "RTCPeerConnection",
                     "importScripts", "document.cookie", "indexedDB"):
            if word in code:
                problems.append(f"{name}: uses {word}")
        # fetch is allowed in one shape only: a small getJSON(url) helper, called with a path under data/.
        for m in re.finditer(r"\bfetch\s*\(\s*([^),]*)", code):
            if m.group(1).strip() != "url":
                problems.append(f"{name}: fetch({m.group(1).strip()[:40]}...) is not the getJSON(url) helper")
        if re.search(r"\bfetch\s*\(", code) and not re.search(r"function getJSON\(url\)", code):
            problems.append(f"{name}: fetch is used outside a getJSON(url) helper")
        for m in re.finditer(r"\bgetJSON\(\s*([^)]*)\)", code):
            arg = m.group(1).strip()
            if arg == "url":
                continue  # the helper's own definition
            if not re.match(r"^[\"'`]data/[A-Za-z0-9_./${}-]*[\"'`]$", arg):
                problems.append(f"{name}: getJSON({arg[:60]}) is not a plain path under data/")
        # Code loaded while running must sit beside the file that loads it.
        for m in re.finditer(r"\bimport\s*\(\s*([^)]*)\)", code):
            if not re.match(r"^[\"'`]\.{1,2}/", m.group(1).strip()):
                problems.append(f"{name}: import({m.group(1).strip()[:60]}) is not a file beside this one")
        for m in re.finditer(r"^\s*import\s[^;\n]*?from\s*[\"']([^\"']+)[\"']|^\s*import\s*[\"']([^\"']+)[\"']", code, re.M):
            target = m.group(1) or m.group(2)
            if not target.startswith(("./", "../")):
                problems.append(f"{name}: imports {target}, which is not one of the app's own files")
    assert not problems, "Language Animals code must only ever ask for the app's own files:\n  " + "\n  ".join(problems)


@test
def privacy_voices_are_only_ones_on_the_device(browser=None, base=None):
    """A browser voice with localService false works over the internet: the word would be sent away to be spoken.
    Every place that picks a voice must pass those by."""
    for name in ("language.js", "speak.js", "langplus/context.js", "read-it-to-me.js"):
        code = _code_only((JS / name).read_text(encoding="utf-8"))
        if "getVoices" in code or "speechSynthesis" in code:
            assert "localService" in code, f"js/{name} picks a voice without passing by voices that are not on the device (localService false)"


# ---------------- 3. The page says what the code does ----------------
def _page_text():
    page = (ROOT / "index.html").read_text(encoding="utf-8")
    m = re.search(r"<dialog id=\"privacyPage\".*?</dialog>", page, re.S)
    assert m, "index.html has no <dialog id=\"privacyPage\">"
    return m.group(0), html.unescape(re.sub(r"<[^>]+>", " ", m.group(0)))


# Every outside address the app's code can reach, and the name the page must give it.
SERVICES = {
    "open-meteo.com": "Open-Meteo", "weather.gov": "US National Weather Service", "rainviewer.com": "RainViewer",
    "openstreetmap.org": "OpenStreetMap", "cdnjs.cloudflare.com": "cdnjs", "wikimedia.org": "Wikimedia Commons",
}
# Addresses that are only ever links for a grown-up to open (behind the grown-up check), or fixed names, not requests.
LINK_ONLY = {"www.w3.org", "leafletjs.com", "creativecommons.org"}


@test
def privacy_page_names_every_service_the_code_can_reach(browser=None, base=None):
    markup, text = _page_text()
    assert "<a " not in markup and "href" not in markup and "http" not in markup, "the privacy page must have no links"
    hosts = set()
    for path in sorted(JS.glob("*.js")) + sorted((JS / "langplus").rglob("*.js")):
        hosts |= set(re.findall(r"https?://([A-Za-z0-9.-]+)", path.read_text(encoding="utf-8")))
    hosts.add("upload.wikimedia.org")  # the photos in Learn more: their addresses are in the animal data (js/learn.js draws them)
    unnamed = []
    for host in sorted(hosts - LINK_ONLY):
        name = next((n for h, n in SERVICES.items() if host == h or host.endswith("." + h)), None)
        if name is None or name not in text:
            unnamed.append(host)
    assert not unnamed, f"the code can reach {unnamed}, but \"{PAGE_TITLE}\" does not name them. Add them to the page (and to SERVICES here)."
    # What the requests carry, as the code builds them (js/data.js, js/app.js).
    data = (JS / "data.js").read_text(encoding="utf-8")
    assert "latitude: place.lat.toFixed(4), longitude: place.lon.toFixed(4)" in data and "latitude and longitude" in text
    assert "?point=${place.lat.toFixed(4)},${place.lon.toFixed(4)}" in data and "if (inUS(place))" in data and "in or near the United States" in text
    assert re.search(r"new URLSearchParams\(\{ name, count", data) and "the name you type is sent" in text
    app = (JS / "app.js").read_text(encoding="utf-8")
    assert "pos.coords.latitude.toFixed(2)" in app and "pos.coords.longitude.toFixed(2)" in app and "rounded to about 1 kilometre" in text
    # No custom header that could name a person or a device, and no credentials, on any request.
    all_js = "\n".join(p.read_text(encoding="utf-8") for p in sorted(JS.glob("*.js")))
    assert not re.search(r"credentials\s*:|Authorization|withCredentials|document\.cookie", all_js)
    assert re.findall(r"headers: \{([^}]*)\}", all_js) == [' Accept: "application/geo+json" '], re.findall(r"headers: \{([^}]*)\}", all_js)


@test
def privacy_page_claims_no_certificate(browser=None, base=None):
    _, text = _page_text()
    for word in ("COPPA", "GDPR", "certif", "compliant", "compliance", "approved", "kidSAFE", "guarantee", "seal"):
        assert word.lower() not in text.lower(), f"the privacy page must not claim \"{word}\""
    for needed in ("no accounts, no ads and no tracking", "The microphone is off", "until a grown-up turns on Speaking practice",
                   "checked on this device", "never saved and never sent anywhere", "voices that are already on this device"):
        assert needed in text, needed
    # The same promises on the iPhone, word for word where the two apps do the same thing.
    swift = ROOT.parent / "WeatherFrog" / "Core" / "PrivacyPage.swift"
    if swift.exists():
        ios = swift.read_text(encoding="utf-8")
        for shared in ("It has no accounts, no ads and no tracking.", "Your child's voice is checked on this device. It is never saved and never sent anywhere.",
                       "Words are spoken by the voices that are already on this device.", "only for places in or near the United States"):
            assert shared in text and shared in ios, shared
        assert "http" not in ios, "the iPhone privacy page must have no links"


if __name__ == "__main__":
    privacy_language_code_cannot_talk_to_anything_but_its_own_files()
    privacy_voices_are_only_ones_on_the_device()
    privacy_page_names_every_service_the_code_can_reach()
    privacy_page_claims_no_certificate()
    print("The source checks pass.")
