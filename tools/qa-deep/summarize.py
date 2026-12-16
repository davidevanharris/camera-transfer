#!/usr/bin/env python3
"""Summary of a qa-deep.yml run: reads the downloaded artifacts folder and prints Markdown.

Sanitizer reports (attributed to the test that was running), flaky and order-dependent tests across
the three random-order runs, warnings by kind, the QA|/QAUI|/QASCENE| lines of the simulator tests,
the kill-and-relaunch checks and the scale numbers. Synthetic data only; no paths outside the repo.
"""
import collections
import glob
import json
import os
import re
import sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else "artifacts"
START = re.compile(r"Test Case '-\[(\S+) (\S+)\]' started")
RESULT = re.compile(r"Test Case '-\[(\S+) (\S+)\]' (passed|failed|skipped) \(([\d.]+) seconds\)")
FAILLINE = re.compile(r"^(\S+?):(\d+): error: -\[(\S+) (\S+)\] : (.*)$")
RESTART = re.compile(r"Restarting after unexpected exit, crash, or test timeout in (\S+?)\.(\S+?)\(\)")
UBSAN = re.compile(r"(\S+?):(\d+):(\d+): runtime error: (.*)")


def files(pattern):
    return sorted(glob.glob(os.path.join(ROOT, "**", pattern), recursive=True))


def read(path):
    try:
        with open(path, errors="replace") as handle:
            return handle.read()
    except OSError:
        return ""


def short(path):
    return re.sub(r"^.*/(CameraTransfer[^/]*/)", r"\1", path)


def test_outcomes(text):
    outcomes = {}
    for match in RESULT.finditer(text):
        outcomes[f"{match.group(1)}.{match.group(2)}"] = match.group(3)
    for match in RESTART.finditer(text):
        outcomes.setdefault(f"{match.group(1)}.{match.group(2)}", "crashed/timeout")
    return outcomes


def failures(text):
    found = collections.OrderedDict()
    for line in text.splitlines():
        match = FAILLINE.match(line.strip())
        if match:
            key = f"{match.group(3)}.{match.group(4)}"
            found.setdefault(key, []).append(f"{short(match.group(1))}:{match.group(2)}: {match.group(5)[:300]}")
    return found


def sanitizer_reports(text):
    """[(tool, kind, summary, test)] from TSan/ASan/UBSan output, de-duplicated by summary."""
    reports = collections.OrderedDict()
    current = "?"
    lines = text.splitlines()
    for index, line in enumerate(lines):
        started = START.search(line)
        if started:
            current = f"{started.group(1)}.{started.group(2)}"
        if "SUMMARY: ThreadSanitizer:" in line or "SUMMARY: AddressSanitizer:" in line or "SUMMARY: UndefinedBehaviorSanitizer:" in line:
            summary = line.split("SUMMARY:", 1)[1].strip()
            tool = summary.split(":", 1)[0]
            key = re.sub(r"0x[0-9a-f]+", "0x", summary)
            frames = []
            for back in range(index - 1, max(0, index - 80), -1):
                if "WARNING: ThreadSanitizer" in lines[back] or "ERROR: AddressSanitizer" in lines[back]:
                    break
                if "CameraTransfer" in lines[back] and re.search(r"#\d+ ", lines[back]):
                    frames.append(re.sub(r"^.*#\d+ 0x[0-9a-f]+ in ", "", lines[back].strip())[:160])
            entry = reports.setdefault(key, {"tool": tool, "summary": summary[:300], "tests": [], "frames": list(reversed(frames))[-4:]})
            if current not in entry["tests"]:
                entry["tests"].append(current)
        ub = UBSAN.search(line)
        if ub and "SUMMARY" not in line:
            key = f"UBSan {short(ub.group(1))}:{ub.group(2)} {ub.group(4)}"
            entry = reports.setdefault(key, {"tool": "UndefinedBehaviorSanitizer", "summary": key[:300], "tests": [], "frames": []})
            if current not in entry["tests"]:
                entry["tests"].append(current)
    return reports


def executed(text):
    lines = re.findall(r"Executed (\d+) tests?, with (\d+) failures? \((\d+) unexpected\) in ([\d.]+)", text)
    return lines[-1] if lines else None


out = []
p = out.append
p("# QA deep tests: summary\n")

dropped = "".join(read(path) for path in files("dropped.txt"))
if dropped.strip():
    p("## Build: QA files taken out or fallback used\n")
    p("```\n" + dropped.strip()[:6000] + "\n```\n")

# Sanitizers
for name, pattern in [("Thread Sanitizer", "unit-tsan.log"), ("Address + Undefined Behavior Sanitizers", "unit-asan.log")]:
    for path in files(pattern):
        text = read(path)
        p(f"## {name}\n")
        ran = executed(text)
        if ran:
            p(f"Executed {ran[0]} tests, {ran[1]} failures ({ran[2]} unexpected), {float(ran[3]):.0f} s.\n")
        reports = sanitizer_reports(text)
        p(f"Distinct reports: {len(reports)}\n")
        for entry in reports.values():
            p(f"- **{entry['tool']}**: {entry['summary']}  \n  tests: {', '.join(entry['tests'][:6])}" +
              (f"  \n  app frames: {' <- '.join(entry['frames'])}" if entry["frames"] else ""))
        bad = {k: v for k, v in test_outcomes(text).items() if v not in ("passed", "skipped")}
        if bad:
            p("\nTests not passing under the sanitizer:")
            for test, outcome in sorted(bad.items()):
                p(f"- {test}: {outcome}")
        fails = failures(text)
        for test, lines in list(fails.items())[:40]:
            p(f"  - {test}: {lines[0]}")
        p("")

# Random-order repeats
runs = files("unit-repeat-*.log")
if runs:
    p("## Unit suite, three runs in random order\n")
    per_test = collections.defaultdict(list)
    for path in runs:
        text = read(path)
        ran = executed(text)
        p(f"- {os.path.basename(path)}: " + (f"{ran[0]} tests, {ran[1]} failures, {float(ran[3]):.0f} s" if ran else "no summary (crash or timeout)"))
        for test, outcome in test_outcomes(text).items():
            per_test[test].append(outcome)
    flaky = {t: o for t, o in per_test.items() if "passed" in o and any(x != "passed" and x != "skipped" for x in o)}
    always = {t: o for t, o in per_test.items() if o and all(x not in ("passed", "skipped") for x in o)}
    p(f"\nFlaky (passed in some runs, failed in others): {len(flaky)}")
    for test, outcomes in sorted(flaky.items()):
        p(f"- {test}: {outcomes}")
    p(f"\nFailing in every run: {len(always)}")
    for test, outcomes in sorted(always.items()):
        p(f"- {test}: {outcomes}")
    for path in runs:
        for test, lines in failures(read(path)).items():
            p(f"  - {os.path.basename(path)} {test}: {lines[0]}")
    p("")

# Static
def warnings(text):
    seen = set()
    result = []
    for line in text.splitlines():
        match = re.search(r"^(/\S+?):(\d+):(\d+): warning: (.*)$", line.strip())
        if not match:
            continue
        key = (short(match.group(1)), match.group(2), match.group(4))
        if key in seen:
            continue
        seen.add(key)
        result.append(key)
    return result


def kind(message):
    message = re.sub(r"'[^']*'", "'X'", message)
    message = re.sub(r"\"[^\"]*\"", "\"X\"", message)
    message = re.sub(r"\b\d+\b", "N", message)
    return message[:140]


static_logs = {os.path.basename(path): read(path) for path in files("static-*.log")}
if static_logs:
    p("## Static analysis and warnings\n")
    analyze = static_logs.get("static-analyze.log", "")
    normal = warnings(static_logs.get("static-warnings.log", ""))
    strict = warnings(static_logs.get("static-strict.log", ""))
    analyzer = warnings(analyze)
    p(f"- xcodebuild analyze: {len(analyzer)} distinct warnings" + (" (" + ("ANALYZE SUCCEEDED" if "ANALYZE SUCCEEDED" in analyze else "no ANALYZE SUCCEEDED line") + ")"))
    p(f"- normal build: {len(normal)} distinct warnings")
    normal_keys = set(normal)
    extra = [w for w in strict if w not in normal_keys]
    p(f"- with SWIFT_STRICT_CONCURRENCY=complete: {len(strict)} distinct warnings, {len(extra)} more than the normal build\n")
    for title, items in [("Normal build, warnings by kind", normal), ("Strict concurrency only, by kind", extra), ("Analyzer", analyzer)]:
        counts = collections.Counter(kind(w[2]) for w in items)
        if counts:
            p(f"**{title}** (top 25):\n")
            for message, count in counts.most_common(25):
                p(f"- {count} x {message}")
            p("")
    hints = [w for w in normal if re.search(r"never (used|mutated|read)|will never be executed|unused|unreachable", w[2])]
    p(f"Unused/unreachable hints in the normal build: {len(hints)}")
    for w in hints[:30]:
        p(f"- {w[0]}:{w[1]}: {w[2][:160]}")
    p("")

# UI smoke
ui_text = "".join(read(path) for path in files("ui-smoke.log"))
if ui_text:
    p("## Launch and navigation smoke\n")
    for match in re.finditer(r"measured \[Duration \(AppLaunch\), s\] average: ([\d.]+)", ui_text):
        p(f"- cold launch (XCTApplicationLaunchMetric) average: {match.group(1)} s")
    ui_lines = sorted(set(re.findall(r"(QAUI\|[^\n]*)", ui_text)))
    problems = [l for l in ui_lines if re.search(r"\|(crashed|hang|CRASH|problem|state\d)|crashed-on-rotation|no alert|without the expected", l)]
    p(f"- QAUI lines: {len(ui_lines)}; problems: {len(problems)}")
    for line in problems[:60]:
        p(f"  - {line}")
    for line in ui_lines:
        if "coldLaunch" in line or "lastLook" in line or "sheetsOpened" in line or "|tabs|" in line:
            p(f"  - {line}")
    for test, outcome in sorted(test_outcomes(ui_text).items()):
        p(f"- {test}: {outcome}")
    for test, lines in failures(ui_text).items():
        p(f"  - {test}: {lines[0]}")
    p("")
scenes = "".join(read(path) for path in files("scenes.txt"))
if scenes:
    table = collections.defaultdict(dict)
    for line in scenes.splitlines():
        parts = line.split("|")
        if len(parts) >= 6:
            values = dict(part.split("=", 1) for part in parts[3:] if "=" in part)
            table[parts[2]][parts[1]] = values
    p("### Peak memory per scene (resident MB, 10 s with a memory warning at 4 s)\n")
    p("| scene | iPhone MB | iPad MB | alive | launch s |")
    p("|---|---|---|---|---|")
    for scene, devices in table.items():
        phone, pad = devices.get("iPhone", {}), devices.get("iPad", {})
        alive = "/".join(d.get("alive", "-") for d in (phone, pad))
        p(f"| {scene} | {phone.get('peakMB', '-')} | {pad.get('peakMB', '-')} | {alive} | {phone.get('launchSeconds', '-')}/{pad.get('launchSeconds', '-')} |")
    p("")


# Cull memory by phase (QAMemoryProbe): min / median / max over the runs of each scene
mem_text = "".join(read(path) for path in files("cullmem.txt"))
if mem_text:
    rows = collections.defaultdict(lambda: collections.defaultdict(list))
    for line in mem_text.splitlines():
        m = re.match(r"QAMEMRUN\|(\w+)\|\d+\|QAMEM\|([^|]+)\|(.*)", line)
        if not m:
            continue
        for part in m.group(3).split("|"):
            if "=" in part:
                key, value = part.split("=", 1)
                try:
                    rows[(m.group(2), m.group(1))][key].append(float(value))
                except ValueError:
                    pass
    p("## Cull memory by phase (phys_footprint MB; min/median/max of the runs)\n")
    p("| scene | device | launch | analysis max | settled max | overall | analysis s |")
    p("|---|---|---|---|---|---|---|")
    def mmm(values):
        if not values:
            return "-"
        values = sorted(values)
        return "%d/%d/%d" % (values[0], values[len(values) // 2], values[-1])
    for (scene, device), data in sorted(rows.items()):
        p("| %s | %s | %s | %s | %s | %s | %s |" % (scene, device, mmm(data["launch"]), mmm(data["analysisMax"]), mmm(data["settledMax"]),
                                                    mmm(data["overall"]), mmm(data["analysisSeconds"])))
    p("")

# E2E
e2e = "".join(read(path) for path in files("e2e-unit.log"))
if e2e:
    p("## Photos library, video, interruption, scale, migration, fuzz (simulator)\n")
    ran = executed(e2e)
    if ran:
        p(f"Executed {ran[0]} tests, {ran[1]} failures ({ran[2]} unexpected), {float(ran[3]):.0f} s.\n")
    for line in re.findall(r"(QA\|[^\n]*)", e2e):
        p(f"- {line}")
    p("")
    for test, outcome in sorted(test_outcomes(e2e).items()):
        if outcome != "passed":
            p(f"- {test}: {outcome}")
    for test, lines in failures(e2e).items():
        for line in lines[:4]:
            p(f"  - {test}: {line}")
    expected = sorted(set(re.findall(r"(?:expected failure|Expected failure)[^\n]{0,300}", e2e)))
    if expected:
        p("\nExpected failures (known findings kept in the suite):")
        for line in expected[:20]:
            p(f"- {line}")
    deepfuzz = re.findall(r"(DEEPFUZZ\|[^\n]*)", e2e)
    if deepfuzz:
        p("\nDeepFuzzTests:")
        for line in deepfuzz:
            p(f"- {line}")
    p("")

steps = "".join(read(path) for path in files("interrupt-steps.txt"))
if steps:
    p("## Kill and relaunch matrix, 3,000-pair import\n")
    p("```\n" + steps.strip() + "\n```\n")
for path in files("result-qa-*.json"):
    try:
        data = json.loads(read(path))
    except ValueError:
        continue
    label = data.get("label", os.path.basename(path))
    checks = data.get("checks", [])
    bad = [c for c in checks if not c.get("ok")]
    p(f"- {label}: {len(checks) - len(bad)}/{len(checks)} checks ok" + ("" if not data.get("error") else f"; error {data.get('error')}"))
    for check in bad:
        p(f"  - FAILED {check.get('name')}: {check.get('detail')}")
    keep = {k: v for k, v in data.items() if k not in ("checks", "label") and not isinstance(v, (dict, list))}
    if keep:
        p(f"  - {json.dumps(keep, sort_keys=True)[:600]}")
    if label == "qa-S3K":
        p(f"  - run: {json.dumps(data.get('run', data.get('summary', '')), sort_keys=True)[:800]}")

crashes = "".join(read(path) for path in files("crashes-*.txt"))
if crashes.strip():
    p("\n## App crash reports\n")
    p("```\n" + crashes.strip()[:5000] + "\n```")

print("\n".join(out))
