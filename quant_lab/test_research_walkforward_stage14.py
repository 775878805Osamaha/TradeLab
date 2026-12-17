from dataclasses import asdict, replace
from hashlib import sha256
import json
import os
from pathlib import Path
from statistics import median
import unittest
from unittest.mock import patch

from market_data import Dataset
from research_families import FAMILIES, catalog, positions, simulate_family
from lab import acceptable, screen_rejections
from pipeline import canonical
from research_walkforward_stage14 import audit, observed_online, run, walk_windows, verify_training_receipt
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

    def test_rolling_refits_only_inside_the_current_window_and_prices_three_costs(self):
        bars=series(400)
        original=audit(dataset(bars),500,training_mode="rolling")
        self.assertEqual(original["validation_cost_factors"], [1,1.5,2])
        fold=original["folds"][2]
        left,right=fold["training_range"]
        a,b=fold["validation_range"]
        self.assertEqual(right-left,200)
        self.assertGreater(left,0)
        self.assertEqual(a-right,5)
        changed=tuple(replace(row,open=row.open*3,close=row.close*3,
                              high=row.high*3,low=row.low*3)
                      if i<left or i>=right else row for i,row in enumerate(bars))
        altered=audit(dataset(changed),500,training_mode="rolling")["folds"][2]
        receipt=fold["reproduction"]
        self.assertEqual(receipt["train_input_sha256"],
                         altered["reproduction"]["train_input_sha256"])
        self.assertNotEqual(receipt["validation_input_sha256"],
                            altered["reproduction"]["validation_input_sha256"])
        self.assertEqual(receipt["train_trial_census_sha256"],
                         altered["reproduction"]["train_trial_census_sha256"])
        self.assertEqual(receipt["train_trial_count"],96)
        independently_ranked = [
            {"candidate":asdict(idea),
             "training_2x":simulate_family(bars[left:right],idea,2.)}
            for family in FAMILIES for idea in catalog() if idea.family == family
        ]
        self.assertEqual(receipt["train_trial_census_sha256"],
                         sha256(canonical(independently_ranked).encode()).hexdigest())
        without_repick = tuple(replace(row,volume=row.volume+1) if i==a else row
                               for i,row in enumerate(bars))
        same_metrics=audit(dataset(without_repick),500,training_mode="rolling")["folds"][2]
        self.assertEqual(same_metrics["families"],fold["families"])
        self.assertNotEqual(same_metrics["reproduction"]["validation_input_sha256"],
                            receipt["validation_input_sha256"])
        for family, result in fold["families"].items():
            independent=next(idea for idea in catalog()
                             if all(getattr(idea,k)==v for k,v in result["winner"].items()))
            middle=simulate_family(bars[a:b],independent,1.5)
            self.assertEqual(result["validation_1_5x"],middle)
            self.assertEqual(result["validation_screen_pass"],
                             all(acceptable(result[key]) for key in
                                 ("validation_base","validation_1_5x","validation_2x")))
            self.assertEqual(result["winner"],altered["families"][family]["winner"])
            self.assertEqual(result["train_2x"],altered["families"][family]["train_2x"])
        for flag in ("reserved_holdout_read","risk_approval","execution_allowed"):
            self.assertFalse(original[flag])
        with self.assertRaisesRegex(ValueError,"training mode"):
            audit(dataset(bars),500,training_mode="unsupported")

    def test_frozen_benchmark_uses_one_training_choice_for_all_future_slices(self):
        bars = series(400)
        original = audit(dataset(bars),500,training_mode="rolling")
        compared = audit(dataset(bars),500,training_mode="rolling",compare_frozen=True)
        self.assertEqual(compared["benchmark"], "first_train_window_only_same_validation_intervals")
        for old, new in zip(original["folds"], compared["folds"], strict=True):
            start, stop = new["validation_range"]
            self.assertEqual(old["reproduction"], new["reproduction"])
            for family in FAMILIES:
                active = new["families"][family]
                bench = active["fixed_first_fold"]
                self.assertEqual({k:v for k,v in active.items() if k not in {"fixed_first_fold","validation_rejections"}},
                                 old["families"][family])
                first = original["folds"][0]["families"][family]["winner"]
                self.assertEqual(bench["candidate"],first)
                idea = next(v for v in catalog() if asdict(v)==first)
                self.assertEqual(bench["same_candidate"],active["winner"]==first)
                keys = ("validation_base","validation_1_5x","validation_2x")
                expected = {k:simulate_family(bars[start:stop],idea,c)
                            for k,c in zip(keys,(1,1.5,2),strict=True)}
                self.assertEqual(bench["validation"],expected)
                self.assertEqual(bench["screen_pass"],all(acceptable(m) for m in expected.values()))
                self.assertEqual(bench["rejections"],{k:screen_rejections(m) for k,m in expected.items()})
                self.assertEqual(active["validation_rejections"],
                                 {k:screen_rejections(active[k]) for k in keys})
                self.assertEqual(active["validation_screen_pass"],
                                 not any(active["validation_rejections"].values()))
        self.assertEqual(compared["benchmark_summary_kind"],
                         "paired_fold_diagnostics_not_compounded_returns")
        for f in FAMILIES:
            witness = compared["benchmark_summary"][f]
            self.assertEqual(witness["fold_count"],4)
            for factor,k in (("1x","validation_base"),("1.5x","validation_1_5x"),
                             ("2x","validation_2x")):
                cells=[row["families"][f] for row in compared["folds"]]
                differences=[x[k]["return"]-x["fixed_first_fold"]["validation"][k]["return"]
                             for x in cells]
                counts=witness["per_cost"][factor]
                self.assertEqual(counts["median_paired_return_delta"],median(differences))
                self.assertEqual(counts["refit_outperformed"],len([v for v in differences if v>0]))
                self.assertEqual(counts["frozen_outperformed"],len([v for v in differences if v<0]))
                self.assertEqual(counts["ties"],differences.count(0))
                self.assertEqual(sum(counts[key] for key in
                    ("both_screen_pass","refit_only_screen_pass","frozen_only_screen_pass",
                     "neither_screen_pass")),4)
        self.assertFalse(compared["reserved_holdout_read"])
        with self.assertRaisesRegex(ValueError,"requires rolling"):
            audit(dataset(bars), 500, compare_frozen=True)

    def test_cross_cost_benchmark_counts_each_reason_once_per_fold(self):
        bars = series(400)
        report = audit(dataset(bars), 500, training_mode="rolling", compare_frozen=True)
        self.assertTrue(report["schema"].endswith(".frozen.v2"))
        for family, joint in report["benchmark_cross_cost"].items():
            cells = [f["families"][family] for f in report["folds"]]
            expected = [0, 0, 0, 0]
            for cell in cells:
                index = 2 * (not cell["validation_screen_pass"]) + (
                    not cell["fixed_first_fold"]["screen_pass"])
                expected[index] += 1
            self.assertEqual(joint["fold_count"], len(cells))
            self.assertEqual(joint["paired_gates"], dict(zip(
                ("both_all_costs", "refit_only_all_costs", "frozen_only_all_costs",
                 "neither_all_costs"), expected, strict=True)))
            for role in ("refit", "frozen"):
                reports = [c["validation_rejections"] if role == "refit"
                           else c["fixed_first_fold"]["rejections"] for c in cells]
                codes = {code for row in reports for values in row.values() for code in values}
                self.assertEqual(joint["rejected_folds_by_reason"][role], {
                    code:sum(any(code in values for values in row.values()) for row in reports)
                    for code in codes})
        self.assertTrue(any(r["rejected_folds_by_reason"]["refit"]
                            for r in report["benchmark_cross_cost"].values()))
        self.assertNotIn("benchmark_cross_cost", audit(dataset(bars), 500))

    def test_opt_in_training_census_exposes_all_frozen_inputs_without_extra_trials(self):
        bars = series(400)
        with patch("research_walkforward_stage14.simulate_family", wraps=simulate_family) as sim:
            normal = audit(dataset(bars), 500, training_mode="rolling")
            expected_calls = sim.call_count
            sim.reset_mock()
            expanded = audit(dataset(bars), 500, training_mode="rolling",
                             include_training_trials=True)
            self.assertEqual(sim.call_count, expected_calls)
        self.assertEqual(expanded["training_trials_kind"],
                         "complete_fixed_catalog_train_2x_no_validation_results")
        for ordinary, reported in zip(normal["folds"], expanded["folds"], strict=True):
            trials = reported["training_trials"]
            self.assertNotIn("training_trials", ordinary)
            self.assertEqual({k:v for k,v in reported.items() if k != "training_trials"}, ordinary)
            self.assertEqual(reported["reproduction"]["train_trial_count"], len(trials))
            self.assertEqual(len(trials), 96)
            self.assertEqual(sha256(canonical(trials).encode()).hexdigest(),
                             reported["reproduction"]["train_trial_census_sha256"])
            self.assertEqual({canonical(row["candidate"]) for row in trials},
                             {canonical(asdict(idea)) for idea in catalog()})
            self.assertTrue(all(row.keys() == {"candidate", "training_2x"} for row in trials))
            self.assertGreater(sum(not acceptable(row["training_2x"]) for row in trials), 0)
        self.assertFalse(expanded["reserved_holdout_read"])
        self.assertFalse(expanded["execution_allowed"])
        with self.assertRaisesRegex(ValueError, "require rolling"):
            audit(dataset(bars), 500, include_training_trials=True)

    def test_receipt_rejects_resealed_policy_and_window_changes_without_rows(self):
        report = audit(dataset(series(400)), 500, training_mode="rolling",
                       include_training_trials=True)
        edits = (
            ("policy", lambda r: r.update(policy={**r["policy"], "min_trades": 0})),
            ("protocol", lambda r: r.update(validation_cost_factors=[1, 1, 1])),
            ("protocol", lambda r: r.update(schema="unregistered")),
            ("plan", lambda r: r.update(planned_bars=800)),
            ("windows", lambda r: r["folds"][0]["validation_range"].__setitem__(0, 200)),
        )
        self.assertFalse(verify_training_receipt(report)["development_windows_rechecked"])
        for error, edit in edits:
            forged = json.loads(canonical(report))
            forged.pop("report_sha256")
            edit(forged)
            forged["report_sha256"] = sha256(canonical(forged).encode()).hexdigest()
            with self.subTest(error=error), self.assertRaisesRegex(ValueError, error):
                verify_training_receipt(forged)

    def test_training_receipt_checks_complete_catalog_and_winner_even_if_rehashed(self):
        report = audit(dataset(series(400)), 500, training_mode="rolling",
                       include_training_trials=True)
        def reseal(body):
            body.pop("report_sha256")
            return {**body, "report_sha256":sha256(canonical(body).encode()).hexdigest()}
        with patch("research_walkforward_stage14.simulate_family") as simulation:
            checked = verify_training_receipt(report)
            simulation.assert_not_called()
        self.assertEqual((checked["fold_count"], checked["trials_per_fold"]), (4, 96))
        self.assertFalse(checked["data_replayed"])
        altered = json.loads(canonical(report))
        altered["folds"][0]["training_trials"][1] = altered["folds"][0]["training_trials"][0]
        with self.assertRaisesRegex(ValueError, "receipt digest"):
            verify_training_receipt(altered)
        fold = altered["folds"][0]
        fold["reproduction"]["train_trial_census_sha256"] = sha256(
            canonical(fold["training_trials"]).encode()).hexdigest()
        with self.assertRaisesRegex(ValueError, "exact ordered catalog"):
            verify_training_receipt(reseal(altered))
        altered = json.loads(canonical(report))
        family = altered["folds"][0]["families"][FAMILIES[0]]
        family["winner"]["lookback"] += 1
        with self.assertRaisesRegex(ValueError, "recorded winner"):
            verify_training_receipt(reseal(altered))

    def test_training_receipt_rejects_resealed_verdict_and_summary(self):
        report = audit(dataset(series(400)), 500, training_mode="rolling",
                       include_training_trials=True)
        for cost_screen in ("train_screen_pass", "validation_screen_pass"):
            forged = json.loads(canonical(report))
            cell = forged["folds"][0]["families"][FAMILIES[0]]
            cell[cost_screen] = not cell[cost_screen]
            forged.pop("report_sha256")
            forged["report_sha256"] = sha256(canonical(forged).encode()).hexdigest()
            with self.subTest(screen=cost_screen), self.assertRaisesRegex(ValueError, "screen verdict"):
                verify_training_receipt(forged)
        forged = json.loads(canonical(report))
        forged["summary"][FAMILIES[0]]["validation_screen_passes"] += 1
        forged.pop("report_sha256")
        forged["report_sha256"] = sha256(canonical(forged).encode()).hexdigest()
        with self.assertRaisesRegex(ValueError, "summary does not match"):
            verify_training_receipt(forged)

    def test_receipt_rejects_resealed_frozen_benchmark_tampering(self):
        report = audit(dataset(series(400)), 500, training_mode="rolling",
                       compare_frozen=True, include_training_trials=True)
        with patch("research_walkforward_stage14.simulate_family") as simulation:
            self.assertFalse(verify_training_receipt(report)["data_replayed"])
            simulation.assert_not_called()
        family = FAMILIES[0]
        for tamper in ("candidate", "verdict", "paired_summary"):
            forged = json.loads(canonical(report))
            fixed = forged["folds"][0]["families"][family]["fixed_first_fold"]
            if tamper == "candidate":
                fixed["candidate"]["lookback"] += 1
            elif tamper == "verdict":
                fixed["screen_pass"] = not fixed["screen_pass"]
            else:
                forged["benchmark_summary"][family]["fold_count"] += 1
            forged.pop("report_sha256")
            forged["report_sha256"] = sha256(canonical(forged).encode()).hexdigest()
            with self.subTest(tamper=tamper), self.assertRaisesRegex(ValueError, "frozen benchmark"):
                verify_training_receipt(forged)

    def test_training_receipt_binds_exact_development_windows_without_reoptimizing(self):
        bars = series(400)
        admitted = dataset(bars)
        report = audit(admitted, 500, training_mode="rolling", include_training_trials=True)
        self.assertFalse(verify_training_receipt(report)["development_windows_rechecked"])
        with patch("research_walkforward_stage14.simulate_family") as simulation:
            verified = verify_training_receipt(report, development=admitted)
            simulation.assert_not_called()
        self.assertTrue(verified["development_windows_rechecked"])
        self.assertFalse(verified["data_replayed"])
        changed = list(bars)
        # Change the very last scoring bar while preserving the synthetic fixture metadata.
        changed[-1] = replace(changed[-1], volume=changed[-1].volume+1)
        with self.assertRaisesRegex(ValueError, "does not match admitted windows"):
            verify_training_receipt(report, development=dataset(changed))
        forged = json.loads(canonical(report))
        forged.pop("report_sha256")
        forged["folds"][0]["validation_range"][0] -= 1
        forged["report_sha256"] = sha256(canonical(forged).encode()).hexdigest()
        with self.assertRaisesRegex(ValueError, "does not match admitted windows"):
            verify_training_receipt(forged, development=admitted)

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
