"""Fixed-grid closed requested expressions; no developing or native claims."""
import unittest

from pine_feed_context import FeedIdentity, RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineError, PineRuntime

MIN = 60_000
PEER = FeedIdentity("X:B", 2 * MIN)
CASES = ((None,None,None,None),(None,None,None,None),(None,None,10,None),
         (None,None,10,None),(20,20,30,20),(20,20,30,None),(40,20,50,40),(40,20,50,None))
BODY = '''
indicator("Confirmed calculation")
calc() =>
    ta.sma(close, 2)
[smooth, delta, raw] = request.security("X:B", "2", [calc()[1], close[1] - close[2], close[1]], lookahead=barmerge.lookahead_on)
plot(smooth)
plot(delta)
plot(raw)
plot(request.security("X:B", "2", calc()[1], gaps=barmerge.gaps_on, lookahead=barmerge.lookahead_on))
'''

def bar(i,value=1,minutes=1):
    return Bar(i*minutes*MIN,(i+1)*minutes*MIN,value,value,value,value,1)

def engine(version,body=BODY,observed=False):
    feeds={("X:B","2"):[bar(i,c,2) for i,c in enumerate((10,30,50,1_000_000))]}
    return PineRuntime(f"//@version={version}\n"+body,chart_symbol="X:A",chart_timeframe="1",
                       **{("observed_feeds" if observed else "feeds"):feeds})

def values(output):
    return tuple(value for _,value in output.plots)


class ConfirmedCalculatedHTFTests(unittest.TestCase):
    def test_live_historical_and_replay_match_without_executing_active_requested_bucket(self):
        for version in (5,6):
            realtime=engine(version)
            historical=engine(version)
            for i,expected in enumerate(CASES):
                chart=bar(i)
                self.assertEqual(values(historical.step(chart)),expected)
                for confirmed in (False,True):
                    with self.subTest(version=version,index=i,confirmed=confirmed):
                        preview={PEER:bar(i//2,99,2)} if i%2==0 or not confirmed else {}
                        asof=chart.time_close if confirmed else chart.time+1000
                        tick=realtime.step(chart,mode="realtime",confirmed=confirmed,
                            request_context=RequestContext("realtime"),
                            request_observation=RequestObservation(asof,preview))
                        self.assertEqual(values(tick),expected)
                        self.assertEqual(len(realtime.remote_contexts),3)
                        self.assertTrue(all(child.count==i//2
                                            for child,_ in realtime.remote_contexts.values()))

    def test_checkpoint_restores_the_sealed_expression_children(self):
        def step(runtime,i):
            runtime.chart_meta['chart.right_visible_bar_time']=i*MIN
            return runtime.step(bar(i),mode="replay")
        for version in (5,6):
            first=engine(version)
            for i in range(5):
                last=step(first,i)
            payload=capture(5,(("sealed",first),),(("sealed",last,None),))
            second=engine(version)
            restore(payload,5,(("sealed",second),),bar(4))
            self.assertEqual(len(second.remote_contexts),3)
            self.assertTrue(all(child.count==2 for child,_ in second.remote_contexts.values()))
            for i in range(5,8):
                self.assertEqual(step(second,i),step(first,i))

    def test_live_unoffset_or_nonfixed_calculation_remains_unsupported(self):
        for text,observed,diagnostic in [
            ('plot(request.security("X:B", "2", ta.sma(close,2), lookahead=barmerge.lookahead_on))',
             False,"unoffset|positive confirmed offset"),
            ('plot(request.security("X:B", "2", ta.sma(close,2)[1]))',
             False,"confirmed fixed HTF grid"),
            ('plot(request.security("X:B", "2", ta.sma(close,2)[1], lookahead=barmerge.lookahead_on))',
             True,"confirmed fixed HTF grid"),
        ]:
            for version in (5,6):
                with self.subTest(version=version,text=text,observed=observed):
                    with self.assertRaisesRegex(PineError,diagnostic):
                        engine(version,'indicator("guard")\n'+text,observed).step(
                            bar(0),mode="realtime",confirmed=True,
                            request_context=RequestContext("realtime"),
                            request_observation=RequestObservation(MIN))
