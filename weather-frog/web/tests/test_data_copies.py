"""The iPhone app reads its own copies of the animal and landscape data (WeatherFrog/Animals/*.json).
They must stay byte-identical to the web copies in web/data, or the Learn more cards and the scene could disagree.
Registered with the harness like the other test files; it can also be run on its own:
    python3 tests/test_data_copies.py"""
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


if __name__ == "__main__":
    data_copies_animals_identical()
    data_copies_landscapes_identical()
    print("Both JSON copies are identical.")
