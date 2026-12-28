"""The web page's Content-Security-Policy: it is there, it is strict about scripts, and with it switched on the
forecast, the scene, the plan, the map (library, map tiles, radar tiles) and the other tabs load with nothing blocked."""
from harness import test, Session

LISTEN = "window.__wfBlocked = []; document.addEventListener('securitypolicyviolation', (e) => window.__wfBlocked.push(e.violatedDirective + ' ' + e.blockedURI));"


@test
def policy_blocks_nothing_the_app_uses(browser, base):
    s = Session(browser, base, places=["pdx", "lisbon"], csp=True)
    s.ctx.add_init_script(LISTEN)
    p = s.page
    p.goto(s.url, timeout=90000)
    policy = p.get_attribute("meta[http-equiv='Content-Security-Policy']", "content") or ""
    assert "default-src 'self'" in policy and "object-src 'none'" in policy, policy
    script = [d for d in policy.split(";") if d.strip().startswith("script-src")][0]
    assert "unsafe-inline" not in script and "unsafe-eval" not in script and "*" not in script, script
    p.wait_for_selector("#verdict", timeout=60000)
    p.wait_for_timeout(4000)  # the forecast, air quality, alerts and the scene's pictures
    assert "Loading" not in (p.text_content("#verdict") or ""), p.text_content("#verdict")
    for tab in ["plan", "radar", "forecast", "places"]:  # the gear is on Places
        p.click(f"#t-{tab}")
        if tab == "radar":
            p.wait_for_selector("#map .leaflet-tile-loaded", timeout=15000)
            p.wait_for_timeout(1500)
        else:
            p.wait_for_timeout(600)
    p.click("#openSettings")
    p.wait_for_timeout(600)
    blocked = p.evaluate("() => window.__wfBlocked")
    assert not blocked, "blocked by the policy: " + " | ".join(blocked[:6])
    bad = [e for e in s.errors if "Content Security Policy" in e or "Content-Security-Policy" in e]
    assert not bad, " | ".join(bad[:4])
    s.close()
