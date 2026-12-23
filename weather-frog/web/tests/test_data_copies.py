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
    print("Both JSON copies are identical, and the app's scene bundle matches the web engine.")
