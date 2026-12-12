import csv
import tempfile
import unittest
from pathlib import Path
from .export_preview34_indicator_candidate import DAY_MS

from .qualify_preview34_indicators import FIELDS
from .qualify_tv36_pine_logs import normalize, qualify


class PineLogsQualificationTests(unittest.TestCase):
    def _input(self, folder, *, count=120, invalid=None):
        path = Path(folder) / "native.csv"
        hour = 3_600_000
        with path.open("w", encoding="utf-8", newline="") as stream:
            writer = csv.writer(stream)
            writer.writerow(["Date", "Message"])
            for index in reversed(range(count)):  # viewer can export newest first
                early = 22 * hour + index * hour
                reset = int(early % DAY_MS == 0)
                row = ["TL36REF", "BINANCE:BTCUSDT", "60", index, early,
                       early + hour, 1, reset, 10, 12, 9, 11, 4, *(["999"] * len(FIELDS))]
                if invalid:
                    invalid(index, row)
                writer.writerow(["not used", "|".join(map(str, row))])
        return path

    def test_complete_reversed_export_exposes_real_session_gate_not_outputs(self):
        with tempfile.TemporaryDirectory() as folder:
            source = self._input(folder)
            result = qualify(source, Path(folder) / "new-pair", "BINANCE:BTCUSDT", 60)
            witness = result["vwap_session_boundary_witness"]
            self.assertGreaterEqual(witness["matching_interior_utc_boundaries"], 2)
            self.assertTrue(witness["session_boundary_gate_passed"])
            self.assertEqual(result["indicators"]["VWAP"], "not_qualified")
            self.assertFalse(result["provenance_verified"])
            self.assertIn("79200000,1,", (Path(folder) / "new-pair/native-normalized.csv").read_text())

    def test_reject_missing_warmup_duplicate_and_wrong_market(self):
        def drop_initial(index, row):
            if index == 0:
                row[0] = "non-evidence"
        def duplicate(index, row):
            if index == 1:
                row[3] = 0
        def mixed(index, row):
            if index == 1:
                row[1] = "BINANCE:ETHUSDT"
        for alter, reason in [(drop_initial, "warm-up"), (duplicate, "repeated"), (mixed, "symbol")]:
            with self.subTest(reason=reason), tempfile.TemporaryDirectory() as folder:
                with self.assertRaisesRegex(ValueError, reason):
                    normalize(self._input(folder, invalid=alter), "BINANCE:BTCUSDT", 60)

    def test_wrong_reset_and_too_short_coverage_are_not_qualified(self):
        def reset_off_grid(index, row):
            if index == 1:
                row[7] = 1
        with tempfile.TemporaryDirectory() as folder:
            _, result = normalize(self._input(folder, invalid=reset_off_grid), "BINANCE:BTCUSDT", 60)
            self.assertFalse(result["session_boundary_gate_passed"])
            self.assertEqual(result["reset_mismatches"], 1)
            _, result = normalize(self._input(folder, count=10), "BINANCE:BTCUSDT", 60)
            self.assertFalse(result["session_boundary_gate_passed"])
