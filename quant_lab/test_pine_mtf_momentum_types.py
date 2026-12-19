"""Sparse MTF TA typing, causal requested samples and Replay continuation."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_replay_checkpoint_binary import decode_binary, encode_binary
from pine_runtime import Bar, PineRuntime

MIN = 60_000
PRICES = (11, 19, 23, 29, 31, 43, 47, 53, 59)


def bar(i, interval, price):
    return Bar(i * interval, (i + 1) * interval,
               float(price), float(price), float(price), float(price), 1.0)


def plots(result):
    return tuple(value for _, value in result.plots)


class SparseMomentumTypes(unittest.TestCase):
    def test_upper_named_roc_recovers_float_without_a_feed_value(self):
        for version in (5, 6):
            with self.subTest(version=version):
                source = f'''//@version={version}
indicator("Confirmed remote rate of change")
reading = request.security("X:B", "3", ta.roc(length=2, source=close)[1], lookahead=barmerge.lookahead_on)
plot(reading)
plot(nz(reading))
'''
                remote = [bar(i, 3 * MIN, price) for i, price in enumerate(PRICES)]
                runtime = PineRuntime(source, chart_symbol="X:A", chart_timeframe="1",
                                      feeds={("X:B", "3"): remote})
                realtime = PineRuntime(source, chart_symbol="X:A", chart_timeframe="1",
                                       feeds={("X:B", "3"): remote})
                for i in range(len(remote) * 3):
                    row = bar(i, MIN, 999)
                    result = plots(runtime.step(row))
                    for at, confirmed in ((row.time + 1, False), (row.time_close, True)):
                        live = realtime.step(
                            row, mode="realtime", confirmed=confirmed,
                            request_context=RequestContext("realtime"),
                            request_observation=RequestObservation(at),
                        )
                        self.assertEqual(plots(live), result)
                    remote_index = i // 3 - 1
                    self.assertEqual(runtime.types["reading"], "float")
                    if remote_index < 2:
                        self.assertEqual(result, (None, 0.0))
                        self.assertIs(type(result[1]), float)
                    else:
                        prior = PRICES[remote_index - 2]
                        expected = 100 * (PRICES[remote_index] - prior) / prior
                        self.assertAlmostEqual(result[0], expected)
                        self.assertEqual(result[0], result[1])

    def test_lower_unavailable_and_warmup_preserve_integer_momentum(self):
        for version in (5, 6):
            with self.subTest(version=version):
                source = f'''//@version={version}
indicator("Confirmed remote momentum")
array<int> readings = request.security_lower_tf("X:B", "1", ta.mom(length=2, source=bar_index))
plot(array.size(readings))
plot(array.size(readings) == 0 ? na : array.get(readings, array.size(readings) - 1))
'''
                # First chart interval has no remote observations. The next
                # interval warms up on exactly one closed remote bar; next
                # chart interval has real numeric observations.
                remote = [bar(i, MIN, PRICES[i]) for i in (5, 6, 7, 8)]
                def engine():
                    return PineRuntime(source, chart_symbol="X:A", chart_timeframe="3",
                                       feeds={("X:B", "1"): remote})
                def step(runtime, i):
                    row = bar(i, 3 * MIN, 999)
                    runtime.chart_meta["chart.right_visible_bar_time"] = row.time
                    return runtime.step(row, mode="replay")
                runtime = engine()
                first = step(runtime, 0)
                self.assertEqual(plots(first), (0, None))
                saved = capture(1, (("root", runtime),), (("root", first, None),))
                resumed = engine()
                restored = decode_binary(encode_binary(saved, 2_000_000))
                restore(restored, 1, (("root", resumed),), bar(0, 3 * MIN, 999))
                for i, expected in [(1, (1, None)), (2, (3, 2))]:
                    actual = step(runtime, i)
                    self.assertEqual(plots(actual), expected)
                    self.assertEqual(actual, step(resumed, i))
                    self.assertEqual(runtime.types["readings"], "array<int>")

    def test_fixed_float_kernels_are_typed_before_remote_warmup(self):
        kernels = (
            "ta.wma(length=2, source=close)",
            "ta.kcw(useTrueRange=false, mult=2, length=2, source=close)",
            "ta.kcw(close, 2, 2)",
        )
        remote = [
            Bar(i * 3 * MIN, (i + 1) * 3 * MIN,
                float(price), float(price + 2), float(price - 2), float(price), 1.0)
            for i, price in enumerate(PRICES)
        ]
        for version in (5, 6):
            for kernel in kernels:
                with self.subTest(version=version, kernel=kernel):
                    source = f'''//@version={version}
indicator("Confirmed remote statistic")
reading = request.security("X:B", "3", {kernel}[1], lookahead=barmerge.lookahead_on)
plot(reading)
'''
                    runtime = PineRuntime(source, chart_symbol="X:A", chart_timeframe="1",
                                          feeds={("X:B", "3"): remote})
                    self.assertEqual(plots(runtime.step(bar(0, MIN, 999))), (None,))
                    self.assertEqual(runtime.types["reading"], "float")
                    # Await the first two exact peer candles; remote WMA is
                    # (11 + 2*19)/3 and the unweighted range stays 4.
                    observations = [plots(runtime.step(bar(i, MIN, 999)))[0]
                                    for i in range(1, 7)]
                    if kernel.startswith("ta.wma"):
                        self.assertAlmostEqual(observations[-1], (11 + 2 * 19) / 3)
                    elif "false" in kernel:
                        self.assertAlmostEqual(observations[-1], 16 / ((11 + 2 * 19) / 3))
                    else:
                        # With a missing previous close on peer bar zero,
                        # the TA true-range EMA starts at the next exact span.
                        self.assertAlmostEqual(observations[-1], 40 / ((11 + 2 * 19) / 3))
