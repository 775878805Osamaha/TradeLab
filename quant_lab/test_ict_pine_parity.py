"""Contract tests only: generated fixtures never constitute market evidence."""
import copy
from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from ict_pine_parity import PINS, SCHEMA, TraceError, compare_files


class PineParityTest(unittest.TestCase):
    def setUp(self):
        self.tmp = TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.ref = Path(self.tmp.name) / "ref.json"
        self.test = Path(self.tmp.name) / "test.json"
        commit, script, _ = PINS["forever"]
        self.left = dict(schema=SCHEMA, origin="tradingview_pine_export",
                         model="forever", script_commit=commit, script=script,
                         symbol="BINANCE:BTCUSDT", timeframe="1m", settings_sha256="1"*64,
                         inputs_sha256="2"*64, features=["FVG"], candles=[
                             dict(open="2025-01-01T00:00:00Z", close="2025-01-01T00:01:00Z", events=[]),
                             dict(open="2025-01-01T00:01:00Z", close="2025-01-01T00:02:00Z",
                                  events=[dict(feature="FVG", direction="bullish",
                                               confirmed_at="2025-01-01T00:02:00Z",
                                               anchor_at="2025-01-01T00:00:00Z",
                                               low="9", high="10")])])
        self.right = copy.deepcopy(self.left)
        self.right["origin"] = "tradelab_pine_port"

    def evaluate(self, *, digest=None):
        raw = json.dumps(self.left).encode()
        self.ref.write_bytes(raw)
        self.test.write_text(json.dumps(self.right))
        return compare_files(self.ref, self.test, reviewed_reference_sha256=digest or sha256(raw).hexdigest())

    def test_scoped_agreement_with_exact_numeric_normalization(self):
        self.right["candles"][1]["events"][0]["high"] = "10.0000"
        result = self.evaluate()
        self.assertEqual(result["status"], "scoped_agreement")
        self.assertEqual(result["coverage"], [("FVG", "bullish")])
        self.assertFalse(result["execution_parity"])
        self.assertFalse(result["full_platform_parity"])

    def test_mismatch_reports_first_confirmation_candle(self):
        self.right["candles"][1]["events"][0]["high"] = "10.00001"
        result = self.evaluate()
        self.assertEqual((result["status"], result["first_candle"], result["field"]),
                         ("different", 1, "events"))

    def test_candidate_missing_empty_candle_fails(self):
        self.right["candles"].pop(0)
        self.assertEqual(self.evaluate()["field"], "candle_grid")

    def test_empty_event_comparison_not_evidence(self):
        self.left["candles"][1]["events"] = self.right["candles"][1]["events"] = []
        result = self.evaluate()
        self.assertEqual(result["status"], "insufficient_coverage")
        self.assertEqual(result["unobserved_features"], ["FVG"])

    def test_wrong_digest_rejected(self):
        with self.assertRaisesRegex(TraceError, "digest"):
            self.evaluate(digest="0"*64)

    def test_wrong_source_revision_rejected(self):
        self.left["script_commit"] = "0"*40
        with self.assertRaisesRegex(TraceError, "pinned"):
            self.evaluate()

    def test_analogue_cannot_claim_parity(self):
        self.right["origin"] = "ict_independent_research_v1"
        with self.assertRaisesRegex(TraceError, "independent research"):
            self.evaluate()

    def test_backdated_confirmation_rejected(self):
        self.right["candles"][1]["events"][0]["confirmed_at"] = "2025-01-01T00:01:00Z"
        with self.assertRaisesRegex(TraceError, "confirmation candle"):
            self.evaluate()

    def test_unknown_source_feature_rejected(self):
        self.left["features"].append("CISD")
        with self.assertRaisesRegex(TraceError, "supported source-event"):
            self.evaluate()

    def test_input_settings_fingerprint_precedes_comparison(self):
        self.right["inputs_sha256"] = "3"*64
        self.assertEqual(self.evaluate(), {"status": "different", "field": "inputs_sha256"})

    def test_reversed_bounds_rejected_numerically(self):
        self.right["candles"][1]["events"][0].update(low="10", high="9")
        with self.assertRaisesRegex(TraceError, "reversed"):
            self.evaluate()
