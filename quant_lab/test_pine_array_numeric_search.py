"""Verified numeric Pine array search and absolute-copy operations."""
import unittest

from pine_collections import PineArray, PineCollectionError, dispatch_array
from pine_runtime import Bar, PineRuntime


class NumericSearchTests(unittest.TestCase):
    def test_boundaries_and_duplicate_positions_preserve_large_integer_ids(self):
        start = 2**53
        arr = PineArray("int", [start, start + 2, start + 2, start + 4])
        expected = [
            (start - 1, (-1, 0, 0)),
            (start + 1, (-1, 0, 1)),
            (start + 2, (1, 1, 2)),
            (start + 3, (-1, 2, 3)),
            (start + 4, (3, 3, 3)),
            (start + 5, (-1, 3, 4)),
        ]
        methods = ("binary_search", "binary_search_leftmost", "binary_search_rightmost")
        for target, answer in expected:
            with self.subTest(target=target):
                self.assertEqual(tuple(dispatch_array(method, arr, target) for method in methods), answer)
        self.assertEqual(arr.values, (start, start + 2, start + 2, start + 4))
        for method in methods:
            self.assertEqual(dispatch_array(method, PineArray("float"), 0), -1)
            for bad in (PineArray("int", [2, 1]), PineArray("int", [1, None]), PineArray("string", ["1"])):
                with self.assertRaises(PineCollectionError):
                    dispatch_array(method, bad, 1)
            with self.assertRaises(PineCollectionError):
                dispatch_array(method, arr, float("inf"))

    def test_absolute_copy_preserves_types_and_missing_positions(self):
        arr = PineArray("int", [-(2**53 + 1), None, -2])
        result = dispatch_array("abs", arr)
        self.assertIsNot(result, arr)
        self.assertEqual(result.element_type, "int")
        self.assertEqual(result.values, (2**53 + 1, None, 2))
        self.assertEqual(arr.values, (-(2**53 + 1), None, -2))

    def test_pine_versions_use_namespace_named_and_method_forms(self):
        script = """
indicator("Search prepared levels")
array<float> original=array.from(-3.0,-2.0,-2.0,-1.0)
array<float> levels=array.abs(id=original)
levels.sort()
array<float> tail=array.from(5.0)
array<float> alias=levels.concat(id2=tail)
plot(array.binary_search(id=alias,val=3))
plot(levels.binary_search_leftmost(val=2))
plot((alias).binary_search_rightmost(val=2))
plot(original.first())
plot(tail.size())
"""
        candle = Bar(0, 60_000, 4, 4, 4, 4, 1)
        for version in (5, 6):
            with self.subTest(version=version):
                out = PineRuntime(f"//@version={version}" + script).step(candle)
                self.assertEqual(tuple(value for _, value in out.plots), (3, 1, 2, -3.0, 1))
