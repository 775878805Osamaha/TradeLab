"""Rank equals the largest nonzero minor of small admitted score matrices."""
from itertools import combinations, permutations
from math import prod
from random import Random
import unittest

from pine_collections import PineCollectionError
from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_tabular_collections import dispatch_matrix as call
from test_pine_matrix_algebra import make


def minor_det(rows, indexes, cols):
    return sum((-1)**sum(p[i]>p[j] for i in range(len(p)) for j in range(i+1,len(p)))
               * prod(rows[r][cols[p[i]]] for i,r in enumerate(indexes))
               for p in permutations(range(len(cols))))


class MatrixRank(unittest.TestCase):
    def test_independent_largest_nonzero_minor_and_transpose(self):
        rng=Random(731)
        for height in range(1,5):
            for width in range(1,5):
                for _ in range(24):
                    rows=[[rng.randrange(-2,3) for _ in range(width)] for _ in range(height)]
                    expected=max((size for size in range(1,min(height,width)+1)
                                  if any(minor_det(rows,r,c) for r in combinations(range(height),size)
                                         for c in combinations(range(width),size))),default=0)
                    m=make("int",rows)
                    self.assertEqual(call("rank",m),expected)
                    self.assertEqual(call("rank",call("transpose",m)),expected)
                    self.assertEqual(tuple(m._items),tuple(x for row in rows for x in row))

    def test_exact_represented_units_and_missing_rejection(self):
        n=2**53
        self.assertEqual(call("rank",make("int",[[n+1,n],[n,n-1]])),2)
        self.assertEqual(call("rank",make("float",[[1e-250,0.],[0.,1e250]])),2)
        for kind, rows in (("float",[[None,1.]]),("int",[[1]*9]),("string",[["s"]])):
            with self.subTest(kind=kind,rows=rows):
                if kind=="string":
                    from pine_tabular_collections import construct_matrix
                    m=construct_matrix("new","string",1,1,"s")
                else:
                    m=make(kind,rows)
                with self.assertRaises(PineCollectionError):
                    call("rank",m)

    def test_v5_v6_runtime_method_namespace_and_rollback_restore(self):
        body="""
indicator("Confirmations independence")
var matrix<float> m=matrix.new<float>(2,3,0)
m.set(0,0,1)
if close>10
    m.set(1,1,1)
a=matrix.rank(id=m)
b=m.rank()
plot(a)
plot(b[1])
"""
        for version in (5,6):
            code=f"//@version={version}"+body
            live,replay,resumed=(PineRuntime(code) for _ in range(3))
            for i,(close,expected) in enumerate(((10,(1,None)),(10,(1,1)),(12,(2,1)),(10,(2,2)))):
                t=i*60_000
                price=Bar(t,t+60_000,10,15,9,close,3)
                provisional=Bar(t,t+60_000,10,14,9,14,1)
                self.assertEqual(live.step(provisional,mode="realtime",confirmed=False).plots[0][1],2)
                checked=live.step(price,mode="realtime")
                self.assertEqual(tuple(v for _,v in checked.plots),expected)
                replay.chart_meta["chart.right_visible_bar_time"]=t
                frame=replay.step(price,mode="replay")
                self.assertEqual(frame.plots,checked.plots)
                if i==1:
                    state=capture(2,(("rank",replay),),(("rank",frame,None),))
                    restore(state,2,(("rank",resumed),),price)
                elif i>=2:
                    resumed.chart_meta["chart.right_visible_bar_time"]=t
                    self.assertEqual(resumed.step(price,mode="replay"),frame)

    def test_repeated_rank_charges_existing_statement_budget(self):
        source="""//@version=6
indicator("Budget")
m=matrix.new<int>(8,8,0)
for i=0 to 1
    r=m.rank()
plot(0)
"""
        vm=PineRuntime(source,statement_budget=1000)
        with self.assertRaisesRegex(PineError,"matrix.rank exceeds the per-update statement budget"):
            vm.step(Bar(0,60_000,10,10,10,10,1))
        self.assertEqual(vm.count,0)
