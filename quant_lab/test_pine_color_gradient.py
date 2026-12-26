"""Local linear-gradient controls, without an external screenshot parity claim."""
import unittest

from pine_frontend import PineError
from pine_primitives import PineColor, call_color
from pine_runtime import Bar, PineRuntime


def candle(index, value):
    return Bar(index * 60000, (index + 1) * 60000, value, value, value, value, 1)


def script(version, body):
    return f'//@version={version}\nindicator("Gradient witness")\n{body}\n'


def paint(tick, index=0):
    return dict(tick.visuals[index][1])["color"]


class GradientTests(unittest.TestCase):
    def test_series_named_arguments_and_both_clamps(self):
        for version in (5, 6):
            runtime = PineRuntime(script(version, """
shade = color.from_gradient(close, 1, 5, #0000FF00, #FF0000FF)
color reversed = color.from_gradient(value=close, top_color=#0000FF00, bottom_color=#FF0000FF, top_value=5, bottom_value=1)
plot(close, color=shade)
plot(close, color=reversed)
plot(color.r(shade[1]))
"""))
            previous = None
            levels = ["#0000FF00", "#0000FF00", "#4000BF40", "#80008080",
                      "#BF0040BF", "#FF0000FF", "#FF0000FF"]
            for i, (up, down) in enumerate(zip(levels, reversed(levels))):
                with self.subTest(version=version, bar=i):
                    tick = runtime.step(candle(i, i))
                    self.assertEqual(paint(tick), PineColor.hex(up))
                    self.assertEqual(paint(tick, 1), PineColor.hex(down))
                    self.assertEqual(tick.plots[-1][-1], previous)
                    previous = paint(tick).r

    def test_single_na_endpoint_fades_without_tint_and_na_input_is_absent(self):
        for version in (5, 6):
            runtime = PineRuntime(script(version, """
plot(close, color=color.from_gradient(close, 1, 3, na, #22BBAA))
plot(close, color=color.from_gradient(close, 1, 3, #22BBAA, na))
plot(close, color=color.from_gradient(close[1], 1, 3, #22BBAA, #987654))
"""))
            first = runtime.step(candle(0, 1))
            self.assertIsNone(paint(first))
            self.assertIsNone(paint(first, 2))
            middle = runtime.step(candle(1, 2))
            self.assertEqual(paint(middle), PineColor.hex("#22BBAA80"))
            self.assertEqual(paint(middle, 1), PineColor.hex("#22BBAA80"))
            self.assertIsNone(paint(runtime.step(candle(2, 3)), 1))

    def test_provisional_color_does_not_leak_into_committed_history(self):
        for version in (5, 6):
            runtime = PineRuntime(script(version, """
color shade = color.from_gradient(close, 1, 3, #000000, #FFFFFF)
plot(close, color=shade)
plot(close, color=shade[1])
"""))
            runtime.step(candle(0, 1))
            transient = runtime.step(candle(1, 3), mode="realtime", confirmed=False)
            settled = runtime.step(Bar(60000, 120000, 3, 3, 2, 2, 2), mode="realtime")
            next_bar = runtime.step(candle(2, 2), mode="realtime")
            self.assertEqual(paint(transient), PineColor.hex("#FFFFFF"))
            self.assertEqual(paint(settled, 1), PineColor.hex("#000000"))
            self.assertEqual(paint(next_bar, 1), PineColor.hex("#808080"))

    def test_gradient_is_always_series_and_invalid_arguments_fail_closed(self):
        for version in (5, 6):
            for prefix in ("const", "simple"):
                with self.assertRaises(PineError):
                    PineRuntime(script(version, f"{prefix} color c = color.from_gradient(1,0,2,#000000,#FFFFFF)"))
            for args in ("close, 1, 1, color.red, color.blue", "close, 3, 1, color.red, color.blue",
                         "true, 1, 3, color.red, color.blue", "close, 1, 3, color.red, 4",
                         "close, 1, 3, color.red", "close, 1, 3, color.blue, color.red, top_color=color.blue"):
                with self.subTest(version=version, args=args), self.assertRaises(PineError):
                    PineRuntime(script(version, f"plot(close, color=color.from_gradient({args}))")).step(candle(0, 1))

    def test_extreme_finite_intervals_and_integer_precision(self):
        for bottom, x, top in ((-1e308, 0, 1e308), (2**62, 2**62 + 1, 2**62 + 2)):
            args = (x, bottom, top, PineColor.hex("#000000"), PineColor.hex("#FFFFFF"))
            self.assertEqual(call_color("from_gradient", args, {}), PineColor.hex("#808080"))
        for x in (float("inf"), float("nan"), 2**63):
            with self.assertRaises(ValueError):
                call_color("from_gradient", (x, 0, 1, None, None), {})


if __name__ == "__main__":
    unittest.main()
