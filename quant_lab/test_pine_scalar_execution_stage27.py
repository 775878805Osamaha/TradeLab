"""Semantic fences for scalar dispatch and evaluator lifetime cleanup."""
import math
import unittest

from pine_frontend import PineError, Token
from pine_runtime import PineRuntime, binary, number
from test_pine_runtime import bar, script


class ScalarExecutionTests(unittest.TestCase):
    def test_exact_numeric_domain_bool_int_subclasses_and_nonfinite(self):
        class IntSubclass(int):
            pass

        for value in (-(2**63), 2**63-1, -0.0, 1e200):
            with self.subTest(value=value):
                self.assertTrue(number(value))
        for value in (-(2**63)-1, 2**63, math.inf, math.nan, True, IntSubclass(1), None):
            with self.subTest(value=value):
                self.assertFalse(number(value))

    def test_float_compare_rounding_and_na_dispatch(self):
        t=Token("op", "==", 12, 34)
        self.assertTrue(binary("==", 1.00000000001, 1.00000000002, t))
        self.assertFalse(binary("==", 1.000000001, 1.000000002, t))
        self.assertTrue(binary("==", 1, 1.00000000002, t))
        self.assertFalse(binary("==", None, None, t))
        self.assertIsNone(binary("+", None, 1.0, t))
        self.assertIsNone(binary("-", None, None, t))
        for value in (True, math.inf, 2**63, "text"):
            with self.subTest(value=value):
                with self.assertRaisesRegex(PineError, "12:34: unsupported arithmetic operand types"):
                    binary("+", None, value, t)
        with self.assertRaisesRegex(PineError, "12:34: unsupported comparison operand types"):
            binary("==", math.inf, 2.0, t)

    def test_scalar_bindings_do_not_change_scope_or_intrabar_rollback(self):
        runtime = PineRuntime(script('''float x = close
var float previous = 1.
varip int ticks = 0
ticks += 1
f(float x) =>
    float z = x - 2.0
    z + ticks
if close > 10
    previous := f(x)
plot(previous)
plot(ticks)
'''))
        def output(i, price, vol, **kwargs):
            return tuple(value for _, value in runtime.step(bar(i, close=price, volume=vol), **kwargs).plots)
        self.assertEqual(output(0, 10, 10), (1.0, 1))
        self.assertEqual(output(1, 11, 10, mode="realtime", confirmed=False), (11.0, 2))
        self.assertEqual(output(1, 10, 11, mode="realtime", confirmed=False), (1.0, 3))
        self.assertEqual(output(1, 12, 12, mode="realtime", confirmed=True), (14.0, 4))
        self.assertEqual(output(2, 10, 10), (14.0, 5))
