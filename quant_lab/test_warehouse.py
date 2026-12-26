import csv
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from dataclasses import replace

from market_data import load_dataset
from warehouse import DevelopmentApproval, Warehouse


@unittest.skipUnless(importlib.util.find_spec("duckdb") is not None, "optional DuckDB not installed")
class WarehouseTests(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        parent = Path(self.temp.name)
        self.root = parent / "archive"
        self.csv = parent / "btc.csv"
        self.manifest = parent / "manifest.json"
        self.begin = datetime(2025,1,26,tzinfo=timezone.utc)
        first = int(self.begin.timestamp())*1000
        with self.csv.open("w",newline="") as f:
            writer = csv.writer(f)
            for i in range(400):
                t=first+i*3_600_000
                writer.writerow([t,10,12,9,11,1,t+3_599_999,11,2,1,10,0])
        self.source_hash=sha256(self.csv.read_bytes()).hexdigest()
        self.manifest.write_text(json.dumps({"provider":"binance","symbol":"BTCUSDT","timeframe":"1h",
            "format":"binance_klines_csv","timestamp_unit":"ms","extracted_at":"2025-03-01T00:00:00Z",
            "sha256":self.source_hash}))
        self.approval=DevelopmentApproval(self.source_hash,sha256(self.manifest.read_bytes()).hexdigest(),500)
        self.warehouse=Warehouse(self.root)

    def publish(self, approval=None):
        return self.warehouse.publish_development(self.csv,self.manifest,approval=approval or self.approval)

    def test_closed_report_from_pinned_development_only(self):
        from datetime import timedelta
        receipt = self.publish()
        pins = {self.source_hash: receipt["receipt_sha256"]}
        now = self.begin + timedelta(hours=125, minutes=59)
        result = self.warehouse.closed_report(pins, as_of=now)
        self.assertEqual(result["frames"]["1h"]["bars"], 125)
        self.assertEqual(result["scope"], "research_only")
        with self.assertRaises(ValueError):
            self.warehouse.closed_report({self.source_hash: "a"*64}, as_of=now)

    def test_parquet_compression_partitioning_and_exact_round_trip(self):
        import duckdb
        receipt=self.publish()
        self.assertEqual([r["file"] for r in receipt["segments"]],["2025-01.parquet","2025-02.parquet"])
        self.assertEqual(sum(r["rows"] for r in receipt["segments"]),400)
        path=self.root / self.source_hash / receipt["segments"][0]["file"]
        with duckdb.connect() as db:
            self.assertEqual(db.execute("SELECT DISTINCT compression FROM parquet_metadata(?)",[str(path)]).fetchall(),
                             [("ZSTD",)])
        data=load_dataset(self.csv,self.manifest)
        self.assertEqual(self.warehouse.query(self.source_hash,expected_receipt_sha256=receipt["receipt_sha256"]),
                         [(b.time,b.close_time,b.open,b.high,b.low,b.close,b.volume) for b in data.bars])
        end=datetime(2025,2,1,3,tzinfo=timezone.utc)
        rows=self.warehouse.query(self.source_hash,start=datetime(2025,2,1,tzinfo=timezone.utc),end=end)
        self.assertEqual(len(rows),3)
        self.assertTrue(all(r[0].month==2 and r[0]<end for r in rows))

    def test_reject_holdout_shape_and_unapproved_manifest(self):
        with self.assertRaisesRegex(ValueError,"approved development"):
            self.publish(replace(self.approval,study_bars=2000))
        with self.assertRaisesRegex(ValueError,"approved development"):
            self.publish(replace(self.approval,manifest_sha256="0"*64))
        self.assertFalse((self.root/self.source_hash).exists())

    def test_concurrent_duplicate_publication_and_metadata_conflict(self):
        with ThreadPoolExecutor(max_workers=2) as pool:
            results=list(pool.map(lambda _:self.publish(),range(2)))
        self.assertEqual(results[0],results[1])
        self.assertEqual([p.name for p in self.root.iterdir() if p.is_dir()],[self.source_hash])
        # N=501 still has 400 development bars, but is a different preregistration.
        with self.assertRaisesRegex(ValueError,"different metadata"):
            self.publish(replace(self.approval,study_bars=501))

    def test_damaged_partition_and_pinned_receipt_fail_closed(self):
        receipt=self.publish()
        with self.assertRaisesRegex(ValueError,"receipt integrity"):
            self.warehouse.query(self.source_hash,expected_receipt_sha256="1"*64)
        f=self.root/self.source_hash/receipt["segments"][0]["file"]
        with f.open("ab") as h:
            h.write(b"corruption")
        with self.assertRaisesRegex(ValueError,"partition integrity"):
            self.warehouse.query(self.source_hash)
        with self.assertRaisesRegex(ValueError,"partition integrity"):
            self.publish()

    def test_crash_before_rename_leaves_no_visible_partial_version(self):
        with patch("warehouse._fsync", side_effect=OSError("simulated interrupted write")):
            with self.assertRaisesRegex(OSError,"interrupted write"):
                self.publish()
        self.assertFalse((self.root/self.source_hash).exists())
        self.assertEqual(self.publish()["source"]["bar_count"],400)

    def test_failed_audit_does_not_publish_any_version(self):
        self.csv.write_text("invalid input")
        with self.assertRaisesRegex(ValueError,"SHA-256"):
            self.publish()
        self.assertFalse((self.root/self.source_hash).exists())


if __name__=="__main__":
    unittest.main()
