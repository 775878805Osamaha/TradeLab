from copy import deepcopy
import tempfile
from pathlib import Path
import unittest

import quant_source_registry as registry


class QuantSourceRegistryTest(unittest.TestCase):
    def setUp(self):
        self.data = registry.load()

    def item(self, ident):
        return next(x for x in self.data["sources"] if x["id"] == ident)

    def test_manifest_preserves_all_exact_approved_sources(self):
        self.assertEqual({x["id"] for x in self.data["sources"]}, set(registry.SOURCES))
        self.assertEqual(sum(registry.summary(self.data).values()), 15)
        for item in self.data["sources"]:
            for path in item["upstream_evidence_paths"]:
                self.assertIn(f"/blob/{item['commit_sha']}/", registry.upstream_permalink(item, path))

    def test_source_metadata_does_not_establish_runtime_integration(self):
        self.assertEqual(self.item("quantstats")["integration_status"], "Partially Integrated")
        self.assertEqual(self.item("quantstats")["tradelab_evidence"]["adapter"], "quant_lab/performance.py")
        self.assertEqual(self.item("timesfm")["integration_status"], "License Restricted")
        self.assertIsNone(self.item("timesfm")["tradelab_evidence"])
        self.item("qlib")["integration_status"] = "Integrated"
        with self.assertRaisesRegex(ValueError, "implementation and tests"):
            registry.validate(self.data)

    def test_pumpgrok_reference_does_not_claim_source_integration(self):
        item = self.item("pumpgrok")
        self.assertIn("AGPL-3.0-only", item["license"])
        self.assertIsNone(item["tradelab_evidence"])
        self.assertEqual(item["integration_status"], "License Restricted")
        item["integration_status"] = "Integrated"
        with self.assertRaisesRegex(ValueError, "source adoption stays restricted"):
            registry.validate(self.data)

    def test_existing_research_evidence_is_scoped_to_its_observed_runtime(self):
        kronos = self.item("kronos")
        nautilus = self.item("nautilus")
        self.assertEqual(kronos["integration_status"], "Partially Integrated")
        self.assertIn("off by default", kronos["tradelab_evidence"]["scope"])
        self.assertEqual(nautilus["integration_status"], "Partially Integrated")
        self.assertIn("1.231.0", nautilus["tradelab_evidence"]["scope"])
        self.assertEqual(self.item("lean")["integration_status"], "Blocked")
        self.assertIsNone(self.item("lean")["tradelab_evidence"])
        nautilus["tradelab_evidence"]["recorded_run"] = "scripts/unqualified.py"
        with self.assertRaisesRegex(ValueError, "source-only"):
            registry.validate(self.data)

    def test_wrong_fork_pin_duplicate_source_and_unaudited_paths_fail_closed(self):
        for key, value in (
            ("repository", "https://github.com/some-fork/Kronos"),
            ("commit_sha", "main"),
            ("upstream_evidence_paths", ["README.md", "../LICENSE"]),
            ("additional_evidence_urls", ["https://embedded:password@example.test/file"]),
        ):
            with self.subTest(key=key):
                self.data = registry.load()
                self.item("kronos")[key] = value
                with self.assertRaises(ValueError):
                    registry.validate(self.data)
        with self.assertRaises(ValueError):
            registry.upstream_permalink(self.item("kronos"), "untracked.sh")
        self.data = registry.load()
        self.data["sources"][-1] = deepcopy(self.data["sources"][0])
        with self.assertRaisesRegex(ValueError, "unknown or duplicate"):
            registry.validate(self.data)

    def test_missing_and_nonstrict_integration_evidence_are_rejected(self):
        evidence = self.item("quantstats")["tradelab_evidence"]
        evidence["tests"] = "quant_lab/test_untracked.py"
        with self.assertRaisesRegex(ValueError, "missing tracked integration evidence"):
            registry.validate(self.data)
        evidence["tests"] = evidence["adapter"]
        with self.assertRaisesRegex(ValueError, "source-only"):
            registry.validate(self.data)

    def test_duplicate_json_keys_and_oversize_files_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "bad.json"
            p.write_text('{"schema": null, "schema": "other", "sources": []}')
            with self.assertRaisesRegex(ValueError, "duplicate"):
                registry.load(p)
            p.write_bytes(b" " * (128 * 1024 + 1))
            with self.assertRaisesRegex(ValueError, "bounded"):
                registry.load(p)


if __name__ == "__main__":
    unittest.main()
