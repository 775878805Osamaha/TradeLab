from fractions import Fraction
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar, PineRuntime
from pine_ta_statistics import TAStatisticsCall


MINUTE = 60_000
CLOSES = (5,5,5,5,9,7,2,10,11,11,3,3,8,0,5,6,2,1,20)
BODY = """float p=bar_index==7 ? na : close
plot(ta.cmo(length=3,source=p), "named")
plot(ta.cmo(p,3), "direct")
"""


def source(version, body=BODY):
    return f'//@version={version}\nindicator("Chande momentum")\n{body}'


def candles(width=MINUTE):
    return tuple(Bar(i*width,(i+1)*width,5,max(16,c),min(5,c),c,1)
                 for i,c in enumerate(CLOSES))


def independent(values, length=3):
    vals = list(values)
    output = []
    for k in range(len(vals)):
        window = vals[max(0,k-length):k+1]
        if len(window) != length+1 or None in window:
            output.append(None)
            continue
        gain = sum(b-a for a,b in zip(window,window[1:]) if b>a)
        loss = sum(a-b for a,b in zip(window,window[1:]) if a>b)
        output.append(float(Fraction(100*(gain-loss),gain+loss)) if gain+loss else None)
    return output


class PineCMOTest(unittest.TestCase):
    def assert_results(self, got, expected):
        self.assertEqual(len(got),len(expected))
        for index,(actual,truth) in enumerate(zip(got,expected)):
            if truth is None:
                self.assertIsNone(actual,f"bar {index}")
            else:
                self.assertAlmostEqual(actual,truth,places=12,msg=f"bar {index}")
                self.assertGreaterEqual(actual,-100)
                self.assertLessEqual(actual,100)

    def test_v5_v6_named_positional_and_missing_position(self):
        truth = independent(None if i==7 else c for i,c in enumerate(CLOSES))
        for version in (5,6):
            engine=PineRuntime(source(version))
            seen=[dict(engine.step(x).plots) for x in candles()]
            self.assert_results([r["named"] for r in seen],truth)
            self.assertEqual([r["named"] for r in seen],[r["direct"] for r in seen])

    def test_tentative_updates_and_replay_checkpoint(self):
        for version in (5,6):
            script=source(version)
            baseline=PineRuntime(script)
            updated=PineRuntime(script)
            for actual in candles():
                preview=Bar(actual.time,actual.time_close,5,16,5,16,0)
                for _ in range(2):
                    updated.step(preview,mode="realtime",confirmed=False)
                self.assertEqual(updated.step(actual,mode="realtime",confirmed=True),
                                 baseline.step(actual,mode="realtime",confirmed=True))
            rows=candles()
            reference=PineRuntime(script,chart_symbol="X:A",chart_timeframe="1")
            truth=[reference.step(r,mode="replay",dataset_last=i==len(rows)-1) for i,r in enumerate(rows)]
            replay=PineReplaySession(rows,[ReplayScript("cmo",script)],
                                     symbol="X:A",timeframe="1",stride=8)
            for n in (19,9,*range(10,20)):
                self.assertEqual(replay.seek(n).scripts[0][1],truth[n-1])

    def test_prior_confirmed_higher_frame(self):
        peer=candles(2*MINUTE)
        truth=independent(CLOSES)
        for version in (5,6):
            script=source(version,'plot(request.security("X:B","2",ta.cmo(close,3)[1],lookahead=barmerge.lookahead_on))')
            engine=PineRuntime(script,feeds={("X:B","2"):peer},chart_symbol="X:A",chart_timeframe="1")
            context=RequestContext("realtime")
            output=[]
            for i in range(2*len(peer)):
                bar=Bar(i*MINUTE,(i+1)*MINUTE,999,999,999,999,5)
                tick=engine.step(bar,mode="realtime",request_context=context,
                                 request_observation=RequestObservation(bar.time_close))
                output.append(tick.plots[0][1])
            self.assert_results(output,[truth[i//2-1] if i>=2 else None for i in range(len(output))])

    def test_bounds_exact_large_integers_and_finite_extremes(self):
        for args in ('close,0','close,10001','close,true','"text",2','length=2'):
            with self.subTest(args=args), self.assertRaises(PineError):
                PineRuntime(source(6,f'plot(ta.cmo({args}))')).step(candles()[0])
        precise=TAStatisticsCall("cmo")
        large=2**55
        self.assertEqual([precise.update(x,3) for x in [large,large+1,large+3,large+2]],
                         [None,None,None,50])
        for magnitude in (1e308,int(1e308)):
            extreme=TAStatisticsCall("cmo")
            series = [extreme.update(x,3) for x in [-magnitude,magnitude,-magnitude,magnitude]]
            self.assertEqual(series[:3],[None,None,None])
            self.assertAlmostEqual(series[3],100/3)
            self.assertAlmostEqual(extreme.update(-magnitude,3),-100/3)
