from dataclasses import replace
from datetime import datetime, timedelta, timezone
from pathlib import Path
import os
import unittest

from market_data import MarketBar
from portfolio_walkforward_stage12 import (
    Fold, GAP, apply_heldforward, block_pvalue, choose, equal_split, family_candidates,
    holm, load_public_development, neighbor_indices, plan_folds, returns, run,
)


def fixture(n):
    start = datetime(2025, 1, 1, tzinfo=timezone.utc)
    rows = []
    for i in range(n):
        p = 100 + i*.5
        tick = start+timedelta(hours=i)
        rows.append(MarketBar(tick,p,p+.8,p-.2,p+.6,100,tick+timedelta(hours=1)))
    return tuple(rows)


class Stage12PortfolioWalkforwardTests(unittest.TestCase):
    def test_folds_are_disjoint_and_purged(self):
        rows = plan_folds(1728)
        self.assertEqual(rows[0], Fold(816,864,1080))
        self.assertEqual(rows[-1].test_stop,1728)
        self.assertTrue(all(f.test_start-f.train_stop == GAP for f in rows))
        self.assertTrue(all(a.test_stop==b.test_start for a,b in zip(rows,rows[1:])))
        with self.assertRaises(ValueError):
            plan_folds(479)

    def test_heldforward_warms_causal_signal_and_excludes_future(self):
        bars = fixture(540)
        menu = family_candidates()["time_series_momentum"]
        candidate = menu[0]
        equity, summary = apply_heldforward((bars, 300, 400), candidate, 1.)
        self.assertEqual(len(equity), 100)
        self.assertGreater(equity[0], 1, "past signal is consumed on first held-forward open")
        self.assertGreater(summary["transaction_costs"], 0)
        future = tuple(replace(row, close=row.close*.9) for row in bars[400:])
        self.assertEqual((equity,summary), apply_heldforward((bars[:400]+future,300,400),candidate,1.))
        post_train = tuple(replace(row, close=row.close*.9) for row in bars[252:])
        self.assertEqual(choose(bars[:252], menu), choose((bars[:252]+post_train)[:252], menu))

    def test_exact_block_probe_fold_tails_and_holm(self):
        positive = tuple([.001]*10 for _ in range(2))
        measured = block_pvalue(positive, 2)
        self.assertTrue(measured["exact"])
        self.assertEqual(measured["p"], 1/1024)
        self.assertEqual(measured["blocks"], 10)
        self.assertEqual(block_pvalue(((.001,)*11,)*2,2)["omitted_tail"],2)
        self.assertIsNone(block_pvalue(((0.,)*100,),10)["p"])
        adjusted=holm({"a": .01, "b": .022, "c": None, "d": .025})
        self.assertEqual(adjusted,{"a":.04,"b":.066,"d":.066,"c":None})
        with self.assertRaises(ValueError):
            holm({"x":float("nan")})

    def test_menu_and_equal_sleeves_preserve_compounding(self):
        menus = family_candidates()
        self.assertEqual([len(v) for v in menus.values()], [24]*4)
        sample = menus["time_series_momentum"]
        self.assertEqual(len(neighbor_indices(sample[0],sample)),3)
        a, b = equal_split(((1.1,1.2),(1.3,1.5)))
        self.assertAlmostEqual(a, 1.2)
        self.assertAlmostEqual(b, 1.35)
        self.assertAlmostEqual(sum(returns([1.,1.1,1.2])),__import__("math").log(1.2))


@unittest.skipUnless(os.getenv("TRADELAB_STAGE12_PUBLIC_ARCHIVES"), "approved local public archives required")
class Stage12PublicWalkforwardTests(unittest.TestCase):
    def test_real_archive_and_oos_repeat_checkpoint(self):
        markets, receipt = load_public_development(Path(os.environ["TRADELAB_STAGE12_PUBLIC_ARCHIVES"]))
        report = run(markets, receipt)
        self.assertEqual(report["development_grid"]["bars"],1728)
        self.assertTrue(all(x["excluded_public_rows"] == 432 for x in receipt.values()))
        self.assertEqual(report["primary_tests"],16)
        self.assertFalse(report["holdout_read"])
        self.assertFalse(report["trade_permitted"])
        self.assertEqual(report["sleeves"]["equal_split:atr_range_expansion"]["fold_positive_at_2x"],1)
        self.assertEqual(report["result_sha256"],
                         "bed3d332ff44e4a5e9238995a06dcfcf155dcbe490ce067e0491466d21bae1a3")


if __name__=="__main__":
    unittest.main()
