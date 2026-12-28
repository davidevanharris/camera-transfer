"""Runs every Weather Frog web test against a local server, with the weather APIs answered from fixtures.
Usage: python3 tests/run_all.py [name-filter ...] [--note "what changed"]
Each full run (no filter) is a "web build" and is appended to reports/web-builds.md when that folder exists
(set WF_BUILD_LOG to choose another file)."""
import os, sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
from playwright.sync_api import sync_playwright
import harness
import test_app  # noqa: F401  (registers the tests)
import test_batch2  # noqa: F401  (batch 2 features)
import test_motion  # noqa: F401  (animal movement)
import test_batch3  # noqa: F401  (radar layers, species screens, kid-friendly words)
import test_batch4  # noqa: F401  (landscapes, who appears, behaviour loop, hidden spots, grown-up gate)
import test_data_copies  # noqa: F401  (the app and web copies of the animal data agree)
import test_idea_animal_home_weather  # noqa: F401  (weather near the animals' home right now: one line under "Meet today's animals")
import test_idea_doing_captions  # noqa: F401  ("What is it doing?" captions: a line on the name tag when an animal eats, naps or does its special move)
import test_idea_follow_my_finger  # noqa: F401  (follow my finger: a sideways drag makes the animals parade after it)
import test_idea_four_spot_celebration  # noqa: F401  (four-spot celebration: the fourth secret spot found makes a party)
import test_idea_puddles_snow_caps  # noqa: F401  (puddles and snow caps: rain puddles that splash, snow caps on resting heads)
import test_models3d  # noqa: F401  (3D animal models: files, poses, and the flat puppet where WebGL is missing)
import test_language  # noqa: F401  (Language Animals: the seven language files and the screen)
import test_langpics  # noqa: F401  (Language Animals pictures drawn in code: the same table in both apps, a picture for every word, no text)
import test_idea_thunder_flinch  # noqa: F401  (thunder flinch: a storm's soft brightening makes the animals duck, then peek)
import test_idea_copycat_wave  # noqa: F401  (copycat wave: a tapped animal's friends jump after it)
import test_idea_slide_through_day  # noqa: F401  (slide through the day: a sun on an arc shows each hour of today, then drifts back to now)
import test_idea_fetch_the_hat  # noqa: F401  (fetch the hat: a knocked-off hat waits on the ground and the animal puts it back on)
import test_idea_day_length  # noqa: F401  (day length and seasons card; a new forecast by itself when the internet comes back)
import test_idea_today_vs_usual  # noqa: F401  (today versus the usual: today's high beside the 10-year average for this week, hidden on any failure)
import test_idea_why_explainers  # noqa: F401  ("Why?" explainers: a button beside the verdict gives a short answer from today's numbers)
import test_idea_hide_and_seek  # noqa: F401  (hide and seek: after all four spots are found, the animals hide at a spot until it is tapped)
import test_idea_animal_album  # noqa: F401  (animal album: met animals and grey shapes, and a secret spot map kept across days)
import test_idea_wind_you_can_see  # noqa: F401  (wind you can see: the Wind tile says what to look for and which way it blows; CAMS credit)
import test_idea_pretend_weather  # noqa: F401  (pretend weather: picture buttons change the scene, never the forecast numbers)
import test_idea_read_it_to_me  # noqa: F401  (read it to me: a speaker button reads the forecast sentence, and an animal's name and home sentence)
import test_idea_look_outside_diary  # noqa: F401  (Look Outside diary: five picture buttons, a 7-day strip beside the forecast, cleared in Settings)
import test_idea_movement_three_choices  # noqa: F401  (movement: three choices: Still, Gentle or Lively in place of the speed slider and the switch)
import test_language_honesty  # noqa: F401  (Language Animals said honestly: "not yet checked by speakers" line, dotted mark on unsure Kriol words)
import test_privacy  # noqa: F401  (privacy proof: Language Animals asks only for the app's own files and writes no cookie; "Privacy and your child" page)
import test_speak  # noqa: F401  (Language Animals speaking practice: beats from spelling, the rhythm check, microphone off by default, nothing leaves the device)
import test_idea_tap_a_word_glossary  # noqa: F401  (tap-a-word glossary: dotted weather words open a two-sentence meaning with today's number)
import test_voice  # noqa: F401  (animal voices: a tapped animal calls and its mouth follows the sound; one call at a time; credits; the sound files)
import test_animation_quality  # noqa: F401  (animation quality: no broken frames when a flying animal is settled; landings give and spring back)
import test_security_policy  # noqa: F401  (the page's Content-Security-Policy is present and blocks nothing the app uses)

# Language Animals "plus": every tests/test_langplus_*.py is picked up by itself (one file per game). A file that
# cannot be imported becomes one failing test with the reason, so the other tests still run.
import importlib
for _path in sorted(Path(__file__).parent.glob("test_langplus_*.py")):
    try:
        importlib.import_module(_path.stem)
    except Exception as _e:  # noqa
        def _broken(browser=None, base=None, _name=_path.name, _why=f"{type(_e).__name__}: {_e}"):
            raise AssertionError(f"{_name} could not be imported: {_why}")
        _broken.__name__ = f"{_path.stem}_imports"
        harness.TESTS.append(_broken)

# Geography Animals: every tests/test_geo_*.py, picked up the same way (docs/geography-animals-spec.md 5.3).
for _path in sorted(Path(__file__).parent.glob("test_geo_*.py")):
    try:
        importlib.import_module(_path.stem)
    except Exception as _e:  # noqa
        def _broken(browser=None, base=None, _name=_path.name, _why=f"{type(_e).__name__}: {_e}"):
            raise AssertionError(f"{_name} could not be imported: {_why}")
        _broken.__name__ = f"{_path.stem}_imports"
        harness.TESTS.append(_broken)

args = sys.argv[1:]
note = ""
if "--note" in args:
    i = args.index("--note"); note = args[i + 1]; del args[i:i + 2]
srv, base = harness.start_server()
with sync_playwright() as pw:
    browser = pw.chromium.launch()
    t0 = time.time()
    results = harness.run(browser, base, only=args or None)
    browser.close()
srv.shutdown()
passed = sum(r[1] == "pass" for r in results); failed = [r for r in results if r[1] == "FAIL"]; skipped = sum(r[1] == "skip" for r in results)
print(f"\n{passed} passed, {len(failed)} failed, {skipped} skipped in {time.time() - t0:.0f}s")
for name, _, msg, _ in failed:
    print(f"\n--- {name}\n{msg}")
log = Path(os.environ.get("WF_BUILD_LOG", str(harness.ROOT.parent / "reports" / "web-builds.md")))
if not args and log.parent.exists():
    new = not log.exists()
    n = 1 + sum(1 for line in log.read_text().splitlines() if line.startswith("| ") and line[2:3].isdigit()) if not new else 1
    with log.open("a") as f:
        if new:
            f.write("# Weather Frog web builds\n\nEach row is one full run of `python3 tests/run_all.py` (fixtures only; the sandbox cannot reach the weather APIs).\n\n| Build | When (UTC) | What changed | Passed | Failed | Skipped |\n|---|---|---|---|---|---|\n")
        f.write(f"| {n} | {time.strftime('%Y-%m-%d %H:%M', time.gmtime())} | {note or '-'} | {passed} | {len(failed)}{' (' + ', '.join(r[0] for r in failed) + ')' if failed else ''} | {skipped} |\n")
sys.exit(1 if failed else 0)
