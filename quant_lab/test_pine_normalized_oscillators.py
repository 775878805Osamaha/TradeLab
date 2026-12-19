"""CCI and Williams %R numerical admission and Replay without native claims."""
from fractions import Fraction
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_ta_statistics import TAStatisticsCall

MIN = 60_000
CHUNK = """float typical = bar_index % 5 == 2 ? na : hlc3
plot(ta.cci(length=3,source=typical),"cci")
plot(ta.cci(typical,3),"plain cci")
plot(ta.wpr(length=4),"wpr")
plot(ta.wpr(4),"plain wpr")
"""


def src(version, body=CHUNK):
    return f'//@version={version}\nindicator("Oscillators")\n{body}'


def candle(i, close):
    return Bar(i * MIN, (i + 1) * MIN, 7, max(7, close) + 2, min(7, close) - 1, close, 1)


class OscillatorTests(unittest.TestCase):
    def test_independent_exact_fraction_oracle_provisional_and_disk_graph(self):
        bars = [candle(i, (3*i*i + 7*i + 1) % 15 + 1) for i in range(24)]
        for version in (5, 6):
            with self.subTest(version=version):
                raw = src(version)
                historical, live, replay, restored = [PineRuntime(raw) for _ in range(4)]
                admitted = []
                for i, bar in enumerate(bars):
                    tick = historical.step(bar)
                    plots = dict(tick.plots)
                    self.assertEqual(plots["cci"], plots["plain cci"])
                    self.assertEqual(plots["wpr"], plots["plain wpr"])
                    if i % 5 == 2:
                        self.assertIsNone(plots["cci"])
                    else:
                        admitted.append(Fraction(bar.high + bar.low + bar.close, 3))
                        if len(admitted) < 3:
                            self.assertIsNone(plots["cci"])
                        else:
                            recent = admitted[-3:]
                            center = sum(recent) / 3
                            dev = sum(abs(x-center) for x in recent) / 3
                            expected = None if not dev else (recent[-1]-center) / (Fraction(15,1000)*dev)
                            if expected is None:
                                self.assertIsNone(plots["cci"])
                            else:
                                self.assertAlmostEqual(plots["cci"], float(expected), places=10)
                    if i < 3:
                        self.assertIsNone(plots["wpr"])
                    else:
                        current = bars[i-3:i+1]
                        hi, lo = max(b.high for b in current), min(b.low for b in current)
                        expected_wpr = Fraction(-100*(hi-bar.close),hi-lo)
                        self.assertAlmostEqual(plots["wpr"], float(expected_wpr), places=12)

                    live.step(Bar(bar.time,bar.time_close,7,7,7,7,0),mode="realtime",confirmed=False)
                    self.assertEqual(live.step(bar,mode="realtime").plots,tick.plots)
                    replay.chart_meta["chart.right_visible_bar_time"] = bar.time
                    confirmed = replay.step(bar,mode="replay")
                    if i == 8:
                        state = capture(9,(("a",replay),),(("a",confirmed,None),))
                        restore(state,9,(("a",restored),),bar)
                    elif i > 8:
                        restored.chart_meta["chart.right_visible_bar_time"] = bar.time
                        self.assertEqual(restored.step(bar,mode="replay"),confirmed)

    def test_flat_overflow_limits_and_wrong_options(self):
        cci, wpr = TAStatisticsCall("cci"), TAStatisticsCall("wpr")
        self.assertIsNone(cci.update(4,1))
        self.assertIsNone(wpr.update(4,4,4,1))
        cci, wpr = TAStatisticsCall("cci"), TAStatisticsCall("wpr")
        self.assertIsNone(cci.update(-1e308,2))
        self.assertAlmostEqual(cci.update(1e308,2),200/3,places=9)
        self.assertEqual(wpr.update(1e308,-1e308,0,1),-50)
        for body in (
            'plot(ta.cci(length=10001,source=close))',
            'plot(ta.cci(length=3))',
            'plot(ta.wpr(length=true))',
            'plot(ta.wpr(length=0))',
            'plot(ta.wpr(source=close,length=1))',
        ):
            with self.subTest(body=body), self.assertRaises(PineError):
                PineRuntime(src(6,body)).step(candle(0,8))
