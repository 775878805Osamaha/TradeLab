from fractions import Fraction
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar, PineRuntime


MINUTE = 60_000
CLOSES = (3, 5, 5, 1, 0, 2, 4, 1, 1, 3, 2, 5)
PLOTS = '''
plot(bar_index % 2 == 0 ? ta.obv : na, "obv")
plot(ta.pvt, "pvt")
plot(ta.obv[1], "lag")
plot(ta.mfi(length=3, source=hlc3), "named mfi")
plot(ta.mfi(hlc3, 3), "mfi")
plot(ta.vwma(length=3, source=close), "named vwma")
plot(ta.vwma(close, 3), "vwma")
'''


def program(version, body):
    return f'//@version={version}\nindicator("Volume series")\n{body}'


def bars(width=MINUTE):
    return tuple(Bar(i * width, (i + 1) * width, 3, max(5, value),
                     min(0, value), value, i + 1)
                 for i, value in enumerate(CLOSES))


def independent_volume(series):
    obv, pvt = 0, Fraction(0)
    results = [(None, None)]
    for i, (before, after) in enumerate(zip(series, series[1:]), 1):
        delta = after.close - before.close
        sign = 1 if delta > 0 else -1 if delta < 0 else 0
        obv += sign * after.volume
        if before.close == 0:
            results.append((obv, None))
        else:
            pvt += Fraction(delta * after.volume, before.close)
            results.append((obv, float(pvt)))
    return results


class PineVolumeSeriesTest(unittest.TestCase):
    def test_v5_v6_conditional_history_named_aliases_and_zero_price(self):
        rows = bars()
        expected = independent_volume(rows)
        for version in (5, 6):
            runtime = PineRuntime(program(version, PLOTS))
            for i, candle in enumerate(rows):
                got = dict(runtime.step(candle).plots)
                assert_obv, assert_pvt = expected[i]
                self.assertEqual(got['obv'], assert_obv if i % 2 == 0 else None)
                self.assertEqual(got['lag'], expected[i - 1][0] if i else None)
                if assert_pvt is None:
                    self.assertIsNone(got['pvt'])
                else:
                    self.assertAlmostEqual(got['pvt'], assert_pvt, places=12)
                self.assertEqual(got['named mfi'], got['mfi'])
                self.assertEqual(got['named vwma'], got['vwma'])

    def test_provisional_revisions_do_not_double_count_volume(self):
        for version in (5, 6):
            source = program(version, PLOTS)
            scores = PineRuntime(source)
            comparison = PineRuntime(source)
            for candle in bars():
                for preview_close, preview_volume in ((3, 0.1), (4, 0.5)):
                    preview = Bar(candle.time, candle.time_close, 3, candle.high, candle.low,
                                  preview_close, preview_volume)
                    scores.step(preview, mode="realtime", confirmed=False)
                self.assertEqual(
                    scores.step(candle, mode="realtime", confirmed=True),
                    comparison.step(candle, mode="realtime", confirmed=True),
                )

    def test_checkpoint_rewind_and_continuation_are_exact(self):
        for version in (5, 6):
            source = program(version, PLOTS)
            rows = bars()
            session = PineReplaySession(rows, [ReplayScript("volume", source)],
                                        symbol="X:A", timeframe="1", stride=8)
            uninterrupted = PineRuntime(source, chart_symbol="X:A", chart_timeframe="1")
            tapes = [uninterrupted.step(candle, mode="replay", dataset_last=i == len(rows)-1)
                     for i, candle in enumerate(rows)]
            for cursor in (12, 8, 9, 10, 11, 12, 6, 12):
                self.assertEqual(session.seek(cursor).scripts[0][1], tapes[cursor-1])

    def test_confirmed_prior_higher_frame_uses_that_feeds_volume(self):
        peer = bars(2 * MINUTE)
        expected = independent_volume(peer)
        for version in (5, 6):
            source = program(version,
                'plot(request.security("X:B", "2", (ta.obv + 0)[1], '
                'lookahead=barmerge.lookahead_on))')
            runtime = PineRuntime(source, feeds={("X:B", "2"): peer},
                                  chart_symbol="X:A", chart_timeframe="1")
            scope = RequestContext("realtime")
            for i in range(len(peer) * 2):
                main = Bar(i*MINUTE, (i+1)*MINUTE, 999, 999, 999, 999, 99)
                got = runtime.step(main, mode="realtime", request_context=scope,
                    request_observation=RequestObservation(main.time_close))
                prior = i // 2 - 1
                self.assertEqual(got.plots[0][1], expected[prior][0] if prior >= 0 else None)

    def test_only_late_function_and_method_access_and_udt_shadow(self):
        body = '''
type Flow
    float obv
    float pvt
method read(Flow this) =>
    ta.pvt
readObv() => ta.obv[1]
readShadow(Flow ta) => ta.obv
Flow sample = Flow.new(111,222)
plot(bar_index >= 2 ? readObv() : na)
plot(bar_index >= 2 ? sample.read() : na)
plot(readShadow(sample))
'''
        for version in (5, 6):
            runtime = PineRuntime(program(version, body))
            rows = bars()
            expected = independent_volume(rows)
            for i, row in enumerate(rows):
                lagged, pvt, shadow = [v for _, v in runtime.step(row).plots]
                self.assertEqual(lagged, expected[i-1][0] if i >= 2 else None)
                if i < 2 or expected[i][1] is None:
                    self.assertIsNone(pvt)
                else:
                    self.assertAlmostEqual(pvt, expected[i][1], places=12)
                self.assertEqual(shadow, 111)
