"""Offline tests for the firmware page parsers and the checker (python3 -m unittest)."""

import json
import os
import shutil
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import firmware_check  # noqa: E402
import firmware_parsers as fp  # noqa: E402

FIXTURES = os.path.join(HERE, "fixtures")


def fixture(name):
    with open(os.path.join(FIXTURES, name), encoding="utf-8") as handle:
        return handle.read()


class RicohTests(unittest.TestCase):
    URL = "https://www.ricoh-imaging.co.jp/english/support/digital/gr4_s.html"

    def test_parses_version_date_and_download(self):
        result = fp.parse_ricoh_support(fixture("ricoh_gr4_s.html"), self.URL)
        self.assertEqual(result["version"], "1.21")
        self.assertEqual(result["releaseDate"], "2026-11-10")
        self.assertEqual(result["downloadURL"],
                         "https://www.ricoh-imaging.co.jp/resources/japan/support/download/digital/FIRMWARE/gr4_v121.zip")
        self.assertEqual(result["notesURL"], self.URL)

    def test_refuses_a_page_without_the_heading(self):
        with self.assertRaises(fp.ParseError):
            fp.parse_ricoh_support("<html><body>Maintenance</body></html>", self.URL)

    def test_refuses_conflicting_versions(self):
        page = fixture("ricoh_gr4_s.html").replace("Changes to V1.21", "Changes to V1.30")
        with self.assertRaises(fp.ParseError):
            fp.parse_ricoh_support(page, self.URL)


class SonyTests(unittest.TestCase):
    URL = "https://support.d-imaging.sony.co.jp/www/cscs/firm/?mdl=ILCE-7CR"

    def test_parses_title_version_and_first_date(self):
        result = fp.parse_sony_dimaging(fixture("sony_ilce7cr.html"), self.URL)
        self.assertEqual(result["version"], "2.01")
        self.assertEqual(result["releaseDate"], "2025-11-11")

    def test_refuses_when_heading_and_list_disagree(self):
        page = fixture("sony_ilce7cr.html").replace("<strong>Ver. 2.01</strong>", "<strong>Ver. 2.02</strong>")
        with self.assertRaises(fp.ParseError):
            fp.parse_sony_dimaging(page, self.URL)

    def test_refuses_another_models_page(self):
        with self.assertRaises(fp.ParseError):
            fp.parse_sony_dimaging(fixture("sony_ilce7cr.html"), self.URL.replace("ILCE-7CR", "ILCE-7M4"))


class SonyLensTests(unittest.TestCase):
    def test_lens_pages_use_two_digit_versions(self):
        result = fp.parse_sony_dimaging(fixture("sony_sel2070g.html"),
                                        "https://support.d-imaging.sony.co.jp/www/cscs/firm/?mdl=SEL2070G")
        self.assertEqual(result["version"], "02")
        self.assertEqual(result["releaseDate"], "2023-12-05")


class DJITests(unittest.TestCase):
    def test_always_manual_with_release_notes_hint(self):
        with self.assertRaises(fp.ManualCheck) as context:
            fp.parse_dji_downloads(fixture("dji_osmo_action_6.html"), "https://www.dji.com/downloads/products/osmo-action-6")
        self.assertTrue(context.exception.hint["notesURL"].endswith("DJI_Osmo_Action_6_Release_Notes_en.pdf"))
        self.assertEqual(context.exception.hint["notesDate"], "2026-11-24")


class HelperTests(unittest.TestCase):
    def test_page_text_drops_scripts_and_decodes_entities(self):
        text = fp.page_text("<p>A&amp;B</p><script>var v='Version 9.9'</script><p>C</p>")
        self.assertEqual(text, "A&B\nC")

    def test_english_date(self):
        self.assertEqual(fp.english_date("Released Nov. 10, 2026"), "2026-11-10")
        self.assertEqual(fp.english_date("10 November 2026"), "2026-11-10")
        self.assertIsNone(fp.english_date("no date"))


class CheckerTests(unittest.TestCase):
    """The whole run against saved pages: statuses, kept values, change list."""

    def setUp(self):
        self.pages = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.pages)
        for url, name in [("https://www.ricoh-imaging.co.jp/english/support/digital/gr4_s.html", "ricoh_gr4_s.html"),
                          ("https://www.dji.com/downloads/products/osmo-action-6", "dji_osmo_action_6.html"),
                          ("https://example.org/broken", None)]:
            if name:
                key = firmware_check.re.sub(r"[^A-Za-z0-9]+", "_", url).strip("_") + ".html"
                shutil.copy(os.path.join(FIXTURES, name), os.path.join(self.pages, key))
        self.tracked = {"products": [
            {"id": "ricoh-gr-iv", "kind": "camera", "brand": "Ricoh", "name": "GR IV", "catalogModelId": "ricoh-gr-iv",
             "parser": "ricoh-support", "pageURL": "https://www.ricoh-imaging.co.jp/english/support/digital/gr4_s.html"},
            {"id": "dji-osmo-action-6", "kind": "camera", "brand": "DJI", "name": "Osmo Action 6",
             "catalogModelId": "dji-osmo-action-6", "parser": "dji-downloads",
             "pageURL": "https://www.dji.com/downloads/products/osmo-action-6"},
            {"id": "missing", "kind": "camera", "brand": "X", "name": "Y", "catalogModelId": "y", "parser": "ricoh-support",
             "pageURL": "https://example.org/broken"},
        ]}

    def run_check(self, previous):
        return firmware_check.check(self.tracked, previous, firmware_check.Fetcher(fixtures=self.pages), "2026-12-14")

    def test_first_run(self):
        products, changes = self.run_check({})
        by_id = {p["id"]: p for p in products}
        self.assertEqual(by_id["ricoh-gr-iv"]["status"], "ok")
        self.assertEqual(by_id["ricoh-gr-iv"]["latestVersion"], "1.21")
        self.assertEqual(by_id["ricoh-gr-iv"]["checked"], "2026-12-14")
        self.assertEqual(by_id["dji-osmo-action-6"]["status"], "manual")
        self.assertNotIn("latestVersion", by_id["dji-osmo-action-6"])
        self.assertEqual(by_id["dji-osmo-action-6"]["hintNotesDate"], "2026-11-24")
        self.assertEqual(by_id["missing"]["status"], "fetch-failed")
        self.assertNotIn("latestVersion", by_id["missing"])
        self.assertEqual([c["id"] for c in changes], ["ricoh-gr-iv"])

    def test_unchanged_version_is_not_a_change_and_failures_keep_old_values(self):
        previous = {"products": [
            {"id": "ricoh-gr-iv", "pageURL": "https://www.ricoh-imaging.co.jp/english/support/digital/gr4_s.html",
             "status": "ok", "checked": "2026-12-07", "latestVersion": "1.21"},
            {"id": "missing", "pageURL": "https://example.org/broken", "status": "ok", "checked": "2026-12-07",
             "latestVersion": "3.00"}]}
        products, changes = self.run_check(previous)
        by_id = {p["id"]: p for p in products}
        self.assertEqual(changes, [])
        self.assertEqual(by_id["missing"]["status"], "fetch-failed")
        self.assertEqual(by_id["missing"]["latestVersion"], "3.00")
        self.assertEqual(by_id["missing"]["checked"], "2026-12-07")
        self.assertEqual(by_id["missing"]["attempted"], "2026-12-14")

    def test_only_dates_changed_is_not_a_change(self):
        products, _ = self.run_check({})
        later = [dict(p, attempted="2026-12-21", checked="2026-12-21" if p.get("checked") else None) for p in products]
        later = [{k: v for k, v in p.items() if v is not None} for p in later]
        self.assertTrue(firmware_check.same_facts(products, later))
        later[0]["latestVersion"] = "1.30"
        self.assertFalse(firmware_check.same_facts(products, later))

    def test_tracked_list_is_well_formed(self):
        with open(os.path.join(HERE, "tracked.json"), encoding="utf-8") as handle:
            tracked = json.load(handle)
        ids = [p["id"] for p in tracked["products"]]
        self.assertEqual(len(ids), len(set(ids)))
        for product in tracked["products"]:
            self.assertIn(product["kind"], ("camera", "lens"))
            self.assertTrue(product["pageURL"].startswith("https://"), product["id"])
            self.assertTrue(product["parser"] == "manual" or product["parser"] in fp.PARSERS, product["id"])
            if product["kind"] == "camera":
                self.assertIn("catalogModelId", product)


if __name__ == "__main__":
    unittest.main()
