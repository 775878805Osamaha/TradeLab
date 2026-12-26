"""A missing observation cannot change a lower-frame expression's type."""
from tempfile import TemporaryDirectory
import unittest

from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineRuntime
from test_pine_replay_session import create

MIN = 60_000
HALF = MIN // 2
PEER = ("X:B", "30S")


def bar(i, width=MIN, price=10):
    return Bar(i * width, (i + 1) * width, price, price, price, price, 1)


def script(version):
    return f'''//@version={version}
indicator("Causal boolean intrabars")
[starts, firsts] = request.security_lower_tf(
    "X:B", "30S", [timeframe.change("2"), na(close[1])],
    ignore_invalid_symbol=true)
array<bool> phase = starts
array<bool> initial = firsts
plot(array.size(phase), "count")
plot(array.size(initial), "same count")
plot(array.size(phase) > 0 ? (array.get(phase, 0) ? 1 : 0) : -1, "boundary")
plot(array.size(initial) > 0 ? (array.get(initial, 0) ? 1 : 0) : -1, "initial")
'''


def drive(version, main, feed, mode):
    vm = PineRuntime(script(version), chart_symbol="X:A", chart_timeframe="1", feeds=feed)
    return [tuple(v for _, v in vm.step(row, mode=mode).plots) for row in main]


class LowerBoolGapTests(unittest.TestCase):
    def test_empty_null_types_and_poisoned_future(self):
        main = [bar(i) for i in range(5)]
        source = [bar(i, HALF) for i in (2, 3, 6, 7, 8, 9)]
        expected = [(0, 0, -1, -1), (2, 2, 0, 1), (0, 0, -1, -1),
                    (2, 2, 1, 0), (2, 2, 1, 0)]
        for version in (5, 6):
            for mode in ("historical", "replay"):
                with self.subTest(version=version, mode=mode):
                    self.assertEqual(drive(version, main, {}, mode), [(0, 0, -1, -1)] * 5)
                    self.assertEqual(drive(version, main, {PEER: source}, mode), expected)
                    for i, current in enumerate(main):
                        seen = [r for r in source if r.time_close <= current.time_close]
                        poison = bar((i + 1) * 2, HALF, price=100_000_000)
                        self.assertEqual(
                            drive(version, main[:i + 1], {PEER: seen + [poison]}, mode),
                            expected[:i + 1],
                        )

    def test_rewind_and_disk_resume_keep_boolean_arrays(self):
        main = tuple(bar(i) for i in range(40))
        source = [bar(i, HALF) for i in range(10, 80) if i not in (24, 25)]
        for version in (5, 6):
            scripts = (ReplayScript("bool intrabars", script(version), {"feeds": {PEER: source}}),)
            with self.subTest(version=version), TemporaryDirectory() as root:
                solo = create(main, scripts)
                expected = solo.seek(34).scripts
                gap = solo.seek(13).scripts
                self.assertEqual(dict(gap[0][1].plots)["count"], 0)
                self.assertEqual(solo.seek(34).scripts, expected)
                with ReplayCheckpointStore(root) as store:
                    session = create(main, scripts, checkpoint_store=store, max_checkpoints=0)
                    session.seek(22)
                    self.assertGreater(session.persist_checkpoint(), 0)
                with ReplayCheckpointStore(root) as store:
                    restored = create(main, scripts, checkpoint_store=store, max_checkpoints=0)
                    self.assertEqual(restored.seek(22).processed_bars, 0)
                    self.assertEqual(restored.checkpoint_restore_status, ("disk", 0))
                    self.assertEqual(restored.seek(34).scripts, expected)


if __name__ == "__main__":
    unittest.main()
