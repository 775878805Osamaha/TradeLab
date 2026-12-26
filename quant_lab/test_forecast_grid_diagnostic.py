from dataclasses import replace
from decimal import Decimal
from hashlib import sha256
import json
import unittest

from forecast_grid_diagnostic import Opportunity, run_synthetic_pnl_grid


def example_ledger():
    rows = []
    for i in range(12):
        init, side = Decimal(100+i), 1 if i%2 else -1
        candidate = tuple(init + side * Decimal((i+h)%15-4)/100 for h in range(1,23))
        stats = tuple(init + side * Decimal((i+2*h)%12-5)/100 for h in range(1,23))
        outcome = init + side * Decimal(2 if i%3 else "-3")
        rows.append(Opportunity(i*4, i*4+1, i*4+3, side, init, init, outcome,
                                Decimal(1), candidate, stats))
    return tuple(rows)


class ForecastGridPnlDiagnosticTests(unittest.TestCase):
    def test_full_grid_no_future_data_and_reproducible(self):
        metrics = run_synthetic_pnl_grid(example_ledger())
        self.assertEqual(len(metrics["cells"]),550)
        self.assertEqual(len({(c["horizon"],c["threshold_bps"]) for c in metrics["cells"]}),550)
        self.assertEqual(metrics["unfiltered"]["trades"],12)
        fingerprint = lambda x:sha256(json.dumps(x,sort_keys=True).encode()).hexdigest()
        self.assertEqual(fingerprint(metrics), fingerprint(run_synthetic_pnl_grid(example_ledger())))
        self.assertFalse(metrics["trade_evidence"])
        self.assertTrue(all(c["models"]["persistence"]["trades"] == 0 for c in metrics["cells"]))

    def test_shared_realized_fills_and_pnl_counterfactual_identity(self):
        metrics = run_synthetic_pnl_grid(example_ledger())
        full = metrics["unfiltered"]
        for cell in metrics["cells"]:
            for row in cell["models"].values():
                self.assertEqual(row["trades"] + row["skipped"], full["trades"])
                self.assertEqual(Decimal(row["pnl"]), Decimal(full["pnl"])
                                 + Decimal(row["avoided_losses"])-Decimal(row["missed_gains"]))
                self.assertEqual([r["matched_entry_price"] for r in row["decisions"]],
                                 [r["matched_entry_price"] for r in full["decisions"]])

    def test_outcome_revision_leaves_selection_unchanged(self):
        rows = example_ledger()
        a = run_synthetic_pnl_grid(rows)
        newer = replace(rows[0],exit_price=Decimal(105))
        b = run_synthetic_pnl_grid((newer,*rows[1:]))
        for x,y in zip(a["cells"],b["cells"]):
            for name in x["models"]:
                self.assertEqual([r["filled"] for r in x["models"][name]["decisions"]],
                                 [r["filled"] for r in y["models"][name]["decisions"]])
        self.assertNotEqual(a["unfiltered"]["pnl"],b["unfiltered"]["pnl"])

    def test_allows_no_overlap_no_missing_forecasts_or_insufficient_cash(self):
        rows = example_ledger()
        a,b = rows[:2]
        with self.assertRaisesRegex(ValueError,"overlapping"):
            run_synthetic_pnl_grid([replace(a,exit_at=5),b])
        with self.assertRaisesRegex(ValueError,"forecast coverage"):
            run_synthetic_pnl_grid([replace(a,model_levels=())])
        with self.assertRaisesRegex(ValueError,"cash reserve"):
            run_synthetic_pnl_grid(rows,capital=Decimal(1))
