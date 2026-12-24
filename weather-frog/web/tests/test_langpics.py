"""Language Animals pictures drawn in code (js/langpics.js and WeatherFrog/Core/LanguagePics.swift).
The table of pictures is the same text in both files. Every word in every language file has a picture that the app
can show (a drawing here, an animal or landscape picture, a colour or dots): none falls back to a letter tile.
No picture holds text. The data checks can be run on their own:  python3 tests/test_langpics.py"""
import json, re

from harness import test, Session, ROOT

LANG = ROOT / "data" / "lang"
JS = ROOT / "js" / "langpics.js"
SWIFT = ROOT.parent / "WeatherFrog" / "Core" / "LanguagePics.swift"
WEATHER = ["sun", "moon", "star", "cloud", "rain", "snow", "wind", "storm", "fog", "rainbow", "hot", "cold"]
NUM = re.compile(r"^-?\d+(\.\d+)?$")


def _table(path):
    """name -> picture text, from between the PICTURES-BEGIN and PICTURES-END lines."""
    text = path.read_text(encoding="utf-8")
    assert text.count("// PICTURES-BEGIN") == 1 and text.count("// PICTURES-END") == 1, path
    block = text[text.index("// PICTURES-BEGIN"):text.index("// PICTURES-END")]
    rows = re.findall(r'^\s*"?([a-z]+)"?: "([^"\n]*)",?$', block, re.M)
    assert len(rows) == len([l for l in block.splitlines()[1:] if l.strip()]), f"{path.name}: a line of the table could not be read"
    assert len({n for n, _ in rows}) == len(rows), f"{path.name}: a picture name is used twice"
    return dict(rows)


def _palette():
    text = JS.read_text(encoding="utf-8")
    block = text[text.index("export const PALETTE = {"):text.index("};", text.index("export const PALETTE = {"))]
    return dict(re.findall(r'^\s*([a-z]+): "(#[0-9a-f]{6})"', block, re.M))


def _check_shape(name, shape, palette):
    t = shape.split(" ")
    where = f"{name}: {shape!r}"
    counts = {"c": 3, "e": 4, "r": 5}
    if t[0] in counts:
        n = counts[t[0]]
        assert len(t) == n + 4, where
        nums, fill, stroke, width = t[1:n + 1], t[n + 1], t[n + 2], t[n + 3]
    elif t[0] == "a":
        assert len(t) == 8, where
        nums, fill, stroke, width = t[1:6], "-", t[6], t[7]
        assert float(t[5]) > float(t[4]) and float(t[5]) - float(t[4]) <= 360, where
    elif t[0] == "p":
        assert len(t) >= 7 and t[1] in ("0", "1"), where
        fill, stroke, width = t[2], t[3], t[4]
        nums = [v for pair in t[5:] for v in pair.split(",")]
        assert all(pair.count(",") == 1 for pair in t[5:]), where
    else:
        raise AssertionError(f"{where}: only circles, ellipses, rectangles, lines and arcs can be drawn (so no text)")
    assert all(NUM.match(v) for v in nums + [width]), where
    assert all(-60 <= float(v) <= 160 for v in nums if t[0] != "a") or t[0] == "a", f"{where}: far outside the 100 by 100 square"
    assert all(c == "-" or c in palette for c in (fill, stroke)), f"{where}: a colour that is not in the palette"
    assert fill != "-" or (stroke != "-" and float(width) > 0), f"{where}: a shape nobody can see"
    return t[0]


@test
def langpics_table_is_valid_and_the_same_in_both_apps(browser=None, base=None):
    web, palette = _table(JS), _palette()
    assert 12 <= len(palette) <= 28, f"a small fixed palette, not {len(palette)} colours"
    assert set(WEATHER) <= set(web), sorted(set(WEATHER) - set(web))
    assert len(web) >= 40, len(web)
    for name, text in web.items():
        shapes = text.split(";")
        assert 3 <= len(shapes) <= 40, f"{name}: {len(shapes)} shapes"
        assert shapes[0].startswith("r 0 0 100 100 0 ") and shapes[0].split(" ")[6] in palette, f"{name}: the first shape is the coloured plate behind the picture"
        for shape in shapes:
            _check_shape(name, shape, palette)
        assert not re.search(r"[<>&'\"\\]", text), f"{name}: the table holds only letters, numbers, spaces, commas, dots and ;"
    used = {c for text in web.values() for shape in text.split(";") for c in shape.split(" ") if c in palette}
    assert used == set(palette), f"palette colours no picture uses: {sorted(set(palette) - used)}"
    # The iOS app draws from the same text.
    assert SWIFT.exists(), "WeatherFrog/Core/LanguagePics.swift is missing"
    app = _table(SWIFT)
    assert list(app) == list(web), f"pictures differ: web only {sorted(set(web) - set(app))}, app only {sorted(set(app) - set(web))}"
    different = [n for n in web if web[n] != app[n]]
    assert not different, f"these pictures are drawn differently on the web and in the app: {different}"
    swift = SWIFT.read_text(encoding="utf-8")
    for name, hexa in palette.items():
        assert f'"{name}": 0x{hexa[1:].upper()}' in swift, f"palette colour {name} differs in LanguagePics.swift"
    assert json.dumps(WEATHER) in swift and json.dumps(WEATHER) in JS.read_text(encoding="utf-8")


@test
def langpics_hold_no_text(browser=None, base=None):
    """The drawing code can only make shapes: no text element, no title, no letters in any language."""
    js = JS.read_text(encoding="utf-8")
    code = js[js.index("function shapeSVG"):]
    made = set(re.findall(r"`<([a-zA-Z]+)", code))
    assert made == {"circle", "ellipse", "rect", "path", "svg"}, made
    for banned in ("<text", "<tspan", "<title", "<desc", "foreignObject", "textPath", "innerText", "textContent"):
        assert banned not in js, banned
    swift = SWIFT.read_text(encoding="utf-8")
    code = swift[swift.index("struct LanguagePic: View"):]
    assert "Text(" not in swift and "Image(" not in swift and "systemName" not in swift and "context.draw(" not in code
    # Emoji weather signs are gone from the screen's own code.
    assert not re.search(r"[\u2600-\u27bf\U0001F300-\U0001FAFF]", (ROOT / "js" / "language.js").read_text(encoding="utf-8")), "language.js still has emoji pictures"


@test
def langpics_every_word_in_every_language_has_a_picture(browser=None, base=None):
    pics = _table(JS)
    animals = {a["id"] for a in json.load(open(ROOT / "data" / "animals.json", encoding="utf-8"))}
    codes = json.load(open(LANG / "index.json", encoding="utf-8"))["languages"]
    assert "es" in codes and len(codes) >= 7, codes
    problems, reference = [], None
    for code in codes:
        path = LANG / f"{code}.json"
        if not path.exists():
            problems.append(f"{code}: file missing")
            continue
        words = json.load(open(path, encoding="utf-8"))["words"]
        icons = {}
        for w in words:
            icon = w.get("icon")
            icons[w.get("id")] = icon
            kind, _, rest = str(icon or "").partition(":")
            ok = isinstance(icon, str) and (
                (kind == "pic" and rest in pics) or (kind == "wx" and rest in WEATHER and rest in pics) or
                (kind == "animal" and re.match(r"^[a-z0-9-]+(:[0-9])?$", rest) and rest.split(":")[0] in animals and (ROOT / "sprites" / f"{rest.split(':')[0]}.webp").exists()) or
                (kind == "land" and re.match(r"^[a-z0-9-]+$", rest) and (ROOT / "sprites" / f"land-{rest}.webp").exists()) or
                (kind == "swatch" and re.match(r"^#[0-9a-fA-F]{6}$", rest)) or (kind == "dots" and rest.isdigit() and 1 <= int(rest) <= 10))
            if not ok:
                problems.append(f"{code}: word {w.get('id')} has no picture the app can show (icon {icon!r})")
        twice = sorted({i for i in icons.values() if i and list(icons.values()).count(i) > 1})
        if twice:
            problems.append(f"{code}: two words share a picture, so Match it could not tell them apart: {twice}")
        if reference is None:
            reference = icons
        elif icons != reference:
            problems.append(f"{code}: ids and icons differ from {codes[0]}: {sorted(k for k in set(icons) | set(reference) if icons.get(k) != reference.get(k))}")
        app = ROOT.parent / "WeatherFrog" / "Animals" / f"lang-{code}.json"
        if not app.exists() or app.read_bytes() != path.read_bytes():
            problems.append(f"{code}: WeatherFrog/Animals/lang-{code}.json is not the same file as web/data/lang/{code}.json")
    assert not problems, "language pictures:\n  " + "\n  ".join(problems)
    assert '"js/langpics.js"' in (ROOT / "sw.js").read_text(encoding="utf-8"), "js/langpics.js must be in the offline shell (sw.js)"


@test
def langpics_draw_returns_valid_svg_for_every_name(browser, base):
    names = sorted(_table(JS))
    s = Session(browser, base, demo=True)
    p = s.open()
    r = p.evaluate("""async (names) => {
      const M = await import('./js/langpics.js'), out = { bad: [], names: Object.keys(M.PICS).sort() };
      for (const name of names) for (const code of ['pic:' + name, name]) {
        const svg = M.draw(code, 96), doc = new DOMParser().parseFromString(svg, 'image/svg+xml'), root = doc.documentElement;
        const kids = [...root.querySelectorAll('*')];
        if (doc.querySelector('parsererror') || root.nodeName !== 'svg' || root.getAttribute('viewBox') !== '0 0 100 100') out.bad.push(code + ': not valid SVG');
        else if (root.getAttribute('width') !== '96' || root.getAttribute('aria-hidden') !== 'true') out.bad.push(code + ': size or aria-hidden');
        else if (kids.length !== M.PICS[name].split(';').length) out.bad.push(code + ': ' + kids.length + ' shapes drawn of ' + M.PICS[name].split(';').length);
        else if (kids.some((k) => !['circle', 'ellipse', 'rect', 'path'].includes(k.nodeName))) out.bad.push(code + ': something that is not a shape');
        else if (root.textContent.trim() !== '' || /NaN|undefined|null/.test(svg)) out.bad.push(code + ': text or a bad number');
        else if (kids.some((k) => (k.getAttribute('fill') || 'none') === 'none' && !k.getAttribute('stroke'))) out.bad.push(code + ': a shape with no colour');
      }
      out.wx = M.WEATHER.map((n) => M.draw('wx:' + n).includes('data-pic="' + n + '"'));
      out.fill = /width="100%" height="100%"/.test(M.draw('pic:leaf'));
      out.none = [M.draw('pic:volcano'), M.draw('wx:leaf'), M.draw('animal:golden'), M.draw(null), M.draw('pic:leaf:2'), M.has('pic:leaf'), M.has('wx:sun'), M.has('wx:leaf'), M.nameOf('pic:hi')];
      // On the page: a picture can be measured and has a size.
      const box = document.createElement('div'); box.innerHTML = M.draw('pic:rainbow', 80); document.body.appendChild(box);
      const b = box.firstChild.getBoundingClientRect(); out.size = [Math.round(b.width), Math.round(b.height)]; box.remove();
      return out;
    }""", names)
    assert r["names"] == names and not r["bad"], r["bad"]
    assert all(r["wx"]) and len(r["wx"]) == 12 and r["fill"], r
    assert r["none"] == ["", "", "", "", "", True, True, False, "hi"], r["none"]
    assert r["size"] == [80, 80], r["size"]
    s.assert_no_console_errors()
    s.close()


@test
def langpics_show_on_the_word_cards_and_today(browser, base):
    """No letter tile and no emoji anywhere in Language Animals: weather, greetings, clothes and body parts are drawn."""
    es = json.load(open(LANG / "es.json", encoding="utf-8"))
    s = Session(browser, base, demo=True)
    p = s.open()
    p.click("#openLanguage")
    p.wait_for_selector("#laRoot[data-ready='1']", timeout=20000)
    assert p.locator("#laWeather").count() == 1 and p.locator("#laRoot .la-line > .la-pic.la-wx svg.lpic").count() == 1, "today's weather sign is a drawing"
    p.click("#laRoot [data-la-view=cards]")
    p.wait_for_selector("#laBody[data-la-view=cards]")
    assert p.locator("#laRoot .la-letter").count() == 0, "a group shows a letter tile"
    for g in es["groups"]:
        p.click(f"#laRoot [data-la-group={g['id']}]")
        words = [w for w in es["words"] if w["group"] == g["id"]]
        assert p.locator("#laRoot .la-card").count() == len(words)
        assert p.locator("#laRoot .la-letter").count() == 0, f"{g['id']}: a card shows a letter tile"
        drawn = [w for w in words if w["icon"].startswith(("pic:", "wx:"))]
        assert p.locator("#laRoot .la-card .la-drawn svg.lpic").count() == len(drawn), g["id"]
        for w in drawn:
            got = p.get_attribute(f"#laRoot [data-la-card={w['id']}] svg.lpic", "data-pic")
            assert got == w["icon"].split(":")[1], (w["id"], got)
        sizes = p.evaluate("[...document.querySelectorAll('#laRoot .la-card .la-pic')].map(e => { const r = e.getBoundingClientRect(); return [Math.round(r.width), Math.round(r.height)]; })")
        assert all(a == b and a >= 56 for a, b in sizes), f"{g['id']}: pictures are square and big enough: {sizes}"
        # A picture holds no characters at all: no emoji, no letter.
        assert p.evaluate("[...document.querySelectorAll('#laRoot .la-pic')].map(e => e.textContent).join('')") == "", g["id"]
        p.click("#laRoot .la-backgroups")
    s.shot("language-pictures-groups")
    s.assert_no_console_errors()
    s.close()


if __name__ == "__main__":
    langpics_table_is_valid_and_the_same_in_both_apps()
    langpics_hold_no_text()
    langpics_every_word_in_every_language_has_a_picture()
    print("The pictures table is valid, the same in both apps, and every word in every language has a picture.")
