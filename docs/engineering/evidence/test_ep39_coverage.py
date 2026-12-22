import json
import unittest

from check_ep39_coverage import ROOT, check, read_csv


class Coverage(unittest.TestCase):
    def setUp(self):
        self.register = read_csv("ep39-component-register.csv")
        self.records = read_csv("ep39-42.csv")
        self.rows = json.loads((ROOT / "ep39-android-osv.json").read_text())["rows"]
        self.shading = json.loads((ROOT / "ep39-shading.json").read_text())

    def reject(self, message):
        with self.assertRaisesRegex(ValueError, message):
            check(self.register, self.records, self.rows, self.shading)

    def test_duplicate_masks_omission(self):
        self.rows[0] = self.rows[1]
        self.reject("scan duplicate")

    def test_scope(self):
        next(r for r in self.rows if r["scope"] == "isolated")["scope"] = "both"
        self.reject("baseline coverage")

    def test_binary(self):
        self.records[0]["sha256"] = "0" * 64
        self.reject("binary drift")

    def test_new_advisory(self):
        next(r for r in self.rows if r["scope"] == "both")["ids"] = ["new"]
        self.reject("advisory")

    def test_runtime(self):
        next(c for c in self.shading["comparisons"] if c["jar"] == "next.jar")["classes"] -= 1
        self.reject("relocated runtime")

    def test_binding(self):
        self.shading["pins"]["old.jar"] = "0" * 64
        self.reject("Tink hold")
