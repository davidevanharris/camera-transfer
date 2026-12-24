"""Photographs the 3D film-strip test page for each animal, in a browser with no graphics card.

Usage: python shot_3d.py <base url of the served web folder> <out_dir> <id> [<id> ...]
  e.g. python shot_3d.py http://127.0.0.1:8765 /tmp/out capy-mara panda-giant

For every id it opens  <base>/tools/preview_3d.html?id=<id>&dir=w3d-test , waits until the page says
it has finished (window.__done) or failed (window.__error), and saves <out_dir>/<id>-3d-strip.png.
It ends with an error (exit code 1) if any page failed, after still saving its picture.
Needs: pip install playwright; python -m playwright install --with-deps chromium
"""
import os
import sys

from playwright.sync_api import sync_playwright

WAIT_MS = 180000           # longest wait for one page
# Ways to ask the browser for WebGL drawn by the processor; the first that works is used.
ARG_SETS = [
    ["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist", "--enable-webgl"],
    ["--use-angle=swiftshader-webgl", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist", "--enable-webgl"],
    ["--enable-unsafe-swiftshader", "--ignore-gpu-blocklist"],
    [],
]
PROBE = """() => {
  const c = document.createElement('canvas');
  const gl = c.getContext('webgl') || c.getContext('experimental-webgl');
  if (!gl) return null;
  const ext = gl.getExtension('WEBGL_debug_renderer_info');
  return String(ext ? gl.getParameter(ext.UNMASKED_RENDERER_WEBGL) : gl.getParameter(gl.RENDERER));
}"""


def open_browser(play):
    """Starts Chromium with the first set of switches under which WebGL really works."""
    for args in ARG_SETS:
        browser = None
        try:
            browser = play.chromium.launch(args=args)
            page = browser.new_page()
            page.goto("about:blank")
            renderer = page.evaluate(PROBE)
            page.close()
            if renderer:
                print("WebGL works with switches %s (drawn by: %s)" % (args, renderer), flush=True)
                return browser
            print("no WebGL with switches %s" % args, flush=True)
        except Exception as err:  # noqa: BLE001
            print("browser did not start with switches %s: %s" % (args, err), flush=True)
        if browser is not None:
            try:
                browser.close()
            except Exception:  # noqa: BLE001
                pass
    return None


def main():
    if len(sys.argv) < 4:
        print("SHOT3D ERROR: usage: python shot_3d.py <base url> <out_dir> <id> [<id> ...]")
        return 1
    base, out_dir, ids = sys.argv[1].rstrip("/"), sys.argv[2], sys.argv[3:]
    os.makedirs(out_dir, exist_ok=True)
    failed = []
    with sync_playwright() as play:
        browser = open_browser(play)
        if browser is None:
            print("SHOT3D ERROR: could not get WebGL in the test browser with any set of switches")
            return 1
        for ident in ids:
            url = "%s/tools/preview_3d.html?id=%s&dir=w3d-test" % (base, ident)
            shot = os.path.join(out_dir, ident + "-3d-strip.png")
            print("---- %s: %s" % (ident, url), flush=True)
            page = browser.new_page(viewport={"width": 2000, "height": 1200})
            page.on("console", lambda m: print("  [page %s] %s" % (m.type, m.text), flush=True))
            page.on("pageerror", lambda e: print("  [page error] %s" % e, flush=True))
            page.on("requestfailed", lambda r: print("  [request failed] %s" % r.url, flush=True))
            page.on("response", lambda r: r.status >= 400 and print("  [http %d] %s" % (r.status, r.url), flush=True))
            problem = None
            try:
                page.goto(url, wait_until="load", timeout=60000)
                page.wait_for_function("() => window.__done === true || !!window.__error", timeout=WAIT_MS)
                problem = page.evaluate("() => window.__error || null")
            except Exception as err:  # noqa: BLE001
                problem = "the page did not finish: %s" % err
            try:
                stats = page.evaluate("() => window.__stats || null")
                if stats:
                    print("  drawn by: %s" % stats.get("renderer"))
                    skin = stats.get("skin") or {}
                    print("  skin picture: %s" % ("named and loaded" if skin.get("named") and skin.get("loaded")
                                                  else "NAMED BUT NOT LOADED (plain corner colours were drawn)" if skin.get("named") else "none (plain corner colours)"))
                    if skin.get("named") and not skin.get("loaded") and not problem:
                        problem = "the model names a skin picture but the page could not load it"
                    for item in stats.get("frames", []):
                        print("  frame %-22s covers %.4f of its canvas" % (item.get("label"), item.get("cover", 0)))
                    # 22 strip frames, 5 + 7 close-ups (the last 7: from above, face on, from behind and below) and 7 rig frames
                    if not problem and len(stats.get("frames", [])) < 40:
                        problem = "only %d frames were drawn" % len(stats.get("frames", []))
            except Exception as err:  # noqa: BLE001
                print("  could not read the page's numbers: %s" % err)
            try:
                page.screenshot(path=shot, full_page=True)
                print("  saved %s (%d bytes)" % (shot, os.path.getsize(shot)), flush=True)
            except Exception as err:  # noqa: BLE001
                problem = problem or ("could not save the picture: %s" % err)
            if problem:
                print("SHOT3D ERROR: %s: %s" % (ident, problem), flush=True)
                failed.append(ident)
            page.close()
        browser.close()
    if failed:
        print("SHOT3D ERROR: failed for: " + " ".join(failed))
        return 1
    print("shot_3d done: " + " ".join(ids))
    return 0


if __name__ == "__main__":
    sys.exit(main())
