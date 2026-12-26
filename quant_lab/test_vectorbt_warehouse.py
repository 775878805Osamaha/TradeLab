"""Offline tests with actual DuckDB and VectorBT, never a stub engine."""
import hashlib
from importlib.util import find_spec
import io
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
import zipfile

from market_data import load_dataset
from vectorbt_screen import screen, warehouse_screen
from warehouse import DevelopmentApproval, Warehouse

PIN = "e7f2aaa5396a8062a57ab29ce9fab2d76b2c84ec58815d4ab7b3fe16f78c7118"


def prepare(root, archive):
    """Use one public January partition; no separate validation data is mounted."""
    raw = Path(archive).read_bytes()
    if hashlib.sha256(raw).hexdigest() != PIN:
        raise ValueError("unexpected public Binance BTCUSDT January archive")
    with zipfile.ZipFile(io.BytesIO(raw)) as zipped:
        candles = zipped.read("BTCUSDT-1h-2025-01.csv")
    csv, manifest = root / "btc.csv", root / "manifest.json"
    csv.write_bytes(candles)
    source_sha = hashlib.sha256(candles).hexdigest()
    manifest.write_text(json.dumps({
        "provider": "binance", "symbol": "BTCUSDT", "timeframe": "1h",
        "format": "binance_klines_csv", "timestamp_unit": "us",
        "source_uri": "https://data.binance.vision/data/spot/monthly/klines/BTCUSDT/1h/BTCUSDT-1h-2025-01.zip",
        "extracted_at": "2025-02-01T00:00:00Z", "sha256": source_sha,
    }), encoding="utf-8")
    return csv, manifest, DevelopmentApproval(
        source_sha, hashlib.sha256(manifest.read_bytes()).hexdigest(), 930)


class ComparisonPins(unittest.TestCase):
    def test_missing_pin_and_oversized_study_fail_before_read(self):
        args = dict(development_sha256="a"*64, manifest_sha256="b"*64,
                    receipt_sha256="c"*64, study_bars=930)
        for key in ("development_sha256", "manifest_sha256", "receipt_sha256"):
            with self.subTest(pin=key), self.assertRaisesRegex(ValueError, "owner pins"):
                warehouse_screen(None, **{**args, key: ""})
        with self.assertRaisesRegex(ValueError, "capped"):
            warehouse_screen(None, **{**args, "study_bars": 5002})


@unittest.skipUnless(find_spec("duckdb") and find_spec("vectorbt"),
                     "optional isolated DuckDB and VectorBT profile")
@unittest.skipUnless(os.environ.get("TRADELAB_PUBLIC_BTC_ARCHIVE"),
                     "optional exact public Binance archive")
class PublicComparison(unittest.TestCase):
    def setUp(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        self.csv, self.manifest, self.approval = prepare(
            root, os.environ["TRADELAB_PUBLIC_BTC_ARCHIVE"])
        self.warehouse = Warehouse(root / "warehouse")
        self.receipt = self.warehouse.publish_development(
            self.csv, self.manifest, approval=self.approval)
        self.args = dict(development_sha256=self.approval.csv_sha256,
                         manifest_sha256=self.approval.manifest_sha256,
                         receipt_sha256=self.receipt["receipt_sha256"],
                         study_bars=self.approval.study_bars)

    def test_real_data_same_policy_same_results_as_csv_and_independent_model(self):
        csv = screen(load_dataset(self.csv, self.manifest),
                     study_bars=930, development_sha256=self.approval.csv_sha256)
        # A warehouse report must not fall back to the CSV.
        self.csv.unlink()
        self.manifest.unlink()
        parquet = warehouse_screen(self.warehouse, **self.args)
        self.assertEqual(parquet.pop("warehouse_input")["read_bars"], 744)
        for result in (csv, parquet):
            result.pop("elapsed_s_excluding_imports")
        self.assertEqual(parquet, csv)
        self.assertEqual(parquet["screened_configurations"], 800)
        self.assertEqual(parquet["train_bars"], 558)
        self.assertEqual(parquet["comparison"]["status_counts"], {"matched": 800})
        self.assertEqual(parquet["comparison"]["matched_order_events"], 29086)
        self.assertEqual(parquet["comparison"]["matched_equity_observations"], 446400)
        self.assertFalse(parquet["routing_allowed"])
        self.assertFalse(parquet["final_holdout_opened"])

    def test_changed_manifest_pin_or_parquet_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "metadata differs"):
            warehouse_screen(self.warehouse,
                             **{**self.args, "manifest_sha256": "d"*64})
        with self.assertRaisesRegex(ValueError, "receipt integrity"):
            warehouse_screen(self.warehouse,
                             **{**self.args, "receipt_sha256": "d"*64})
        file = (self.warehouse.root / self.approval.csv_sha256
                / self.receipt["segments"][0]["file"])
        with file.open("ab") as out:
            out.write(b"corrupt")
        with self.assertRaisesRegex(ValueError, "partition integrity"):
            warehouse_screen(self.warehouse, **self.args)
