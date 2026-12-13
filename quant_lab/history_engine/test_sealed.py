import os
from pathlib import Path
import tempfile
import unittest
from hashlib import sha256

from history_engine.schema import Candle, SeriesKey, update_row_digest
from history_engine.sealed import SealedHistory, seal_rows

FRAME = 60000
KEY = SeriesKey("binance", "BTCUSDT", FRAME)
SECRET = bytes(range(32))   # public synthetic test key, never used for any mount
SOURCE = "a" * 64


def rows():
    for i in range(700):
        if i != 137:
            yield Candle(i*FRAME, (i+1)*FRAME, "2", "4", "1", "3.00000000001", "0.02")


class SealedArchiveTest(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.file = Path(d.name) / "history.tlh"
        self.receipt = seal_rows(self.file, secret=SECRET, series=KEY,
                                 rows=rows(), source_receipt_sha256=SOURCE)

    def open(self):
        return SealedHistory(self.file, secret=SECRET, series=KEY,
                             expected_manifest_sha256=self.receipt.manifest_sha256)

    def test_seek_exact_prefix_across_actual_gap_and_independent_full_hash(self):
        with self.open() as archive:
            self.assertEqual(archive.coverage.gaps, 1)
            closed = 139*FRAME
            page = archive.read_page(KEY, limit=128, closed_at_ms=closed)
            self.assertEqual(page.rows[-1].end_ms,closed)
            self.assertEqual(len(page.rows),128)
            self.assertTrue(page.has_more)
            older = archive.read_page(KEY, limit=128, closed_at_ms=closed,
                                      before_open_ms=page.next_before_open_ms)
            expected = [candle for candle in rows() if candle.end_ms <= closed]
            self.assertEqual(older.rows + page.rows, tuple(expected))
            self.assertEqual(list(archive.iter_rows(KEY)),list(rows()))
            digest = sha256()
            for row in archive.iter_rows(KEY):
                update_row_digest(digest,row)
            self.assertEqual(digest.hexdigest(), self.receipt.row_sha256)
            self.assertEqual(archive.source_receipt_sha256,SOURCE)

    def test_key_series_manifest_and_tampering_fail_closed(self):
        wrong = SeriesKey("binance","ETHUSDT",FRAME)
        for secret,key,pin in ((b"x"*32,KEY,self.receipt.manifest_sha256),
                               (SECRET,KEY,"b"*64),
                               (SECRET,wrong,self.receipt.manifest_sha256)):
            with self.assertRaises(ValueError):
                SealedHistory(self.file,secret=secret,series=key,expected_manifest_sha256=pin)
        with self.file.open("r+b") as target:
            byte = target.read(1)
            target.seek(0)
            target.write(bytes([byte[0]^1]))
        with self.open() as archive:
            # A disjoint time seek does not need to open an unrelated block.
            self.assertEqual(len(archive.read_page(KEY, limit=1).rows),1)
            with self.assertRaisesRegex(ValueError,"corrupt_data"):
                next(archive.iter_rows(KEY))

    def test_incomplete_order_never_replaces_existing_and_private_mode(self):
        with self.assertRaisesRegex(ValueError,"exists"):
            seal_rows(self.file, secret=SECRET, series=KEY, rows=rows(),
                      source_receipt_sha256=SOURCE)
        broken = self.file.with_name("broken.tlh")
        with self.assertRaisesRegex(ValueError,"order"):
            seal_rows(broken, secret=SECRET,series=KEY,rows=reversed(tuple(rows())),
                      source_receipt_sha256=SOURCE)
        self.assertFalse(broken.exists())
        os.chmod(self.file,0o644)
        with self.assertRaisesRegex(ValueError,"seal_file"):
            self.open()

if __name__ == "__main__":
    unittest.main()
