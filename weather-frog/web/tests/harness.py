"""Tiny test harness: a local static server, Playwright contexts with the weather APIs answered from fixtures,
console-error capture and a test registry. No pytest needed."""
import contextlib, functools, http.server, json, math, os, socketserver, threading, time, traceback
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlparse, parse_qs

ROOT = Path(__file__).resolve().parent.parent
FIX = ROOT / "tests" / "fixtures"
SHOTS = ROOT / "tests" / "shots"
SHOTS.mkdir(exist_ok=True)
NOW_MS = 1797373200 * 1000  # must match fixtures/make_fixtures.py

PLACES = {
    "pdx": {"id": "p5391959", "name": "Portland", "region": "Oregon, United States", "lat": 45.5152, "lon": -122.6784, "cc": "US"},
    "denver": {"id": "p5419384", "name": "Denver", "region": "Colorado, United States", "lat": 39.7392, "lon": -104.9847, "cc": "US"},
    "lisbon": {"id": "p2267057", "name": "Lisbon", "region": "Lisbon, Portugal", "lat": 38.7167, "lon": -9.1333, "cc": "PT"},
}
COORDS = {"pdx": (45.52, -122.68), "denver": (39.74, -104.99), "lisbon": (38.72, -9.13)}


import base64
TINY_PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")


class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


def start_server():
    handler = functools.partial(Quiet, directory=str(ROOT))
    socketserver.TCPServer.allow_reuse_address = True
    # The default waiting line is five connections; a page asks for dozens of files at once, and on a busy machine
    # the extra ones were refused ("connection reset"), which left the page half loaded.
    socketserver.ThreadingTCPServer.request_queue_size = 256
    srv = socketserver.ThreadingTCPServer(("127.0.0.1", 0), handler)
    srv.daemon_threads = True
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, f"http://127.0.0.1:{srv.server_address[1]}/"


def nearest(lat, lon):
    return min(COORDS, key=lambda k: math.hypot(COORDS[k][0] - lat, COORDS[k][1] - lon))


def grid_response(host, q):
    """Plausible values for each requested point, worked out from its position (see fixtures/grid-example.json)."""
    lats = [float(x) for x in q["latitude"].split(",")]
    lons = [float(x) for x in q["longitude"].split(",")]
    out = []
    for la, lo in zip(lats, lons):
        if host.startswith("air"):
            out.append({"latitude": la, "longitude": lo, "current": {"time": "2026-12-16T21:00", "us_aqi": round(max(5, 40 + 35 * math.sin(la * 0.6) + 25 * math.cos(lo * 0.5)))}})
            continue
        c = 30 - 0.55 * abs(la) + 3 * math.cos(lo * 0.2)
        k = max(1.0, 14 + 9 * math.sin(lo * 0.4 + la * 0.3))
        imp = q.get("temperature_unit") == "fahrenheit"
        out.append({"latitude": la, "longitude": lo, "current": {
            "time": "2026-12-16T21:00", "temperature_2m": round(c * 9 / 5 + 32 if imp else c, 1),
            "wind_speed_10m": round(k / 1.609 if q.get("wind_speed_unit") == "mph" else k, 1),
            "wind_direction_10m": round((200 + 60 * math.sin(la * 0.3)) % 360)}})
    return out


class Api:
    """Answers every outside request from fixtures. Flags simulate failures."""

    def __init__(self):
        self.fail = set()  # any of: forecast, air, alerts, geocode, radar, leaflet, grid, all
        self.requests = []
        self.hold = set()  # hosts whose requests wait in self.held until the test answers them
        self.held = []

    def handle(self, route, request):
        url = request.url
        if url.startswith("http://127.0.0.1"):
            return route.continue_()
        self.requests.append(url)
        u = urlparse(url)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        host = u.netloc

        def js(name, status=200):
            return route.fulfill(status=status, body=(FIX / name).read_text(), headers={"Content-Type": "application/json", "Access-Control-Allow-Origin": "*"})

        def failing(key):
            return "all" in self.fail or key in self.fail

        # Map layers ask for many points at once (comma-separated lists); the answer is a JSON array in order.
        if host in ("api.open-meteo.com", "air-quality-api.open-meteo.com") and "," in q.get("latitude", ""):
            if failing("grid"):
                return route.fulfill(status=500, body="{\"error\":true}", headers={"Access-Control-Allow-Origin": "*"})
            body = grid_response(host, q)
            return route.fulfill(status=200, body=json.dumps(body), headers={"Content-Type": "application/json", "Access-Control-Allow-Origin": "*"})
        import usual_fixture  # past weather for "today versus the usual" (fail flags: usual, usual-one, usual-gaps)
        if usual_fixture.is_usual_request(host):
            return usual_fixture.answer(self, route, q)
        import home_fixture  # the small "weather near the animals' home" request (fail flags: home, home-empty)
        if home_fixture.is_home_request(host, q):
            return home_fixture.answer(self, route, q)
        if host == "api.open-meteo.com":
            if failing("forecast"):
                return route.abort("internetdisconnected") if "all" in self.fail else route.fulfill(status=500, body="{\"error\":true}", headers={"Access-Control-Allow-Origin": "*"})
            key = nearest(float(q["latitude"]), float(q["longitude"]))
            return js(f"forecast-{key}-{'metric' if q.get('temperature_unit') == 'celsius' else 'imperial'}.json")
        if host == "air-quality-api.open-meteo.com":
            if failing("air"):
                return route.abort("failed")
            return js("air-eu.json" if float(q["longitude"]) > -30 else "air-us.json")
        if host == "geocoding-api.open-meteo.com":
            if failing("geocode"):
                return route.abort("failed")
            f = FIX / f"geocode-{q.get('name', '').strip().lower().replace(' ', '-')}.json"
            return js(f.name if f.exists() else "geocode-empty.json")
        if host == "api.weather.gov":
            if failing("alerts"):
                return route.fulfill(status=503, body="{}", headers={"Access-Control-Allow-Origin": "*"})
            lat, lon = map(float, q["point"].split(","))
            return js("alerts-denver.json" if nearest(lat, lon) == "denver" else "alerts-none.json")
        if host == "api.rainviewer.com":
            return route.abort("failed") if failing("radar") else js("rainviewer.json")
        if host in self.hold:
            self.held.append(route)
            return None
        if host == "tilecache.rainviewer.com":
            return route.fulfill(status=200, body=(FIX / "tile-radar.png").read_bytes(), headers={"Content-Type": "image/png", "Access-Control-Allow-Origin": "*"})
        if host == "tile.openstreetmap.org":
            return route.fulfill(status=200, body=(FIX / "tile-map.png").read_bytes(), headers={"Content-Type": "image/png", "Access-Control-Allow-Origin": "*"})
        if host == "cdnjs.cloudflare.com" and "/leaflet/1.9.4/" in u.path:
            if failing("leaflet"):
                return route.abort("internetdisconnected")
            name = u.path.rsplit("/", 1)[-1]
            ctype = "text/css" if name.endswith(".css") else "application/javascript"
            return route.fulfill(status=200, body=(FIX / "vendor" / name).read_bytes(), headers={"Content-Type": ctype, "Access-Control-Allow-Origin": "*"})
        if host.endswith("wikimedia.org") and "photos" not in self.fail:
            # Real photos come from Wikimedia Commons. Tests answer with a tiny picture so nothing leaves the machine.
            return route.fulfill(status=200, content_type="image/png", body=TINY_PNG)
        return route.abort("blockedbyclient")


def tile_body(host):
    return (FIX / ("tile-radar.png" if host == "tilecache.rainviewer.com" else "tile-map.png")).read_bytes()


class Session:
    """One browser context + page with fixtures, a fixed clock and console capture."""

    def __init__(self, browser, base, width=390, height=844, places=None, sel=0, units=None, demo=False, geo=None, sw=False,
                 scheme="light", reduced=False, now_ms=NOW_MS, touch=False, extra_storage=None, live=False, day=None, manual_clock=False, csp=False):
        opts = dict(viewport={"width": width, "height": height}, locale="en-US", timezone_id="America/Los_Angeles",
                    color_scheme=scheme, reduced_motion="reduce" if reduced else "no-preference", service_workers="allow" if sw else "block",
                    has_touch=touch, device_scale_factor=1,
                    # The page's Content-Security-Policy forbids evaluating strings, which is how the tests look inside
                    # the page, so tests switch it off; test_security_policy.py opens the page with it on (csp=True).
                    bypass_csp=not csp)
        if geo == "granted":
            opts.update(geolocation={"latitude": 45.5152, "longitude": -122.6784}, permissions=["geolocation"])
        self.ctx = browser.new_context(**opts)
        self.api = Api()
        if not live:
            self.ctx.route("**/*", self.api.handle)
        seed = {}
        if places is not None:
            seed["wf-places"] = [PLACES[p] for p in places]
            seed["wf-sel"] = sel
        if units:
            seed["wf-units"] = units
        if extra_storage:
            seed.update(extra_storage)
        if seed:
            self.ctx.add_init_script("(() => { if (localStorage.getItem('wf-seeded')) return; localStorage.setItem('wf-seeded','1');" +
                                     "".join(f"localStorage.setItem({json.dumps(k)}, {json.dumps(json.dumps(v))});" for k, v in seed.items()) + "})()")
        if manual_clock:  # the scene's clock only moves when the test calls window.__wfClock.step(seconds)
            self.ctx.add_init_script("window.__wfManualClock = true;")
        if day is not None:  # pin the scene's day number (landscape and animals) for this test
            self.ctx.add_init_script(f"window.__wfDay = {int(day)};")
        if geo == "denied":
            self.ctx.add_init_script("navigator.geolocation.getCurrentPosition = (ok, err) => setTimeout(() => err({code: 1, message: 'User denied Geolocation'}), 50);")
        # Language Animals asks "How much do you know?" the first time a language is opened (js/langplus/level.js).
        # Tests of other things go straight to the words; test_langplus_level.py sets this back to true.
        self.ctx.add_init_script("window.__wfLangLevelCard = false;")
        self.page = self.ctx.new_page()
        self.errors = []
        self.page.on("console", lambda m: m.type == "error" and self.errors.append(m.text))
        self.page.on("pageerror", lambda e: self.errors.append("pageerror: " + str(e)))
        if not live:
            self.page.clock.set_fixed_time(datetime.fromtimestamp(now_ms / 1000, timezone.utc))
        self.url = base + ("?demo=1" if demo else "")

    def open(self, wait_forecast=True):
        # Generous waits: a busy machine can take a while to serve and start the page, and that is not a failure.
        self.page.goto(self.url, timeout=90000)
        if wait_forecast:
            self.page.wait_for_function("() => { const v = document.getElementById('verdict'); return v && !/Loading/.test(v.textContent) && !document.querySelector('#status .banner:not(.warn)')?.textContent.includes('Updating'); }", timeout=60000)
        return self.page

    def shot(self, name, full=False):
        self.page.screenshot(path=str(SHOTS / f"{name}.png"), full_page=full)

    def assert_no_console_errors(self, allow=()):
        bad = [e for e in self.errors if not any(a in e for a in allow)]
        assert not bad, "console errors: " + " | ".join(bad[:5])

    def close(self):
        self.ctx.close()


TESTS = []


def test(fn):
    TESTS.append(fn)
    return fn


class Skip(Exception):
    pass


def run(browser, base, only=None):
    results = []
    for fn in TESTS:
        if only and not any(o in fn.__name__ for o in only):
            continue
        t0 = time.time()
        try:
            fn(browser, base)
            status, msg = "pass", ""
        except Skip as e:
            status, msg = "skip", str(e)
        except Exception as e:  # noqa
            status, msg = "FAIL", f"{type(e).__name__}: {e}\n{traceback.format_exc(limit=3)}"
        results.append((fn.__name__, status, msg, time.time() - t0))
        print(f"{status:5} {fn.__name__} ({time.time() - t0:.1f}s){(' - ' + msg.splitlines()[0]) if msg else ''}", flush=True)
    return results
