"""Tuple assignment keeps verified missing-column types without replacing na."""
import unittest

from pine_feed_context import FeedAvailability, FeedIdentity, RequestContext
from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime

M = 60_000


def candle(i, period=1, price=10):
    return Bar(i*period*M,(i+1)*period*M,price,price,price,price,1)


def values(result):
    return tuple(v for _,v in result.plots)


class TypedMissingTuple(unittest.TestCase):
    def test_scoped_udt_and_nested_tuple_types_do_not_evaluate_unselected_arm(self):
        body = """indicator("typed ready")
type Bucket
    float previous
pair() =>
    float[] empty = array.new_float()
    float pending = bar_index == 0 ? float(na) : close
    Bucket bucket = Bucket.new(pending)
    [sample, _] = [bucket.previous, 99]
    [sample, bar_index == 0 ? int(na) : bar_index,
     bar_index >= 0 ? float(na) : empty.get(0)]
[p, seq, unused] = pair()
alias = p
last = seq[1]
inactive = unused
plot(alias)
plot(last)
plot(inactive)
"""
        for version in (5,6):
            for mode in ("historical","replay"):
                with self.subTest(version=version,mode=mode):
                    runtime=PineRuntime(f"//@version={version}\n"+body)
                    for i, expected in enumerate(((None,None,None),(11,None,None),(12,1,None))):
                        self.assertEqual(values(runtime.step(candle(i,price=10+i),mode=mode)),
                                         expected)
                    self.assertEqual((runtime.types["p"],runtime.types["seq"],runtime.types["unused"]),
                                     ("float","int","float"))
                    self.assertNotIn("_",runtime.types)

    def test_confirmed_htf_gap_columns_keep_distinct_types_and_replay_restore(self):
        body = """indicator("typed HTF")
[p, t] = request.security("X:B","2",[close[1],time[1]],
                        gaps=barmerge.gaps_on,lookahead=barmerge.lookahead_on)
price = p
prev = t[1]
plot(price)
plot(prev)
"""
        def step(runtime,i):
            runtime.chart_meta["chart.right_visible_bar_time"]=i*M
            return runtime.step(candle(i),mode="replay",request_context=context)
        context=RequestContext("replay","tuple-types",availability={
            FeedIdentity("X:B",2*M):(FeedAvailability(0,M,"unavailable"),),
        })
        for version in (5,6):
            with self.subTest(version=version):
                source=f"//@version={version}\n"+body
                args=dict(chart_symbol="X:A",chart_timeframe="1",
                          feeds={("X:B","2"):(candle(0,2,20),candle(1,2,30),candle(2,2,999))})
                runtime=PineRuntime(source,**args)
                output=step(runtime,0)
                self.assertEqual(values(output),(None,None))
                self.assertEqual((runtime.types["price"],runtime.types["prev"]),("float","int"))
                packed=capture(1,(("typed",runtime),),(("typed",output,None),))
                fresh=PineRuntime(source,**args)
                restore(packed,1,(("typed",fresh),),candle(0),context=context)
                for i, expected in enumerate(((None,None),(20,None),(None,0),(30,None)),1):
                    a,b=step(runtime,i),step(fresh,i)
                    self.assertEqual(a,b)
                    self.assertEqual(values(a),expected)
                self.assertFalse(runtime.remote_contexts)

    def test_unknown_na_remains_untyped_and_cannot_use_previous_tuple_hint(self):
        source="""//@version=6
indicator("No guesses")
[a,b]=[float(na),int(na)]
[c,d]=[na,9]
unknown=c
plot(unknown)
"""
        runtime=PineRuntime(source)
        with self.assertRaisesRegex(PineError,"declaration starts with na"):
            runtime.step(candle(0))
        self.assertEqual(runtime.count,0)
        self.assertEqual(runtime.types,{})
