"""Pine numeric array reductions: typed, no mutation, documented na rules."""
import unittest

from pine_collections import PineArray, PineCollectionError, dispatch_array
from pine_runtime import Bar, PineRuntime


class ArrayReductionsTest(unittest.TestCase):
    def test_missing_samples_and_nonmutating_namespace_method(self):
        data = PineArray("int", (None, 7, -2, None, 1))
        for method, want in {"sum": 6, "avg": 2.0, "min": -2, "max": 7, "range": 9}.items():
            self.assertEqual(dispatch_array("array." + method, data), want)
            self.assertEqual(dispatch_array(method, data), want)
            self.assertIsNone(dispatch_array(method, PineArray("int")))
            self.assertIsNone(dispatch_array(method, PineArray("float", (None, None))))
            with self.assertRaises(PineCollectionError):
                dispatch_array(method, PineArray("string", ("1",)))
            with self.assertRaises(PineCollectionError):
                dispatch_array(method, data, *((1, 2) if method in {"min", "max"} else (1,)))
        self.assertEqual(data.values, (None, 7, -2, None, 1))

    def test_preserve_integer_precision_and_fail_closed_float_overflow(self):
        upper = 2**53 + 1
        self.assertEqual(dispatch_array("sum", PineArray("int", (upper, 2))), upper + 2)
        self.assertEqual(dispatch_array("sum", PineArray("float", (1e16, 1.0, -1e16))), 1.0)
        with self.assertRaises(PineCollectionError):
            dispatch_array("range", PineArray("float", (-1e308, 1e308)))

    def test_v5_v6_runtime_namespace_and_method_plots(self):
        for version in (5, 6):
            source = f"""//@version={version}
indicator("array reduction witness")
data=array.from(2.0, close, 7.0)
data.set(0, na)
plot(array.avg(data))
plot(data.sum())
plot(array.min(data))
plot(data.max())
plot(data.range())
"""
            runtime = PineRuntime(source)
            for i, close in enumerate((5, 9)):
                bar = Bar(i * 60000, (i + 1) * 60000, close, close, close, close, 1)
                got = [value for _, value in runtime.step(bar).plots]
                self.assertEqual(got, [(close + 7) / 2, close + 7, min(close, 7),
                                       max(close, 7), abs(close - 7)])

