"""Missing scalar result must retain its declared builtin series shape."""
import unittest
from math import isclose

from pine_feed_context import RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_runtime import PineRuntime
from test_pine_request_dispersion import (
    FIFTEEN, KERNELS, PEER, SOURCE, _cases, _higher_expected,
)

# Exercise the same compile/type recovery through reordered named args, not
# only through the fixed positional form used by the earlier numeric witness.
CALLS = (
    "ta.stdev(length=3, source=close)",
    "ta.variance(biased=false, length=3, source=close)",
    KERNELS[2],
    KERNELS[3],
)


def script(version, kernel):
    return f'''//@version={version}
indicator("Inferred confirmed remote statistic")
reading = request.security(expression={kernel}[1], timeframe="15", symbol="{PEER}", gaps=barmerge.gaps_on, lookahead=barmerge.lookahead_on, ignore_invalid_symbol=true)
plot(reading)
plot(nz(reading))
'''


def engine(version, kernel, provider):
    return PineRuntime(script(version, kernel), chart_symbol=SOURCE, chart_timeframe="5",
                       feeds={(PEER, "15"): provider} if provider else {})


def values(frame):
    return tuple(value for _, value in frame.plots)


class DispersionRequestTypeTests(unittest.TestCase):
    def test_warmup_and_gaps_keep_float_for_scalar_requests(self):
        chart, _, _, provider = _cases()
        for version in (5, 6):
            for ordinal, kernel in enumerate(CALLS):
                with self.subTest(version=version, kernel=kernel):
                    historical = engine(version, kernel, provider)
                    realtime = engine(version, kernel, provider)
                    numeric = 0
                    for bar in chart:
                        expected = _higher_expected(provider, bar)[4 + ordinal]
                        result = historical.step(bar)
                        self.assertEqual(historical.types["reading"], "float")
                        for asof, confirmed in ((bar.time + 1, False), (bar.time_close, True)):
                            live = realtime.step(bar, mode="realtime", confirmed=confirmed,
                                request_context=RequestContext("realtime"),
                                request_observation=RequestObservation(asof))
                            self.assertEqual(values(live), values(result))
                        observed, or_zero = values(result)
                        if expected is None:
                            self.assertIsNone(observed)
                            self.assertIs(type(or_zero), float)
                            self.assertEqual(or_zero, 0.0)
                        else:
                            numeric += 1
                            self.assertTrue(isclose(observed, expected, rel_tol=4e-12))
                            self.assertEqual(observed, or_zero)
                    self.assertGreater(numeric, 0)

    def test_ignored_missing_feed_and_replay_restore_keep_the_type(self):
        chart, _, _, provider = _cases()
        for version in (5, 6):
            for kernel in CALLS:
                with self.subTest(version=version, kernel=kernel):
                    absent = engine(version, kernel, ())
                    recovered = absent.step(chart[0])
                    self.assertEqual(values(recovered), (None, 0.0))
                    self.assertIs(type(values(recovered)[1]), float)
                    self.assertEqual(absent.types["reading"], "float")
                    def replay_step(runtime, bar):
                        runtime.chart_meta["chart.right_visible_bar_time"] = bar.time
                        return runtime.step(bar, mode="replay")
                    source = engine(version, kernel, provider)
                    for bar in chart[:8]:
                        last = replay_step(source, bar)
                    saved = capture(8, (("typed", source),), (("typed", last, None),))
                    restarted = engine(version, kernel, provider)
                    restore(saved, 8, (("typed", restarted),), chart[7])
                    self.assertEqual(restarted.types["reading"], "float")
                    for bar in chart[8:]:
                        self.assertEqual(replay_step(restarted, bar), replay_step(source, bar))

    def test_actual_method_receiver_does_not_borrow_builtin_type(self):
        chart, _, _, _ = _cases()
        for version in (5, 6):
            code = f'''//@version={version}
indicator("User-defined method shadow")
type Local
    int value
method dev(Local self, int length) =>
    int missing = na
    missing
Local ta = Local.new(3)
chosen = nz(ta.dev(3))
plot(chosen)
'''
            runtime = PineRuntime(code)
            self.assertEqual(values(runtime.step(chart[0])), (0,))
            self.assertEqual(runtime.types["chosen"], "int")


if __name__ == "__main__":
    unittest.main()
