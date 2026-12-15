"""Nonmutating Pine matrix sum and difference with typed public call forms."""
import unittest

from pine_collections import PineCollectionError
from pine_runtime import Bar, PineRuntime
from pine_tabular_collections import PineMatrix, dispatch_matrix


def call(method, matrix, *args):
    return dispatch_matrix(method, matrix, *args)


class MatrixArithmetic(unittest.TestCase):
    def test_matrix_scalar_and_pairwise_arithmetic_do_not_alias_operands(self):
        a, b = PineMatrix("int", 2, 2), PineMatrix("int", 2, 2, 2)
        call("set", a, 0, 0, 2**53 + 1)
        call("set", a, 1, 0, -4)
        total = call("sum", a, b)
        delta = call("diff", total, 3)
        self.assertEqual(call("get", delta, 0, 0), 2**53)
        self.assertIsNone(call("get", delta, 0, 1))
        self.assertEqual(call("get", delta, 1, 0), -5)
        call("set", total, 0, 0, 99)
        self.assertEqual(call("get", a, 0, 0), 2**53 + 1)
        self.assertEqual(call("get", b, 0, 0), 2)
        self.assertEqual(call("get", delta, 0, 0), 2**53)

    def test_rectangular_pairwise_fixture_matches_independent_coordinates(self):
        from random import Random
        rng = Random(451)
        for height, width in ((2, 5), (5, 2), (1, 11), (11, 1), (2, 0)):
            b, a = (PineMatrix("int", height, width) for _ in range(2))
            coords = [(r, c) for r in range(height) for c in range(width)]
            expected = {}
            for r, c in coords:
                x, y = rng.randint(-5000, 5000), rng.randint(-8000, 8000)
                call("set", a, r, c, x)
                call("set", b, r, c, y)
                expected[r, c] = (x, y)
            plus, minus = call("sum", a, b), call("diff", a, b)
            self.assertEqual((plus.row_count, plus.column_count), (height, width))
            self.assertIsNot(call("sum", a, a), a)
            for r, c in coords:
                x, y = expected[r, c]
                self.assertEqual(call("get", plus, r, c), x + y)
                self.assertEqual(call("get", minus, r, c), x - y)

    def test_bad_size_type_and_overflow_fail_without_changing_the_inputs(self):
        a = PineMatrix("int", 1, 1, 2**63 - 1)
        for rhs in (PineMatrix("int", 1, 2, 1), PineMatrix("float", 1, 1, 1),
                    True, 1.0, None, 1):
            with self.subTest(rhs=rhs), self.assertRaises(PineCollectionError):
                call("sum", a, rhs)
        with self.assertRaises(PineCollectionError):
            call("sum", PineMatrix("float", 1, 1, 1e308), 1e308)
        self.assertEqual(call("get", a, 0, 0), 2**63 - 1)

    def test_named_namespace_postfix_and_positional_method_on_v5_and_v6(self):
        body = """
indicator("Rolling factor matrix comparison")
matrix<float> hypothesis=matrix.new<float>(2,2,close)
matrix<float> fallback=matrix.new<float>(2,2,5.0)
matrix<float> total=matrix.sum(id2=fallback,id1=hypothesis)
matrix<float> difference=(total).diff(id2=3)
matrix<float> recovered=difference.diff(fallback)
plot(matrix.get(recovered,1,1))
plot(hypothesis.get(1,1))
plot(fallback.get(1,1))
"""
        for version in (5, 6):
            vm = PineRuntime(f"//@version={version}" + body)
            for i, close in enumerate((5, 9, 3)):
                row = Bar(i*60_000, (i+1)*60_000, close, close, close, close, 1)
                self.assertEqual(tuple(value for _, value in vm.step(row).plots),
                                 (close - 3, close, 5))
