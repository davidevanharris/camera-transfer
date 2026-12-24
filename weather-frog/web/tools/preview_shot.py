import sys, time
from playwright.sync_api import sync_playwright
url, out = sys.argv[1], sys.argv[2]
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={"width": 1840, "height": 900})
    logs = []; pg.on("console", lambda m: logs.append(m.text)); pg.on("pageerror", lambda e: logs.append("ERR " + str(e)))
    pg.goto(url); 
    for _ in range(40):
        if pg.title() == "done": break
        time.sleep(0.25)
    pg.locator("#c").screenshot(path=out); print(pg.title(), logs[:5]); b.close()
