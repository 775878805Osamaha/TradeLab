from math import exp
import unittest

from pine_frontend import PineError
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar, PineRuntime
from pine_ta_statistics import TAStatisticsCall


CLOSES = (10, 19, 4, 17, 11, 9, 20, 8, 7, 2, 6, 20, 10, 5, 17, 4)
BODY = '''
float src = bar_index % 8 == 6 ? na : close
plot(ta.alma(sigma=5,source=src,offset=0.7,length=4), "named")
plot(ta.alma(src,4,0.7,5,false), "direct")
plot(ta.alma(floor=true,source=src,offset=0.7,length=4,sigma=5), "floored")
plot(ta.swma(source=src), "swma")
plot(ta.swma(src), "direct swma")
plot(ta.hma(length=4,source=src), "hma")
plot(ta.hma(src,4), "direct hma")
'''


def script(version, body=BODY):
    return f'//@version={version}\nindicator("Weighted smoothers")\n{body}'


def bars():
    return tuple(Bar(i*60_000,(i+1)*60_000,7,max(close,7),min(close,7),close,1)
                 for i, close in enumerate(CLOSES))


def gaussian(window, center):
    weights = [exp(-((i-center)**2)/(2*(4/5)**2)) for i in range(4)]
    return sum(a*b for a,b in zip(window, weights)) / sum(weights)


class PineWeightedSmoothersTest(unittest.TestCase):
    def test_both_versions_named_asymmetric_floor_and_missing_positions(self):
        for version in (5, 6):
            runtime = PineRuntime(script(version))
            src = [None if i%8 == 6 else close for i, close in enumerate(CLOSES)]
            for i, bar in enumerate(bars()):
                got = dict(runtime.step(bar).plots)
                self.assertEqual(got['named'], got['direct'])
                self.assertEqual(got['swma'], got['direct swma'])
                self.assertEqual(got['hma'], got['direct hma'])
                window = src[max(0, i-3):i+1]
                if len(window) < 4 or None in window:
                    self.assertIsNone(got['named'])
                    self.assertIsNone(got['floored'])
                    self.assertIsNone(got['swma'])
                else:
                    self.assertAlmostEqual(got['named'], gaussian(window, 2.1), places=13)
                    self.assertAlmostEqual(got['floored'], gaussian(window, 2), places=13)
                    self.assertAlmostEqual(got['swma'], sum(a*b for a,b in zip(window,(1,2,2,1)))/6)

    def test_open_candle_revisions_do_not_occupy_multiple_slots(self):
        for version in (5, 6):
            plain = PineRuntime(script(version))
            revised = PineRuntime(script(version))
            for bar in bars():
                preview = Bar(bar.time, bar.time_close, 7, 7, 7, 7, 0)
                for _ in range(2):
                    revised.step(preview, mode="realtime", confirmed=False)
                self.assertEqual(revised.step(bar, mode="realtime", confirmed=True),
                                 plain.step(bar, mode="realtime", confirmed=True))

    def test_replay_rewind_preserves_full_tick_outputs(self):
        for version in (5, 6):
            source, rows = script(version), bars()
            engine = PineRuntime(source, chart_symbol="X:A", chart_timeframe="1")
            outputs = [engine.step(row,mode="replay",dataset_last=i==len(rows)-1)
                       for i,row in enumerate(rows)]
            session = PineReplaySession(rows,[ReplayScript("weighted",source)],
                                        symbol="X:A",timeframe="1",stride=8)
            for target in (16,8,9,10,11,12,13,14,15,16):
                self.assertEqual(session.seek(target).scripts[0][1], outputs[target-1])

    def test_bounds_and_extreme_sigma(self):
        for expr in ("ta.alma(close,0,0.5,5)", "ta.alma(close,10001,0.5,5)",
                     "ta.alma(close,4,1.1,5)", "ta.alma(close,4,0.5,0)",
                     "ta.alma(close,4,0.5,5,1)", "ta.swma(src=close)"):
            with self.subTest(expr=expr), self.assertRaises(PineError):
                PineRuntime(script(6, f'plot({expr})')).step(bars()[0])
        weighted = TAStatisticsCall("alma")
        result = [weighted.update(x,4,0.5,1e308) for x in (1,2,4,10)]
        self.assertEqual(result, [None,None,None,3])
