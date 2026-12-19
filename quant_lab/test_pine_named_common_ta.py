"""The named binder reaches exactly the same v5/v6 TA states as positional use."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineError, PineRuntime

MIN=60_000
CLOSES=(4,8,7,9,3,12,11,1,0,5,6,7,2,2,9,1,3,6)
ARGS=[
    ("ta.macd(siglen=3,slowlen=4,source=close,fastlen=2)","ta.macd(close,2,4,3)"),
    ("ta.rsi(length=3,source=close)","ta.rsi(close,3)"),
    ("ta.ema(close,length=4)","ta.ema(close,4)"),
    ("ta.sma(length=2,source=close)","ta.sma(close,2)"),
    ("ta.rma(source=close,length=3)","ta.rma(close,3)"),
    ("ta.wma(length=4,source=close)","ta.wma(close,4)"),
    ("ta.atr(length=3)","ta.atr(3)"),
    ("ta.stdev(length=3,source=close)","ta.stdev(close,3)"),
    ("ta.stdev(length=3,source=close,biased=false)","ta.stdev(close,3,false)"),
    ("ta.variance(source=close,length=3)","ta.variance(close,3)"),
    ("ta.variance(biased=false,length=3,source=close)","ta.variance(close,3,false)"),
]

def program(version,index):
    return (f'//@version={version}\nindicator("Named study witness")\n'
            f'[mac,sig,hist]={ARGS[0][index]}\nplot(mac)\nplot(sig)\nplot(hist)\n'
            + '\n'.join('plot('+pair[index]+')' for pair in ARGS[1:]))

def bar(i,confirmed=True,interval=MIN,prices=CLOSES):
    c=prices[i] if confirmed else 4
    return Bar(i*interval,(i+1)*interval,4,max(4,c)+int(confirmed),
                min(4,c)-int(confirmed),c,int(confirmed))

class NamedCommonTATests(unittest.TestCase):
    def test_history_realtime_and_durable_continuation_match_positional(self):
        for version in (5,6):
            named=program(version,0)
            positional=program(version,1)
            h,p=PineRuntime(named),PineRuntime(positional)
            live,peer=PineRuntime(named),PineRuntime(positional)
            for i in range(len(CLOSES)):
                self.assertEqual(h.step(bar(i)),p.step(bar(i)))
                for confirmed in (False,True):
                    self.assertEqual(live.step(bar(i,confirmed),mode="realtime",confirmed=confirmed),
                                     peer.step(bar(i,confirmed),mode="realtime",confirmed=confirmed))
            def step(runtime,i):
                runtime.chart_meta["chart.right_visible_bar_time"]=i*MIN
                return runtime.step(bar(i),mode="replay")
            writer=PineRuntime(named)
            for i in range(8):
                last=step(writer,i)
            checkpoint=capture(8,(("study",writer),),(("study",last,None),))
            client=PineRuntime(named)
            restore(checkpoint,8,(("study",client),),bar(7))
            for i in range(8,len(CLOSES)):
                self.assertEqual(step(client,i),step(writer,i))

    def test_named_lagged_remote_rsi_uses_only_the_confirmed_bucket(self):
        remote=[bar(i,interval=2*MIN,prices=(3,1,2,9,1,1,2,2,0,4,6,8)) for i in range(12)]
        for version in (5,6):
            source=(f'//@version={version}\nindicator("HTF witness")\n'
                    'plot(request.security("X:REMOTE","2",ta.rsi(length=3,source=close)[1],lookahead=barmerge.lookahead_on))\n')
            oracle=PineRuntime(f'//@version={version}\nindicator("Reference")\nplot(ta.rsi(close,3))')
            peers=[oracle.step(candle).plots[-1][1] for candle in remote]
            engine=PineRuntime(source,chart_symbol="X:LOCAL",chart_timeframe="1",feeds={("X:REMOTE","2"):remote})
            for i in range(24):
                actual=engine.step(Bar(i*MIN,(i+1)*MIN,1,1,1,1,1),mode="realtime",confirmed=True,
                    request_context=RequestContext("realtime"),request_observation=RequestObservation((i+1)*MIN))
                self.assertEqual(actual.plots[-1][1],None if i<2 else peers[i//2-1])

    def test_invalid_named_binding_is_not_silently_accepted(self):
        for call in ("ta.rsi(length=3)", "ta.ema(close,source=close,length=3)",
                "ta.macd(source=close,fastlen=1,slowlen=4,signal=3)",
                "ta.variance(source=close,length=3,biased=1)", "ta.atr(length=0)"):
            with self.subTest(call=call),self.assertRaises(PineError):
                PineRuntime('//@version=6\nindicator("Diagnostics")\nplot('+call+')').step(bar(0))
