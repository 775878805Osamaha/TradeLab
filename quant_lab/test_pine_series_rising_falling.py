"""Bounded strict prior-observation trend predicates, not native NA parity."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_series_ops import SeriesCall

MIN=60_000
CLOSES=(6,9,80,8,10,4,2,99,3,12,12,1,100,13,5,15,15,100,18,2)
BODY='''
indicator("Causal trend")
up(float x,int n) =>
    ta.rising(length=n, source=x)
float src = bar_index % 5 == 2 ? na : close
int n = bar_index % 4 + 1
bool a = up(src,n)
bool b = ta.falling(src,n)
plot(a ? 1 : 0)
plot(b ? 1 : 0)
'''

def bar(i,width=MIN,confirmed=True):
    value=CLOSES[i] if confirmed else 10
    return Bar(i*width,(i+1)*width,10,max(10,value),min(10,value),value,int(confirmed))

def values(tick):
    return tuple(value for _,value in tick.plots)


class RisingFallingTests(unittest.TestCase):
    def test_exact_dynamic_limits_missing_values_and_large_ints(self):
        up=SeriesCall("rising")
        self.assertFalse(up.update(2**53,1))
        self.assertTrue(up.update(2**53+1,1))
        self.assertFalse(up.update(2**53+1,1))
        previous=tuple(up.values)
        self.assertFalse(up.update(None,1))
        for invalid in (0,5001,True,1.5):
            with self.assertRaisesRegex(ValueError,"length"):
                up.update(2,invalid)
        self.assertEqual(tuple(up.values),previous)
        for i in range(6000):
            up.update(i,1)
        self.assertEqual(len(up.values),5000)
        self.assertTrue(up.update(6000,5000))

    def test_nested_named_calls_live_rollbacks_and_exact_replay_restore(self):
        for version in (5,6):
            source=f"//@version={version}\n"+BODY
            history=PineRuntime(source)
            live=PineRuntime(source)
            admitted=[]
            for i,x in enumerate(CLOSES):
                n=i%4+1
                expected=(0,0)
                if i%5!=2:
                    if len(admitted)>=n:
                        expected=(int(x>max(admitted[-n:])),int(x<min(admitted[-n:])))
                    admitted.append(x)
                self.assertEqual(values(history.step(bar(i))),expected)
                live.step(bar(i,confirmed=False),mode="realtime",confirmed=False)
                self.assertEqual(values(live.step(bar(i),mode="realtime",confirmed=True)),expected)
                self.assertTrue(all(len(call.values)==len(admitted) for call in live.ta.values()))
            def step(runtime,i):
                runtime.chart_meta["chart.right_visible_bar_time"]=i*MIN
                return runtime.step(bar(i),mode="replay")
            replay=PineRuntime(source)
            for i in range(9):
                tick=step(replay,i)
            data=capture(9,(("trend",replay),),(("trend",tick,None),))
            restored=PineRuntime(source)
            restore(data,9,(("trend",restored),),bar(8))
            for i in range(9,20):
                self.assertEqual(step(restored,i),step(replay,i))

    def test_htf_prior_closed_bucket_only(self):
        for version in (5,6):
            source=f'''//@version={version}
indicator("Trend")
[a,b]=request.security("X:B","2",[(ta.rising(close,2) ? 1 : 0)[1],(ta.falling(close,2) ? 1 : 0)[1]],lookahead=barmerge.lookahead_on)
plot(a)
plot(b)
'''
            remote=[bar(i,2*MIN) for i in range(20)]
            runtime=PineRuntime(source,chart_symbol="X:A",chart_timeframe="1",feeds={("X:B","2"):remote})
            for i in range(40):
                previous=i//2-1
                expected=(None,None) if previous<0 else (0,0) if previous<2 else (
                    int(CLOSES[previous]>max(CLOSES[previous-2:previous])),
                    int(CLOSES[previous]<min(CLOSES[previous-2:previous])))
                tick=runtime.step(Bar(i*MIN,(i+1)*MIN,1,1,1,1,1),mode="realtime",
                    confirmed=True,request_context=RequestContext("realtime"),
                    request_observation=RequestObservation((i+1)*MIN))
                self.assertEqual(values(tick),expected)
