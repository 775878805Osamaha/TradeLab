"""Numeric order operations use exact values, stable local ties and atomic rollback."""
import unittest

from pine_collections import PineArray, PineCollectionError, dispatch_array
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime

LARGE=9007199254740993
PREVIOUS=LARGE-1
BODY='''
indicator("Array Rank")
var array<int> a = array.from(9007199254740993,9007199254740992,3,1)
if barstate.isfirst
    array.set(a,2,na)
var array<int> alias = a
if not barstate.isconfirmed
    array.sort(alias,order.ascending)
plot(array.first(a))
string dir = bar_index % 2 == 0 ? order.descending : order.ascending
array<int> ranking = array.sort_indices(order=dir,id=a)
array<int> ascending = a.sort_indices()
plot(a.get(ranking.first()))
plot(a.get(ascending.first()))
if bar_index % 3 == 0
    (alias).sort(order=order.descending)
else if bar_index % 3 == 1
    array.sort(id=alias)
else
    alias.sort(order=order.descending)
plot(array.first(alias))
plot(array.last(a))
'''

def candle(i):
    return Bar(i*60000,(i+1)*60000,1,1,1,1,1)

def values(tick):
    return tuple(value for _,value in tick.plots)

class NumericArraySortingTests(unittest.TestCase):
    def test_sort_and_ranking_are_exact_and_keep_duplicate_order(self):
        arr=PineArray("int",[LARGE,None,PREVIOUS,1,1])
        before=tuple(arr[i] for i in range(len(arr)))
        for direction,result in [
            ("order.ascending",(3,4,2,0,1)),("order.descending",(1,0,2,3,4)),
        ]:
            order=dispatch_array("sort_indices",arr,direction)
            self.assertEqual(tuple(order[i] for i in range(len(order))),result)
            self.assertEqual(tuple(arr[i] for i in range(len(arr))),before)
        self.assertIsNone(dispatch_array("sort",arr,"order.descending"))
        self.assertEqual(tuple(arr[i] for i in range(len(arr))),(None,LARGE,PREVIOUS,1,1))
        self.assertEqual(len(dispatch_array("sort_indices",PineArray("int"))),0)
        for invalid in (True,None,"other"):
            with self.assertRaises(PineCollectionError):
                dispatch_array("sort",arr,invalid)
        with self.assertRaises(PineCollectionError):
            dispatch_array("sort_indices",PineArray("bool",[True,False]))

    def test_namespace_postfix_alias_and_journal_match_confirmed_replay(self):
        for version in (5,6):
            source=f"//@version={version}\n"+BODY
            histories=[PineRuntime(source,object_mutation_journal=journal) for journal in (True,False)]
            lives=[PineRuntime(source,object_mutation_journal=journal) for journal in (True,False)]
            first=LARGE
            for i in range(8):
                low=i%3==1
                expected=(first,None if i%2==0 else 1,1,1 if low else None,None if low else 1)
                for history,live in zip(histories,lives):
                    self.assertEqual(values(history.step(candle(i))),expected)
                    unconfirmed=live.step(candle(i),mode="realtime",confirmed=False)
                    self.assertEqual(values(unconfirmed)[0],1)
                    self.assertEqual(values(live.step(candle(i),mode="realtime",confirmed=True)),expected)
                first=1 if low else None
            def step(runtime,i):
                runtime.chart_meta['chart.right_visible_bar_time']=i*60000
                return runtime.step(candle(i),mode="replay")
            replay=PineRuntime(source,object_mutation_journal=False)
            for i in range(4):
                last=step(replay,i)
            checkpoint=capture(4,(("rank",replay),),(("rank",last,None),))
            restored=PineRuntime(source,object_mutation_journal=False)
            restore(checkpoint,4,(("rank",restored),),candle(3))
            for i in range(4,8):
                self.assertEqual(step(restored,i),step(replay,i))
