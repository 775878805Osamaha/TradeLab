import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from hashlib import sha256

from history_engine.schema import Candle, SeriesKey, update_row_digest
from history_engine.deep_replay import DeepReplayCancelled, DeepReplayTimeline
from history_engine.sealed import CHUNK_ROWS, SealedHistory, seal_rows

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

    def test_cancelled_seek_never_decodes_the_previous_sealed_block(self):
        with self.open() as archive:
            original = archive._rows
            seen = []
            def checked(index, check_cancelled=None):
                block = original(index, check_cancelled)
                seen.append(index)
                return block
            archive._rows = checked
            at = (CHUNK_ROWS + 2) * FRAME  # The first block fixture has one gap.
            timeline = DeepReplayTimeline(archive, KEY, covered_through_ms=700 * FRAME)
            with self.assertRaises(DeepReplayCancelled):
                timeline.seek(at, cancelled=lambda: bool(seen))
            self.assertEqual(seen, [1])
            self.assertEqual(timeline.seek(at).rows[-1].end_ms, at)
            self.assertEqual(seen, [1, 1, 0])

    def test_empty_intersection_never_touches_a_compressed_block(self):
        with self.open() as archive, patch.object(archive, "_rows", wraps=archive._rows) as probe:
            for kwargs in (
                dict(from_open_ms=5 * FRAME, before_open_ms=5 * FRAME),
                dict(from_open_ms=5 * FRAME, before_open_ms=4 * FRAME),
                dict(from_open_ms=5 * FRAME, closed_at_ms=5 * FRAME),
                dict(closed_at_ms=FRAME - 1),
            ):
                self.assertEqual(tuple(archive.iter_rows(KEY, **kwargs)), ())
            probe.assert_not_called()

    def test_unaligned_window_reads_only_blocks_that_can_contain_eligible_opens(self):
        first_next_block = CHUNK_ROWS * FRAME
        with self.open() as archive, patch.object(archive, "_rows", wraps=archive._rows) as probe:
            cases = (
                # No grid open exists between the two bounds.
                (5 * FRAME + 1, 6 * FRAME, None, []),
                (5 * FRAME + 1, None, 7 * FRAME - 1, []),
                # The start is inside the last candle of block zero.
                (first_next_block - 1, first_next_block + 1, None, [1]),
                (first_next_block - 1, None, first_next_block + FRAME, [1]),
                # The exact grid start still authenticates both needed blocks.
                (first_next_block - FRAME, first_next_block + 1, None, [0, 1]),
            )
            for first, before, closed, blocks in cases:
                with self.subTest(first=first, before=before, closed=closed):
                    probe.reset_mock()
                    expected = [row for row in rows()
                                if row.open_ms >= first
                                and (before is None or row.open_ms < before)
                                and (closed is None or row.end_ms <= closed)]
                    self.assertEqual(list(archive.iter_rows(
                        KEY, from_open_ms=first, before_open_ms=before, closed_at_ms=closed)),
                        expected)
                    self.assertEqual([call.args[0] for call in probe.call_args_list], blocks)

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

    def test_cancel_during_manifest_validation_closes_owned_descriptor(self):
        from history_engine import sealed as module

        real_open = module.os.fdopen
        owned = []
        calls = 0

        def record(*args, **kwargs):
            stream = real_open(*args, **kwargs)
            owned.append(stream)
            return stream

        def cancel():
            nonlocal calls
            calls += 1
            if calls == 3:  # inside the authenticated partition index
                raise TimeoutError("same job deadline")

        with patch.object(module.os, "fdopen", side_effect=record):
            with self.assertRaisesRegex(TimeoutError, "same job deadline"):
                SealedHistory(
                    self.file, secret=SECRET, series=KEY,
                    expected_manifest_sha256=self.receipt.manifest_sha256,
                    check_cancelled=cancel,
                )
        self.assertEqual(len(owned), 1)
        self.assertTrue(owned[0].closed)

    def test_cancel_after_block_digest_prevents_decode_and_row_publication(self):
        calls = 0

        def cancel():
            nonlocal calls
            calls += 1
            if calls == 2:  # after hashing the compressed block
                raise TimeoutError("same job deadline")

        with self.open() as archive, patch(
            "history_engine.sealed.zlib.decompressobj",
            side_effect=AssertionError("must not decode on cancellation"),
        ):
            with self.assertRaisesRegex(TimeoutError, "same job deadline"):
                next(archive.iter_rows(KEY, check_cancelled=cancel))
        self.assertEqual(calls, 2)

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
