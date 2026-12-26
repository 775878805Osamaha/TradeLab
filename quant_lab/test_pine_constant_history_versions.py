"""Literal history is versioned, and v5 availability follows committed bars."""
import math
import unittest

from pine_frontend import PineError, compile_pine
from pine_runtime import Bar, PineRuntime

M = 60_000


def candle(i, close=10):
    t = i*M
    return Bar(t, t+M, 10, 999, 1, close, 1)


def plots(tick):
    return tuple(v for _, v in tick.plots)


class PineConstantHistoryVersions(unittest.TestCase):
    def test_v6_rejects_direct_literals_and_builtin_constants(self):
        for value in ("6[1]", "true[1]", '"widget"[1]', "#ff0012[1]",
                      "math.pi[bar_index]", "color.red[1]", "dayofweek.monday[1]"):
            with self.subTest(value=value), self.assertRaisesRegex(PineError,"cannot history-reference"):
                compile_pine(f'//@version=6\nindicator("Constant")\nx = {value}\n')

    def test_v5_literal_history_uses_committed_count_even_if_branch_never_ran(self):
        code = """//@version=5
indicator("Literal history")
late = bar_index > 0 ? 6[1] : 0
dynamic = bar_index > 0 ? 4[bar_index] : 0
missing = 9[2]
mathLag = math.pi[1]
plot(late)
plot(dynamic)
plot(missing)
plot(mathLag)
plot(bar_index > 0 and true[1] ? 1 : 0)
"""
        hist = PineRuntime(code)
        live = PineRuntime(code)
        for i, want in enumerate(((0,0,None,None,0), (6,4,None,math.pi,1), (6,4,9,math.pi,1))):
            self.assertEqual(plots(hist.step(candle(i))), want)
            self.assertEqual(plots(live.step(candle(i,99),mode="realtime",confirmed=False)), want)
            self.assertEqual(plots(live.step(candle(i),mode="realtime")), want)
            self.assertEqual(live.count, i+1)

    def test_v6_read_from_variable_and_dynamic_series_remains_admitted(self):
        code = """//@version=6
indicator("Series history")
x = 6
y = math.pi
plot(x[1])
plot(y[1])
plot(ta.sma(close,1)[1])
"""
        vm = PineRuntime(code)
        self.assertEqual(plots(vm.step(candle(0))), (None,None,None))
        self.assertEqual(plots(vm.step(candle(1,20))), (6,math.pi,10))
