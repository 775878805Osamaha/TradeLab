import csv
import tempfile
import unittest
from pathlib import Path

from .qualify_preview34_indicators import BAR_FIELDS, FIELDS, compare


class IndicatorComparisonTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.tv = Path(folder.name) / "reference.csv"
        self.tl = Path(folder.name) / "candidate.csv"

    def write(self, path, count=120, change=None):
        fields = ("utc_open_ms", "confirmed", *BAR_FIELDS, *FIELDS)
        with path.open("w", newline="") as out:
            writer = csv.DictWriter(out, fieldnames=fields)
            writer.writeheader()
            for i in range(count):
                row = {field: "2" for field in fields}
                row["utc_open_ms"] = str(i * 60000)
                row["confirmed"] = "1"
                if i < 10:
                    row["macd"] = "na"
                if change:
                    change(i, row)
                writer.writerow(row)

    def test_all_series_counts_and_absent_provenance_claim(self):
        self.write(self.tv)
        self.write(self.tl)
        output = compare(self.tv, self.tl)
        self.assertEqual(set(output["indicators"].values()), {"numeric_match"})
        self.assertEqual(output["series"]["macd"]["both_na"], 10)
        self.assertFalse(output["provenance_verified"])

    def test_value_and_warmup_errors_are_independently_counted(self):
        self.write(self.tv)

        def change(i, row):
            if i == 0:
                row["macd"] = "0"
            if i == 42:
                row["supertrend_direction"] = "2.00000000001"
                row["rsi"] = "2.001"

        self.write(self.tl, change=change)
        output = compare(self.tv, self.tl)
        for name in ("MACD", "Supertrend", "RSI"):
            self.assertEqual(output["indicators"][name], "not_qualified")
        self.assertEqual(output["series"]["rsi"]["first_mismatch_bar"], 42)
        self.assertEqual(output["indicators"]["EMA"], "numeric_match")

    def test_never_compares_mixed_data_or_insufficient_samples(self):
        self.write(self.tv)
        self.write(self.tl, change=lambda i, row: row.update(close="3"))
        with self.assertRaisesRegex(ValueError, "OHLCV"):
            compare(self.tv, self.tl)
        self.write(self.tv, count=100)
        self.write(self.tl, count=100)
        self.assertEqual(compare(self.tv, self.tl)["indicators"]["MACD"], "not_qualified")

    def test_unconfirmed_bars_are_rejected_even_with_matching_values(self):
        self.write(self.tv)
        self.write(self.tl, change=lambda i, row: row.update(confirmed="0") if i == 119 else None)
        with self.assertRaisesRegex(ValueError, "explicitly confirmed"):
            compare(self.tv, self.tl)

    def test_rejects_disordered_time_and_nonfinite_prices(self):
        self.write(self.tv)
        self.write(self.tl, change=lambda i, row: row.update(utc_open_ms="0") if i == 1 else None)
        with self.assertRaisesRegex(ValueError, "unordered"):
            compare(self.tv, self.tl)
        self.write(self.tl, change=lambda i, row: row.update(close="Infinity"))
        with self.assertRaisesRegex(ValueError, "nonfinite"):
            compare(self.tv, self.tl)


if __name__ == "__main__":
    unittest.main()
