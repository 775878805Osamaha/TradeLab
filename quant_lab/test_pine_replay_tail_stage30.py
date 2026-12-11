import gc
import unittest

from pine_replay_segment_acceptance import _seek_tail
from pine_replay_tail_profile import TailProbe


class ReplayTailTest(unittest.TestCase):
    def test_bound_does_not_filter_threshold_count(self):
        rows = [
            dict(wall_seconds=x, cpu_seconds=x / 2, kind="disk", processed=n, target=42)
            for n, x in enumerate([1.] * 20 + [0.01, 2.])
        ]
        result = _seek_tail(rows)
        self.assertEqual(result["at_least_one_second"], 21)
        self.assertEqual(len(result["top"]), 16)
        self.assertEqual([r["ordinal"] for r in result["top"][:3]], [22, 1, 2])
        self.assertNotIn("target", result["top"][0])

    def test_gc_is_timed_and_cleanup_restores_callbacks(self):
        probe = TailProbe()
        baseline = tuple(gc.callbacks)
        with probe.install():
            with probe.measure() as report:
                gc.collect(2)
            self.assertEqual(report["phases"]["gc_gen_2"]["calls"], 1)
            self.assertGreater(report["phases"]["gc_gen_2"]["thread_cpu_ns"], 0)
            self.assertGreaterEqual(report["unassigned_wall_ns"], 0)
        self.assertEqual(tuple(gc.callbacks), baseline)

    def test_exception_does_not_publish_or_leak_probe(self):
        probe = TailProbe()
        baseline = tuple(gc.callbacks)
        with self.assertRaises(InterruptedError), probe.install(), probe.measure():
            raise InterruptedError()
        self.assertEqual(tuple(gc.callbacks), baseline)
        self.assertIsNone(probe.row)
