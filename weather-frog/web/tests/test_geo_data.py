"""Geography Animals: the data files (docs/geography-animals-spec.md 4 and 5.7, W1).
The web files in data/geo/ and their app copies in WeatherFrog/Animals/ are byte-identical; world.json has every
ISO 3166-1 entry plus Kosovo with the right statuses; every fact-like object carries a source; every animal and
landscape named exists in the app. Also a source check that W1's code asks for nothing but the app's own files.
No browser needed: these run inside tests/run_all.py and on their own:  python3 tests/test_geo_data.py"""
import json, re, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from harness import test, ROOT

GEO = ROOT / "data" / "geo"
APP = ROOT.parent / "WeatherFrog" / "Animals"
CONTINENTS = {"africa", "antarctica", "asia", "europe", "north-america", "oceania", "south-america"}
MEMBERS_BY_CONTINENT = {"africa": 54, "asia": 47, "europe": 43, "north-america": 23, "oceania": 14, "south-america": 12}
W1_FILES = ["store.js", "loader.js", "geomath.js", "ui.js", "registry.js", "hub.js"]


def _load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def _world():
    return _load(GEO / "world.json")


def _country_files():
    """countries/<iso2>.json only (the advanced files have their own test)."""
    d = GEO / "countries"
    return sorted(p for p in d.glob("*.json") if re.fullmatch(r"[a-z]{2}\.json", p.name)) if d.exists() else []


def _valid_country(doc, iso2):
    """The same rule as loader.js validCountry."""
    return (isinstance(doc, dict) and doc.get("format") == 1 and isinstance(doc.get("iso2"), str)
            and doc["iso2"].lower() == iso2.lower() and isinstance(doc.get("map"), dict)
            and isinstance(doc["map"].get("outline"), list) and isinstance(doc.get("parts"), dict))


def _walk(v, path="$"):
    """Every dict in a JSON document, with a readable path. Keys starting with _ are notes for people and skipped."""
    if isinstance(v, dict):
        yield path, v
        for k, x in v.items():
            if not str(k).startswith("_"):
                yield from _walk(x, f"{path}.{k}")
    elif isinstance(v, list):
        for i, x in enumerate(v):
            yield from _walk(x, f"{path}[{i}]")


@test
def geo_data_copies_are_byte_identical(browser=None, base=None):
    pairs = [(GEO / "world.json", APP / "geo-world.json"), (GEO / "world-shapes.json", APP / "geo-world-shapes.json"),
             (GEO / "country-template.json", APP / "geo-country-template.json")]
    pairs += [(p, APP / f"geo-{p.stem}.json") for p in _country_files()]
    for web, app in pairs:
        assert web.exists(), f"missing: {web.relative_to(ROOT.parent)}"
        assert app.exists(), f"missing app copy: {app.relative_to(ROOT.parent)} (copy of {web.relative_to(ROOT.parent)})"
        assert web.read_bytes() == app.read_bytes(), f"{app.relative_to(ROOT.parent)} differs from {web.relative_to(ROOT.parent)}"
        _load(web)  # valid JSON


@test
def geo_world_has_every_entry_with_its_status(browser=None, base=None):
    w = _world()
    c = w["countries"]
    assert len(c) == 250, len(c)
    by = {}
    for e in c:
        by[e["status"]] = by.get(e["status"], 0) + 1
    assert by == {"un-member": 193, "un-observer": 2, "other": 6, "territory": 49}, by
    for key in ("a2", "a3", "name"):
        seen = {}
        for e in c:
            seen[e[key]] = seen.get(e[key], 0) + 1
        dup = [k for k, n in seen.items() if n > 1]
        assert not dup, f"duplicate {key}: {dup}"
    members = {}
    for e in c:
        if e["status"] == "un-member":
            members[e["continent"]] = members.get(e["continent"], 0) + 1
    assert members == MEMBERS_BY_CONTINENT, members
    assert {o["a2"] for o in c if o["status"] == "un-observer"} == {"VA", "PS"}


@test
def geo_world_entries_are_consistent(browser=None, base=None):
    w = _world()
    subs = {s["id"]: s["continent"] for s in w["subregions"]}
    a2s = {e["a2"] for e in w["countries"]}
    assert {x["id"] for x in w["continents"]} == CONTINENTS
    assert len(w["oceans"]) == 5
    assert set(subs.values()) <= CONTINENTS
    problems = []
    for e in w["countries"]:
        n = e["a2"]
        if not (-90 <= e["lat"] <= 90 and -180 <= e["lon"] <= 180):
            problems.append(f"{n}: lat/lon out of range")
        if e["continent"] not in CONTINENTS:
            problems.append(f"{n}: unknown continent {e['continent']}")
        if e.get("subregion") is not None and subs.get(e["subregion"]) != e["continent"]:
            problems.append(f"{n}: subregion {e['subregion']} is not in {e['continent']}")
        if e["status"] == "territory" and e.get("of") not in a2s:
            problems.append(f"{n}: 'of' {e.get('of')} is not an entry")
        if e["pointIs"] not in ("capital", "centre"):
            problems.append(f"{n}: pointIs {e['pointIs']}")
        for c in e.get("spans") or []:
            if c not in CONTINENTS:
                problems.append(f"{n}: spans {c}")
        if not (isinstance(e["area"], (int, float)) and e["area"] > 0):
            problems.append(f"{n}: area")
    assert not problems, "\n".join(problems[:20])
    shapes = _load(GEO / "world-shapes.json")
    assert {x["id"] for x in shapes["continents"]} == CONTINENTS
    for cont in shapes["continents"]:
        for poly in cont["polys"]:
            assert len(poly) >= 3 and all(-180 <= p[0] <= 180 and -90 <= p[1] <= 90 for p in poly), cont["id"]


@test
def geo_every_ready_country_has_a_file_or_the_template(browser=None, base=None):
    w = _world()
    tpl = _load(GEO / "country-template.json")
    assert _valid_country(tpl, tpl.get("iso2", "")), "the template does not pass validCountry"
    a2s = {e["a2"].lower() for e in w["countries"]}
    for code in w["ready"]:
        assert code == code.lower() and code in a2s, f"ready code {code!r} is not a lower-case entry"
        own = GEO / "countries" / f"{code}.json"
        if own.exists():
            assert _valid_country(_load(own), code), f"countries/{code}.json does not pass validCountry"
        else:
            assert tpl["iso2"].lower() == code, f"no countries/{code}.json and the template is not {code}"
    for p in _country_files():
        assert _valid_country(_load(p), p.stem), f"{p.name} does not pass validCountry"


@test
def geo_every_fact_has_a_source_and_every_picture_exists(browser=None, base=None):
    animals = {a["id"] for a in _load(ROOT / "data" / "animals.json")}
    lands = {l["id"] for l in _load(ROOT / "data" / "landscapes.json")}
    problems = []
    for path in [GEO / "country-template.json"] + _country_files():
        doc = _load(path)
        for where, d in _walk(doc):
            t = d.get("text")
            # A quiz choice is an answer button, not a fact: its quiz item carries the source.
            is_choice = re.search(r"\.choices\[\d+\]$", where) is not None
            if isinstance(t, dict) and isinstance(t.get("b1"), str) and not is_choice and not (isinstance(d.get("src"), str) and d["src"].strip()):
                problems.append(f"{path.name} {where}: has text.b1 but no src")
            if isinstance(t, dict) and "b1" in t and not (isinstance(t["b1"], str) and t["b1"].strip()):
                problems.append(f"{path.name} {where}: text.b1 is empty")
            if isinstance(d.get("animal"), str) and d["animal"] not in animals:
                problems.append(f"{path.name} {where}: animal {d['animal']!r} is not in animals.json")
            if isinstance(d.get("landscape"), str) and d["landscape"] not in lands:
                problems.append(f"{path.name} {where}: landscape {d['landscape']!r} is not in landscapes.json")
        raw = json.dumps(doc, ensure_ascii=False)
        for a in re.findall(r'"animal:([a-z0-9-]+)(?::\d)?"', raw):
            if a not in animals:
                problems.append(f"{path.name}: picture animal:{a} is not in animals.json")
        for l in re.findall(r'"land:([a-z0-9-]+)"', raw):
            if l not in lands:
                problems.append(f"{path.name}: picture land:{l} is not in landscapes.json")
        if "http://" in raw or "https://" in raw:
            problems.append(f"{path.name}: has a web address (no links out)")
    assert not problems, "\n".join(problems[:30])


@test
def geo_w1_code_asks_only_for_the_apps_own_files(browser=None, base=None):
    problems = []
    for name in W1_FILES:
        path = ROOT / "js" / "geo" / name
        assert path.exists(), f"missing js/geo/{name}"
        raw = path.read_text(encoding="utf-8")
        for m in re.finditer(r"\b(?:https?|wss?|ftp)://[^\s\"'`<>)]*", raw):
            if not m.group(0).startswith("http://www.w3.org/"):
                problems.append(f"{name}: a web address: {m.group(0)[:60]}")
        for word in ("XMLHttpRequest", "WebSocket", "sendBeacon", "EventSource", "document.cookie", "indexedDB", "geolocation"):
            if word in raw:
                problems.append(f"{name}: uses {word}")
        for m in re.finditer(r"\bfetch\s*\(\s*([^),]*)", raw):
            if name != "loader.js" or m.group(1).strip() != "GEO_DATA + path":
                problems.append(f"{name}: fetch({m.group(1).strip()[:40]}) is not loader.js asking under data/geo/")
        for m in re.finditer(r"^\s*import\s[^;\n]*?from\s*[\"']([^\"']+)[\"']", raw, re.M):
            if not m.group(1).startswith(("./", "../")):
                problems.append(f"{name}: imports {m.group(1)}")
    assert "export const GEO_DATA = \"data/geo/\";" in (ROOT / "js" / "geo" / "loader.js").read_text(encoding="utf-8")
    assert not problems, "\n".join(problems)


@test
def geo_w1_hooks_are_in_place(browser=None, base=None):
    html = (ROOT / "index.html").read_text(encoding="utf-8")
    for css in ("css/geo.css", "css/geo-map.css", "css/geo-country.css", "css/geo-play.css"):
        assert f'href="{css}"' in html, css
    assert 'id="openGeo"' in html and 'id="tab-geo"' in html and 'id="geoRoot"' in html and 'id="geoBack"' in html and 'id="h-geo"' in html
    assert "In Geography Animals: the age or grade chosen, and the stamps collected." in html
    app = (ROOT / "js" / "app.js").read_text(encoding="utf-8")
    assert 'from "./geo/hub.js"' in app and "initGeo();" in app and 'showGeo()' in app and '"geo"' in app
    sw = (ROOT / "sw.js").read_text(encoding="utf-8")
    shell = set(re.findall(r'"([^"]+)"', re.search(r"const SHELL = \[(.*?)\];", sw, re.S).group(1)))
    for f in [f"js/geo/{n}" for n in W1_FILES] + ["css/geo.css", "data/geo/world.json", "data/geo/world-shapes.json", "data/geo/country-template.json"]:
        assert f in shell, f"{f} is not in the SHELL of sw.js"
        assert (ROOT / f).exists(), f


if __name__ == "__main__":
    import harness
    failed = 0
    for fn in harness.TESTS:
        try:
            fn()
            print("pass ", fn.__name__)
        except Exception as e:  # noqa
            failed += 1
            print("FAIL ", fn.__name__, "-", e)
    sys.exit(1 if failed else 0)
