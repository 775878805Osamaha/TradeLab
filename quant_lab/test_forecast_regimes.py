"""Tests of causal regime preparation and empirical CRPS against its definition."""
import math
import random
import unittest
from dataclasses import replace

from quant_lab.forecast_distribution import ForecastCase, empirical_crps, evaluate_distribution
from quant_lab.forecast_regimes import OriginForecast, evaluate_regime_ensembles


def case(prefix, *, origin=5, target=7, horizon=2, actual=102, samples=(98, 102, 105)):
    return OriginForecast(origin, target, horizon,
                          tuple(enumerate(prefix, origin-len(prefix)+1)), actual, samples)


def score(rows):
    return evaluate_regime_ensembles(rows, source_label="synthetic-v1",
                                     trend_bps=20, volatility_bps=80, ma_window=3)


class TestRegimes(unittest.TestCase):
    def test_crps_matches_defining_pairwise_sum(self):
        r = random.Random(17)
        for count in range(1, 40):
            samples = [r.randrange(-10, 11) for _ in range(count)]
            for actual in (-12, -8.25, 0, 1.5, 12):
                expected = (math.fsum(abs(x-actual) for x in samples)/count
                            - math.fsum(abs(x-y) for x in samples for y in samples)/(2*count**2))
                self.assertAlmostEqual(empirical_crps(actual, samples), expected, places=12)
        self.assertEqual(empirical_crps(-1,[2]), 3)
        self.assertEqual(empirical_crps(1,[0,2]), .5)
        self.assertEqual(empirical_crps(3,[3,3]), 0)

    def test_existing_distribution_reports_matched_crps(self):
        pairs = [ForecastCase(1, 2, 1, 100, 102, (100, 104), (100,))]
        scores = evaluate_distribution(pairs, source_label="test")["horizons"][1]
        self.assertEqual(scores["model"]["crps"], 1)
        self.assertEqual(scores["baseline"]["crps"], 2)

    def test_causal_market_regimes_and_matched_baselines(self):
        rows = [case([90, 93, 96, 100], origin=5),
                case([109, 106, 103, 100], origin=20, target=22),
                case([95, 105, 95, 105, 95], origin=25, target=27),
                case([100, 100, 100, 100], origin=40, target=42)]
        cells = score(rows)["cells"]
        self.assertEqual({(c["trend"],c["volatility"]) for c in cells},
                         {("up","low_vol"),("down","low_vol"),("sideways","high_vol"),("sideways","low_vol")})
        for cell in cells:
            self.assertEqual(set(cell["scores"]),
                             {"model","persistence","drift","moving_average","empirical_returns"})
            self.assertTrue(all(v["n"] == 1 for v in cell["scores"].values()))
        flat_cell = next(c for c in cells if c["trend"]=="sideways" and c["volatility"]=="low_vol")
        self.assertEqual(flat_cell["scores"]["empirical_returns"]["crps"], 2)

    def test_target_values_cannot_affect_regime_or_baselines(self):
        a = case([90, 100, 90, 100, 90])
        c1 = score([a])["cells"][0]
        c2 = score([replace(a, actual=70, samples=(70, 72))])["cells"][0]
        self.assertEqual((c1["trend"],c1["volatility"]),(c2["trend"],c2["volatility"]))
        self.assertEqual(c1["scores"]["drift"]["mean_interval_width"],
                         c2["scores"]["drift"]["mean_interval_width"])

    def test_signals_reject_future_context_duplicate_and_mismatched_targets(self):
        a = case([90,94,100,101])
        with self.assertRaisesRegex(ValueError, "context must end"):
            score([replace(a, closed=a.closed[:-1]+((6,100),))])
        with self.assertRaisesRegex(ValueError, "duplicate"):
            score([a,a])
        with self.assertRaisesRegex(ValueError, "disagree on matched target"):
            score([a, replace(a, target=8, closed=a.closed[1:])])
        with self.assertRaisesRegex(ValueError, "ensemble must not be empty"):
            score([replace(a,samples=())])
        with self.assertRaisesRegex(ValueError, "finite"):
            empirical_crps(float("inf"), [1])

    def test_context_cannot_change_origin_reference(self):
        a = case([90, 92, 98, 100])
        b = replace(a, closed=a.closed[1:-1]+((5,100.01),))
        with self.assertRaisesRegex(ValueError, "origin reference"):
            score([a,b])
