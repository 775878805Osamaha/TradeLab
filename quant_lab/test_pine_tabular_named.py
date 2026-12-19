"""Public Pine tabular named argument forms through the generic VM."""
import unittest

from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime


ROW = Bar(0, 60_000, 5, 5, 5, 5, 1)
CODE = """
indicator("Named matrix and map operations")
var map<string,int> weights = map.new<string,int>()
var matrix<int> windows = matrix.new<int>(rows=2, columns=3, initial_value=0)
map.put(value=7, id=weights, key="buy")
weights.put(value=2,key="sell")
windows.set(value=weights.get(key="buy"), column=1, row=1)
matrix.set(id=windows, value=map.get(key="sell", id=weights), row=0, column=2)
matrix.swap_rows(row2=1, id=windows, row1=0)
(windows).swap_columns(column2=1, column1=0)
matrix<int> detached = matrix.copy(id=windows)
detached.reshape(columns=2, rows=3)
plot(matrix.get(column=0,row=0,id=windows))
plot(windows.get(column=2,row=1))
plot(array.get(detached.row(row=0), 0))
plot(array.get(matrix.col(id=windows,column=2), 1))
plot(matrix.rows(id=windows))
plot(weights.contains(key="sell") ? 1 : 0)
plot(weights.remove(key="sell"))
plot(map.size(id=weights))
"""


class NamedTabularTest(unittest.TestCase):
    def test_namespaces_dotted_and_postfix_receivers_use_same_operations(self):
        for version in (5, 6):
            with self.subTest(version=version):
                vm = PineRuntime(f"//@version={version}" + CODE)
                out = vm.step(ROW)
                self.assertEqual(tuple(value for _, value in out.plots), (7, 2, 7, 2, 2, 1, 2, 1))

    def test_duplicate_unknown_and_missing_arguments_still_fail(self):
        cases = (
            'plot(matrix.get(windows, id=windows, row=0, column=0))',
            'weights.put(key="bad")',
            'plot((windows).get(row=0, index=1))',
            'plot(map.get(id=windows, key="buy"))',
        )
        for case in cases:
            with self.subTest(case=case), self.assertRaises(PineError):
                PineRuntime("//@version=6" + CODE + "\n" + case).step(ROW)

    def test_named_mutation_keeps_rollback_and_replay_checkpoint_identity(self):
        from pine_replay_checkpoint import capture, restore

        code = """//@version=6
indicator("Named rolling book")
var map<string,float> ledger=map.new<string,float>()
var matrix<float> totals=matrix.new<float>(2,2,0.0)
float last=ledger.contains(key="close") ? ledger.get(key="close") : 0.0
ledger.put(value=last+close, key="close")
totals.set(value=totals.get(column=1,row=0)+close, row=0, column=1)
plot(ledger.get(key="close"))
plot(matrix.get(row=0,id=totals,column=1))
"""
        hist, replay, resumed = (PineRuntime(code) for _ in range(3))
        live = PineRuntime(code, object_mutation_journal=True)
        for i in range(6):
            start = 60_000 * i
            final = Bar(start, start+60_000, 2, 15, 1, 3 + i, i + 4)
            open_tick = Bar(start, start+60_000, 2, 15, 1, 15, i + 1)
            live.step(open_tick, mode="realtime", confirmed=False)
            expected = hist.step(final).plots
            self.assertEqual(live.step(final, mode="realtime").plots, expected)
            replay.chart_meta["chart.right_visible_bar_time"] = start
            r = replay.step(final, mode="replay")
            self.assertEqual(r.plots, expected)
            if i == 2:
                state = capture(3, (("tabular", replay),), (("tabular", r, None),))
                restore(state, 3, (("tabular", resumed),), final)
            elif i > 2:
                resumed.chart_meta["chart.right_visible_bar_time"] = start
                self.assertEqual(resumed.step(final, mode="replay"), r)
