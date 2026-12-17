"""Independent flat-cell witnesses for Pine matrix.avg and matrix.mode."""
from fractions import Fraction
from itertools import product
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_tabular_collections import PineCollectionError, PineMatrix, dispatch_matrix
from test_pine_matrix_algebra import make


class MatrixAggregates(unittest.TestCase):
    def test_exhaustive_rectangular_reductions_preserve_cells(self):
        for cells in product((None, -2, 0, 3), repeat=6):
            values = [c for c in cells if c is not None]
            counts = [(values.count(c), c) for c in sorted(set(values))]
            highest = max((count for count, _ in counts), default=0)
            mode = next((c for count, c in counts if count == highest), None)
            mean = float(Fraction(sum(values), len(values))) if values else None
            matrix = make("int", [cells[:3], cells[3:]])
            self.assertEqual(dispatch_matrix("avg", matrix), mean)
            self.assertEqual(dispatch_matrix("mode", matrix), mode)
            ordered = sorted(values)
            middle = len(ordered) // 2
            median = (None if not ordered else ordered[middle] if len(ordered) % 2
                      else int(Fraction(ordered[middle-1] + ordered[middle], 2)))
            self.assertEqual(dispatch_matrix("median", matrix), median)
            self.assertEqual(tuple(matrix._items), cells)

    def test_empty_float_and_nonnumeric(self):
        for method in ("avg", "mode", "median"):
            self.assertIsNone(dispatch_matrix(method, PineMatrix("int")))
            with self.assertRaisesRegex(PineCollectionError, "requires a numeric matrix"):
                dispatch_matrix(method, PineMatrix("string", 1, 1, "x"))
        matrix = make("float", [[1.25, None, -2.5], [1.25, -2.5, -2.5]])
        self.assertEqual(dispatch_matrix("avg", matrix), -1.0)
        self.assertEqual(dispatch_matrix("mode", matrix), -2.5)

        self.assertEqual(dispatch_matrix("median", matrix), -2.5)
        maximum = float.fromhex("0x1.fffffffffffffp+1023")
        smallest = float.fromhex("0x0.0000000000001p-1022")
        for v in (maximum, smallest):
            self.assertEqual(dispatch_matrix("median", make("float", [[v, v]])), v)
        self.assertEqual(dispatch_matrix("median", make("int", [[-4, -1]])), -2)

    def test_real_v5_v6_typed_na_named_method_replay_and_restore(self):
        for version in (5, 6):
            source = f"""//@version={version}
indicator("Closed matrix stats")
var matrix<int> m=matrix.new<int>(1,4)
var initialMode=matrix.mode(id=m)
var initialMean=m.avg()
var initialMedian=m.median()
if close > 10
    m.set(0,0,9)
    m.set(0,1,9)
    m.set(0,2,4)
a=matrix.avg(id=m)
b=m.mode()
plot(a)
plot(b)
plot(a[1])
plot(matrix.median(id=m))
plot(na(initialMode) and na(initialMean) and na(initialMedian) ? 1 : 0)
"""
            live, replay, resumed = (PineRuntime(source) for _ in range(3))
            for i, expected in enumerate(((None,None,None,None,1), (None,None,None,None,1),
                                           (22/3,9,None,9,1), (22/3,9,22/3,9,1))):
                t = i * 60_000
                bar = Bar(t,t+60_000,10,14,10,12 if i == 2 else 10,2)
                live.step(Bar(t,t+60_000,10,14,10,14,1),mode="realtime",confirmed=False)
                row = live.step(bar,mode="realtime")
                self.assertEqual(tuple(value for _, value in row.plots), expected)
                replay.chart_meta["chart.right_visible_bar_time"] = t
                frame = replay.step(bar,mode="replay")
                self.assertEqual(frame.plots, row.plots)
                if i == 1:
                    restore(capture(2,(("m",replay),),(("m",frame,None),)),2,(("m",resumed),),bar)
                elif i > 1:
                    resumed.chart_meta["chart.right_visible_bar_time"] = t
                    self.assertEqual(resumed.step(bar,mode="replay"), frame)

    def test_each_aggregate_charged_before_scan_and_atomic(self):
        for method in ("avg", "mode", "median"):
            source = f"""//@version=6
indicator("Bound")
m=matrix.new<int>(24,24,0)
plot(matrix.{method}(id=m))
"""
            runtime = PineRuntime(source, statement_budget=1000)
            with self.assertRaisesRegex(PineError, f"matrix.{method} exceeds the per-update statement budget"):
                runtime.step(Bar(0,60_000,10,10,10,10,1))
            self.assertEqual(runtime.count, 0)
