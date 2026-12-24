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
LANG_CODES = ["en", "es", "fr", "pt", "ru", "it", "he", "bzj"]  # in order of number of speakers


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
    """All eight languages and the index: every one is reported, not just the first that is missing or different."""
    problems = []
    for code in ["index"] + LANG_CODES:
        try:
            _check_lang_identical(code)
        except AssertionError as e:
            problems.append(str(e))
    listed = json.loads((ROOT / "data" / "lang" / "index.json").read_text(encoding="utf-8"))["languages"] if (ROOT / "data" / "lang" / "index.json").exists() else None
    if listed is not None and listed != LANG_CODES:
        problems.append(f"web/data/lang/index.json lists {listed}, expected {LANG_CODES}")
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


if __name__ == "__main__":
    data_copies_animals_identical()
    data_copies_landscapes_identical()
    data_copies_bundle_matches_web_engine()
    data_copies_language_files_identical()
    data_copies_language_plus_files_identical()
    print("Both JSON copies are identical, and the app's scene bundle matches the web engine.")
