#!/usr/bin/env python3
"""Apply the reviewed corrections in web/data/lang/fixes/<code>.json to the Language Animals content.

Each fix is {section, id, field, from, to}. The entry is found by section and id in web/data/lang/<code>.json
(section "plus": in <code>.plus.json, where id is a path such as prompts.whereIs, praise[3] or sounds.ow).
The field's value must equal "from" exactly; then only that one string is replaced, as TEXT, so every other
byte of the file (other people's lines, spacing, order) stays as it was. A fix whose value already equals "to"
counts as already applied; one that matches neither is reported and left alone. The "en" field is never changed.

Each file is read again immediately before it is written, and is not written if it changed in between.
Afterwards every file is checked as JSON and, when it changed, copied byte for byte to the app copy
(WeatherFrog/Animals/lang-<code>.json, lang-<code>-plus.json).

    python3 tools/apply_lang_fixes.py            apply
    python3 tools/apply_lang_fixes.py --check    change nothing, only report
"""
import json, re, sys
from json.decoder import scanstring
from pathlib import Path

WEB = Path(__file__).resolve().parent.parent
LANG = WEB / "data" / "lang"
FIXES = LANG / "fixes"
APP = WEB.parent / "WeatherFrog" / "Animals"
CODES = ["en", "es", "pt", "fr", "it", "ru", "he", "bzj",
         "zh", "hi", "ar", "bn", "id", "ur", "de", "ja", "pcm", "arz", "mr", "vi", "te", "ha", "tr"]
FIELDS = {"t", "say", "tr", "tf", "sayf", "trf", "like"}   # never "en"
WS = " \t\r\n"


def _skip(s, i):
    while i < len(s) and s[i] in WS:
        i += 1
    return i


def scan(s, i=0):
    """A JSON value starting at s[i] as a node that remembers where it sits in the text:
    {"k": "obj", "m": [(key, node)...]}, {"k": "arr", "items": [node...]}, {"k": "str", "v": text}, {"k": "other"},
    each with "a" (start) and "b" (end, exclusive)."""
    i = _skip(s, i)
    c = s[i]
    if c == "{":
        node, j = {"k": "obj", "a": i, "m": []}, _skip(s, i + 1)
        if s[j] == "}":
            node["b"] = j + 1
            return node
        while True:
            j = _skip(s, j)
            assert s[j] == '"', f"expected a key at {j}"
            key, j = scanstring(s, j + 1)
            j = _skip(s, j)
            assert s[j] == ":", f"expected ':' at {j}"
            child = scan(s, j + 1)
            node["m"].append((key, child))
            j = _skip(s, child["b"])
            if s[j] == ",":
                j += 1
                continue
            assert s[j] == "}", f"expected '}}' at {j}"
            node["b"] = j + 1
            return node
    if c == "[":
        node, j = {"k": "arr", "a": i, "items": []}, _skip(s, i + 1)
        if s[j] == "]":
            node["b"] = j + 1
            return node
        while True:
            child = scan(s, j)
            node["items"].append(child)
            j = _skip(s, child["b"])
            if s[j] == ",":
                j += 1
                continue
            assert s[j] == "]", f"expected ']' at {j}"
            node["b"] = j + 1
            return node
    if c == '"':
        v, j = scanstring(s, i + 1)
        return {"k": "str", "a": i, "b": j, "v": v}
    m = re.compile(r"-?[0-9.eE+\-]+|true|false|null").match(s, i)
    assert m, f"not JSON at {i}"
    return {"k": "other", "a": i, "b": m.end()}


def member(node, key):
    if node and node["k"] == "obj":
        for k, child in node["m"]:
            if k == key:
                return child
    return None


def by_id(node, ident):
    """The child called `ident`: a key of an object, or the item of a list whose "id" is `ident`."""
    if not node:
        return None
    if node["k"] == "obj":
        return member(node, ident)
    if node["k"] == "arr":
        for item in node["items"]:
            got = member(item, "id")
            if got and got["k"] == "str" and got["v"] == ident:
                return item
    return None


def find_entry(root, section, ident):
    if section != "plus":
        return by_id(member(root, section), ident)
    node = root
    for part in ident.split("."):
        m = re.fullmatch(r"([^\[\]]+)((?:\[\d+\])*)", part)
        if not m:
            return None
        node = by_id(node, m.group(1))
        for n in re.findall(r"\[(\d+)\]", m.group(2)):
            if not node or node["k"] != "arr" or int(n) >= len(node["items"]):
                return None
            node = node["items"][int(n)]
        if not node:
            return None
    return node


def apply_to_text(text, fixes):
    """(new text, [(status, fix, detail)]) with status applied / already / nomatch."""
    out = []
    for fix in fixes:
        field = fix.get("field")
        if field not in FIELDS:
            out.append(("nomatch", fix, f'field "{field}" is not one this tool may change'))
            continue
        try:
            root = scan(text)
        except (AssertionError, IndexError, ValueError) as e:
            out.append(("nomatch", fix, f"the file could not be read as JSON ({e})"))
            continue
        entry = find_entry(root, fix["section"], fix["id"])
        if not entry:
            out.append(("nomatch", fix, "no entry with this section and id"))
            continue
        val = member(entry, field)
        if not val or val["k"] != "str":
            out.append(("nomatch", fix, f'the entry has no text field "{field}"'))
            continue
        if val["v"] == fix["to"]:
            out.append(("already", fix, ""))
            continue
        if val["v"] != fix["from"]:
            out.append(("nomatch", fix, f'the value is now {val["v"]!r}'))
            continue
        text = text[:val["a"]] + json.dumps(fix["to"], ensure_ascii=False) + text[val["b"]:]
        out.append(("applied", fix, ""))
    return text, out


def run(check=False):
    totals, bad = {}, 0
    for code in CODES:
        fpath = FIXES / f"{code}.json"
        if not fpath.exists():
            print(f"{code}: no fixes file")
            continue
        fixes = json.loads(fpath.read_text(encoding="utf-8")).get("fixes", [])
        groups = {}
        for fix in fixes:
            plus = fix.get("section") == "plus"
            groups.setdefault(plus, []).append(fix)
        count = {"applied": 0, "already": 0, "nomatch": 0}
        for plus, group in sorted(groups.items()):
            web = LANG / (f"{code}.plus.json" if plus else f"{code}.json")
            app = APP / (f"lang-{code}-plus.json" if plus else f"lang-{code}.json")
            if not web.exists():
                for fix in group:
                    count["nomatch"] += 1
                    print(f'  {code} NOT MATCHING {fix["section"]}/{fix["id"]}/{fix.get("field")}: {web.name} does not exist')
                continue
            raw = web.read_bytes()                       # read immediately before writing
            new, results = apply_to_text(raw.decode("utf-8"), group)
            for status, fix, detail in results:
                count[status] += 1
                if status == "nomatch":
                    print(f'  {code} NOT MATCHING {fix["section"]}/{fix["id"]}/{fix.get("field")}: {detail} '
                          f'(from {fix.get("from")!r} to {fix.get("to")!r})')
            data = new.encode("utf-8")
            try:
                json.loads(new)
            except ValueError as e:
                print(f"  {code}: {web.name} would not be valid JSON after the fixes ({e}); nothing written")
                bad += 1
                continue
            if data != raw and not check:
                if web.read_bytes() != raw:
                    print(f"  {code}: {web.name} changed while it was being read; nothing written, run again")
                    bad += 1
                    continue
                web.write_bytes(data)
            if not check:
                now = web.read_bytes()
                if not app.exists() or app.read_bytes() != now:
                    app.write_bytes(now)
                if app.read_bytes() != web.read_bytes():
                    print(f"  {code}: {app.name} differs from {web.name}; run again")
                    bad += 1
        totals[code] = count
        print(f'{code}: {count["applied"]} applied, {count["already"]} already applied, {count["nomatch"]} not matching'
              + (" (check only, nothing written)" if check else ""))
    return 1 if bad or any(c["nomatch"] for c in totals.values()) else 0


if __name__ == "__main__":
    sys.exit(run(check="--check" in sys.argv[1:]))
