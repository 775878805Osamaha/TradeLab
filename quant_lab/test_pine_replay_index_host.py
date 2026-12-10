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
