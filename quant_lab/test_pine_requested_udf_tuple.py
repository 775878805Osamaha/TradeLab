"""Historical/Replay tuple-returning remote UDFs with closed confirmed data."""
import unittest

from pine_feed_context import FeedAvailability, FeedIdentity, RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_replay_checkpoint_codec import CheckpointError, decode_graph, encode_graph
from pine_runtime import Bar, PineError, PineRuntime

MIN=60_000
BODY='''
indicator("Requested tuple")
stats(float x) =>
    var int seen = 0
    seen := seen + 1
    [seen, ta.sma(x, 2), x - open, time]
[n, avg, body, at] = request.security("X:B", "2", stats(close), gaps=barmerge.gaps_on)
plot(n)
plot(avg)
plot(body)
plot(at)
'''
EMPTY=(None,None,None,None)
EXPECTED=(EMPTY,(1,None,1,0),EMPTY,EMPTY,EMPTY,(3,40,1,4*MIN))

def chart(i):
    return Bar(i*MIN,(i+1)*MIN,1,1,1,1,1)

def engine(version,observed,body=BODY):
    remote=[Bar(i*2*MIN,(i+1)*2*MIN-(20_000 if observed and i==1 else 0),
                close-1,close,close-1,close,1) for i,close in enumerate((10,30,50,1_000_000))]
    opts={("observed_feeds" if observed else "feeds"):{("X:B","2"):remote}}
    return PineRuntime(f"//@version={version}\n"+body,chart_symbol="X:A",chart_timeframe="1",**opts)

def values(tick):
    return tuple(value for _,value in tick.plots)

def route(mode):
    return RequestContext(mode,session_id="case" if mode=="replay" else None,availability={
        FeedIdentity("X:B",2*MIN):(FeedAvailability(3*MIN,4*MIN,"unavailable"),),
    })


class RequestedTupleUdfTests(unittest.TestCase):
    def test_historical_and_replay_use_one_closed_child_and_keep_shape_through_gaps(self):
        for version in (5,6):
            for observed in (False,True):
                for mode in ("historical","replay"):
                    with self.subTest(version=version,observed=observed,mode=mode):
                        runtime=engine(version,observed)
                        actual=[]
                        for i in range(6):
                            runtime.chart_meta["chart.right_visible_bar_time"]=i*MIN
                            actual.append(values(runtime.step(chart(i),mode=mode,request_context=route(mode))))
                        self.assertEqual(tuple(actual),EXPECTED)
                        self.assertEqual(len(runtime.remote_contexts),1)
                        child,_=next(iter(runtime.remote_contexts.values()))
                        self.assertEqual(child.count,3)

    def test_checkpoint_recompiles_parameterized_udf_and_rejects_wrong_tuple_arity(self):
        def step(runtime,i,context):
            runtime.chart_meta["chart.right_visible_bar_time"]=i*MIN
            return runtime.step(chart(i),mode="replay",request_context=context)
        for version in (5,6):
            for observed in (False,True):
                context=route("replay")
                runtime=engine(version,observed)
                for i in range(2):
                    tick=step(runtime,i,context)
                document=capture(2,(("tuple",runtime),),(("tuple",tick,None),))
                fresh=engine(version,observed)
                restore(document,2,(("tuple",fresh),),chart(1),context=context)
                self.assertEqual(len(fresh.remote_contexts),1)
                for i in range(2,6):
                    self.assertEqual(step(runtime,i,context),step(fresh,i,context))
                invalid=decode_graph(document)
                invalid[1][0][2][0][2]["probe_value"]=(1,)
                with self.assertRaisesRegex(CheckpointError,"tuple checkpoint probe"):
                    restore(encode_graph(invalid),2,(("tuple",engine(version,observed)),),chart(1),context=context)

    def test_live_lookahead_and_boolean_result_profiles_stay_closed(self):
        # Unknown bool NA semantics are not silently coerced in a v6 tuple.
        boolean=BODY.replace('[seen, ta.sma(x, 2), x - open, time]',
                             '[seen, ta.sma(x, 2), x - open, x > 0]')
        lookahead=BODY.replace('gaps=barmerge.gaps_on','lookahead=barmerge.lookahead_on')
        for version in (5,6):
            with self.assertRaisesRegex(PineError,"declared non-boolean scalar"):
                engine(version,False,boolean).step(chart(1))
            with self.assertRaisesRegex(PineError,"lookahead_off"):
                engine(version,False,lookahead).step(chart(0))
            with self.assertRaisesRegex(PineError,"historical or Replay"):
                engine(version,False).step(chart(0),mode="realtime",confirmed=True,
                    request_context=RequestContext("realtime"),request_observation=RequestObservation(MIN))
