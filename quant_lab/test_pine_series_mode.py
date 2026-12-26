"""Exact frequency mode on bounded, nonmissing Pine observations."""
from math import nextafter
from unittest import TestCase

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_ta_statistics import TAStatisticsCall


PROGRAM = """
indicator("Local price bins")
s = bar_index == 2 ? na : int(close) + 9007199254740992
width = bar_index < 4 ? 2 : 4
plot(ta.mode(length=width, source=s) - 9007199254740992)
plot(ta.mode(s, 4) - 9007199254740992)
"""
PRICES = (8, 3, 4, 8, 3, 4, 5, 5, 4, 4)


def candle(i, change=0):
    p = PRICES[i]
    return Bar(i*60_000, (i+1)*60_000, p, p+2, p-2, p+change, 1)


def independent(window):
    return sorted(window, key=lambda sample: (-window.count(sample), sample))[0]


class SeriesModeTest(TestCase):
    def test_v5_v6_named_lengths_missing_data_and_exact_integers(self):
        for version in (5, 6):
            vm = PineRuntime(f"//@version={version}" + PROGRAM)
            arrived = []
            for i,p in enumerate(PRICES):
                if i != 2:
                    arrived.append(p)
                widths = (2 if i < 4 else 4, 4)
                expected = tuple(independent(arrived[-n:]) if len(arrived) >= n else None
                                 for n in widths)
                row = tuple(value for _,value in vm.step(candle(i)).plots)
                self.assertEqual(row, expected, (version,i))
                self.assertTrue(all(value is None or type(value) is int for value in row))

    def test_one_ulp_prices_are_distinct_and_ties_select_the_smallest(self):
        call = TAStatisticsCall("mode")
        high = nextafter(1.0, 2.0)
        rows = [1.0, high, high, 1.0, None]
        self.assertEqual([call.update(value, 3) for value in rows],
                         [None,None,high,high,high])
        ties = TAStatisticsCall("mode")
        self.assertEqual([ties.update(x, 4) for x in [7,2,7,2]][-1], 2)
        uniques = TAStatisticsCall("mode")
        self.assertEqual([uniques.update(x,3) for x in [7,-2,0]][-1], -2)

    def test_live_tick_does_not_influence_confirmed_window_or_restored_replay(self):
        code = "//@version=6" + PROGRAM
        live, replay, resumed = (PineRuntime(code) for _ in range(3))
        for i in range(len(PRICES)):
            closed = candle(i)
            live.step(candle(i,1), mode="realtime", confirmed=False)
            accepted = live.step(closed, mode="realtime", confirmed=True)
            replay.chart_meta["chart.right_visible_bar_time"] = closed.time
            reference = replay.step(closed, mode="replay")
            self.assertEqual(accepted.plots, reference.plots)
            if i == 4:
                state = capture(i+1, (("mode",replay),), (("mode",reference,None),))
                restore(state, i+1, (("mode",resumed),), closed)
            elif i > 4:
                resumed.chart_meta["chart.right_visible_bar_time"] = closed.time
                self.assertEqual(resumed.step(closed, mode="replay"), reference)

    def test_length_bound_invalidates_without_mutating_prior_observations(self):
        call = TAStatisticsCall("mode", dynamic=True)
        self.assertIsNone(call.update(-2, 2))
        for width in (0, True, 5001, 2.5):
            with self.assertRaises(ValueError):
                call.update(-100, width)
        self.assertEqual(call.update(3, 2), -2)
        for args in ("close,10001", "close,true", "close,2,3", "close, len=2", "true,2"):
            vm = PineRuntime('//@version=6\nindicator("bounds")\nplot(ta.mode('+args+'))')
            with self.assertRaises(PineError):
                vm.step(candle(0))

    def test_confirmed_peer_timeframe_mode_is_independent_of_chart_and_future(self):
        body = """
indicator("Confirmed peer mode")
plot(request.security("EX:PEER", "2", ta.mode(close, 2)[1],
    gaps=barmerge.gaps_off, lookahead=barmerge.lookahead_on))
"""
        peers = [Bar(i*120_000,(i+1)*120_000,p,p,p,p,1)
                 for i,p in enumerate((40.25, 41.5, 42.75, 9000.0, 9.5))]
        for ver in (5,6):
            code = f"//@version={ver}" + body
            vm = PineRuntime(code, chart_symbol="EX:BASE", chart_timeframe="1",
                             feeds={("EX:PEER","2"):peers})
            observed = [vm.step(candle(i)).plots[0][1] for i in range(9)]
            self.assertEqual(observed, [None,None,None,None,40.25,40.25,41.5,41.5,42.75])
