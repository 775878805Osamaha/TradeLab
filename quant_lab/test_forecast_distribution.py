import unittest
from dataclasses import replace

from quant_lab.forecast_distribution import (ForecastCase, empirical_quantile,
    evaluate_distribution, historical_change, interval_score, persistence)


class ForecastDistributionTest(unittest.TestCase):
    def test_quantile(self):
        self.assertEqual(empirical_quantile([10, 0, 20], .25), 5)
        self.assertEqual(empirical_quantile([10, 0, 20], 1), 20)
        self.assertEqual(empirical_quantile([8], 0), 8)

    def test_interval(self):
        self.assertEqual(interval_score(9, 9, 11, .5), 2)
        self.assertEqual(interval_score(8, 9, 11, .5), 6)
        self.assertEqual(interval_score(12, 9, 11, .5), 6)

    def test_baselines(self):
        self.assertEqual(persistence(13), (13,))
        self.assertEqual(historical_change(13, [12, 10, 14, 13], 2), (15, 16))
        with self.assertRaises(ValueError):
            historical_change(13, [12, 10, 14], 2)
        with self.assertRaises(ValueError):
            historical_change(13, [12, 13], 2)

    def test_scores_and_reliability(self):
        cases = [
            ForecastCase(1, 2, 1, 10, 12, (10, 12, 14), (10,)),
            ForecastCase(2, 3, 1, 12, 11, (11, 11, 13), (12,)),
            ForecastCase(1, 3, 2, 10, 11, (11, 11), (10,)),
        ]
        result = evaluate_distribution(cases, source_label="synthetic", coverage=.5, bins=3)
        model = result['horizons'][1]['model']
        base = result['horizons'][1]['baseline']
        self.assertEqual(model['n'], 2)
        self.assertEqual(model['mae'], 0)
        self.assertEqual(model['rmse'], 0)
        self.assertAlmostEqual(model['up_brier'], 1 / 9)
        self.assertEqual(model['empirical_coverage'], 1)
        self.assertEqual(model['mean_interval_score'], 1.5)
        self.assertEqual(base['mae'], 1.5)
        self.assertAlmostEqual(base['rmse'], 2.5 ** .5)
        self.assertEqual(base['up_brier'], .5)
        self.assertEqual(model['reliability'][0]['n'], 0)
        self.assertIsNone(model['reliability'][0]['observed_frequency'])
        self.assertEqual(model['reliability'][2]['observed_frequency'], 1)
        self.assertEqual(result['horizons'][2]['model']['reliability'][2]['mean_probability'], 1)

    def test_rejects_invalid_cases_and_settings(self):
        row = ForecastCase(1, 2, 1, 10, 10, (10,), (10,))
        for key, value in [('actual', float('inf')), ('reference', True),
                           ('samples', ()), ('target', 1), ('horizon', 1.0),
                           ('baseline_samples', (float('nan'),))]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                evaluate_distribution([replace(row, **{key: value})], source_label='synthetic')
        for rows, options in [((), {}), ([row, row], {}), ([row], {'bins': True}),
                              ([row], {'coverage': 1.})]:
            with self.assertRaises(ValueError):
                evaluate_distribution(rows, source_label='synthetic', **options)
        with self.assertRaises(ValueError):
            evaluate_distribution([row], source_label='   ')

    def test_ties_are_not_up(self):
        row = ForecastCase(1, 2, 1, 10, 10, (10,), (10,))
        self.assertEqual(evaluate_distribution([row], source_label='synthetic')
                         ['horizons'][1]['model']['up_brier'], 0)


if __name__ == '__main__':
    unittest.main()
