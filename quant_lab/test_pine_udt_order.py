"""V6 array ordering by scalar fields preserves reference identity and Replay."""
import unittest

from pine_array_udt_order import sort_udt_array
from pine_collections import PineArray, PineCollectionError
from pine_frontend import PineError
from pine_graph import PineObject
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from types import SimpleNamespace


BODY = """
indicator("Sort weighted levels")
type Level
    int strength
    string tag
var array<Level> levels = array.from(Level.new(7,"z"), Level.new(2,"b"), Level.new(2,"a"))
string field="tag"
if bar_index == 1
    levels.get(0).strength := 1
array<int> orderByTag = array.sort_indices(levels, sort_field=field)
plot(orderByTag.first())
array.sort(levels, order.ascending, 0)
plot(levels.first().strength)
plot(levels.last().strength)
"""


def candle(i):
    return Bar(i*60_000,(i+1)*60_000,4,4,4,4,1)


class UDTOrderTest(unittest.TestCase):
    def test_stable_exact_ids_signed_range_and_missing_scalar_order(self):
        d=[SimpleNamespace(name="score",dtype="int"),SimpleNamespace(name="text",dtype="string")]
        a,b,c,e=(PineObject("Level",{"score":v,"text":s}) for v,s in (
            (2**53+1,"z"),(2**53,"a"),(2**53,"b"),(None,"a")))
        bridge=lambda item: item.kind if isinstance(item,PineObject) else None
        ids=PineArray("Level",[a,b,c,e],reference_type=bridge)
        order=sort_udt_array("sort_indices",ids,d,"order.ascending","score")
        self.assertEqual(order.values,(1,2,0,3))
        self.assertEqual(ids.values,(a,b,c,e))
        sort_udt_array("sort",ids,d,"order.descending",0)
        self.assertEqual(ids.values,(e,a,b,c))
        self.assertEqual(sort_udt_array("sort_indices",ids,d,"order.ascending","text").values,(0,2,3,1))
        ids._items.append(None)
        before=ids.values
        with self.assertRaisesRegex(PineCollectionError,"non-na IDs"):
            sort_udt_array("sort",ids,d,"order.ascending",0)
        self.assertEqual(ids.values,before)

    def test_v6_const_field_accepts_names_indices_both_routes(self):
        body=BODY.replace('    levels.get(0).strength := 1','    Level head = levels.get(0)\n    head.strength := 1')
        vm=PineRuntime("//@version=6"+body)
        self.assertEqual(tuple(x for _,x in vm.step(candle(0)).plots),(2,2,7))
        self.assertEqual(tuple(x for _,x in vm.step(candle(1)).plots),(1,1,7))
        next_body=body.replace("array.sort(levels, order.ascending, 0)","(levels).sort(sort_field=0)")
        postfix=PineRuntime("//@version=6"+next_body)
        self.assertEqual(tuple(x for _,x in postfix.step(candle(0)).plots),(2,2,7))

    def test_field_requires_const_and_v6_without_silently_changing_output(self):
        base=BODY.replace('    levels.get(0).strength := 1','    Level head = levels.get(0)\n    head.strength := 1')
        for code in (
            "//@version=5"+base,
            "//@version=6"+base.replace('string field="tag"','string field=input.string("tag")'),
            "//@version=6"+base.replace('sort_field=field','sort_field="nonexistent"'),
            "//@version=6"+base.replace('sort_field=field','sort_field=2'),
        ):
            with self.subTest(code=code), self.assertRaisesRegex(PineError,"sort_field"):
                PineRuntime(code).step(candle(0))

    def test_runtime_rolls_back_realtime_and_preserves_replay_sorted_ids(self):
        code="//@version=6"+BODY.replace('    levels.get(0).strength := 1','    Level head = levels.get(0)\n    head.strength := int(close)')
        historical,replay,resumed=(PineRuntime(code) for _ in range(3))
        live=PineRuntime(code,object_mutation_journal=True)
        for i in range(6):
            row = Bar(i*60_000,(i+1)*60_000,1,9,1,1,4)
            provisional = Bar(i*60_000,(i+1)*60_000,1,9,1,9,2)
            live.step(provisional,mode="realtime",confirmed=False)
            target=historical.step(row)
            self.assertEqual(live.step(row,mode="realtime").plots,target.plots)
            replay.chart_meta["chart.right_visible_bar_time"]=row.time
            actual=replay.step(row,mode="replay")
            self.assertEqual(actual.plots,target.plots)
            if i==2:
                state=capture(3,(("udts",replay),),(("udts",actual,None),))
                restore(state,3,(("udts",resumed),),row)
            elif i>2:
                resumed.chart_meta["chart.right_visible_bar_time"]=row.time
                self.assertEqual(resumed.step(row,mode="replay"),actual)
