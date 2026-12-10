from dataclasses import replace
import json
import os
from pathlib import Path
import unittest
from unittest.mock import patch

from market_data import Dataset
from research_families import FAMILIES, catalog, positions
from research_walkforward_stage14 import audit, observed_online, run, walk_windows
from test_research_families import series


def dataset(bars):
    return Dataset(bars, {"provider":"binance","scope":{"market":"spot"},
                          "bar_count":len(bars),"symbol":"BTCUSDT","timeframe":"1h"})


class ResearchWalkForwardTest(unittest.TestCase):
    def test_disjoint_validation_and_embargo(self):
        windows = list(walk_windows(595))
        self.assertEqual(len(windows),4)
        self.assertEqual(windows[0],(297,302,371))
        self.assertEqual(windows[-1][-1],595)
        self.assertTrue(all(a+5 == b < c for a,b,c in windows))
        self.assertTrue(all(a[2] <= b[1] for a,b in zip(windows,windows[1:])))

    def test_independent_signal_oracle_on_synthetic_paths(self):
        bars=series(230)
        for idea in catalog():
            expected=positions(bars,idea)
            self.assertEqual(observed_online(bars,idea),expected,idea)
            self.assertEqual(observed_online(bars[:73],idea),expected[:73],idea)

    def test_forward_data_does_not_repick_frozen_parameter(self):
        bars=series(400)
        first=audit(dataset(bars),500)
        test_start=first["folds"][0]["validation_range"][0]
        mutated=tuple(b if i<test_start else
                      replace(b,open=b.open*3,close=b.close*3,high=b.high*3,low=b.low*3)
                      for i,b in enumerate(bars))
        second=audit(dataset(mutated),500)
        for family in FAMILIES:
            a,b=(x["folds"][0]["families"][family] for x in (first,second))
            self.assertEqual((a["winner"],a["train_2x"]),(b["winner"],b["train_2x"]))
        for key in ("reserved_holdout_read","risk_approval","execution_allowed",
                    "paper_connected","live_trading"):
            self.assertIs(first[key],False)
        self.assertEqual(json.dumps(audit(dataset(bars),500),sort_keys=True),
                         json.dumps(first,sort_keys=True))

    def test_first_fold_embargo_rows_do_not_affect_scored_evidence(self):
        bars=series(400)
        a,b,_=next(walk_windows(len(bars)))
        changed=tuple(replace(row,open=row.open*4,close=row.close*4,
                              high=row.high*4,low=row.low*4)
                      if a<=i<b else row for i,row in enumerate(bars))
        self.assertEqual(audit(dataset(changed),500)["folds"][0],
                         audit(dataset(bars),500)["folds"][0])

    def test_fails_closed_on_full_rows_gap_and_oracle_divergence(self):
        bars=series(400)
        with self.assertRaisesRegex(ValueError,"development slice"):
            audit(dataset(series(500)),500)
        with self.assertRaisesRegex(ValueError,"contiguous"):
            audit(dataset(bars[:199]+bars[200:]+series(401)[400:]),500)
        with patch("research_walkforward_stage14.positions",return_value=[True]*400):
            with self.assertRaisesRegex(ValueError,"signal mismatch"):
                audit(dataset(bars),500)

    @unittest.skipUnless(os.environ.get("TRADELAB_STAGE14_ARCHIVES"),"optional checked Binance archive")
    def test_verified_public_development_only(self):
        evidence=run(Path(os.environ["TRADELAB_STAGE14_ARCHIVES"]),"2026-12-10T09:13:06+00:00")
        result=evidence["result"]
        self.assertEqual(evidence["archive_provenance"]["excluded_public_rows"],149)
        self.assertEqual(result["development"]["bar_count"],595)
        self.assertEqual(result["independent_signal_comparisons"],57120)
        self.assertEqual(result["registered_family_variants"],96)
        self.assertFalse(result["execution_allowed"])
