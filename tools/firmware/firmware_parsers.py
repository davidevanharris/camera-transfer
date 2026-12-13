"""Parsers for manufacturers' official firmware pages (Python standard library only).

Each parser takes the page's HTML text and the page URL and returns a dict with:
  version      latest firmware version exactly as the page writes it ("1.21", "2.01")
  releaseDate  "yyyy-MM-dd" or None
  notesURL     official release notes / firmware page (absolute URL) or None
  downloadURL  official download (absolute URL) or None
or raises ParseError when the page does not look as expected. Parsers never guess: if a value
cannot be found unambiguously, they raise (the workflow then records "parse-failed").

Pages change; keep each parser small and strict, and add a fixture under fixtures/ for it.
"""

import html
import re
from urllib.parse import urljoin


class ParseError(Exception):
    pass


class ManualCheck(Exception):
    """The page is reachable but has to be read by a person; `hint` may hold useful facts."""

    def __init__(self, message, hint=None):
        super().__init__(message)
        self.hint = hint or {}


_TAGS = re.compile(r"<[^>]+>")
_DROP_BLOCKS = re.compile(r"<(script|style|noscript|svg|template)\b.*?</\1\s*>", re.S | re.I)
_COMMENTS = re.compile(r"<!--.*?-->", re.S)


def page_text(markup):
    """Visible text: scripts, styles and comments removed, tags replaced by line breaks, entities decoded."""
    text = _COMMENTS.sub(" ", markup)
    text = _DROP_BLOCKS.sub(" ", text)
    text = re.sub(r"<(br|/p|/div|/li|/tr|/td|/th|/h[1-6]|/dt|/dd)\b[^>]*>", "\n", text, flags=re.I)
    text = _TAGS.sub(" ", text)
    text = html.unescape(text)
    lines = [re.sub(r"[ \t 　]+", " ", line).strip() for line in text.splitlines()]
    return "\n".join(line for line in lines if line)


def links(markup, base_url):
    """(absolute href, visible text) for every <a href>."""
    result = []
    for match in re.finditer(r"<a\b[^>]*?href\s*=\s*([\"'])(.*?)\1[^>]*>(.*?)</a\s*>", markup, re.S | re.I):
        href = html.unescape(match.group(2).strip())
        if not href or href.startswith(("#", "javascript:", "mailto:")):
            continue
        label = re.sub(r"\s+", " ", html.unescape(_TAGS.sub(" ", match.group(3)))).strip()
        result.append((urljoin(base_url, href), label))
    return result


def iso_date(year, month, day):
    year, month, day = int(year), int(month), int(day)
    if not (1990 <= year <= 2100 and 1 <= month <= 12 and 1 <= day <= 31):
        raise ParseError("implausible date %d-%d-%d" % (year, month, day))
    return "%04d-%02d-%02d" % (year, month, day)


_MONTHS = {name: index + 1 for index, name in enumerate(
    ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"])}


def english_date(text):
    """"Nov. 10, 2026" / "November 10, 2026" / "10 November 2026" -> "2026-11-10"."""
    match = re.search(r"\b([A-Za-z]{3,9})\.?\s+(\d{1,2}),\s*(\d{4})\b", text)
    if match and match.group(1)[:3].lower() in _MONTHS:
        return iso_date(match.group(3), _MONTHS[match.group(1)[:3].lower()], match.group(2))
    match = re.search(r"\b(\d{1,2})\s+([A-Za-z]{3,9})\.?\s+(\d{4})\b", text)
    if match and match.group(2)[:3].lower() in _MONTHS:
        return iso_date(match.group(3), _MONTHS[match.group(2)[:3].lower()], match.group(1))
    return None


def _single(values, what):
    unique = sorted(set(values))
    if not unique:
        raise ParseError("no %s found" % what)
    if len(unique) > 1:
        raise ParseError("ambiguous %s: %s" % (what, ", ".join(unique)))
    return unique[0]


# ---------------------------------------------------------------------------------------------
# Ricoh Imaging support pages (www.ricoh-imaging.co.jp/english/support/digital/<model>_s.html).
# The page names the current version in its heading ("Firmware Update Software Version 1.21 for GR IV"),
# in a "Changes to V1.21" section, in the archive name (gr4_v121.zip), and in a table row
# "Release date | 2026/11/10".


def parse_ricoh_support(markup, url):
    text = page_text(markup)
    heading = re.findall(r"Firmware Update Software\s+Version\s+(\d+\.\d+)", text, re.I)
    version = _single(heading, "version in the page heading")
    # Cross-check with the newest "Changes to Vx.yy" section.
    changes = re.findall(r"Changes to V\s*(\d+\.\d+)", text, re.I)
    if changes and changes[0] != version:
        raise ParseError("heading version %s differs from the newest change list V%s" % (version, changes[0]))
    match = re.search(r"Release date\s*\|?\s*\n?\s*(\d{4})/(\d{1,2})/(\d{1,2})", text, re.I)
    release = iso_date(*match.groups()) if match else None
    download = None
    compact = version.replace(".", "")
    for href, _ in links(markup, url):
        if href.lower().endswith(".zip") and ("v" + compact) in href.lower():
            download = href
            break
    return {"version": version, "releaseDate": release, "notesURL": url, "downloadURL": download}


# ---------------------------------------------------------------------------------------------
# Sony Japan firmware pages (support.d-imaging.sony.co.jp/www/cscs/firm/?mdl=<MODEL>), the one official
# Sony page per model that is plain HTML. The heading <h1 id='title_area'> holds the model and
# "本体ソフトウェアアップデート Ver. 2.01" (body software update); the "アップデート内容" (update contents)
# list starts with <dt class='ver_bar'><strong>Ver. 2.01</strong><span class='ver_date'>公開日：2025-11-11</span>
# (公開日 = published). The heading and the newest list entry must agree. Lenses use the same pages,
# with two-digit versions ("Ver. 02").


def parse_sony_dimaging(markup, url):
    model = re.search(r"[?&]mdl=([A-Za-z0-9\-]+)", url)
    heading = re.search(r"<h1[^>]*id=[\"']title_area[\"'][^>]*>(.*?)</h1>", markup, re.S | re.I)
    if not heading:
        raise ParseError("no title_area heading")
    heading_text = page_text(heading.group(1))
    if model and model.group(1).upper() not in heading_text.upper():
        raise ParseError("heading does not name %s" % model.group(1))
    version = _single(re.findall(r"Ver\.\s*(\d+(?:\.\d+)?)", heading_text), "version in the heading")
    entries = re.findall(r"<dt[^>]*class=[\"']ver_bar[\"'][^>]*>(.*?)</dt>", markup, re.S | re.I)
    if not entries:
        raise ParseError("no update list")
    newest = page_text(entries[0])
    listed = re.search(r"Ver\.\s*(\d+(?:\.\d+)?)", newest)
    if not listed or listed.group(1) != version:
        raise ParseError("heading version %s differs from the newest list entry %s" % (version, listed.group(1) if listed else "?"))
    date = re.search(r"公開日\s*[：:]\s*(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})", newest)
    release = iso_date(*date.groups()) if date else None
    return {"version": version, "releaseDate": release, "notesURL": url, "downloadURL": None}


# ---------------------------------------------------------------------------------------------
# DJI download pages (www.dji.com/downloads/products/<product>). DJI publishes firmware through its apps;
# the page lists a "Release Notes" PDF whose contents are not parsed here. The entry therefore stays
# manual, with the newest release notes link and its date as a hint for the person checking.


def parse_dji_downloads(markup, url):
    candidates = []
    for href, label in links(markup, url):
        if ("release" in label.lower() and "note" in label.lower()) or re.search(r"release[_-]?notes", href, re.I):
            if href.lower().endswith(".pdf"):
                candidates.append(href)
    hint = {}
    if candidates:
        hint["notesURL"] = candidates[0]
        stamp = re.search(r"/(20\d{2})(\d{2})(\d{2})/", candidates[0])
        if stamp:
            try:
                hint["notesDate"] = iso_date(*stamp.groups())
            except ParseError:
                pass
    raise ManualCheck("DJI publishes the version inside a PDF; check the release notes", hint)


PARSERS = {
    "ricoh-support": parse_ricoh_support,
    "sony-dimaging": parse_sony_dimaging,
    "dji-downloads": parse_dji_downloads,
}
