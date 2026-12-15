import hashlib
import importlib.util
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest

from history_engine.exchange import export_part, import_part


KEY = SimpleNamespace(provider="binance", venue="spot", symbol="BTCUSDT", timeframe_ms=60000)
OTHER = SimpleNamespace(provider="ctrader", venue="demo-broker", symbol="BTCUSDT", timeframe_ms=60000)
ROWS = [
    (60000, 120000, "1.000000009", "2", "1", "1.5000000001", "0.0000000021"),
    (180000, 240000, "1", "2", "1", "2", None),
]


class Sink:
    def ingest(self, key, rows, *, provenance_id, sha256, allow_gaps):
        result = tuple(rows)
        self.committed = (key, result, provenance_id, sha256, allow_gaps)
        return result


class HistoricalExchangeTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.sink = Sink()

    def roundtrip(self, suffix):
        path = self.base / ("history." + suffix)
        stats = export_part(KEY, iter(ROWS), path)
        self.assertEqual(stats["rows"], 2)
        self.assertEqual(stats["sha256"], hashlib.sha256(path.read_bytes()).hexdigest())
        metadata = {"part_id": "local-test", "sha256": stats["sha256"]}
        self.assertEqual(import_part(self.sink, KEY, path, **metadata, allow_gaps=True), tuple(ROWS))
        self.assertTrue(self.sink.committed[-1])
        with self.assertRaisesRegex(ValueError, "different source"):
            import_part(Sink(), OTHER, path, **metadata)
        with self.assertRaises(FileExistsError):
            export_part(KEY, ROWS, path)
        self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(), stats["sha256"])

    def test_csv_roundtrip_preserves_precision_unknown_volume_and_gaps(self):
        self.roundtrip("csv")

    @unittest.skipUnless(importlib.util.find_spec("duckdb"), "optional parquet engine not installed")
    def test_parquet_roundtrip_keeps_text_decimals_without_binary_float(self):
        self.roundtrip("parquet")

    def test_bad_checksum_or_duplicate_blocks_before_commit(self):
        path = self.base / "history.csv"
        receipt = export_part(KEY, ROWS, path)
        initial = path.read_bytes()
        path.write_bytes(initial + initial.splitlines(keepends=True)[-1])
        with self.assertRaisesRegex(ValueError, "checksum"):
            import_part(self.sink, KEY, path, part_id="bad", sha256=receipt["sha256"])
        with self.assertRaisesRegex(ValueError, "ordered"):
            import_part(self.sink, KEY, path, part_id="bad",
                        sha256=hashlib.sha256(path.read_bytes()).hexdigest())
        self.assertFalse(hasattr(self.sink, "committed"))

    def test_unordered_export_is_atomic_and_canonical(self):
        path = self.base / "history.csv"
        with self.assertRaisesRegex(ValueError, "ordered"):
            export_part(KEY, reversed(ROWS), path)
        self.assertFalse(path.exists())
        self.assertFalse(path.with_name("history.csv.reserving").exists())
        bad = (*ROWS[0][:2], "1e-9", *ROWS[0][3:])
        with self.assertRaisesRegex(ValueError, "canonical"):
            export_part(KEY, [bad], path)
        self.assertFalse(path.exists())

    def test_exchange_uses_the_store_ohlc_and_timestamp_rules(self):
        path = self.base / "history.csv"
        export_part(KEY, ROWS, path)
        header = path.read_bytes().splitlines(keepends=True)[0]
        path.unlink()
        bad_rows = [
            ((120000, 180000, "4", "3", "2", "4", None), "history_ohlc"),
            ((300000000000000, 300000000060000, "1", "2", "1", "2", None),
             "history_timestamp"),
        ]
        for row, reason in bad_rows:
            with self.subTest(reason=reason):
                path = self.base / f"{reason}.csv"
                with self.assertRaisesRegex(ValueError, reason):
                    export_part(KEY, [ROWS[0], row], path)
                self.assertFalse(path.exists())
                self.assertFalse(path.with_name(path.name + ".reserving").exists())
                payload = header + (",".join(map(str, [
                    "binance", "spot", "BTCUSDT", 60000, *row[:-1], "",
                ])) + "\n").encode()
                path.write_bytes(payload)
                with self.assertRaisesRegex(ValueError, reason):
                    import_part(self.sink, KEY, path, part_id="invalid",
                                sha256=hashlib.sha256(payload).hexdigest())
                self.assertFalse(hasattr(self.sink, "committed"))
                path.unlink()

    def test_symlink_is_rejected_on_platforms_with_nofollow(self):
        path = self.base / "history.csv"
        stats = export_part(KEY, ROWS, path)
        link = self.base / "alias.csv"
        link.symlink_to(path)
        with self.assertRaises(OSError):
            import_part(self.sink, KEY, link, part_id="alias", sha256=stats["sha256"])


if __name__ == "__main__":
    unittest.main()
