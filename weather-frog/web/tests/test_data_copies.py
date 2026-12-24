"""The iPhone app reads its own copies of the animal and landscape data (WeatherFrog/Animals/*.json).
They must stay byte-identical to the web copies in web/data, or the Learn more cards and the scene could disagree.
Registered with the harness like the other test files; it can also be run on its own:
    python3 tests/test_data_copies.py"""
import json, re

from harness import test, ROOT

APP_DATA = ROOT.parent / "WeatherFrog" / "Animals"


def _check_identical(name):
    web, app = ROOT / "data" / name, APP_DATA / name
    assert web.exists(), f"missing {web}"
    assert app.exists(), f"missing {app}"
    a, b = web.read_bytes(), app.read_bytes()
    if a != b:
        at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
        raise AssertionError(f"{name}: web/data and WeatherFrog/Animals copies differ (first difference at byte {at}; "
                             f"sizes {len(a)} and {len(b)}). Copy web/data/{name} over WeatherFrog/Animals/{name}.")


@test
def data_copies_animals_identical(browser=None, base=None):
    _check_identical("animals.json")


@test
def data_copies_landscapes_identical(browser=None, base=None):
    _check_identical("landscapes.json")


# Language Animals: web/data/lang/<code>.json is copied to WeatherFrog/Animals/lang-<code>.json (a flat name in the app folder).
# Every language the app knows, in order of number of speakers (the chooser's order). index.json lists the ones whose
# files exist, in this order; a language is added to index.json only once its files are there.
SPEAKER_ORDER = ["en", "zh", "hi", "es", "ar", "fr", "bn", "pt", "ru", "id", "ur", "de", "ja", "pcm", "arz", "mr", "vi", "te", "ha", "tr", "it", "he", "bzj"]


def _listed_codes():
    path = ROOT / "data" / "lang" / "index.json"
    return json.loads(path.read_text(encoding="utf-8"))["languages"] if path.exists() else []


LANG_CODES = _listed_codes()


def _check_lang_identical(code):
    web, app = ROOT / "data" / "lang" / f"{code}.json", APP_DATA / f"lang-{code}.json"
    assert web.exists(), f"language file missing: web/data/lang/{code}.json"
    assert app.exists(), f"language file missing: WeatherFrog/Animals/lang-{code}.json (copy web/data/lang/{code}.json there)"
    a, b = web.read_bytes(), app.read_bytes()
    if a != b:
        at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
        raise AssertionError(f"lang {code}: web/data/lang/{code}.json and WeatherFrog/Animals/lang-{code}.json differ (first difference at "
                             f"byte {at}; sizes {len(a)} and {len(b)}). Copy the web file over the app file.")


@test
def data_copies_language_files_identical(browser=None, base=None):
    """Every language in the index, and the index: every one is reported, not just the first that is missing or different."""
    problems = []
    for code in ["index"] + _listed_codes():
        try:
            _check_lang_identical(code)
        except AssertionError as e:
            problems.append(str(e))
    listed = json.loads((ROOT / "data" / "lang" / "index.json").read_text(encoding="utf-8"))["languages"] if (ROOT / "data" / "lang" / "index.json").exists() else None
    if listed is not None:
        if [c for c in SPEAKER_ORDER if c in listed] != listed:
            problems.append(f"web/data/lang/index.json lists {listed}: every code must be one the app knows, once, in order of speakers {SPEAKER_ORDER}")
        if not {"en", "es", "fr", "pt", "ru", "it", "he", "bzj"} <= set(listed):
            problems.append(f"web/data/lang/index.json lists {listed}: one of the first eight languages is missing")
    assert not problems, "Language Animals data copies:\n  " + "\n  ".join(problems)


@test
def data_copies_language_plus_files_identical(browser=None, base=None):
    """Language Animals "plus": web/data/lang/<code>.plus.json is copied to WeatherFrog/Animals/lang-<code>-plus.json.
    A language may have no plus file yet (then neither copy exists); one copy without the other, two copies that
    differ, a file that is not JSON or a file for another language are all reported."""
    problems = []
    for code in LANG_CODES:
        web, app = ROOT / "data" / "lang" / f"{code}.plus.json", APP_DATA / f"lang-{code}-plus.json"
        if not web.exists() and not app.exists():
            continue
        if not web.exists() or not app.exists():
            missing, have = (f"web/data/lang/{code}.plus.json", app.name) if not web.exists() else (f"WeatherFrog/Animals/lang-{code}-plus.json", web.name)
            problems.append(f"lang {code}: {missing} is missing but {have} exists. Copy one over the other.")
            continue
        a, b = web.read_bytes(), app.read_bytes()
        if a != b:
            at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
            problems.append(f"lang {code}: web/data/lang/{code}.plus.json and WeatherFrog/Animals/lang-{code}-plus.json differ (first difference "
                            f"at byte {at}; sizes {len(a)} and {len(b)}). Copy the web file over the app file.")
        try:
            doc = json.loads(a.decode("utf-8"))
            if not isinstance(doc, dict) or doc.get("code") != code:
                problems.append(f'lang {code}: web/data/lang/{code}.plus.json must be an object with "code": "{code}"')
        except ValueError as e:
            problems.append(f"lang {code}: web/data/lang/{code}.plus.json is not valid JSON ({e})")
    assert not problems, "Language Animals plus data copies:\n  " + "\n  ".join(problems)


@test
def data_copies_language_level2_and_lists(browser=None, base=None):
    """web/data/lang/<code>.level2.json is copied to WeatherFrog/Animals/lang-<code>-level2.json, and the "plus" and
    "level2" lists in index.json name exactly the languages whose file is really there (the web only asks for a
    listed file, so a file left off the list is never used, and a listed file that is missing is a 404)."""
    problems = []
    idx = json.loads((ROOT / "data" / "lang" / "index.json").read_text(encoding="utf-8"))
    for kind in ("plus", "level2"):
        on_disk = sorted(c for c in LANG_CODES if (ROOT / "data" / "lang" / f"{c}.{kind}.json").exists())
        listed = idx.get(kind, [])
        if sorted(listed) != on_disk or len(set(listed)) != len(listed):
            problems.append(f'index.json "{kind}" lists {listed}, but the files on disk are for {on_disk}')
        for code in on_disk:
            web, app = ROOT / "data" / "lang" / f"{code}.{kind}.json", APP_DATA / f"lang-{code}-{kind}.json"
            if not app.exists():
                problems.append(f"lang {code}: WeatherFrog/Animals/{app.name} is missing (copy web/data/lang/{web.name} there)")
            elif web.read_bytes() != app.read_bytes():
                problems.append(f"lang {code}: web/data/lang/{web.name} and WeatherFrog/Animals/{app.name} differ. Copy the web file over the app file.")
    assert not problems, "Language Animals level2 copies and index lists:\n  " + "\n  ".join(problems)


def _photo_lists(text, where):
    """The two lists of the Lifelike art set ("animals" and "lands") as written in `text`."""
    out = {}
    for key in ("animals", "lands"):
        m = re.search(r'"%s":\s*\[(.*?)\]' % key, text, re.S)
        assert m, f'{where}: no "{key}" list found in PHOTOS'
        out[key] = json.loads("[" + m.group(1) + "]")
    return out


@test
def data_copies_bundle_matches_web_engine(browser=None, base=None):
    """The iPhone app runs a generated bundle of the web scene engine. An old bundle shows old style names and pictures."""
    bundle_path, photos_path = APP_DATA / "scene.bundle.js", ROOT / "js" / "data" / "photos.js"
    assert bundle_path.exists(), f"missing {bundle_path}"
    assert photos_path.exists(), f"missing {photos_path}"
    bundle, photos = bundle_path.read_text(encoding="utf-8"), photos_path.read_text(encoding="utf-8")
    hint = "Build WeatherFrog/Animals/scene.bundle.js again from web/js."
    assert "Lifelike" in bundle, f'scene.bundle.js does not have the style name "Lifelike". {hint}'
    for old in ("Nature film", 'name: "Real photos"'):
        assert old not in bundle, f"scene.bundle.js still has the old style name {old!r}. {hint}"
    assert "PHOTOS = " in bundle, f"scene.bundle.js has no PHOTOS list. {hint}"
    # Slice first: an earlier '"animals": [' in the bundle belongs to a landscape, not to PHOTOS.
    tail = bundle[bundle.index("PHOTOS = "):]
    web, app = _photo_lists(photos[photos.index("PHOTOS = "):], "web/js/data/photos.js"), _photo_lists(tail, "scene.bundle.js")
    for key in ("animals", "lands"):
        assert web[key], f'web/js/data/photos.js: the "{key}" list is empty'
        assert app[key] == web[key], (f'scene.bundle.js: PHOTOS "{key}" differs from web/js/data/photos.js '
                                      f"(only in the bundle: {sorted(set(app[key]) - set(web[key]))}; "
                                      f"only on the web: {sorted(set(web[key]) - set(app[key]))}). {hint}")


# Geography Animals (docs/geography-animals-spec.md 4): web/data/geo/... is copied to a flat name in WeatherFrog/Animals/.
# The first three always exist; each country file (countries/<iso2>.json -> geo-<iso2>.json, and its
# countries/<iso2>.advanced.json -> geo-<iso2>-advanced.json) is checked when either copy exists.
GEO_PAIRS = [("geo/world.json", "geo-world.json"), ("geo/world-shapes.json", "geo-world-shapes.json"),
             ("geo/country-template.json", "geo-country-template.json")]
GEO_OPTIONAL_PAIRS = [("geo/country-advanced-template.json", "geo-country-advanced-template.json")]


@test
def data_copies_geography_files_identical(browser=None, base=None):
    pairs, optional = list(GEO_PAIRS), list(GEO_OPTIONAL_PAIRS)
    countries = ROOT / "data" / "geo" / "countries"
    for p in sorted(countries.glob("*.json")) if countries.exists() else []:
        m = re.fullmatch(r"([a-z]{2})(\.advanced)?\.json", p.name)
        if m:
            optional.append((f"geo/countries/{p.name}", f"geo-{m.group(1)}{'-advanced' if m.group(2) else ''}.json"))
    for name in sorted(x.name for x in APP_DATA.glob("geo-*.json")):
        m = re.fullmatch(r"geo-([a-z]{2})(-advanced)?\.json", name)
        if m:
            optional.append((f"geo/countries/{m.group(1)}{'.advanced' if m.group(2) else ''}.json", name))
    problems = []
    for web_name, app_name in pairs + sorted(set(optional)):
        web, app = ROOT / "data" / web_name, APP_DATA / app_name
        if (web_name, app_name) not in pairs and not web.exists() and not app.exists():
            continue
        if not web.exists() or not app.exists():
            problems.append(f"{'web/data/' + web_name if not web.exists() else 'WeatherFrog/Animals/' + app_name} is missing "
                            f"(copy web/data/{web_name} to WeatherFrog/Animals/{app_name}).")
            continue
        a, b = web.read_bytes(), app.read_bytes()
        if a != b:
            at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
            problems.append(f"web/data/{web_name} and WeatherFrog/Animals/{app_name} differ (first difference at byte {at}; "
                            f"sizes {len(a)} and {len(b)}). Copy the web file over the app file.")
            continue
        try:
            json.loads(a.decode("utf-8"))
        except ValueError as e:
            problems.append(f"web/data/{web_name} is not valid JSON: {e}")
    assert not problems, "Geography Animals data copies:\n  " + "\n  ".join(problems)


if __name__ == "__main__":
    data_copies_animals_identical()
    data_copies_landscapes_identical()
    data_copies_bundle_matches_web_engine()
    data_copies_language_files_identical()
    data_copies_language_plus_files_identical()
    data_copies_language_level2_and_lists()
    data_copies_geography_files_identical()
    print("Both JSON copies are identical, and the app's scene bundle matches the web engine.")
