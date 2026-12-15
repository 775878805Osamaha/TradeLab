"""Documented collection queries on actual persistent Pine runtime state."""
import unittest

from pine_collections import PineArray, PineCollectionError, dispatch_array
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_tabular_collections import PineMatrix, dispatch_matrix


def row(i):
    return Bar(60_000*i,60_000*(i+1),1,9,1,2+i,4)


class CollectionQueries(unittest.TestCase):
    def test_numeric_matrix_extrema_and_trace_keep_exact_diagonal_and_na(self):
        matrix=PineMatrix("int",2,2)
        for r,c,v in ((0,0,2**53+1),(0,1,4),(1,1,-2)):
            dispatch_matrix("set",matrix,r,c,v)
        self.assertEqual(dispatch_matrix("max",matrix),2**53+1)
        self.assertEqual(dispatch_matrix("min",matrix),-2)
        self.assertEqual(dispatch_matrix("trace",matrix),2**53-1)
        self.assertIsNone(dispatch_matrix("get",matrix,1,0))
        dispatch_matrix("set",matrix,1,1,None)
        self.assertIsNone(dispatch_matrix("trace",matrix))
        self.assertIsNone(dispatch_matrix("max",PineMatrix("float",2,3)))
        with self.assertRaisesRegex(PineCollectionError,"square"):
            dispatch_matrix("trace",PineMatrix("float",3,2,1.5))
        with self.assertRaisesRegex(PineCollectionError,"integer range"):
            dispatch_matrix("trace",PineMatrix("int",2,2,2**63-1))

    def test_quantifiers_and_stable_literal_string_order(self):
        flags=PineArray("bool",(True,True,False))
        signed=PineArray("float",(-1.5,0,2))
        self.assertTrue(dispatch_array("some",flags))
        self.assertFalse(dispatch_array("every",flags))
        self.assertTrue(dispatch_array("some",signed))
        self.assertFalse(dispatch_array("every",signed))
        self.assertTrue(dispatch_array("every",PineArray("int",(-2,9))))
        self.assertFalse(dispatch_array("some",PineArray("int")))
        self.assertTrue(dispatch_array("every",PineArray("int")))
        with self.assertRaises(PineCollectionError):
            dispatch_array("some",PineArray("float",(None,1.0)))
        strings=PineArray("string",("ب",None,"a","ب","A"))
        self.assertEqual(dispatch_array("sort_indices",strings).values,(4,2,0,3,1))
        self.assertEqual(strings.values,("ب",None,"a","ب","A"))
        dispatch_array("sort",strings,"order.descending")
        self.assertEqual(strings.values,(None,"ب","ب","a","A"))

    def test_v5_v6_qualified_calls_and_exact_replay_after_provisional_tick(self):
        script="""
indicator("Collection diagnostic")
var matrix<float> m=matrix.new<float>(2,2,1.0)
m.set(0,0,close)
m.set(1,0,10.0)
var array<float> checks=array.from(1.0,2.0)
checks.set(0,close-bar_index)
plot(matrix.trace(id=m))
plot((m).max())
plot(m.min())
plot(array.every(id=checks) ? 1 : 0)
plot(checks.some() ? 1 : 0)
"""
        for version in (5,6):
            code=f"//@version={version}"+script
            history,replay,resumed=(PineRuntime(code) for _ in range(3))
            live=PineRuntime(code,object_mutation_journal=True)
            for i in range(5):
                bar=row(i)
                provisional=Bar(bar.time,bar.time_close,1,9,1,9,2)
                live.step(provisional,mode="realtime",confirmed=False)
                natural=history.step(bar)
                self.assertEqual(tuple(v for _,v in natural.plots),(3+i,10,1,1,1))
                self.assertEqual(live.step(bar,mode="realtime").plots,natural.plots)
                replay.chart_meta["chart.right_visible_bar_time"]=bar.time
                actual=replay.step(bar,mode="replay")
                self.assertEqual(actual.plots,natural.plots)
                if i==2:
                    state=capture(3,(("collections",replay),),(("collections",actual,None),))
                    restore(state,3,(("collections",resumed),),bar)
                elif i>2:
                    resumed.chart_meta["chart.right_visible_bar_time"]=bar.time
                    self.assertEqual(resumed.step(bar,mode="replay"),actual)
