"""Closed nested request timeframe conversions; independent synthetic grids."""
import unittest
from tempfile import TemporaryDirectory

from pine_frontend import PineError, compile_pine
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineRuntime
from test_pine_replay_session import create

MIN = 60_000
SYMBOL = "X:A"
OUTER = "X:B"
INNER = "X:C"


def bar(slot, minutes=1, price=1):
    return Bar(slot * minutes * MIN, (slot + 1) * minutes * MIN,
               price, price, price, price, 1)


def nested(version, expression):
    return f'''//@version={version}
indicator("Nested seconds", dynamic_requests=true)
plot(request.security("X:B", "2", request.security("X:C", "4",
    {expression}, gaps=barmerge.gaps_on), gaps=barmerge.gaps_on), "duration")
'''


class NestedTimeframeSecondsTests(unittest.TestCase):
    def setUp(self):
        self.main = tuple(bar(i) for i in range(32))
        self.outer = [bar(i, 2) for i in range(16)]
        self.inner = [bar(i, 4, 10 + i) for i in range(8)]
        self.feeds = {(OUTER, "2"): self.outer, (INNER, "4"): self.inner}

    def evaluate(self, source, bars, feeds):
        vm = PineRuntime(source, chart_symbol=SYMBOL, chart_timeframe="1", feeds=feeds)
        return [dict(vm.step(row, mode="replay").plots)["duration"] for row in bars]

    def test_closed_cursor_aligned_against_every_poisoned_prefix_v5_v6(self):
        for version in (5, 6):
            for expr, seconds in [
                ("timeframe.in_seconds() + close", 240),
                ("timeframe.in_seconds(timeframe=timeframe.period) + close", 240),
                ('timeframe.in_seconds("3") + close', 180),
            ] + ([("timeframe.in_seconds(timeframe.main_period) + close", 60)]
                 if version == 6 else []):
                with self.subTest(version=version, expr=expr):
                    source = nested(version, expr)
                    expected = [seconds + 10 + i // 4 if i % 4 == 3 else None
                                for i in range(len(self.main))]
                    self.assertEqual(self.evaluate(source, self.main, self.feeds), expected)
                    for stop in range(1, 17):
                        # Retain only closed rows; replace each unclosed final
                        # witness with an extreme price to detect accidental reads.
                        feeds = {}
                        for symbol, width, rows in (
                            (OUTER, 2, self.outer), (INNER, 4, self.inner),
                        ):
                            n = stop // width
                            feeds[symbol, str(width)] = rows[:n] + [bar(n, width, 987654)]
                        self.assertEqual(self.evaluate(source, self.main[:stop], feeds),
                                         expected[:stop])

    def test_nested_backward_seek_restores_memory_anchor_and_exact_values(self):
        source = nested(6, "timeframe.in_seconds() - timeframe.in_seconds(timeframe.main_period) + close")
        scripts = (ReplayScript("nested-seconds", source, {"feeds": self.feeds}),)
        replay = create(self.main, scripts, stride=8, max_checkpoints=8)
        expected = replay.seek(24).scripts
        self.assertEqual(expected[0][1].plots, (("duration", 195),))
        exact = replay.seek(16)
        self.assertEqual(replay.checkpoint_restore_status, ("memory", 0))
        self.assertEqual(exact.processed_bars, 0)
        self.assertEqual(exact.scripts[0][1].plots, (("duration", 193),))
        self.assertEqual(replay.seek(24).scripts, expected)

    def test_single_leg_cold_checkpoint_reopens_exact_conversions(self):
        source = """//@version=6
indicator("Persist duration")
plot(request.security("X:B", "2", timeframe.in_seconds() - timeframe.in_seconds(timeframe.main_period) + close), "duration")
"""
        scripts = (ReplayScript("single-duration", source, {"feeds": self.feeds}),)
        with TemporaryDirectory() as root:
            with ReplayCheckpointStore(root) as store:
                first = create(self.main, scripts, checkpoint_store=store, max_checkpoints=0)
                first.seek(12)
                self.assertGreater(first.persist_checkpoint(), 0)
                expected = first.seek(24).scripts
                self.assertEqual(expected[0][1].plots, (("duration", 61),))
            with ReplayCheckpointStore(root) as store:
                restored = create(self.main, scripts, checkpoint_store=store, max_checkpoints=0)
                self.assertEqual(restored.seek(12).processed_bars, 0)
                self.assertEqual(restored.checkpoint_restore_status, ("disk", 0))
                self.assertEqual(restored.seek(24).scripts, expected)

    def test_missing_and_sparse_lower_samples_preserve_int_array_type(self):
        source = """//@version=6
indicator("seconds")
array<int> a = request.security_lower_tf("X:C", "1", timeframe.in_seconds(), ignore_invalid_symbol=true)
plot(array.size(a), "size")
plot(array.size(a) > 0 ? array.get(a, 0) : na, "seconds")
"""
        for feeds, expected in (
            ({}, [(0, None), (0, None)]),
            ({(INNER, "1"): [bar(2), bar(3)]}, [(0, None), (2, 60)]),
        ):
            with self.subTest(feeds=feeds):
                vm = PineRuntime(source, chart_symbol=SYMBOL, chart_timeframe="2", feeds=feeds)
                self.assertEqual([tuple(x[1] for x in vm.step(bar(i, 2)).plots) for i in range(2)],
                                 expected)

    def test_other_scopes_calls_and_calendar_conversion_do_not_gain_support(self):
        for version, expr in (
            (6, "ta.sma(close, 2)"),
            (6, "timeframe.in_seconds(timeframe.period[1])"),
            (6, "timeframe.in_seconds(timeframe.period, timeframe.main_period)"),
            (6, "timeframe.in_seconds(unknown=timeframe.period)"),
            (5, "timeframe.in_seconds(timeframe.main_period)"),
        ):
            with self.subTest(version=version, expr=expr), self.assertRaises(PineError):
                compile_pine(nested(version, expr))
        with self.assertRaisesRegex(PineError, "unsupported timeframe spelling or calendar interval"):
            self.evaluate(nested(6, 'timeframe.in_seconds("1M")'), self.main[:4], self.feeds)
