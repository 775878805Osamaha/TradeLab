"""Ranked min/max selects zero-based order statistics, not distinct levels."""
import unittest

from pine_collections import PineArray, PineCollectionError, dispatch_array
from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime


def candle(i, c=10):
    return Bar(60_000*i,60_000*(i+1),10,20,6,c,2)


class RankedExtrema(unittest.TestCase):
    def test_duplicates_na_and_storage_order(self):
        array=PineArray("int",[9,None,0,9,1,-2])
        for method, values in (("min",[-2,0,1,9,9]),("max",[9,9,1,0,-2])):
            self.assertEqual([dispatch_array(method,array,i) for i in range(5)],values)
            before=(9,None,0,9,1,-2)
            self.assertEqual(array.values,before)
            self.assertEqual(dispatch_array(method,array),values[0])
            self.assertEqual(array.values,before)
            self.assertIsNone(dispatch_array(method,PineArray("float",[None,None]),1))
            self.assertIsNone(dispatch_array(method,PineArray("float",[]),1))
            for rank in (-1,True,1.0,None,5):
                with self.assertRaises(PineCollectionError):
                    dispatch_array(method,array,rank)

    def test_v5_v6_named_method_typed_empty_and_dynamic_rank(self):
        for version in (5,6):
            code=f"""//@version={version}
indicator("Rank")
a=array.from(5,-2,0,9,1)
float[] empty=array.new_float(3)
b=bar_index%2
hi=array.max(nth=b,id=a)
lo=a.min(nth=1)
missing=array.max(nth=1,id=empty)
alsoMissing=empty.min(1)
plot(hi)
plot(lo)
plot(missing+1)
plot(alsoMissing+1)
plot(a.get(0))
"""
            vm=PineRuntime(code)
            for i, value in enumerate((9,5,9,5)):
                frame=vm.step(candle(i))
                self.assertEqual(tuple(v for _,v in frame.plots),(value,0,None,None,5))
            self.assertEqual((vm.types["hi"],vm.types["lo"]),("int","int"))
            self.assertEqual((vm.types["missing"],vm.types["alsoMissing"]),("float","float"))

    def test_live_rollback_and_replay_after_warmup(self):
        code="""//@version=6
indicator("Stateful ranks")
var float[] seen=array.new_float(0)
seen.push(close)
r=seen.size()>1 ? seen.max(1) : float(na)
plot(r)
plot(seen.size())
"""
        live,replay,resumed=(PineRuntime(code) for _ in range(3))
        for i,(c,want) in enumerate(((10,None),(12,10.),(15,12.),(13,13.))):
            final=candle(i,c)
            live.step(candle(i,19),mode="realtime",confirmed=False)
            closed=live.step(final,mode="realtime")
            self.assertEqual(tuple(v for _,v in closed.plots),(want,i+1))
            replay.chart_meta["chart.right_visible_bar_time"]=final.time
            frame=replay.step(final,mode="replay")
            self.assertEqual(frame.plots,closed.plots)
            if i==1:
                saved=capture(2,(("rank",replay),),(("rank",frame,None),))
                restore(saved,2,(("rank",resumed),),final)
            elif i>1:
                resumed.chart_meta["chart.right_visible_bar_time"]=final.time
                self.assertEqual(resumed.step(final,mode="replay"),frame)

    def test_rank_consumes_existing_statement_budget(self):
        code="""//@version=6
indicator("Bound")
int[] a=array.new_int(100,7)
for i=0 to 2
    r=a.max(1)
plot(1)
"""
        vm=PineRuntime(code,statement_budget=1000)
        with self.assertRaisesRegex(PineError,"rank exceeds.*statement budget"):
            vm.step(candle(0))
        self.assertEqual(vm.count,0)
