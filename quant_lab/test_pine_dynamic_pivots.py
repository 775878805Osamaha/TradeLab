"""Causal v5/v6 dynamic pivot witnesses; no native tie-policy claim."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineError, PineRuntime
from pine_ta import TACall
from pine_ta_extended import DynamicPivotCall

MIN=60_000
CLOSES=(2,5,8,8,4,3,7,9,1,2,8,1,6,2,4,12,10,1,2,16)
BODY='''
indicator("Asymmetric confirmation")
max_bars_back(close, 5)
left = bar_index % 2 + 1
right = (bar_index * 2) % 3 + 1
plot(ta.pivothigh(close,left,right))
plot(ta.pivotlow(left,right))
'''

def source(version,body=BODY):
    return f"//@version={version}\n"+body

def bar(i,width=MIN,confirmed=True):
    x=CLOSES[i]
    return Bar(i*width,(i+1)*width,x,x+1 if confirmed else x,
               x-1 if confirmed else x,x,1 if confirmed else 0)

def pair(tick):
    return tuple(value for _,value in tick.plots)

def oracle(i,high):
    left,right=i%2+1,(i*2)%3+1
    end=i-right
    if end-left<0:
        return None
    def value(j):
        return CLOSES[j] if high else CLOSES[j]-1
    extreme=max(range(end-left,i+1),key=lambda j:((1 if high else -1)*value(j),j))
    return value(end) if extreme==end else None

class DynamicPivotsTests(unittest.TestCase):
    def test_history_and_realtime_commit_once_per_confirmed_bar(self):
        for version in (5,6):
            realtime=PineRuntime(source(version))
            historical=PineRuntime(source(version))
            for i in range(len(CLOSES)):
                with self.subTest(version=version,index=i):
                    expected=(oracle(i,True),oracle(i,False))
                    self.assertEqual(pair(historical.step(bar(i))),expected)
                    realtime.step(bar(i,confirmed=False),mode="realtime",confirmed=False)
                    tick=realtime.step(bar(i),mode="realtime",confirmed=True)
                    self.assertEqual(pair(tick),expected)
                    self.assertEqual(len(realtime.ta),2)
                    self.assertTrue(all(type(call) is DynamicPivotCall and len(call.values)==i+1
                                        for call in realtime.ta.values()))

    def test_restore_parameterized_runtime_and_fixed_existing_larger_history(self):
        for version in (5,6):
            def step(runtime,i):
                runtime.chart_meta["chart.right_visible_bar_time"]=i*MIN
                return runtime.step(bar(i),mode="replay")
            runtime=PineRuntime(source(version))
            for i in range(10):
                last=step(runtime,i)
            state=capture(10,(("pivots",runtime),),(("pivots",last,None),))
            restored=PineRuntime(source(version))
            restore(state,10,(("pivots",restored),),bar(9))
            for i in range(10,len(CLOSES)):
                self.assertEqual(step(restored,i),step(runtime,i))
            static=PineRuntime(source(version,'indicator("Fixed")\nleft=input.int(6000)\nplot(ta.pivothigh(left,2))'))
            static.step(bar(0))
            call,=static.ta.values()
            self.assertIs(type(call),TACall)
            self.assertEqual(call._values.maxlen,6003)
            local=PineRuntime(source(version,
                'indicator("Fixed local")\nleft=input.int(6000)\nfloat v=na\n'
                'if bar_index==0\n    v := ta.pivothigh(left,2)\nplot(v)'))
            local.step(bar(0))
            call,=local.ta.values()
            self.assertIs(type(call),TACall)
            self.assertEqual(call._values.maxlen,6003)

    def test_confirmed_htf_dynamic_pivot_uses_previous_remote_bucket(self):
        data=[bar(i,2*MIN) for i in range(len(CLOSES))]
        body='''
indicator("Confirmed HTF pivot")
plot(request.security("X:B","2", ta.pivothigh(close,bar_index%2+1,(bar_index*2)%3+1)[1], lookahead=barmerge.lookahead_on))
'''
        for version in (5,6):
            runtime=PineRuntime(source(version,body),chart_symbol="X:A",chart_timeframe="1",
                                feeds={("X:B","2"):data})
            for i in range(len(CLOSES)*2):
                tick=runtime.step(Bar(i*MIN,(i+1)*MIN,1,1,1,1,1),
                    mode="realtime",confirmed=True,request_context=RequestContext("realtime"),
                    request_observation=RequestObservation((i+1)*MIN))
                self.assertEqual(pair(tick),(None if i<2 else oracle(i//2-1,True),))

    def test_dynamic_width_guard_does_not_accept_nonintegers_or_oversize(self):
        for text in ("bar_index + 5001", "bar_index - 1", "bar_index + 1.5"):
            runtime=PineRuntime(source(6,f'indicator("Guard")\nplot(ta.pivotlow({text},1))\n'))
            with self.assertRaisesRegex(PineError,"dynamic pivot strengths"):
                runtime.step(bar(0))
