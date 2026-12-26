"""Multi-symbol confirmation uses each closed provider's own previous close."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from test_pine_request_dispersion import FIVE, FIFTEEN, PEER, SOURCE, START

SCRIPT = '''
indicator("Independent volatility confirmations")
higher = request.security("{peer}", "15", ta.tr[1], gaps=barmerge.gaps_on, lookahead=barmerge.lookahead_on, ignore_invalid_symbol=true)
array<float> lower = request.security_lower_tf("{peer}", "1", ta.tr, ignore_invalid_symbol=true)
count = array.size(lower)
float last = count > 0 ? array.get(lower, count - 1) : na
plot(nz(higher))
plot(count)
plot(last)
plot(not na(higher) and not na(last) and higher > last ? 1 : 0)
'''


def market(stride, count, price):
    result = []
    for i in range(count):
        close = price + ((i * 37) % 29)
        t = START + i * stride
        result.append(Bar(t, t + stride, close, close + 2, close - 1, close, 1))
    return result


def ranges(bars):
    return [None] + [max(row.high - row.low, abs(row.high - last.close),
                         abs(row.low - last.close))
                     for last, row in zip(bars, bars[1:])]


class MultiTimeframeTrueRangeTests(unittest.TestCase):
    def test_closed_peer_confirmation_and_checkpoint(self):
        chart = market(FIVE, 18, 100)
        high = market(FIFTEEN, 8, 200)
        low = market(60_000, 100, 300)
        for version in (5, 6):
            def make(feeds):
                return PineRuntime(f"//@version={version}\n" + SCRIPT.format(peer=PEER),
                                   chart_symbol=SOURCE, chart_timeframe="5", feeds=feeds)
            feeds = {(PEER, "15"): high, (PEER, "1"): low}
            runtime, live, resumed, historical = (make(feeds) for _ in range(4))
            missing = make({})
            high_tr, low_tr = ranges(high), ranges(low)
            for i, bar in enumerate(chart):
                ht = (high_tr[i // 3 - 1]
                      if i >= 3 and i % 3 == 0 else None)
                lt = low_tr[i*5 + 4]
                expect = (ht or 0.0, 5, lt, int(ht is not None and ht > lt))
                runtime.chart_meta["chart.right_visible_bar_time"] = bar.time
                frame = runtime.step(bar, mode="replay")
                observed = tuple(v for _, v in frame.plots)
                self.assertEqual(observed, expect)
                self.assertEqual(tuple(v for _, v in historical.step(bar).plots), expect)
                self.assertEqual(runtime.types["higher"], "float")
                self.assertIs(type(observed[0]), float)
                context = RequestContext("realtime")
                def live_step(asof, confirmed):
                    return tuple(v for _, v in live.step(
                        bar, mode="realtime", confirmed=confirmed, request_context=context,
                        request_observation=RequestObservation(asof)).plots)
                self.assertEqual(live_step(bar.time + 60_000, False),
                                 (ht or 0.0, 1, low_tr[i*5],
                                  int(ht is not None and low_tr[i*5] is not None
                                      and ht > low_tr[i*5])))
                self.assertEqual(live_step(bar.time_close, True), expect)
                if i == 7:
                    state = capture(i + 1, (("mtf", runtime),), (("mtf", frame, None),))
                    restore(state, i + 1, (("mtf", resumed),), bar)
                if i > 7:
                    resumed.chart_meta["chart.right_visible_bar_time"] = bar.time
                    self.assertEqual(resumed.step(bar, mode="replay"), frame)
            self.assertEqual(tuple(v for _, v in missing.step(chart[0]).plots),
                             (0.0, 0, None, 0))
            self.assertEqual(missing.types["higher"], "float")

    def test_requested_symbol_metadata_retains_its_type_across_gaps(self):
        chart = market(FIVE, 12, 100)
        high = market(FIFTEEN, 4, 200)
        for version in (5, 6):
            script = f'''//@version={version}
indicator("Peer metadata")
id = request.security("{PEER}", "15", syminfo.tickerid, gaps=barmerge.gaps_on, ignore_invalid_symbol=true)
ticker = request.security("{PEER}", "15", syminfo.ticker, gaps=barmerge.gaps_on, ignore_invalid_symbol=true)
prefix = request.security("{PEER}", "15", syminfo.prefix, gaps=barmerge.gaps_on, ignore_invalid_symbol=true)
plot(id == "{PEER}" and ticker == "ETHUSDT" and prefix == "BINANCE" ? 1 : 0)
'''
            def make(feeds):
                return PineRuntime(script, chart_symbol=SOURCE, chart_timeframe="5", feeds=feeds)
            feeds = {(PEER, "15"): high}
            historical, replay, resumed, missing = make(feeds), make(feeds), make(feeds), make({})
            for i, bar in enumerate(chart):
                expected = int((i + 1) % 3 == 0)
                self.assertEqual(historical.step(bar).plots[0][1], expected)
                replay.chart_meta["chart.right_visible_bar_time"] = bar.time
                frame = replay.step(bar, mode="replay")
                self.assertEqual(frame.plots[0][1], expected)
                self.assertEqual(missing.step(bar).plots[0][1], 0)
                for variable in ("id", "ticker", "prefix"):
                    self.assertEqual(missing.types[variable], "string")
                    self.assertEqual(replay.types[variable], "string")
                if i == 4:
                    state = capture(i + 1, (("mtf", replay),), (("mtf", frame, None),))
                    restore(state, i + 1, (("mtf", resumed),), bar)
                elif i > 4:
                    resumed.chart_meta["chart.right_visible_bar_time"] = bar.time
                    self.assertEqual(resumed.step(bar, mode="replay"), frame)
