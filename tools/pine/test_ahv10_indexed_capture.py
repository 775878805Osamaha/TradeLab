import csv
import io
import hashlib
import unittest
from pathlib import Path
from datetime import datetime, timezone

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
        parts = msg.split("|")
        stamp = int(parts[2])  # historical candle time or META last_time
        date = datetime.fromtimestamp(stamp / 1000, timezone.utc).isoformat(timespec="milliseconds")
        w.writerow([date, msg])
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

    def test_historical_log_date_matches_embedded_time(self):
        raw = batch()
        date = datetime.fromtimestamp(START / 1000, timezone.utc).isoformat(timespec="milliseconds").encode()
        self.assertIn(date, raw)
        for bad in (b"2026-01-01T00:00:00.001+00:00", b"2026-01-01T00:00:00.000", b"invalid", b""):
            with self.subTest(date=bad), self.assertRaisesRegex(ValueError, "historical log Date|Historical log Date"):
                combine([("bad.csv", raw.replace(date, bad, 1))])
        # An equivalent timestamp with an explicit non-UTC offset is valid.
        shifted = raw.replace(date, b"2026-01-01T03:00:00.000+03:00", 1)
        self.assertEqual(len(combine([("shifted.csv", shifted)])["rows"]), 3)

    def test_real_owner_filtered_export_is_rejected(self):
        root = Path(__file__).resolve().parents[2]
        raw = (root / "flutter_app/test/fixtures/tradingview/invalid/pine-logs-AHV10 (9).csv").read_bytes()
        self.assertEqual(hashlib.sha256(raw).hexdigest(),
                         "1f12657b81ee2cb78191805d0efe261d6a773cc66f03288a8c49641282bf17b1")
        messages = [r["Message"].split("|") for r in csv.DictReader(io.StringIO(raw.decode("utf-8")))]
        self.assertEqual(len(messages), 153)
        self.assertTrue(all(len(m) == 29 and m[0] == "AHV10_CAPTURE_V2" for m in messages))
        indexes = [int(m[1]) for m in messages]
        self.assertEqual((indexes[0], indexes[-1]), (32, 7984))
        self.assertEqual(sum(m[23] == "true" for m in messages), 113)
        self.assertEqual(sum(m[24] == "true" for m in messages), 40)
        self.assertTrue(all((m[23], m[24]) in (("true", "false"), ("false", "true")) for m in messages))
        with self.assertRaisesRegex(ValueError, "Missing final metadata"):
            combine([("owner-invalid.csv", raw)])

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
