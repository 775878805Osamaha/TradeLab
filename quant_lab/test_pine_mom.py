import unittest
from pine_runtime import Bar, PineRuntime

class MomentumTests(unittest.TestCase):
    def test_v5_and_v6_keep_exact_bar_distance_and_propagate_initial_na(self):
        for version in (5, 6):
            r = PineRuntime(f'//@version={version}\nindicator("Momentum")\nplot(ta.mom(close, 2))')
            seen = []
            for i, c in enumerate([10, 11, 14, 12, 9]):
                t = i * 60000
                seen.append(r.step(Bar(t, t + 60000, c, c, c, c, 1)).plots[0][1])
            self.assertEqual(seen, [None, None, 4, 1, -5])


    def test_rate_of_change_uses_original_close_not_current_and_handles_zero(self):
        for version in (5, 6):
            r = PineRuntime(f'//@version={version}\nindicator("ROC")\nplot(ta.roc(close, 1))')
            seen = []
            for i, c in enumerate([10, 11, 0, 10]):
                t = i * 60000
                seen.append(r.step(Bar(t, t + 60000, c, c, c, c, 1)).plots[0][1])
            self.assertEqual(seen, [None, 10, -100, None])
