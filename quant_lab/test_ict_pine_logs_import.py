"""Protocol tests, not CantoLab reference data."""
import csv
import io
import unittest

from engine_compare import TraceError
from ict_pine_logs_import import normalize


class PineLogsImportTest(unittest.TestCase):
    def setUp(self):
        self.metadata = dict(model="forever", symbol="BINANCE:BTCUSDT", timeframe="5m",
                             settings_sha256="a"*64, inputs_sha256="b"*64, features=["FVG"],
                             start_utc="2025-12-01T00:00:00Z", end_utc_exclusive="2025-12-01T00:10:00Z")
        self.rows = [
            ("2025-12-01T00:00:00.000-00:00",
             "OMXICT1|forever|BINANCE:BTCUSDT|5m|1764547200000|1764547500000|"),
            ("2025-12-01T00:05:00Z",
             "OMXICT1|forever|BINANCE:BTCUSDT|5m|1764547500000|1764547800000|"
             "FVG,bullish,1764547200000,9.5,12;FVG,bearish,1764547200000,9,10"),
        ]

    def normalize(self):
        stream = io.StringIO()
        writer = csv.writer(stream)
        writer.writerow(("Date", "Message"))
        writer.writerows(self.rows)
        return normalize(stream.getvalue().encode("utf-8-sig"), self.metadata)

    def test_normalize_multiple_and_empty_events(self):
        trace = self.normalize()
        self.assertEqual(len(trace["candles"]), 2)
        self.assertEqual(trace["candles"][0]["events"], [])
        event = trace["candles"][1]["events"][0]
        self.assertEqual(event["confirmed_at"], "2025-12-01T00:10:00.000000Z")
        self.assertEqual(event["anchor_at"], "2025-12-01T00:00:00.000000Z")
        self.assertEqual(event["low"], "9.5")
        self.assertEqual(len(trace["candles"][1]["events"]), 2)

    def test_wrong_symbol_in_log_fails(self):
        date, message = self.rows[1]
        self.rows[1] = date, message.replace("BTCUSDT", "ETHUSDT")
        with self.assertRaisesRegex(TraceError, "scope"):
            self.normalize()

    def test_shifted_historical_envelope_fails(self):
        _, message = self.rows[1]
        self.rows[1] = "2025-12-01T00:06:00Z", message
        with self.assertRaisesRegex(TraceError, "historical candle"):
            self.normalize()

    def test_named_gap_and_missing_tail_fail(self):
        row = self.rows.pop(0)
        with self.assertRaisesRegex(TraceError, "missing"):
            self.normalize()
        self.rows = [row]
        with self.assertRaisesRegex(TraceError, "truncated"):
            self.normalize()

    def test_duplicate_fails(self):
        self.rows.insert(1, self.rows[0])
        with self.assertRaisesRegex(TraceError, "duplicate"):
            self.normalize()

    def test_wrong_window_alignment_fails(self):
        self.metadata["end_utc_exclusive"] = "2025-12-01T00:08:00Z"
        with self.assertRaisesRegex(TraceError, "aligned"):
            self.normalize()

    def test_placeholder_digest_fails(self):
        self.metadata["settings_sha256"] = "TO_FILL"
        with self.assertRaisesRegex(TraceError, "SHA-256"):
            self.normalize()
