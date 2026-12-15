"""Screenshots for the round-2 usability pass (not a test). Writes to tests/shots/r2-*.png.
Usage: python3 tests/shots_round2.py"""
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
from playwright.sync_api import sync_playwright
import harness
from test_batch2 import many_places

WIDTHS = (320, 390, 430, 820, 1180)
MOODS = ("sunny", "rainy", "snowy", "clearNight")
HIDE_DEMO = "#demoBar{display:none!important}"

srv, base = harness.start_server()
with sync_playwright() as pw:
    b = pw.chromium.launch()
    for w in WIDTHS:
        h = 844 if w < 800 else 900
        s = harness.Session(b, base, width=w, height=h, demo=True, reduced=True, scheme="light")
        p = s.open()
        for m in MOODS:
            p.click(f"[data-mood={m}]")
            tag = p.add_style_tag(content=HIDE_DEMO)
            p.evaluate("window.scrollTo(0,0)")
            p.wait_for_timeout(80)
            s.shot(f"r2-{w}-{m}")
            s.shot(f"r2-{w}-{m}-full", full=True)
            tag.evaluate("t => t.remove()")
        assert not s.errors, s.errors
        s.close()
        # New features with fixture data.
        s = harness.Session(b, base, width=w, height=h, reduced=True, extra_storage={"wf-places": many_places(8), "wf-sel": 0, "wf-favs": ["walk"],
                            "wf-custom": [{"id": "cdemo", "name": "Walk to the park and back", "lo": 50, "hi": 72, "rain": "lot", "day": True}]})
        p = s.open()
        p.locator("#tags .tag").first.click()
        p.wait_for_selector("dialog#sheet[open]")
        s.shot(f"r2-{w}-card")
        p.keyboard.press("Escape")
        p.click("#days .day >> nth=1")
        p.wait_for_selector("dialog#sheet[open]")
        s.shot(f"r2-{w}-daysheet")
        p.keyboard.press("Escape")
        p.click("#t-places")
        p.wait_for_function("!/Loading/.test(document.getElementById('rightNow').textContent)")
        s.shot(f"r2-{w}-places", full=True)
        p.click("#openSettings")
        s.shot(f"r2-{w}-settings", full=True)
        p.click("#t-plan")
        s.shot(f"r2-{w}-plan", full=True)
        p.click("#addCustom")
        s.shot(f"r2-{w}-customform")
        p.click("#sheetClose")
        assert not s.errors, s.errors
        s.close()
    s = harness.Session(b, base, width=320, height=640)
    p = s.open(wait_forecast=False)
    p.wait_for_selector("#welcome .welcome.first")
    s.shot("r2-320-welcome")
    s.shot("r2-320-welcome-full", full=True)
    s.close()
    b.close()
srv.shutdown()
print("done")
