"""Generic matrix predicate witnesses: v5/v6, rollback, and Replay."""
from itertools import product
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_tabular_collections import dispatch_matrix as call
from test_pine_matrix_algebra import make


class MatrixInspection(unittest.TestCase):
    def test_exhaustive_binary_three_by_three(self):
        for cells in product(range(2), repeat=9):
            rows = [list(cells[i:i+3]) for i in (0, 3, 6)]
            transposed = tuple(x for col in zip(*rows) for x in col)
            m = make("int", rows)
            witnesses = {
                "is_square": True,
                "is_binary": True,
                "is_zero": sum(cells) == 0,
                "is_identity": cells == (1,0,0,0,1,0,0,0,1),
                "is_diagonal": set(i for i,v in enumerate(cells) if v) <= {0,4,8},
                "is_antidiagonal": set(i for i,v in enumerate(cells) if v) <= {2,4,6},
                "is_symmetric": cells == transposed,
                "is_antisymmetric": sum(cells) == 0,
                "is_triangular": (not (cells[1]+cells[2]+cells[5])
                                  or not (cells[3]+cells[6]+cells[7])),
            }
            for method, expected in witnesses.items():
                self.assertIs(call(method,m), expected)
            self.assertEqual(tuple(m._items), cells)

    def test_float_antisymmetry_rectangular_and_na(self):
        self.assertTrue(call("is_antisymmetric", make("float", [[0.,-2.5],[2.5,0.]])))
        self.assertFalse(call("is_antisymmetric", make("float", [[1.,-2.5],[2.5,0.]])))
        self.assertFalse(call("is_triangular",make("int",[[1,0,0],[0,1,0]])))
        self.assertTrue(call("is_binary",make("float",[[1.,0.,1.]])))
        m=make("float",[[None,0.],[0.,1.]])
        self.assertTrue(call("is_square",m))
        for method in ("is_symmetric","is_diagonal","is_binary","is_zero"):
            self.assertFalse(call(method,m))

    def test_real_runtime_live_rollback_replay_and_checkpoint(self):
        for version in (5,6):
            src=f"""//@version={version}
indicator("Matrix structure confirmation")
var matrix<float> m = matrix.new<float>(2,2,0)
m.set(0,0,1)
m.set(1,1,1)
if close>10
    m.set(1,0,1)
accepted=matrix.is_identity(id=m) and m.is_symmetric()
plot(accepted ? 20 : 0)
plot(accepted[1] ? 10 : 0)
"""
            vm, replay, resumed = (PineRuntime(src) for _ in range(3))
            for i,(close,first) in enumerate(((10,20),(10,20),(12,0),(10,0),(10,0))):
                t=i*60_000
                bar=Bar(t,t+60_000,10,15,9,close,3)
                provisional=Bar(t,t+60_000,10,15,9,14,1)
                self.assertEqual(vm.step(provisional,mode="realtime",confirmed=False).plots[0][1],0)
                checked=vm.step(bar,mode="realtime")
                self.assertEqual(checked.plots[0][1],first)
                replay.chart_meta["chart.right_visible_bar_time"]=t
                frame=replay.step(bar,mode="replay")
                self.assertEqual(frame.plots,checked.plots)
                if i==1:
                    state=capture(2,(("confirm",replay),),(("confirm",frame,None),))
                    restore(state,2,(("confirm",resumed),),bar)
                elif i>1:
                    resumed.chart_meta["chart.right_visible_bar_time"]=t
                    self.assertEqual(resumed.step(bar,mode="replay"),frame)

    def test_matrix_inspections_charge_budget(self):
        source="""//@version=6
indicator("Bound")
m=matrix.new<int>(24,24,0)
plot(m.is_zero() ? 1 : 0)
"""
        vm=PineRuntime(source,statement_budget=1000)
        with self.assertRaisesRegex(PineError,"matrix.is_zero exceeds the per-update statement budget"):
            vm.step(Bar(0,60_000,10,10,10,10,1))
        self.assertEqual(vm.count,0)
