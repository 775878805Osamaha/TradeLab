"""Exact small matrix products and Pine execution-budget admission."""
import unittest

from pine_collections import PineArray, PineCollectionError
from pine_frontend import PineError
from pine_runtime import PineRuntime, Bar
from pine_tabular_collections import PineMatrix, dispatch_matrix as op, matrix_product_work


def matrix(kind, rows):
    value = PineMatrix(kind, len(rows), len(rows[0]))
    for i, row in enumerate(rows):
        for j, x in enumerate(row):
            op("set", value, i, j, x)
    return value


LINE = Bar(0, 60_000, 4, 4, 4, 4, 1)


class MatrixProductTest(unittest.TestCase):
    def test_pairwise_rectangular_matrix_scalar_and_vector_against_oracle(self):
        a = matrix("int", ((2, 3, 4), (5, 6, 7)))
        b = matrix("int", ((1, -2), (2, -1), (3, -3)))
        product = op("mult", a, b)
        self.assertEqual(tuple(tuple(op("get", product, r, c) for c in range(2))
                               for r in range(2)), ((20, -19), (38, -37)))
        self.assertEqual(matrix_product_work(a, b), 12)
        self.assertEqual(op("mult", a, PineArray("int", (2, 0, -1))).values, (0, 3))
        scalar = op("mult", a, 3)
        self.assertEqual(op("get", scalar, 1, 2), 21)
        op("set", scalar, 1, 2, 0)
        self.assertEqual(op("get", a, 1, 2), 7)

    def test_missing_inputs_fail_closed_per_dot_and_checks_precede_result(self):
        a = matrix("float", ((2, None), (4, 5)))
        b = matrix("float", ((2, None), (4, 5)))
        product = op("mult", a, b)
        self.assertIsNone(op("get", product, 0, 0))
        self.assertEqual(op("get", product, 1, 0), 28)
        self.assertIsNone(op("get", product, 1, 1))
        with self.assertRaisesRegex(PineCollectionError, "bounded"):
            op("mult", PineMatrix("int", 250, 1, 1), PineMatrix("int", 1, 250, 1))
        with self.assertRaisesRegex(PineCollectionError, "compatible"):
            op("mult", a, PineArray("int", (1, 2)))
        with self.assertRaisesRegex(PineCollectionError, "finite"):
            op("mult", matrix("float", ((1e308,),)), 1e308)
        with self.assertRaisesRegex(PineCollectionError, "integer range"):
            op("mult", matrix("int", ((2**63 - 1,),)), 2)

    def test_v5_and_v6_named_vector_and_scalar_execution(self):
        body = """
indicator("Factor aggregation")
matrix<int> exposures=matrix.new<int>(2, 2, 5)
array<int> weights=array.from(2,4)
array<int> signals=matrix.mult(id1=exposures,id2=weights)
matrix<int> leveraged=(exposures).mult(id2=2)
plot(signals.get(1))
plot(leveraged.get(1,0))
"""
        for version in (5, 6):
            runner = PineRuntime(f"//@version={version}" + body)
            self.assertEqual(tuple(v for _, v in runner.step(LINE).plots), (30, 10))

    def test_products_consume_existing_statement_budget_cumulatively(self):
        body = """
indicator("Bounded repeated compute")
var matrix<int> weights=matrix.new<int>(22,22,1)
matrix<int> left=matrix.mult(weights,2)
matrix<int> right=matrix.mult(weights,3)
matrix<int> product=matrix.mult(weights,4)
plot(product.get(0,0))
"""
        bounded = PineRuntime("//@version=6" + body, statement_budget=1_000)
        with self.assertRaisesRegex(PineError, "per-update statement budget"):
            bounded.step(LINE)
        self.assertEqual(bounded.count, 0)
        ordinary = PineRuntime("//@version=6" + body)
        self.assertEqual(ordinary.step(LINE).plots[0][1], 4)
