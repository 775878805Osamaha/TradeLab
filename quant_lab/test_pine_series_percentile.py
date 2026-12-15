"""Fixed-window Pine nearest rank: ties, gaps, rollback, durable restore."""
import unittest
from fractions import Fraction
from math import ceil, nextafter

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime


VALUES = [8, 5, 1, 8, 12, 3, 7, 12, 4, 2]
SCRIPT = """
indicator("Exact rank channel")
float source=bar_index==2 ? na : close
float percent=bar_index==5 ? na : (bar_index%2==0 ? 25.0 : 75.0)
ranked=ta.percentile_nearest_rank(percentage=percent, source=source, length=4)
plot(ranked,"Ranked")
plot(ta.percentile_nearest_rank(source,4,0),"Low")
plot(ta.percentile_nearest_rank(source,4,50),"Middle")
plot(ta.percentile_nearest_rank(source,4,100),"High")
"""


def candle(i):
    p = VALUES[i]
    return Bar(i*60000, (i+1)*60000,p,p+2,p-2,p,2)


def expected(i):
    values = sorted([p for j,p in enumerate(VALUES[:i+1]) if j != 2][-4:])
    if len(values) < 4:
        return (None,)*4
    rank = None if i == 5 else values[max(0,ceil(len(values)*Fraction(25 if i%2==0 else 75,100))-1)]
    return rank, values[0], values[1], values[-1]


class SeriesPercentileTest(unittest.TestCase):
    def test_causal_window_and_naming_in_both_dialects(self):
        for ver in (5,6):
            vm = PineRuntime(f"//@version={ver}"+SCRIPT)
            for i in range(len(VALUES)):
                self.assertEqual(tuple(value for _,value in vm.step(candle(i)).plots),expected(i))

    def test_durable_restore_and_intrabar_rollback(self):
        code="//@version=6"+SCRIPT
        live, recorded, resumed = (PineRuntime(code) for _ in range(3))
        for i,p in enumerate(VALUES):
            committed=candle(i)
            live.step(Bar(committed.time, committed.time_close, p, p+2, p-2,p+1,1),
                      mode="realtime", confirmed=False)
            actual=live.step(committed, mode="realtime", confirmed=True)
            recorded.chart_meta["chart.right_visible_bar_time"] = committed.time
            replay=recorded.step(committed, mode="replay")
            self.assertEqual(actual.plots,replay.plots)
            if i == 5:
                state=capture(i+1,(("r", recorded),),(("r", replay, None),))
                restore(state,i+1,(("r", resumed),),committed)
            elif i > 5:
                resumed.chart_meta["chart.right_visible_bar_time"] = committed.time
                self.assertEqual(resumed.step(committed, mode="replay"),replay)

    def test_rank_does_not_round_across_boundary(self):
        percentage = nextafter(50.0,100.0)
        vm=PineRuntime(f'//@version=6\nindicator("Edge")\nplot(ta.percentile_nearest_rank(close,2,{percentage!r}))')
        self.assertIsNone(vm.step(candle(0)).plots[0][1])
        self.assertEqual(vm.step(candle(1)).plots[0][1],8.0)

    def test_invalid_percentage_or_length_explicitly_diagnosed(self):
        for args in ('close,0,50', 'close,10001,50','close,4,-1','close,4,101','close,4,true', 'close,4,55,1'):
            with self.subTest(args=args), self.assertRaises(PineError):
                vm=PineRuntime('//@version=6\nindicator("Bounds")\nplot(ta.percentile_nearest_rank('+args+'))')
                vm.step(candle(0))
