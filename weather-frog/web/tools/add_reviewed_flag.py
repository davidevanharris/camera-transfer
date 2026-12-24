#!/usr/bin/env python3
"""Adds  "reviewed": false  to every language file that does not say yet whether a speaker has read it.

A language file (web/data/lang/<code>.json and its copy WeatherFrog/Animals/lang-<code>.json) may carry a top-level
"reviewed": true or false; absent means false. This script writes the false in, as one new line straight after the
"version" line, and touches nothing else: no re-serialising, so formatting, key order and every non-ASCII character
stay exactly as they were. Files that already have the key are left alone, so it is safe to run again.
Set it to true by hand, in both copies, once a speaker has read the language (see docs/language-review/README.md).
    python3 web/tools/add_reviewed_flag.py
"""
import json
import re
import sys
from pathlib import Path

WEB = Path(__file__).resolve().parent.parent
LANG = WEB / "data" / "lang"
APP = WEB.parent / "WeatherFrog" / "Animals"
VERSION_LINE = re.compile(rb'^([ \t]*)"version"[ \t]*:[ \t]*[0-9]+[ \t]*,[ \t]*(\r?\n)', re.M)


def add_flag(path):
    """Returns "added", "already there" or a reason it could not be done. Reads and writes in one quick step."""
    raw = path.read_bytes()
    try:
        doc = json.loads(raw.decode("utf-8"))
    except ValueError as e:
        return f"not valid JSON ({e})"
    if not isinstance(doc, dict) or not isinstance(doc.get("language"), dict):
        return "not a language file"
    if "reviewed" in doc:
        return "already there"
    m = VERSION_LINE.search(raw)
    if not m:
        return "no top-level \"version\" line to put it after"
    new = raw[:m.end()] + m.group(1) + b'"reviewed": false,' + m.group(2) + raw[m.end():]
    after = json.loads(new.decode("utf-8"))
    if after.get("reviewed") is not False or {k: v for k, v in after.items() if k != "reviewed"} != doc:
        return "the edit would have changed something else; left alone"
    if path.read_bytes() != raw:
        return "the file changed while it was being read; run again"
    path.write_bytes(new)
    return "added"


def main():
    bad = 0
    for web in sorted(LANG.glob("*.json")):
        code = web.stem
        if not re.match(r"^[a-z]{2,3}$", code):
            continue
        app = APP / f"lang-{code}.json"
        for p in (web, app):
            if not p.exists():
                print(f"{p.relative_to(WEB.parent)}: missing"); bad += 1
                continue
            print(f"{p.relative_to(WEB.parent)}: {add_flag(p)}")
        if app.exists() and web.read_bytes() != app.read_bytes():
            print(f"  the two copies of {code} differ (someone else may be editing them); run again in a moment"); bad += 1
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
