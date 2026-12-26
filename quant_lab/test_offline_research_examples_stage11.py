import os
from pathlib import Path
import tempfile
import unittest

from offline_research_examples_stage11 import REVIEWED, run, verify


class Stage11ResearchExamplesTests(unittest.TestCase):
    def test_untrusted_missing_and_modified_source_are_rejected(self):
        self.assertEqual(len(REVIEWED) - 1, 13)
        self.assertTrue(all(len(v) == 64 for v in REVIEWED.values()))
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            with self.assertRaisesRegex(ValueError, "missing regular"):
                verify(base)
            (base / "code").mkdir()
            (base / "code" / "qtlib.py").write_text("print('never execute')", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "hash mismatch"):
                verify(base)

    @unittest.skipUnless(os.getenv("TRADELAB_AWESOME_SOURCE"), "private offline checkout not specified")
    def test_all_reviewed_scripts_run_on_their_native_synthetic_generator(self):
        result = run(os.environ["TRADELAB_AWESOME_SOURCE"])
        self.assertEqual(result["unique_programs"], 13)
        self.assertEqual(result["run_count"], 25)
        rows = result["programs"]
        timings_only = [e for e in rows if e["synthetic_cost_input_bps"] is None]
        self.assertEqual([x["file"] for x in timings_only], ["strategies/overnight_vs_intraday.py"])
        for remaining in set(e["file"] for e in rows if e not in timings_only):
            a, b = [e for e in rows if e["file"] == remaining]
            self.assertNotEqual(a["stdout_sha256"], b["stdout_sha256"])


if __name__ == "__main__":
    unittest.main()
