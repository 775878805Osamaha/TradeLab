import tempfile
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import PineReplaySession, ReplayCancelled, ReplayScript
from pine_runtime import Bar


def session(store=None):
    bars = tuple(Bar(i*60000, (i+1)*60000, i+10, i+11, i+9, i+10, 1) for i in range(40))
    scripts = [ReplayScript("study", '''//@version=6
indicator("direct causal build")
plot(ta.ema(close, 8))
plot(chart.right_visible_bar_time)
''')]
    return PineReplaySession(bars, scripts, symbol="TEST:ETH", timeframe="1",
                             max_checkpoints=0, checkpoint_store=store)


class CheckpointHostIndexTests(unittest.TestCase):
    def test_isolated_precompute_reports_only_counts_and_restores_exact_closed_state(self):
        with tempfile.TemporaryDirectory() as d, ReplayCheckpointStore(d) as storage:
            writer = session(storage)
            before = writer.seek(4)
            writer.resume(now=1.0)
            progress = []
            result = writer.prepare_index([8, 16, 24, 32], authorized_through=32,
                                          progress=progress.append)
            self.assertEqual(result, progress[-1])
            self.assertEqual([item.through for item in progress], [8, 16, 24, 32])
            self.assertEqual([item.processed_bars for item in progress], [8, 16, 24, 32])
            self.assertEqual(writer.cursor, 4)
            self.assertTrue(writer.running)
            self.assertEqual(writer.seek(4).scripts, before.scripts)
            restored = session(storage).seek(24)
            self.assertEqual(restored.processed_bars, 0)
            self.assertEqual(restored.checkpoint_cursor, 24)
            self.assertEqual(restored.scripts, session().seek(24).scripts)
            candidate = session(storage)
            self.assertEqual(candidate.seek(28).scripts, session().seek(28).scripts)
            self.assertEqual(candidate.checkpoint_restore_status, ("disk", 0))

    def test_invalid_or_cancelled_prefix_does_not_advance_live_cursor(self):
        with tempfile.TemporaryDirectory() as d, ReplayCheckpointStore(d) as storage:
            writer = session(storage)
            writer.forward()
            with self.assertRaisesRegex(PineError, "authorized prefix"):
                writer.prepare_index([8, 12], authorized_through=10)
            entries = []
            with self.assertRaises(ReplayCancelled):
                writer.prepare_index([8, 12], authorized_through=12,
                                     cancelled=lambda: bool(entries), progress=entries.append)
            self.assertEqual([item.through for item in entries], [8])
            self.assertEqual(writer.cursor, 1)
            self.assertEqual(session(storage).seek(12).checkpoint_cursor, 8)
            self.assertEqual(session(storage).seek(7).processed_bars, 7)

    def test_resume_prefix_reuses_only_exact_verified_anchors_without_republishing_state(self):
        from pathlib import Path
        from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore

        plan = [8, 16, 24, 32]
        with tempfile.TemporaryDirectory() as d:
            with ReplayCheckpointSegmentStore(d, segment_span=32, binary_payload=True) as storage:
                builder = session(storage)
                before = builder.seek(4)
                progress = []
                with self.assertRaises(ReplayCancelled):
                    builder.prepare_index(plan, authorized_through=32, resume=True,
                                          cancelled=lambda: len(progress) == 2, progress=progress.append)
                self.assertEqual(builder.cursor, 4)
                self.assertEqual(builder.seek(4).scripts, before.scripts)
                self.assertEqual(storage.candidates(builder._provenance_digest(None), 32), (16, 8))
            with ReplayCheckpointSegmentStore(d, segment_span=32, binary_payload=True) as storage:
                resumed = session(storage)
                progress = []
                receipt = resumed.prepare_index(plan, authorized_through=32, resume=True,
                                                progress=progress.append)
                self.assertEqual((receipt.saved, receipt.reused, receipt.processed_bars), (4, 2, 16))
                self.assertGreater(receipt.bytes_written, 0)
                self.assertEqual([r.reused for r in progress], [1, 2, 2, 2])
                self.assertEqual([r.processed_bars for r in progress], [0, 0, 8, 16])
                self.assertEqual(resumed.cursor, 0)
                pack, = Path(d).glob("*.tlp")
                inode, digest = pack.stat().st_ino, pack.read_bytes()
                again = resumed.prepare_index(plan, authorized_through=32, resume=True)
                self.assertEqual((again.reused, again.processed_bars, again.bytes_written), (4, 0, 0))
                self.assertEqual(pack.stat().st_ino, inode)
                self.assertEqual(pack.read_bytes(), digest)
                for target in reversed(plan):
                    frame = resumed.seek(target)
                    self.assertEqual(frame.processed_bars, 0)
                    self.assertEqual(frame.scripts, session().seek(target).scripts)

    def test_resume_recomputes_damaged_nonbase_record_on_same_verified_prefix(self):
        from pathlib import Path
        from pine_replay_checkpoint_segments import _ENTRY, _PACK, ReplayCheckpointSegmentStore

        plan = [8, 16, 24, 32]
        with tempfile.TemporaryDirectory() as d, ReplayCheckpointSegmentStore(
            d, segment_span=32, binary_payload=True
        ) as storage:
            ctx = session(storage)
            ctx.prepare_index(plan, authorized_through=32)
            pack, = Path(d).glob("*.tlp")
            damaged = bytearray(pack.read_bytes())
            cursor, start, n = _ENTRY.unpack_from(damaged, _PACK.size + _ENTRY.size)
            self.assertEqual(cursor, 16)
            damaged[start+n-1] ^= 0x20
            pack.write_bytes(damaged)
            recovered = session(storage)
            receipt = recovered.prepare_index(plan, authorized_through=32, resume=True)
            self.assertEqual((receipt.saved, receipt.reused, receipt.processed_bars), (4, 3, 8))
            self.assertGreater(receipt.bytes_written, 0)
            self.assertEqual(recovered.cursor, 0)
            checked = recovered.seek(16)
            self.assertEqual((checked.checkpoint_cursor, checked.processed_bars), (16, 0))
            self.assertEqual(checked.scripts, session().seek(16).scripts)
