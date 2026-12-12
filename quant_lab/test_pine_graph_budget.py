"""The offline resource override must not weaken default or rollback behavior."""
import unittest

from pine_collections import PineArray
from pine_frontend import PineError
from pine_graph import MAX_PERSISTENT_CELLS, PineObject, object_ids
from pine_runtime import Bar, PineRuntime


class PineGraphBudgetTests(unittest.TestCase):
    def test_default_and_explicit_limits_charge_every_cell(self):
        roots = [PineArray("int", [0] * 50_001), PineArray("int", [None] * 50_000)]
        with self.assertRaisesRegex(PineError, "100000 cells"):
            object_ids(roots)
        counters = {}
        self.assertEqual(object_ids(roots, cell_budget=100_001, stats=counters),
                         {id(value) for value in roots})
        self.assertEqual(counters, {"cells": 100_001, "references": 2})
        with self.assertRaisesRegex(PineError, "100001 cells"):
            object_ids(roots + [PineArray("float", [0])], cell_budget=100_001)

    def test_opt_in_keeps_depth_check_and_rejects_unbounded_limits(self):
        value = PineObject("node", {})
        for _ in range(33):
            value = PineObject("node", {"link": value})
        with self.assertRaisesRegex(PineError, "depth 32"):
            object_ids([value], cell_budget=MAX_PERSISTENT_CELLS)
        for invalid in (True, "100001", float("inf"), 99_999, MAX_PERSISTENT_CELLS + 1):
            with self.assertRaisesRegex(PineError, "persistent_cell_budget"):
                PineRuntime("//@version=6\nindicator('limit')", persistent_cell_budget=invalid)

    def test_runtime_failed_commit_is_atomic_and_override_still_independent(self):
        script = """//@version=6
indicator("resource")
var a = array.new_int()
var b0 = array.new_int(10000, 0)
var b1 = array.new_int(10000, 0)
var b2 = array.new_int(10000, 0)
var b3 = array.new_int(10000, 0)
var b4 = array.new_int(10000, 0)
var b5 = array.new_int(10000, 0)
var b6 = array.new_int(10000, 0)
var b7 = array.new_int(10000, 0)
var b8 = array.new_int(10000, 0)
var b9 = array.new_int(10000, 0)
if close > 10
    a.push(7)
plot(a.size())
"""
        def candle(n, price):
            return Bar(n * 60_000, (n + 1) * 60_000, price, price, price, price, 1)
        guarded = PineRuntime(script)
        guarded.step(candle(0, 10))
        with self.assertRaisesRegex(PineError, "100000 cells"):
            guarded.step(candle(1, 11))
        self.assertEqual(guarded.count, 1)
        self.assertEqual(len(guarded.persistent["a"]), 0)
        guarded.step(candle(1, 10))
        opt_in = PineRuntime(script, persistent_cell_budget=100_001)
        opt_in.measure_operations = True
        opt_in.step(candle(0, 11))
        self.assertEqual(opt_in.last_operation_counts["persistent_graph_cells"], 100_001)
        self.assertEqual(len(opt_in.persistent["a"]), 1)
        with self.assertRaisesRegex(PineError, "100001 cells"):
            opt_in.step(candle(1, 11))
        self.assertEqual(len(opt_in.persistent["a"]), 1)

    def test_opt_in_does_not_allow_mixed_persistence_aliases(self):
        script = """//@version=6
indicator("mixed")
var a = array.new_int()
varip b = a
plot(a.size())
"""
        engine = PineRuntime(script, persistent_cell_budget=MAX_PERSISTENT_CELLS)
        with self.assertRaisesRegex(PineError, "across var and varip"):
            engine.step(Bar(0, 60_000, 1, 1, 1, 1, 1))
        self.assertEqual(engine.count, 0)
        self.assertEqual(engine.persistent, {})
        self.assertEqual(engine.intrabar, {})


if __name__ == "__main__":
    unittest.main()
