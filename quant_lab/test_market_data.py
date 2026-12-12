import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

from market_data import BINANCE_FORMAT, NORMALIZED_FORMAT, load_dataset, write_receipt

BASE = 1735689600000000
MINUTE = 60000000


class MarketDataTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.csv = self.root / "bars.csv"
        self.config = self.root / "manifest.json"
        self.receipt = self.root / "receipt.json"

    def fixture(self, rows, options=None):
        self.csv.write_bytes(rows.encode("utf-8"))
        m = dict(provider="binance", symbol="BTCUSDT", timeframe="1m",
                 extracted_at="2025-01-01T00:05:00Z", format=BINANCE_FORMAT,
                 timestamp_unit="us", sha256=hashlib.sha256(self.csv.read_bytes()).hexdigest())
        m.update(options or {})
        self.config.write_text(json.dumps(m), encoding="utf-8")
        return m

    def native(self, i, *, op="100.00", high="102.00", low="99.00", c="101.00",
               end_delta=0, divisor=1):
        t = BASE + i * MINUTE
        return ",".join(
            map(str, [t // divisor, op, high, low, c, "12.45",
                      (t + MINUTE) // divisor - 1 + end_delta, "321", 2, "3", "4", 0])
        ) + "\n"

    def test_native_microseconds_and_exact_blob_receipt(self):
        m = self.fixture(self.native(0) + self.native(1), {"tick_size": "0.01"})
        data = load_dataset(self.csv, self.config)
        self.assertEqual(data.bars[0].time, datetime(2025, 1, 1, tzinfo=timezone.utc))
        self.assertEqual(data.bars[0].close_time, data.bars[1].time)
        self.assertEqual(data.receipt["sha256"], m["sha256"])
        self.assertEqual(data.receipt["manifest_sha256"],
                         hashlib.sha256(self.config.read_bytes()).hexdigest())
        self.assertEqual(data.receipt["gaps_filled"], 0)
        self.assertFalse(data.receipt["spread_available"])
        self.assertEqual(data.receipt["scope"]["volume_basis"], "base_asset")
        write_receipt(data, self.receipt)
        self.assertEqual(json.loads(self.receipt.read_text()), data.receipt)
        with self.assertRaises(FileExistsError):
            write_receipt(data, self.receipt)

    def test_millisecond_close_is_inclusive_in_source_exclusive_in_model(self):
        self.fixture(self.native(0, divisor=1000), {"timestamp_unit": "ms"})
        data = load_dataset(self.csv, self.config)
        self.assertEqual(data.receipt["last_close_exclusive"], "2025-01-01T00:01:00Z")

    def test_refuses_changed_bytes_even_when_semantically_equivalent(self):
        self.fixture(self.native(0))
        self.csv.write_bytes(self.csv.read_bytes().replace(b"100.00", b"100.0"))
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            load_dataset(self.csv, self.config)

    def test_rejects_unclosed_invalid_gap_duplicate_wrong_unit_and_wrong_tick(self):
        cases = [
            (self.native(5), {}, "unclosed"),
            (self.native(0, end_delta=1), {}, "open/close timestamps"),
            (self.native(0) + self.native(2), {}, "gap"),
            (self.native(0) + self.native(0), {}, "duplicate"),
            (self.native(1) + self.native(0), {}, "out-of-order"),
            (self.native(0), {"timestamp_unit": "ms"}, "open/close"),
            (self.native(0, high="100.5"), {}, "OHLC bounds"),
            (self.native(0, c="NaN"), {}, "finite"),
            (self.native(0, op="100.001"), {"tick_size": ".01"}, "decimal string"),
            (self.native(0, op="100.001"), {"tick_size": "0.01"}, "tick_size"),
        ]
        for csv, fields, reason in cases:
            with self.subTest(fields=fields, reason=reason):
                self.fixture(csv, fields)
                with self.assertRaisesRegex(ValueError, reason):
                    load_dataset(self.csv, self.config)

    def test_scope_blocks_wrong_archive_futures_and_nonprovider(self):
        for fields, reason in [
            ({"provider": "yahoo"}, "only binance"),
            ({"source_uri": "https://data.binance.vision/data/futures/um/BTCUSDT.zip"}, "archive URI"),
            ({"source_uri": "https://example.com/BTCUSDT.zip"}, "recognized Binance"),
            ({"source_uri": "https://data.binance.vision/?token=secret"}, "without credentials"),
            ({"source_uri": "https://data.binance.vision/data/spot/monthly/klines/BTCUSDT/1m/BTCUSDT-1m-2025-01.zip"},
             "incomplete or mismatched"),
            ({"account_token": "ignored"}, "unknown manifest"),
        ]:
            with self.subTest(reason=reason):
                self.fixture(self.native(0), fields)
                with self.assertRaisesRegex(ValueError, reason):
                    load_dataset(self.csv, self.config)

    def ctrader(self, *, sessions=None):
        return dict(provider="ctrader", symbol="XAUUSD", timeframe="1m", tick_size="0.01",
                    format=NORMALIZED_FORMAT, server="broker.demo", account_scope="pseudonym-1",
                    symbol_id="100", price_basis="bid", contract_size="100",
                    sessions=sessions or [
                        ["2024-12-31T23:58:00Z", "2025-01-01T00:00:00Z"],
                        ["2025-01-01T00:02:00Z", "2025-01-01T00:03:00Z"],
                    ])

    def normalized(self):
        return ("timestamp,close_time,open,high,low,close,volume\n"
                "2025-01-01T02:58:00+03:00,2024-12-31T23:59:00Z,2000,2001,1999,2000,5\n"
                "2024-12-31T23:59:00Z,2025-01-01T00:00:00Z,2002,2003,2001,2002,4\n"
                "2025-01-01T00:02:00Z,2025-01-01T00:03:00Z,2004,2005,2003,2004,7\n")

    def cfixture(self, data, fields):
        self.fixture(data, fields)
        m = json.loads(self.config.read_text())
        del m["timestamp_unit"]
        self.config.write_text(json.dumps(m))

    def test_ctrader_session_gaps_allowed_only_as_declared(self):
        self.cfixture(self.normalized(), self.ctrader())
        data = load_dataset(self.csv, self.config)
        self.assertEqual(len(data.bars), 3)
        self.assertEqual(data.receipt["first_open"], "2024-12-31T23:58:00Z")
        self.assertEqual(data.receipt["scope"]["volume_basis"], "ticks")
        self.assertEqual(data.receipt["scope"]["account_scope"], "pseudonym-1")
        self.assertEqual(data.receipt["price_basis"], "bid")

        self.cfixture(self.normalized(), self.ctrader(
            sessions=[["2024-12-31T23:58:00Z", "2025-01-01T00:03:00Z"]]))
        with self.assertRaisesRegex(ValueError, "gap"):
            load_dataset(self.csv, self.config)

        self.cfixture("\n".join(self.normalized().splitlines()[:-1]) + "\n", self.ctrader())
        with self.assertRaisesRegex(ValueError, "incomplete"):
            load_dataset(self.csv, self.config)

    def test_rejects_ctrader_bad_session_fraction_ticks_and_scope(self):
        for csv, fields, reason in [
            (self.normalized().replace(",2000,5", ",2000,5.3"), self.ctrader(), "integral"),
            (self.normalized(), {**self.ctrader(), "account_scope": None}, "account_scope"),
            (self.normalized(), {**self.ctrader(), "symbol_id": None}, "symbol_id"),
            (self.normalized(), {**self.ctrader(), "price_basis": None}, "price_basis"),
            (self.normalized(), {**self.ctrader(), "sessions": [
                ["2024-12-31T23:58:00Z", "2025-01-01T00:02:00Z"],
                ["2025-01-01T00:01:00Z", "2025-01-01T00:03:00Z"],
            ]}, "overlap"),
        ]:
            with self.subTest(reason=reason):
                self.cfixture(csv, fields)
                with self.assertRaisesRegex(ValueError, reason):
                    load_dataset(self.csv, self.config)

    def test_cli_produces_receipt_and_refuses_overwrite(self):
        self.fixture(self.native(0))
        command = [sys.executable, str(Path(__file__).with_name("market_data.py")),
                   str(self.csv), str(self.config), "--receipt", str(self.receipt)]
        subprocess.run(command, check=True, capture_output=True)
        old = self.receipt.read_bytes()
        self.assertEqual(json.loads(old)["bar_count"], 1)
        result = subprocess.run(command, check=False, capture_output=True)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(self.receipt.read_bytes(), old)


if __name__ == "__main__":
    unittest.main()
