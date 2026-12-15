#!/usr/bin/env python3
"""Deep tests: turns the raw results into one plain-text report.

usage: summarize.py <out dir>
Reads <out>/results/result-*.json and import-steps.txt (import and cull parts), <out>/layout-*.log
(DEEPLAYOUT lines), <out>/lifecycle*.log (DEEPLIFE lines), <out>/unit-*.log (sanitizer and fuzz runs)
and tools/deep-tests/known-issues.txt. Writes <out>/report.txt and exits 1 when a check failed that
is not a known issue.
"""
import collections
import glob
import json
import os
import re
import sys

out = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
lines = []
unexpected = []


def say(text=""):
    lines.append(text)


known = []
with open(os.path.join(here, "known-issues.txt")) as handle:
    for raw in handle:
        raw = raw.strip()
        if raw and not raw.startswith("#") and "|" in raw:
            pattern, note = raw.split("|", 1)
            known.append((pattern.strip(), note.strip()))


def known_note(text):
    for pattern, note in known:
        if pattern.lower() in text.lower():
            return note
    return None


# ---------------------------------------------------------------- import and cull
steps_file = os.path.join(out, "import-steps.txt")
if os.path.exists(steps_file):
    say("== Import and cull, end to end (real ImporterModel/ImportEngine/PhotoKit in the simulator)")
    say("Steps (label | outcome | seconds):")
    with open(steps_file) as handle:
        for raw in handle:
            say("  " + raw.strip())
            label, status = raw.split("|")[:2]
            expected_kill = label.endswith("-kill")
            if status != "done" and not (expected_kill and (status.startswith("killed") or status.startswith("terminated"))):
                note = known_note("step " + label + " " + status)
                if note:
                    say("    KNOWN: " + note)
                else:
                    unexpected.append("import step %s: %s" % (label, status))
    say()
    for path in sorted(glob.glob(os.path.join(out, "results", "result-*.json"))):
        with open(path) as handle:
            result = json.load(handle)
        label = result.get("label", os.path.basename(path))
        say("-- %s" % label)
        if "error" in result:
            say("   ERROR: %s" % result["error"])
            unexpected.append("%s: %s" % (label, result["error"]))
        if label == "prepare":
            say("   Photos access %s, %s assets before; cards written in %.0f s" % (
                result.get("photosAccess"), result.get("baselineAssets"), result.get("generateSeconds", 0)))
            for name, card in sorted(result.get("cards", {}).items()):
                say("   card %-3s %4d units %4d files %8d bytes, videos %d, DNG decodes: %s" % (
                    name, card["units"], card["files"], card["bytes"], card["videos"], card["dngDecodes"]))
            for error in result.get("errors", []):
                say("   ERROR " + error)
                unexpected.append("prepare: " + error)
            continue
        for key in ("resumingAfter", "journalAtLaunch", "stagingAtLaunch", "continuedStagedAtLaunch"):
            if result.get(key) not in (None, "", 0, False):
                say("   %s: %s" % (key, result[key]))
        for phase in ("run", "resume"):
            run = result.get(phase)
            if not run:
                continue
            summary = run.get("summary", {})
            say("   %s: %s, %s, %.1f s; summary: %s" % (phase, run.get("path"), "started" if run.get("started") else "not started (%s)" % run.get("message", ""),
                                                      run.get("seconds", 0), summary.get("line", "-")))
            if summary.get("stopReason") or summary.get("stopCause"):
                say("     stop: reason %s, cause %s; %s" % (summary.get("stopReason"), summary.get("stopCause"), run.get("stopSentence", "")))
            if summary.get("timingLine"):
                say("     timing: %s" % summary["timingLine"])
            card_bytes = summary.get("cardBytes", 0)
            wall = summary.get("wallSeconds", 0)
            if summary.get("imported") and wall:
                say("     throughput: %.1f items/s, %.1f MB/s card read, %d Photos blocks in %.1f s, mode %s" % (
                    summary["imported"] / wall, (card_bytes / 1e6) / max(summary.get("cardSeconds", 0), 0.001),
                    summary.get("photosBlocks", 0), summary.get("photosSeconds", 0), summary.get("mode")))
            for failure in summary.get("failed", [])[:6]:
                say("     failed: " + failure)
            for skipped in summary.get("skippedForSpace", [])[:3]:
                say("     skipped for space: " + skipped)
            if run.get("pipelineNote"):
                say("     note: " + run["pipelineNote"])
        verify = result.get("verify")
        if verify:
            say("   Photos: %s/%s units found, %s duplicated, %s resource problems, %s not in album; ledger %s entries (%s repeated, %s dangling); staging %s; journal %s" % (
                verify.get("found"), verify.get("units"), verify.get("duplicateCount"), verify.get("resourceProblemCount"),
                verify.get("notInAlbumCount"), verify.get("ledgerEntries"), verify.get("ledgerRepeatedCount"), verify.get("ledgerDangling"),
                len(verify.get("stagingFiles", [])), verify.get("journal")))
            for fate in verify.get("problemFiles", []):
                say("     problem file " + fate)
        if "assetsAdded" in result:
            say("   assets added to Photos by this step: %s" % result["assetsAdded"])
        for check in result.get("checks", []):
            if check["ok"]:
                say("   ok    %s" % check["name"])
                continue
            note = known_note(label + ": " + check["name"]) or known_note(check["name"])
            if note:
                say("   KNOWN %s: %s [%s]" % (check["name"], check["detail"], note))
            else:
                say("   FAIL  %s: %s" % (check["name"], check["detail"]))
                unexpected.append("%s: %s: %s" % (label, check["name"], check["detail"]))
    say()

# ---------------------------------------------------------------- layout sweep
layout_files = sorted(glob.glob(os.path.join(out, "layout-*.log")))
if layout_files:
    say("== Layout and accessibility sweep")
    issues = []
    scenes = []
    viewers = []
    starts = []
    for path in layout_files:
        with open(path, errors="replace") as handle:
            for raw in handle:
                index = raw.find("DEEPLAYOUT|")
                if index < 0:
                    continue
                parts = raw[index:].rstrip("\n").split("|")
                kind = parts[1]
                if kind == "ISSUE" and len(parts) >= 7:
                    issues.append(parts[2:7])
                elif kind == "SCENE" and len(parts) >= 7:
                    scenes.append(parts[2:7])
                elif kind == "VIEWER":
                    viewers.append(parts[2:6])
                elif kind == "START":
                    starts.append(parts[2:5])
    # The same line can appear twice in xcodebuild's log.
    issues = [list(item) for item in dict.fromkeys(tuple(item) for item in issues)]
    scenes = [list(item) for item in dict.fromkeys(tuple(item) for item in scenes)]
    for start in starts:
        say("  %s (%s): %s" % (start[0], start[1], start[2]))
    devices = sorted(set(item[0] for item in scenes))
    say("  checked: %d scene launches on %d devices, %.0f s in all" % (len(scenes), len(devices), sum(float(item[3]) for item in scenes)))
    for device in devices:
        configs = sorted(set(item[1] for item in scenes if item[0] == device))
        say("    %s: %d launches, configs %s" % (device, len([s for s in scenes if s[0] == device]), " ".join(configs)))
    blocking_kinds = ("crash", "no-window", "no-content", "offscreen-x", "overlap", "viewer-small", "viewer-missing", "photo-not-loaded", "action-missing", "under-nav-bar", "under-tab-bar")
    say()
    say("  Issue counts by kind:")
    counts = collections.Counter(item[3] for item in issues)
    for kind, count in counts.most_common():
        say("    %-28s %d" % (kind, count))
    say()
    say("  Every distinct issue (scene | kind | detail) with where it happened:")
    grouped = collections.OrderedDict()
    for device, config, scene, kind, detail in issues:
        key = (scene, kind, re.sub(r"\d+,\d+ \d+x\d+", "", detail))
        grouped.setdefault(key, []).append("%s/%s" % (device.replace("iPhone ", "").replace("iPad ", "iPad "), config))
    for (scene, kind, detail), where in sorted(grouped.items(), key=lambda entry: (entry[0][1] not in blocking_kinds, entry[0][0], entry[0][1])):
        say("    %-22s | %-24s | %s" % (scene, kind, detail[:220]))
        say("        on %d: %s" % (len(where), ", ".join(where[:12]) + (" ..." if len(where) > 12 else "")))
        if kind in blocking_kinds:
            note = known_note("layout %s %s %s" % (scene, kind, detail))
            if note:
                say("        KNOWN: " + note)
            else:
                unexpected.append("layout %s %s on %s: %s" % (scene, kind, where[0], detail[:160]))
    if viewers:
        say()
        say("  Photo share of the screen height in review scenes:")
        for device, config, scene, share in viewers:
            say("    %-22s %-14s %-16s %s" % (device, config, scene, share))
    say()

# ---------------------------------------------------------------- lifecycle
life_files = sorted(glob.glob(os.path.join(out, "lifecycle*.log")))
if life_files:
    say("== Launch / background / rotate / text-size loop")
    for path in life_files:
        with open(path, errors="replace") as handle:
            for raw in handle:
                if re.search(r"Test [Cc]ase .*(LifecycleTests|CullSwipeUITests).*failed", raw) or ("error: -[" in raw and "UITests" in raw):
                    say("  FAIL " + raw.strip()[:300])
                    unexpected.append(raw.strip()[:300])
                for tag in ("DEEPLIFE|", "DEEPTEXT|", "DEEPSWIPE|"):
                    index = raw.find(tag)
                    if index >= 0:
                        text = raw[index:].strip()
                        say("  " + text)
                        if "|ISSUE|" in text and not known_note(text):
                            unexpected.append(text)
    say()

# ---------------------------------------------------------------- unit runs (sanitizers, fuzz)
unit_files = sorted(glob.glob(os.path.join(out, "unit-*.log")))
if unit_files:
    say("== Unit tests under sanitizers, fuzz tests")
    for path in unit_files:
        name = os.path.basename(path)[5:-4]
        with open(path, errors="replace") as handle:
            text = handle.read()
        executed = re.findall(r"Executed (\d+) tests?, with (\d+) failures? \((\d+) unexpected\)", text)
        verdict = "TEST SUCCEEDED" if "** TEST SUCCEEDED **" in text else ("TEST FAILED" if "** TEST FAILED **" in text else "no verdict")
        summary = executed[-1] if executed else ("?", "?", "?")
        say("  %s: %s; executed %s tests, %s failures (%s unexpected)" % (name, verdict, summary[0], summary[1], summary[2]))
        for fuzz in sorted(set(re.findall(r"DEEPFUZZ\|[^\n]*", text))):
            say("    " + fuzz)
        reports = re.findall(r"(WARNING: ThreadSanitizer: [^\n]*|ERROR: AddressSanitizer: [^\n]*|SUMMARY: [A-Za-z]+Sanitizer: [^\n]*)", text)
        for report in sorted(set(reports))[:20]:
            say("    " + report)
        for failure in sorted(set(re.findall(r"[^\n]*error: -\[[^\n]*", text)))[:20]:
            say("    " + failure.strip()[:300])
        if verdict != "TEST SUCCEEDED" or reports:
            note = known_note("unit " + name)
            if note:
                say("    KNOWN: " + note)
            else:
                unexpected.append("unit run %s: %s, %d sanitizer reports" % (name, verdict, len(set(reports))))
    say()

say("== Unexpected failures: %d" % len(unexpected))
for item in unexpected:
    say("  " + item)

with open(os.path.join(out, "report.txt"), "w") as handle:
    handle.write("\n".join(lines) + "\n")
print("\n".join(lines))
sys.exit(1 if unexpected else 0)
