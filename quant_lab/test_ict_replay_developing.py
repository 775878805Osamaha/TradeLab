import unittest
from decimal import Decimal
from ict_replay_developing import PriceBar, compare_sealed, developing


def bar(start, end, *v):
    return PriceBar(start, end, tuple(map(Decimal, v)))


class DevelopingTests(unittest.TestCase):
    def test_closed_prefix_and_boundary(self):
        a = bar(0, 5, 10, 12, 9, 11)
        b = bar(5, 10, 11, 21, 3, 18)
        c = bar(10, 15, 20, 21, 19, 21)
        d = bar(15, 20, 21, 24, 20, 23)
        prefix = developing([a, b, c, d], 5, 10)
        self.assertEqual(developing([a], 5, 10), prefix[:1])
        self.assertEqual(prefix[1], bar(0, 10, 10, 21, 3, 18))
        self.assertEqual(prefix[2], c)
        self.assertEqual(prefix[3], bar(10, 20, 20, 24, 19, 23))

    def test_reject_empty_partial_initial_gaps_and_duplicates(self):
        a = bar(0, 5, 1, 2, 1, 2)
        c = bar(10, 15, 2, 3, 1, 1)
        for rows in ([], [bar(5, 10, 1, 2, 1, 2)], [a, c], [a, a]):
            with self.assertRaises(ValueError):
                developing(rows, 5, 10)

    def test_sealed_comparison_is_exact_and_checks_coverage(self):
        a = bar(0, 5, 10, 12, 9, 11)
        b = bar(5, 10, 11, 21, 3, 18)
        p = developing([a, b], 5, 10)
        self.assertEqual(compare_sealed(p, [p[-1]], 10), [])
        self.assertEqual(compare_sealed(p, [bar(0, 10, 10, 20, 3, 18)], 10),
                         [(0, "H", Decimal(21), Decimal(20))])
        for prefixes, official in ((p, []), (p[:1], [p[-1]]),
                                   (p, [bar(10, 20, 10, 21, 3, 18)])):
            with self.assertRaises(ValueError):
                compare_sealed(prefixes, official, 10)

    def test_nonfinite_and_impossible_bar(self):
        for values in ((1, "NaN", 1, 2), (1, 3, 2, 3)):
            with self.assertRaises(ValueError):
                bar(0, 5, *values)
