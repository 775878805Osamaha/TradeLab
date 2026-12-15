"""Series range and COG under v5/v6, Pine contexts and closed restore."""
from fractions import Fraction
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime


VALUES = (4, 7, 1, 3, 9, 2, 1, 5)
SCRIPT = """
indicator("Range and balance point")
float sample=bar_index==3 ? na : close
spread=ta.range(length=3,source=sample)
osc=ta.cog(sample,3)
int ordinal=ta.range(bar_index,3)
plot(spread)
plot(osc)
plot(ordinal)
"""


def candle(i, close, volume=2):
    return Bar(i*60_000, (i+1)*60_000, close, close+2, close-1, close, volume)


def contract(index):
    values = [value for i, value in enumerate(VALUES[:index+1]) if i != 3][-3:]
    if len(values) != 3:
        return (None, None, None)
    ratio = -(3*values[0]+2*values[1]+values[2]) / Fraction(sum(values))
    return (max(values)-min(values), float(ratio), 2)


class SeriesRangeCogTest(unittest.TestCase):
    def test_named_and_positional_arithmetic_both_versions(self):
        for version in (5, 6):
            vm = PineRuntime(f"//@version={version}" + SCRIPT)
            for i, price in enumerate(VALUES):
                values = tuple(value for _, value in vm.step(candle(i, price)).plots)
                expected = contract(i)
                self.assertEqual((values[0], values[2]), (expected[0], expected[2]))
                if expected[1] is None:
                    self.assertIsNone(values[1])
                else:
                    self.assertAlmostEqual(values[1], expected[1], places=14)

    def test_realtime_rollback_and_checkpoint_have_identical_closed_values(self):
        code = "//@version=6" + SCRIPT
        online, durable, resumed = (PineRuntime(code) for _ in range(3))
        for i, price in enumerate(VALUES):
            online.step(Bar(i*60_000,(i+1)*60_000,price,price+2,price-1,price+1,1),
                        mode="realtime", confirmed=False)
            final = candle(i, price)
            update = online.step(final, mode="realtime")
            durable.chart_meta["chart.right_visible_bar_time"] = final.time
            expected = durable.step(final, mode="replay")
            self.assertEqual(update.plots, expected.plots)
            if i == 3:
                state = capture(i+1, (("profile", durable),), (("profile", expected, None),))
                restore(state, i+1, (("profile", resumed),), final)
            elif i > 3:
                resumed.chart_meta["chart.right_visible_bar_time"] = final.time
                self.assertEqual(resumed.step(final, mode="replay"), expected)

    def test_overloads_keep_exact_integer_and_degenerate_values(self):
        code = """//@version=6
indicator("Exact range")
int p=9007199254740994+bar_index
measure=ta.range(length=2,source=p)
bool exact=not na(measure) and measure==1
plot(exact ? 1 : 0)
plot(ta.cog(float(0),1))
plot(ta.cog(close,1))
plot(ta.range(close,1))
plot(measure)
"""
        vm = PineRuntime(code)
        self.assertEqual(tuple(v for _,v in vm.step(candle(0,1)).plots), (0,None,-1,0,None))
        output = tuple(v for _,v in vm.step(candle(1,3)).plots)
        self.assertEqual(output, (1,None,-1,0,1))
        self.assertIs(type(output[-1]), int)

    def test_bad_lengths_and_named_shape_not_silently_coerced(self):
        for bad in ("ta.range(close, 0)", "ta.range(close, 10001)",
                    "ta.cog(close, 1.0)", "ta.cog(close, length=2, junk=0)"):
            with self.subTest(bad=bad), self.assertRaises(PineError):
                vm = PineRuntime('//@version=6\nindicator("Invalid")\nplot(' + bad + ')')
                vm.step(candle(0,1))
