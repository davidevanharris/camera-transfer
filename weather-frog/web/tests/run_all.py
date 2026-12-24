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
import test_models3d  # noqa: F401  (3D animal models: files, poses, and the flat puppet where WebGL is missing)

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
