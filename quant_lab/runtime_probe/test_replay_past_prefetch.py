from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch

from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from pine_replay_session import PineReplaySession, ReplayCancelled, ReplayScript
from pine_runtime import Bar
from runtime_probe.replay_past_prefetch import predict, prefetch_backward

SCRIPT = '//@version=6\nindicator("prefetch witness")\nplot(ta.ema(close,3))'


def normal(store, max_checkpoints):
    rows = [Bar(i*60000, (i+1)*60000, i+1, i+1, i+1, i+1, 10) for i in range(64)]
    return PineReplaySession(rows, [ReplayScript('a', SCRIPT)], symbol='X:A',
                             timeframe='1', stride=8, max_checkpoints=max_checkpoints,
                             checkpoint_store=store)


class ReplayPrefetchTest(TestCase):
    def test_prediction_only_uses_past_positions(self):
        self.assertIsNone(predict(2, 4))
        self.assertIsNone(predict(4, 4))
        self.assertIsNone(predict(9, 1))
        self.assertEqual(predict(40, 26), 12)
        self.assertEqual(predict(100_000, 12), 1)

    def test_authenticated_past_restore_never_moves_visible_cursor_and_is_exact(self):
        with TemporaryDirectory() as d, ReplayCheckpointSegmentStore(d, segment_span=8) as disk:
            lab = normal(disk, 0)
            lab.prepare_index([8, 16, 24, 40], authorized_through=40)
            user = normal(disk, 2)
            last = user.seek(40)
            self.assertEqual(last.cursor, 40)
            with patch("pine_runtime.PineRuntime.step", side_effect=AssertionError("no new bars")):
                warm = prefetch_backward(user, 64)
            self.assertTrue(warm.admitted)
            self.assertEqual((warm.predicted, warm.anchor, user.cursor), (16, 16, 40))
            self.assertEqual(user.seek(16).scripts, lab.seek(16).scripts)
            self.assertEqual(user.checkpoint_restore_status[0], "memory")
            self.assertLessEqual(user.checkpoint_cache[1], user.checkpoint_cache[2])

    def test_cancel_or_no_capacity_does_not_publish_candidate(self):
        with TemporaryDirectory() as d, ReplayCheckpointSegmentStore(d, segment_span=8) as disk:
            lab = normal(disk, 0)
            lab.prepare_index([8, 16, 24, 40], authorized_through=40)
            self.assertFalse(prefetch_backward(lab, 64).admitted)
            user = normal(disk, 2)
            user.seek(40)
            with self.assertRaises(ReplayCancelled):
                prefetch_backward(user, 64, cancelled=lambda: True)
            self.assertEqual((user.cursor, user.checkpoint_cache[0]), (40, 0))
