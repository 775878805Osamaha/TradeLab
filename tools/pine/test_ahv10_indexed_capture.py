import csv
import io
import unittest
from pathlib import Path

from ahv10_indexed_capture import combine, BATCH_SIZE
from tradingview_reference import AH, BOOL, INT

START = 1767225600000
STEP = 3600000


def row(index):
    fields = [str(START + index * STEP) if k == "time" else
              "false" if k in BOOL else "0" if k in INT else "100" for k in AH]
    return "AHV10_CAPTURE_V2|" + str(index) + "|" + "|".join(fields)


def batch(number=0, last=2, indexes=None, symbol="TVC:GOLD", meta=True):
    if indexes is None:
        indexes = range(number * BATCH_SIZE, min((number + 1) * BATCH_SIZE, last + 1))
    messages = [row(i) for i in indexes]
    if meta:
        fields = [last, START + last * STEP, START, symbol, "60", "America/New_York",
                  "cfd", "0.001", "1", "USD", "true", START + last * STEP, number]
        messages.append("AHV10_CAPTURE_V2_META|" + "|".join(map(str, fields)))
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["Date", "Message"])
    for msg in messages:
        w.writerow(["", msg])
    return buf.getvalue().encode("utf-8")


class IndexedCaptureTests(unittest.TestCase):
    def test_complete_and_not_a_parity_claim(self):
        r = combine([("a.csv", batch())])
        self.assertEqual(r["capture_format"], "ohlcv27")
        self.assertEqual(len(r["rows"]), 3)
        self.assertEqual(len(r["rows"][0]), 27)
        self.assertEqual(r["indexed_coverage"]["status"], "complete_indexed_historical_snapshot")
        self.assertFalse(r["indexed_coverage"]["runtime_parity_verified"])

    def test_filtered_missing_duplicate_and_unordered(self):
        for indexes in ([0, 2], [0, 0, 2], [0, 2, 1], [1, 2]):
            with self.assertRaises(ValueError):
                combine([("a.csv", batch(indexes=indexes))])
        with self.assertRaisesRegex(ValueError, "Missing final metadata"):
            combine([("a.csv", batch(meta=False))])

    def test_all_batches_and_same_snapshot(self):
        first = ("a.csv", batch(last=BATCH_SIZE))
        second = ("b.csv", batch(number=1, last=BATCH_SIZE))
        with self.assertRaisesRegex(ValueError, "Missing final batch"):
            combine([first])
        with self.assertRaises(ValueError):
            combine([second, first])
        with self.assertRaisesRegex(ValueError, "metadata changed"):
            combine([first, ("b.csv", batch(number=1, last=BATCH_SIZE, symbol="OTHER:GOLD"))])
        self.assertEqual(len(combine([first, second])["rows"]), BATCH_SIZE + 1)

    def test_original_pine_unchanged(self):
        root = Path(__file__).resolve().parents[2]
        orig = (root / "flutter_app/test/fixtures/pine/ahv10.pine").read_bytes()
        cap = (root / "docs/references/ahv10_capture_indexed.pine").read_bytes()
        self.assertTrue(cap.startswith(orig))
        suffix = cap[len(orig):].decode()
        self.assertIn("barstate.ishistory and barstate.isconfirmed", suffix)
        self.assertEqual(suffix.count("log.info("), 2)
        self.assertNotIn("strategy.", suffix.replace("strategy.position_size", "").replace("strategy.closedtrades", ""))
        row_line = next(line for line in suffix.splitlines() if 'log.info("AHV10_CAPTURE_V2|' in line)
        self.assertEqual(row_line.count("str.tostring("), 28)
        self.assertEqual(row_line.count("("), row_line.count(")"))


if __name__ == "__main__":
    unittest.main()
