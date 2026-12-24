#!/usr/bin/env python3
"""Makes one review sheet per language for volunteer native speakers.

Reads every web/data/lang/<code>.json and, where it exists, web/data/lang/<code>.plus.json, and writes
docs/language-review/<code>.csv (UTF-8 with a byte-order mark, so spreadsheet programs open it correctly)
plus docs/language-review/README.md, which tells a reviewer what to check and how to send corrections back.

Python 3 standard library only. Nothing is fetched and no language file is changed.
    python3 web/tools/make_review_sheets.py
"""
import csv
import json
import re
import sys
from pathlib import Path

WEB = Path(__file__).resolve().parent.parent
LANG = WEB / "data" / "lang"
OUT = WEB.parent / "docs" / "language-review"

COLUMNS = ["section", "id", "English", "text in the language", "romanised", "sound guide", "marked unsure",
           "reviewer says OK", "reviewer's correction", "reviewer's note"]
# The order a reviewer meets the sections in. Sections that are not listed here follow, in the file's own order.
SECTION_ORDER = ["language", "animals", "groups", "words", "moods", "phrases"]
CODE = re.compile(r"^[a-z]{2,3}$")


def _text(v):
    return v if isinstance(v, str) else ""


def _row(section, ident, item, suffix=""):
    """One sheet row from one entry. `suffix` is "f" for the feminine forms some Hebrew words carry (tf, trf, sayf)."""
    sure = item.get("sure")
    return {
        "section": section,
        "id": ident + (" (feminine form)" if suffix else ""),
        "English": _text(item.get("en")),
        "text in the language": _text(item.get("t" + suffix)),
        "romanised": _text(item.get("tr" + suffix)),
        "sound guide": _text(item.get("say" + suffix)),
        "marked unsure": "yes" if sure is False else "",
        "reviewer says OK": "", "reviewer's correction": "", "reviewer's note": "",
    }


def _walk(section, path, node, rows):
    """Collects every entry that has words in the language: any object with a "t" string, however deeply it sits."""
    if isinstance(node, dict):
        if isinstance(node.get("t"), str):
            ident = "/".join(path) if path else _text(node.get("id"))
            rows.append(_row(section, ident, node))
            if isinstance(node.get("tf"), str):
                rows.append(_row(section, ident, node, "f"))
        for key, value in node.items():
            if isinstance(value, (dict, list)):
                _walk(section, path + [key], value, rows)
    elif isinstance(node, list):
        for i, value in enumerate(node):
            name = value.get("id") if isinstance(value, dict) and isinstance(value.get("id"), str) else str(i + 1)
            _walk(section, path + [name], value, rows)


def rows_for(doc, plus=False):
    rows = []
    keys = [k for k in SECTION_ORDER if k in doc] + [k for k in doc if k not in SECTION_ORDER]
    for key in keys:
        value = doc[key]
        if key == "language" and isinstance(value, dict):
            # The language's own name for itself is worth a look too.
            if isinstance(value.get("own"), str):
                rows.append(_row("language", "own name", {"en": _text(value.get("en")), "t": value["own"]}))
            continue
        if isinstance(value, (dict, list)):
            _walk(("plus: " if plus else "") + key, [], value, rows)
    return [r for r in rows if r["text in the language"] or r["English"]]


def write_sheet(code, rows, unsure_first):
    if unsure_first:
        rows = [r for r in rows if r["marked unsure"]] + [r for r in rows if not r["marked unsure"]]
    path = OUT / f"{code}.csv"
    with open(path, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=COLUMNS, quoting=csv.QUOTE_ALL, lineterminator="\r\n")
        w.writeheader()
        w.writerows(rows)
    return path


def readme(made):
    lines = [
        "# Language Animals: review sheets for speakers",
        "",
        "Thank you for helping. This folder holds one sheet per language. Each sheet lists every word and sentence a child",
        "can meet in that language, so that someone who speaks it can check it.",
        "",
        "## What the app is",
        "",
        "Weather Frog is a weather app for young children. A few small animals (frogs, sloths, koalas, pandas, bats, snakes",
        "and birds) act out today's weather. One part of it, Language Animals, uses the same animals to teach first words in",
        "another language: the weather, clothes, colours, numbers, parts of the body, things in nature, simple actions and",
        "greetings. A child sees a picture, the word, and a short sentence such as \"The golden frog is wearing a scarf.\"",
        "The child is about 3 to 8 years old and may not read yet, so a grown-up often reads the words aloud.",
        "",
        "## What to check",
        "",
        "For each row, please ask yourself:",
        "",
        "1. **Is it natural for a child?** Would a parent or a teacher of small children say it this way? If there is a",
        "   simpler or warmer everyday word, please give it.",
        "2. **Is the grammar right?** Look at gender, articles, plurals, verb forms and word order. Some rows are sentence",
        "   patterns with markers such as `{animal}`, `{clothes}`, `{action}` or `{word}`; the app puts a word from the",
        "   sheet in that place. Please check that the sentence still reads correctly whichever animal or word goes in,",
        "   and tell us if it does not (for example, if the verb must change for a feminine animal).",
        "3. **Are the animal names right?** Many of these animals are rare and have no everyday name, so some names are",
        "   plain descriptions (\"the golden frog from Panama\"). Please say if a real name exists, or if the description",
        "   sounds odd.",
        "4. **Is the sound guide right?** The \"sound guide\" column is for an English-speaking grown-up who has never heard",
        "   the language. Capital letters mark the strong syllable. Please say if it would lead someone to say the word",
        "   wrongly. For Russian and Hebrew, please also check the \"romanised\" column.",
        "",
        "Please do not change the \"section\", \"id\" or \"English\" columns. They tell us which line you mean.",
        "",
        "## How to fill in the sheet",
        "",
        "Open the sheet for your language in any spreadsheet program (the file is plain CSV in UTF-8). For each row:",
        "",
        "- If the line is fine, write `OK` in **reviewer says OK**.",
        "- If it is not, write the words as they should be in **reviewer's correction**. If the sound guide or the",
        "  romanised spelling is the part that is wrong, say so in the note.",
        "- Use **reviewer's note** for anything else: why, a choice between two words, a regional difference, or a doubt.",
        "",
        "You do not have to finish the whole sheet. A sheet with only some rows filled in is still a real help.",
        "",
        "## How to send it back",
        "",
        "Save the sheet under the same name, keeping it as CSV in UTF-8, and give the filled-in file back to the person",
        "who sent it to you. Nothing else is needed: the three reviewer columns are what we read. If you would like to",
        "be thanked by name in the app's credits, say so, and say how you would like your name written.",
        "",
        "Until a language has been read by a speaker, the app tells families so on the Language Animals screen:",
        "\"These words have not yet been checked by speakers of (the language). Tell a grown-up if something looks wrong.\"",
        "",
        "## The sheets",
        "",
        "| Sheet | Language | Rows | Marked unsure | Checked by a speaker yet? |",
        "|---|---|---|---|---|",
    ]
    for m in made:
        lines.append(f"| `{m['code']}.csv` | {m['name']} | {m['rows']} | {m['unsure']} | {'yes' if m['reviewed'] else 'no'} |")
    lines += [
        "",
        "Rows from a language's extra file (praise, short instructions, rhymes and the like) have a section name that",
        "starts with \"plus:\".",
        "",
    ]
    if any(m["code"] == "bzj" for m in made):
        lines += [
            "## A note on Belize Kriol",
            "",
            "The Kriol in `bzj.csv` was assembled from two books: the *Kriol-Inglish Dikshineri* (the Belize Kriol Project's",
            "dictionary) and the Kriol New Testament, *Di Nyoo Testiment eena Bileez Kriol*. It has **not yet been read by a",
            "Kriol speaker**. Spelling follows the system used in those two books.",
            "",
            "Rows with \"yes\" in **marked unsure** are words or sentences that could not be found in either book and were",
            "put together from parts that could. They are the ones most likely to be wrong, so they come first in the",
            "sheet. If you have little time, please start there. Most of the animals have no traditional Kriol name, so their",
            "names are descriptions built on a Kriol word where one exists; names with no Kriol form were left in English.",
            "In the app, these unsure lines carry a small dotted mark that reads \"still being checked\".",
            "",
        ]
    lines += [
        "## For whoever maintains the app",
        "",
        "The sheets are made from the app's language files by `web/tools/make_review_sheets.py`. Run it again after the",
        "words change. When a speaker has read a language and the corrections are in, set `\"reviewed\": true` at the top",
        "of that language's file (both copies) and the notice in the app goes away.",
        "",
    ]
    return "\n".join(lines)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    made = []
    for path in sorted(LANG.glob("*.json")):
        code = path.stem
        if not CODE.match(code):
            continue  # index.json, plus-template.json and <code>.plus.json are not language files
        try:
            doc = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as e:
            print(f"skipped {path.name}: {e}", file=sys.stderr)
            continue
        if not isinstance(doc, dict) or not isinstance(doc.get("language"), dict):
            continue
        rows = rows_for(doc)
        plus_path = LANG / f"{code}.plus.json"
        if plus_path.exists():
            try:
                plus = json.loads(plus_path.read_text(encoding="utf-8"))
                if isinstance(plus, dict):
                    rows += rows_for(plus, plus=True)
            except (OSError, ValueError) as e:
                print(f"skipped {plus_path.name}: {e}", file=sys.stderr)
        out = write_sheet(code, rows, unsure_first=(code == "bzj"))
        made.append({"code": code, "name": _text(doc["language"].get("en")) or code, "rows": len(rows),
                     "unsure": sum(1 for r in rows if r["marked unsure"]), "reviewed": doc.get("reviewed") is True})
        print(f"{out.relative_to(WEB.parent)}: {len(rows)} rows")
    (OUT / "README.md").write_text(readme(made), encoding="utf-8")
    print(f"{(OUT / 'README.md').relative_to(WEB.parent)}")


if __name__ == "__main__":
    main()
