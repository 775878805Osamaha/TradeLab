"""Square matrix operations use exact pivot decisions on bounded inputs."""
import unittest

from pine_collections import PineCollectionError
from pine_runtime import Bar, PineRuntime
from pine_tabular_collections import construct_matrix, dispatch_matrix as matrix


def make(kind, rows):
    result = construct_matrix("new", kind, len(rows), len(rows[0]), 0)
    for i, row in enumerate(rows):
        for j, value in enumerate(row):
            matrix("set", result, i, j, value)
    return result


class MatrixAlgebraTests(unittest.TestCase):
    def test_integer_determinant_does_not_drop_single_unit_above_float_exactness(self):
        n = 2**53
        m = make("int", [[n + 1, n], [n, n - 1]])
        self.assertEqual(matrix("det", m), -1)
        self.assertEqual(matrix("get", m, 0, 0), n + 1)
        pivot_swap = make("int", [[0, 1], [1, 0]])
        self.assertEqual(matrix("det", pivot_swap), -1)
        self.assertEqual(matrix("get", matrix("inv", pivot_swap), 0, 1), 1)

    def test_float_inverse_matches_independent_identity_and_keeps_original_id(self):
        a = make("float", [[4, 3], [2, 1]])
        b = matrix("inv", a)
        self.assertIsNot(a, b)
        self.assertEqual(matrix("det", a), -2.0)
        self.assertEqual(matrix("get", b, 0, 0), -0.5)
        self.assertEqual(matrix("get", b, 1, 1), -2.0)
        multiplied = matrix("mult", a, b)
        self.assertEqual([matrix("get", multiplied, i, j) for i in range(2) for j in range(2)],
                         [1.0, 0.0, 0.0, 1.0])
        self.assertEqual(matrix("get", a, 0, 0), 4.0)

    def test_bad_shape_missing_singular_and_output_range_fail_closed(self):
        singular = make("float", [[1, 2], [2, 4]])
        self.assertEqual(matrix("det", singular), 0.0)
        for method, value, message in (
            ("inv", singular, "nonsingular"),
            ("inv", make("int", [[2]]), "fractional inverse"),
            ("det", make("int", [[2**62, 0], [0, 2]]), "integer range"),
            ("det", make("float", [[1e-250, 0], [0, 1e-250]]), "finite float range"),
            ("det", make("float", [[1, None], [0, 1]]), "elements to be present"),
            ("det", make("float", [[1, 2]]), "square matrix"),
            ("det", construct_matrix("new", "float", 9, 9, 0), "size 1"),
        ):
            with self.subTest(method=method, message=message):
                with self.assertRaisesRegex(PineCollectionError, message):
                    matrix(method, value)

    def test_actual_runtime_v5_v6_named_and_method_calls_with_replay(self):
        body = """
indicator("Small covariance transform")
m = matrix.new<float>(2, 2, 0)
m.set(0, 0, 4)
m.set(0, 1, 3)
m.set(1, 0, 2)
m.set(1, 1, 1)
matrix<float> inv = matrix.inv(id=m)
plot(m.det())
plot(inv.get(0, 0))
plot(m.mult(inv).get(1, 1))
"""
        for version in (5, 6):
            engine = PineRuntime(f"//@version={version}\n" + body)
            for i in range(3):
                price = 100 + i
                row = engine.step(Bar(i*60000, (i+1)*60000, price, price, price, price, 1), mode="replay")
                self.assertEqual([v for _,v in row.plots], [-2.0, -0.5, 1.0])


if __name__ == "__main__":
    unittest.main()
