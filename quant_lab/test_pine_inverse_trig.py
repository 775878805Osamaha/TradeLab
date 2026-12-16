"""Local v5/v6 scalar inverse-angle and constant qualification."""

import math
import unittest

from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime
from test_pine_dynamic_requests_stage19 import header
from test_pine_nested_requests_stage18 import A, B, bar, evaluate


def candle(i, close):
    now = i * 60_000
    return Bar(now, now + 60_000, close, close, close, close, 1)


class InverseTrigTests(unittest.TestCase):
    def test_v5_v6_inverse_family_boundaries_missing_and_degree_composition(self):
        for version in (5, 6):
            with self.subTest(version=version):
                runtime = PineRuntime(f"""//@version={version}
indicator("Inverse angles")
plot(math.asin(close), "asin")
plot(math.acos(close), "acos")
plot(math.atan(close), "atan")
plot(math.todegrees(math.acos(close)), "degrees")
plot(math.asin(close[1]), "previous")
""")
                previous = None
                cases = (
                    (-2, None, None, -1.1071487177940904, None),
                    (-1, -math.pi / 2, math.pi, -math.pi / 4, 180),
                    (0, 0, math.pi / 2, 0, 90),
                    (0.5, math.pi / 6, math.pi / 3, 0.4636476090008061, 60),
                    (1, math.pi / 2, 0, math.pi / 4, 0),
                    (2, None, None, 1.1071487177940904, None),
                )
                for i, (price, asin, acos, atan, degrees) in enumerate(cases):
                    actual = list(dict(runtime.step(candle(i, price)).plots).values())
                    for result, expected in zip(actual, (asin, acos, atan, degrees, previous), strict=True):
                        if expected is None:
                            self.assertIsNone(result)
                        else:
                            self.assertIsInstance(result, float)
                            self.assertAlmostEqual(result, expected, places=13)
                    previous = asin

    def test_constants_are_const_float_and_inverse_results_keep_const_qualification(self):
        for version in (5, 6):
            with self.subTest(version=version):
                runtime = PineRuntime(f"""//@version={version}
indicator("Constant angles")
const float turn = 2 * math.pi
float half = input.float(math.acos(0))
plot(turn)
plot(half)
plot(math.e)
plot(math.phi)
plot(math.rphi)
""")
                turn, half, e, phi, rphi = [v for _, v in runtime.step(candle(0, 1)).plots]
                self.assertEqual((turn, half, e), (math.tau, math.pi / 2, math.e))
                self.assertEqual(phi, 1.6180339887498948)
                self.assertEqual(rphi, 0.6180339887498948)
                self.assertAlmostEqual(phi * rphi, 1, places=15)

    def test_constant_history_obeys_committed_bar_count(self):
        for version in (5, 6):
            with self.subTest(version=version):
                runtime = PineRuntime(f"""//@version={version}
indicator("Constant history")
turn = math.pi
plot(turn[1])
plot(math.todegrees(math.atan(close))[1])
""")
                self.assertEqual([v for _, v in runtime.step(candle(0, 1)).plots], [None, None])
                self.assertEqual([v for _, v in runtime.step(candle(1, 2)).plots], [math.pi, 45.0])

    def test_const_cannot_consume_series_or_shadowed_receiver_method(self):
        header = '//@version=6\nindicator("Qualification")\n'
        with self.assertRaisesRegex(PineError, "const initializer cannot depend on runtime values"):
            PineRuntime(header + "const float angle = math.atan(close)")
        with self.assertRaisesRegex(PineError, "const initializer cannot depend on runtime values"):
            PineRuntime(header + """
type Angles
    float slope
method atan(Angles receiver, float x) => receiver.slope + x
Angles math = Angles.new(close)
const float angle = math.atan(0)
""")

    def test_closed_requested_context_and_replay_keep_future_candle_out(self):
        body = """
float rotation = request.security("EX:SECOND","2",math.acos(close) / math.pi)
plot(rotation, "rotation")
"""
        chart = [bar(i, 1) for i in range(4)]
        remote = [bar(0, 0, 2), bar(1, 1, 2)]
        for version in (5, 6):
            for mode in ("historical", "replay"):
                with self.subTest(version=version, mode=mode):
                    result = evaluate(header(version) + body, {(A, "1"): chart, (B, "2"): remote}, chart, mode=mode)
                    self.assertEqual([record["rotation"] for record in result], [None, 0.5, 0.5, 0.0])

    def test_bad_arity_and_wrong_operand_are_errors_not_coercions(self):
        for name in ("asin", "acos", "atan"):
            with self.subTest(name=name):
                source = f'//@version=6\nindicator("Invalid call")\nplot(math.{name}'
                with self.assertRaisesRegex(PineError, "unsupported arity"):
                    PineRuntime(source + "())")
                with self.assertRaisesRegex(PineError, "requires numeric operands"):
                    PineRuntime(source + "(true))").step(candle(0, 1))
