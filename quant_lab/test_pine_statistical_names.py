"""Public synthetic calculation and Replay fixtures for named rolling TA."""
from fractions import Fraction
import math
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineError, PineRuntime
from pine_ta_statistics import TAStatisticsCall

MIN=60_000
SAMPLE=((10,20),(20,30),(30,15),(40,80),(50,70),(55,75),
        (60,50),(61,42),(62,39),(80,90),(82,99),(95,50))
BODY='''
indicator("Rolling statistics")
float xs=bar_index%4==1 ? na : high
float ys=bar_index%5==2 ? na : close
pos=ta.correlation(xs,ys,3)
named=ta.correlation(length=3,source2=ys,source1=xs)
plot(pos)
plot(named)
plot(ta.linreg(source=close,offset=1,length=3))
plot(ta.linreg(close,3,1))
'''

def get_bar(i,width=MIN,confirmed=True):
    h,c=SAMPLE[i]
    return Bar(i*width,(i+1)*width,c,max(h,c) if confirmed else c,c,c,1 if confirmed else 0)

def values(tick):
    return tuple(value for _,value in tick.plots)

def pearson(rows):
    n=len(rows)
    if n<3:
        return None
    a,b=zip(*rows)
    mean_a,mean_b=Fraction(sum(a),n),Fraction(sum(b),n)
    cov=sum((x-mean_a)*(y-mean_b) for x,y in rows)
    var_a=sum((x-mean_a)**2 for x in a)
    var_b=sum((y-mean_b)**2 for y in b)
    return float(cov)/math.sqrt(var_a*var_b) if var_a and var_b else None

def equal(test,actual,expected):
    if expected is None:
        test.assertIsNone(actual)
    else:
        test.assertAlmostEqual(actual,expected,delta=4e-15)

class RollingStatisticsTests(unittest.TestCase):
    def test_named_arguments_and_closed_pair_sampling_match_across_modes(self):
        for version in (5,6):
            source=f"//@version={version}\n"+BODY
            history=PineRuntime(source)
            live=PineRuntime(source)
            replay=PineRuntime(source)
            pairs=[]
            for i,(high,close) in enumerate(SAMPLE):
                if i%4!=1 and i%5!=2:
                    pairs.append((max(high,close),close))
                expected=pearson(pairs[-3:])
                live.step(get_bar(i,confirmed=False),mode="realtime",confirmed=False)
                a=values(history.step(get_bar(i)))
                b=values(live.step(get_bar(i),mode="realtime",confirmed=True))
                self.assertEqual(a,b)
                equal(self,a[0],expected);self.assertEqual(a[0],a[1])
                self.assertEqual(a[2],a[3])
            for i in range(7):
                replay.chart_meta['chart.right_visible_bar_time']=i*MIN
                last=replay.step(get_bar(i),mode="replay")
            state=capture(7,(("stats",replay),),(("stats",last,None),))
            restored=PineRuntime(source)
            restore(state,7,(("stats",restored),),get_bar(6))
            for i in range(7,12):
                for target in (replay,restored):
                    target.chart_meta['chart.right_visible_bar_time']=i*MIN
                self.assertEqual(restored.step(get_bar(i),mode="replay"),replay.step(get_bar(i),mode="replay"))

    def test_htf_named_correlation_observes_only_previous_closed_bucket(self):
        for version in (5,6):
            source=f'''//@version={version}
indicator("Held correlation")
plot(request.security("X:B","2",ta.correlation(length=3,source2=close,source1=high)[1],lookahead=barmerge.lookahead_on))
'''
            remote=[get_bar(i,2*MIN) for i in range(12)]
            runtime=PineRuntime(source,chart_symbol="X:A",chart_timeframe="1",feeds={("X:B","2"):remote})
            for i in range(24):
                packet=[(x.high,x.close) for x in remote[:i//2]][-3:]
                tick=runtime.step(Bar(i*MIN,(i+1)*MIN,1,1,1,1,1),
                    mode="realtime",confirmed=True,request_context=RequestContext("realtime"),
                    request_observation=RequestObservation((i+1)*MIN))
                equal(self,values(tick)[0],pearson(packet))

    def test_degenerate_inputs_and_existing_limits(self):
        for tuples,expected in [
            ([(1,2),(1,3),(1,4)],None),
            ([(1e16,3),(1e16+2,4),(1e16+4,5)],1),
            ([(-1e308,1e308),(0,0),(1e308,-1e308)],-1),
        ]:
            call=TAStatisticsCall("correlation")
            for x,y in tuples:
                final=call.update(x,y,3)
            equal(self,final,expected)
        for invalid in (0,10001,True):
            with self.assertRaisesRegex(ValueError,"lookback"):
                TAStatisticsCall("correlation").update(1,2,invalid)
        for syntax in ("ta.correlation(source1=high,source1=low,length=3)",
                       "ta.correlation(source1=high,source2=low,lengths=3)",
                       "ta.linreg(source=close,length=3)"):
            with self.assertRaises(PineError):
                PineRuntime('//\x40version=6\nindicator("guard")\nplot('+syntax+')').step(get_bar(0))
