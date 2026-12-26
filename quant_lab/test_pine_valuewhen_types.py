"""Synthetic Pine type, realtime rollback and durable Replay witnesses."""
import unittest
from tempfile import TemporaryDirectory

from pine_primitives import PineColor
from pine_runtime import PineError, PineRuntime
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from test_pine_runtime import bar,script
from test_pine_replay_session import create


class ValueWhenTypes(unittest.TestCase):
    def test_inferred_int_preserves_timestamp_and_exact_large_integer(self):
        p = PineRuntime(script("""
epoch = ta.valuewhen(close>open, time, 0)
sample = ta.valuewhen(close>open, 9007199254740993, 0)
plot(epoch)
plot(sample == 9007199254740993 ? 1 : 0)
"""))
        first = p.step(bar(0))
        self.assertIsNone(first.plots[0][1])
        self.assertEqual(p.types["sample"], "int")
        self.assertEqual(p.types["epoch"], "int")
        self.assertEqual(p.step(bar(1, close=11)).plots,
                         (("Plot", 60000), ("Plot", 1)))

    def test_v5_missing_bool_distinct_from_false_and_numeric_condition(self):
        p = PineRuntime(script("""
previous = ta.valuewhen(bar_index, close>open, 1)
plot(na(previous) ? -1 : previous ? 1 : 0)
""").replace("//@version=6", "//@version=5"))
        got = [p.step(bar(i, close=close)).plots[0][1]
               for i, close in enumerate((10, 11, 10, 11))]
        self.assertEqual(got, [-1, -1, 1, 0])
        with self.assertRaisesRegex(PineError, "expected bool"):
            PineRuntime(script("plot(ta.valuewhen(bar_index,close,0))")).step(bar(0))

    def test_v6_false_before_match_and_true_intrabar_not_committed(self):
        p = PineRuntime(script("""
prior = ta.valuewhen(close>open, close>open, 0)
plot(prior ? 1 : 0)
"""))
        self.assertEqual(p.step(bar(0)).plots[0][1], 0)
        self.assertEqual(p.step(bar(1, close=11), mode="realtime", confirmed=False).plots[0][1], 1)
        self.assertEqual(p.step(bar(1), mode="realtime", confirmed=True).plots[0][1], 0)
        self.assertEqual(p.step(bar(2)).plots[0][1], 0)

    def test_inferred_color_and_authenticated_disk_resume(self):
        source = script("""
value = ta.valuewhen(bar_index%3==1, bar_index%2==0 ? #00BCD480 : color.white, 1)
plot(na(value) ? -1 : color.r(value))
plot(na(value[1]) ? -1 : color.r(value[1]))
""")
        prices = [bar(i) for i in range(36)]
        p = PineRuntime(source)
        self.assertEqual([p.step(b).plots[0][1] for b in prices[:8]],
                         [-1, -1, -1, -1, 255, 255, 255, 0])
        self.assertEqual(p.history["value"][-1], PineColor(0,188,212,128))
        with TemporaryDirectory() as root, ReplayCheckpointStore(root) as store:
            traces = (ReplayScript("valuewhen", source),)
            a = create(prices, traces, checkpoint_store=store, max_checkpoints=0)
            checkpoint = a.seek(19)
            self.assertGreater(a.persist_checkpoint(), 0)
            baseline = a.seek(32)
            b = create(prices, traces, checkpoint_store=store, max_checkpoints=0)
            restored = b.seek(19)
            self.assertEqual((restored.processed_bars, restored.scripts), (0, checkpoint.scripts))
            self.assertEqual(b.checkpoint_restore_status, ("disk", 0))
            self.assertEqual(b.seek(32).scripts, baseline.scripts)
