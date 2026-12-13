#!/usr/bin/env python3
"""Weekly firmware check for the cameras and lenses in tracked.json (Python standard library only).

Runs in GitHub Actions, never in the app. For each tracked product it downloads the manufacturer's
official firmware page (one polite request per page, robots.txt respected, identified user agent),
parses the newest version, and writes CameraTransfer/Core/Catalog/FirmwareVersions.json, which the
next app build bundles. It never guesses: a page that cannot be fetched or read is recorded as
fetch-failed / parse-failed / manual, and earlier good values are kept with their original date.

Usage:
  python3 tools/firmware/firmware_check.py [--output PATH] [--changes PATH] [--today yyyy-mm-dd]
                                           [--offline-fixtures DIR] [--dump-pages]
"""

import argparse
import base64
import datetime
import gzip
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
import urllib.robotparser
from urllib.parse import urlsplit

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import firmware_parsers  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
DEFAULT_TRACKED = os.path.join(HERE, "tracked.json")
DEFAULT_OUTPUT = os.path.join(ROOT, "CameraTransfer", "Core", "Catalog", "FirmwareVersions.json")
USER_AGENT = ("camera-transfer-firmware-checker/1.0 "
              "(open-source weekly check of official firmware pages; +https://github.com/davidevanharris/camera-transfer)")
PAUSE_SECONDS = 3
TIMEOUT_SECONDS = 30
MAX_BYTES = 3 * 1024 * 1024


class Fetcher:
    """One request per page per run; robots.txt read once per host; a pause between requests."""

    def __init__(self, fixtures=None):
        self.fixtures = fixtures
        self.pages = {}
        self.robots = {}
        self.last_request = 0.0

    def _wait(self):
        delay = PAUSE_SECONDS - (time.monotonic() - self.last_request)
        if delay > 0:
            time.sleep(delay)
        self.last_request = time.monotonic()

    def _open(self, url):
        self._wait()
        request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "text/html,*/*;q=0.5"})
        with urllib.request.urlopen(request, timeout=TIMEOUT_SECONDS) as response:
            data = response.read(MAX_BYTES + 1)
            if len(data) > MAX_BYTES:
                raise IOError("page larger than %d bytes" % MAX_BYTES)
            charset = response.headers.get_content_charset() or "utf-8"
            return data.decode(charset, errors="replace")

    def allowed(self, url):
        parts = urlsplit(url)
        host = "%s://%s" % (parts.scheme, parts.netloc)
        if host not in self.robots:
            parser = urllib.robotparser.RobotFileParser()
            try:
                parser.parse(self._open(host + "/robots.txt").splitlines())
            except urllib.error.HTTPError as error:
                # No robots.txt (4xx) means no restrictions; server errors mean "do not crawl".
                parser.parse([] if 400 <= error.code < 500 else ["User-agent: *", "Disallow: /"])
            except Exception:  # unreachable host: let the page request fail on its own
                parser.parse([])
            self.robots[host] = parser
        return self.robots[host].can_fetch(USER_AGENT, url)

    def get(self, url):
        if url in self.pages:
            return self.pages[url]
        if self.fixtures is not None:
            name = re.sub(r"[^A-Za-z0-9]+", "_", url).strip("_") + ".html"
            path = os.path.join(self.fixtures, name)
            if not os.path.exists(path):
                raise IOError("no fixture %s" % name)
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
        else:
            if not self.allowed(url):
                raise IOError("robots.txt disallows %s" % url)
            text = self._open(url)
        self.pages[url] = text
        return text


def load_json(path, default=None):
    if not os.path.exists(path):
        return default
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def check(tracked, previous, fetcher, today, dump=False):
    """Returns (products, changes). `changes` lists products whose latest version is new."""
    old = {product["id"]: product for product in (previous or {}).get("products", [])}
    products = []
    changes = []
    for entry in tracked["products"]:
        prior = old.get(entry["id"], {})
        record = {key: entry[key] for key in ("id", "kind", "brand", "name") if key in entry}
        for key in ("catalogModelId", "exifLensModels", "userURL"):
            if key in entry:
                record[key] = entry[key]
        record["pageURL"] = entry["pageURL"]
        record["attempted"] = today
        # Keep the last good values (with their own date) unless this run replaces them.
        for key in ("checked", "latestVersion", "releaseDate", "notesURL", "downloadURL"):
            if prior.get(key) and prior.get("pageURL") == entry["pageURL"] and prior.get("checked"):
                record[key] = prior[key]
        try:
            markup = fetcher.get(entry["pageURL"])
        except Exception as error:  # network, HTTP, robots
            record["status"] = "fetch-failed"
            record["message"] = "Could not download the page: %s" % str(error)[:200]
            products.append(record)
            continue
        if dump:
            dump_page(entry["pageURL"], markup)
        parser_name = entry.get("parser", "manual")
        if parser_name == "manual":
            record["status"] = "manual"
            record["message"] = entry.get("manualNote", "Check this page by hand; it is not read automatically.")
            products.append(record)
            continue
        parser = firmware_parsers.PARSERS.get(parser_name)
        if parser is None:
            record["status"] = "parse-failed"
            record["message"] = "Unknown parser %s" % parser_name
            products.append(record)
            continue
        try:
            result = parser(markup, entry["pageURL"])
        except firmware_parsers.ManualCheck as manual:
            record["status"] = "manual"
            record["message"] = str(manual)
            for key, value in manual.hint.items():
                record["hint" + key[:1].upper() + key[1:]] = value
            notes_date = manual.hint.get("notesDate")
            if notes_date and prior.get("hintNotesDate") and prior.get("hintNotesDate") != notes_date:
                # New release notes on a page read by hand: still worth an issue so the app is re-tested.
                changes.append({"id": entry["id"], "kind": entry["kind"], "brand": entry["brand"], "name": entry["name"],
                                "version": "(release notes dated %s)" % notes_date, "previous": None,
                                "releaseDate": notes_date, "url": manual.hint.get("notesURL") or entry["pageURL"]})
            products.append(record)
            continue
        except firmware_parsers.ParseError as error:
            record["status"] = "parse-failed"
            record["message"] = "The page changed or could not be read: %s" % error
            products.append(record)
            continue
        record["status"] = "ok"
        record["checked"] = today
        for key in ("latestVersion", "releaseDate", "notesURL", "downloadURL"):
            record.pop(key, None)
        record["latestVersion"] = result["version"]
        for key in ("releaseDate", "notesURL", "downloadURL"):
            if result.get(key):
                record[key] = result[key]
        record.pop("message", None)
        if prior.get("latestVersion") != result["version"]:
            changes.append({"id": entry["id"], "kind": entry["kind"], "brand": entry["brand"], "name": entry["name"],
                            "version": result["version"], "previous": prior.get("latestVersion"),
                            "releaseDate": result.get("releaseDate"), "url": result.get("notesURL") or entry["pageURL"]})
        products.append(record)
    return products, changes


DATE_KEYS = ("attempted", "checked")


def same_facts(old_products, new_products):
    """True when the two product lists differ only in check dates."""
    def strip(products):
        return [{key: value for key, value in product.items() if key not in DATE_KEYS} for product in products]
    return strip(old_products) == strip(new_products)


def dump_page(url, markup):
    """Prints a trimmed copy of a page to the log (development aid for writing parsers)."""
    trimmed = re.sub(r"<(script|style|noscript|svg)\b.*?</\1\s*>", "", markup, flags=re.S | re.I)
    trimmed = re.sub(r"<!--.*?-->", "", trimmed, flags=re.S)
    blob = base64.b64encode(gzip.compress(trimmed.encode("utf-8"))).decode("ascii")
    print("::group::page %s (%d bytes, %d trimmed)" % (url, len(markup), len(trimmed)))
    print("PAGE-BEGIN %s" % url)
    for start in range(0, len(blob), 4000):
        print(blob[start:start + 4000])
    print("PAGE-END")
    print("::endgroup::")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--tracked", default=DEFAULT_TRACKED)
    parser.add_argument("--output", default=DEFAULT_OUTPUT)
    parser.add_argument("--changes", help="write the list of new versions here (JSON)")
    parser.add_argument("--today", help="override the date (yyyy-mm-dd), for tests")
    parser.add_argument("--offline-fixtures", help="read pages from this folder instead of the web")
    parser.add_argument("--dump-pages", action="store_true", help="print trimmed pages to the log")
    args = parser.parse_args(argv)

    today = args.today or datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d")
    tracked = load_json(args.tracked)
    previous = load_json(args.output, {})
    fetcher = Fetcher(fixtures=args.offline_fixtures)
    products, changes = check(tracked, previous, fetcher, today, dump=args.dump_pages)
    output = {
        "schemaVersion": 1,
        "generated": today,
        "generator": "tools/firmware/firmware_check.py",
        "note": "Written by the firmware-check workflow from official manufacturer pages. Do not edit by hand; edit tools/firmware/tracked.json.",
        "products": products,
    }
    if previous and same_facts(previous.get("products", []), products):
        # Only dates moved: keep the file as it is, so a weekly run proposes nothing new.
        print("No new firmware facts; %s left unchanged." % os.path.relpath(args.output, ROOT))
    else:
        with open(args.output, "w", encoding="utf-8") as handle:
            json.dump(output, handle, indent=2, ensure_ascii=False)
            handle.write("\n")
    if args.changes:
        with open(args.changes, "w", encoding="utf-8") as handle:
            json.dump(changes, handle, indent=2, ensure_ascii=False)
    for product in products:
        print("%-22s %-13s %-8s %s" % (product["id"], product["status"], product.get("latestVersion") or "-",
                                      product.get("message") or product.get("releaseDate") or ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
