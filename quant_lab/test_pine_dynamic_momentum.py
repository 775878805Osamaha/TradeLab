"""Pine v5/v6 causal MOM/ROC; independent positional reference, no native parity."""
from fractions import Fraction
from unittest import TestCase

from pine_feed_context import RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_replay_checkpoint_binary import decode_binary, encode_binary
from pine_runtime import Bar, PineError, PineRuntime
from pine_ta import TACall
from pine_ta_extended import DynamicMomentumCall
from pine_ta_statistics import TAStatisticsCall

MIN = 60_000
CLOSES = (5, 3, 7, 9, 0, 4, 5, 2, 0, 7, 9, 9, 1, 5, 12, 2, 11)
BODY = '''indicator("Adaptive momentum")
calc(float x, int width) =>
    ta.mom(length=width, source=x)
float s = bar_index % 7 == 2 ? na : close
int width = bar_index % 4 + 1
plot(calc(s, width))
plot(ta.mom(s, width))
plot(ta.roc(length=width, source=s))
plot(ta.roc(s, width))
'''


def source(version, body=BODY):
    return f"//@version={version}\n{body}"


def row(i, frame=MIN, confirmed=True):
    v = CLOSES[i] if confirmed else 5
    return Bar(i * frame, (i + 1) * frame, 5,
               max(5, v) + confirmed, min(5, v) - confirmed, v, int(confirmed))


def values(tick):
    return tuple(value for _, value in tick.plots)


def expected(i, sparse=False):
    j = i - (i % 4 + 1)
    if j < 0 or (sparse and 2 in (i % 7, j % 7)):
        return None, None
    current, prior = CLOSES[i], CLOSES[j]
    return current - prior, float(Fraction(100 * (current - prior), prior)) if prior else None


class DynamicMomentumTests(TestCase):
    def test_historical_and_realtime_match_oracle_including_na_and_zero(self):
        for version in (5, 6):
            historical = PineRuntime(source(version))
            realtime = PineRuntime(source(version))
            for i in range(len(CLOSES)):
                mom, roc = expected(i, sparse=True)
                realtime.step(row(i, confirmed=False), mode="realtime", confirmed=False)
                final = realtime.step(row(i), mode="realtime", confirmed=True)
                for result in (historical.step(row(i)), final):
                    for actual, want in zip(values(result), (mom, mom, roc, roc), strict=True):
                        if want is None:
                            self.assertIsNone(actual)
                        else:
                            self.assertAlmostEqual(actual, want)
                self.assertEqual(len(realtime.ta), 4)
                self.assertTrue(all(type(call) is DynamicMomentumCall and len(call.values) == i + 1
                                    for call in realtime.ta.values()))

    def test_versioned_checkpoint_roundtrip_and_input_qualified_existing_limits(self):
        for version in (5, 6):
            def step(runtime, i):
                runtime.chart_meta["chart.right_visible_bar_time"] = i * MIN
                return runtime.step(row(i), mode="replay")
            runtime = PineRuntime(source(version))
            for i in range(8):
                last = step(runtime, i)
            checkpoint = capture(8, (("momentum", runtime),), (("momentum", last, None),))
            wire = encode_binary(checkpoint, 2_000_000)
            restored = PineRuntime(source(version))
            restore(decode_binary(wire), 8, (("momentum", restored),), row(7))
            for i in range(8, len(CLOSES)):
                self.assertEqual(step(restored, i), step(runtime, i))
            fixed = PineRuntime(source(version, '''indicator("Fixed")
size = input.int(6000)
plot(ta.roc(length=size, source=close))
plot(ta.mom(close, size))
'''))
            self.assertEqual(values(fixed.step(row(0))), (None, None))
            self.assertEqual({type(call) for call in fixed.ta.values()}, {TACall, TAStatisticsCall})

    def test_only_confirmed_higher_timeframe_positions_are_observed(self):
        feed = [row(i, 2 * MIN) for i in range(len(CLOSES))]
        body = '''indicator("Confirmed HTF momentum")
plot(request.security("X:B", "2", ta.mom(length=bar_index%4+1, source=close)[1], lookahead=barmerge.lookahead_on))
'''
        for version in (5, 6):
            runtime = PineRuntime(source(version, body), chart_symbol="X:A", chart_timeframe="1",
                                  feeds={("X:B", "2"): feed})
            for i in range(len(CLOSES) * 2):
                bar = Bar(i * MIN, (i + 1) * MIN, 999, 999, 999, 999, 1)
                tick = runtime.step(bar, mode="realtime", confirmed=True,
                                    request_context=RequestContext("realtime"),
                                    request_observation=RequestObservation((i + 1) * MIN))
                self.assertEqual(values(tick), (None if i < 2 else expected(i // 2 - 1)[0],))

    def test_bounds_and_exact_integer_change(self):
        for version in (5, 6):
            for width in ("bar_index + 5001", "bar_index", "bar_index + 1.5"):
                runtime = PineRuntime(source(version, f'''indicator("Guard")
plot(ta.mom(close, {width}))
'''))
                with self.assertRaises(PineError):
                    runtime.step(row(0))
        call = DynamicMomentumCall("mom")
        self.assertIsNone(call.update(2**53, 1))
        self.assertEqual(call.update(2**53 + 1, 1), 1)
