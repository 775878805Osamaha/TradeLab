from copy import deepcopy
from decimal import Decimal as D
from unittest import TestCase
from ahv10_robustness import analyze_frozen_replay, block_bootstrap

HASH = "a"*64


def replay():
    states = []
    for i in range(25):
        profit = D(20) if i >= 3 else D(0)
        states.append(dict(time=i*180000,time_close=(i+1)*180000,
                           post_fill=dict(equity=D(1000)+profit, netprofit=profit,
                                          openprofit=D(0),count=int(i>=3))))
    return dict(source_sha256=HASH,mode="original",bars=len(states),state=states,
                fills=[dict(filled_time=i*180000,filled_bar=i,price=p,quantity=2,fee=0)
                       for i,p in ((1,100),(3,110))],
                closes=[dict(net_profit=20)],margin=[])


def stress(r=None, **override):
    settings = dict(expected_source_sha256=HASH,initial_capital=1000,point_value=1,
                    commission_bps=10,full_spread_bps=20,slippage_bps=5,
                    carry_cost_by_bar={360000:"0.25"})
    return analyze_frozen_replay(replay() if r is None else r,**(settings|override))


class RobustnessTest(TestCase):
    def test_costs_on_both_actual_fills_and_explicit_carry(self):
        result, curve = stress()
        self.assertEqual(D(result["costs"]["commission"]),D(".42"))
        self.assertEqual(D(result["costs"]["spread"]),D(".42"))
        self.assertEqual(D(result["costs"]["slippage"]),D(".21"))
        self.assertEqual(D(result["cost_total"]),D("1.30"))
        self.assertEqual(curve[-1],D("1018.70"))
        self.assertEqual(D(result["baseline"]["pnl"]),D(20))
        self.assertIsNone(result["stressed_margin_events"])
        self.assertFalse(result["paper_eligible"])

    def test_zero_declared_costs_preserve_equity(self):
        result, curve = stress(commission_bps=0,full_spread_bps=0,
                               slippage_bps=0,carry_cost_by_bar={})
        self.assertEqual(curve[-1],D(1020))
        self.assertEqual(result["baseline"],result["frozen_cost_stress"])

    def test_reject_wrong_source_and_incomplete_or_corrupt_evidence(self):
        for change in (
            lambda r:r.update(source_sha256="b"*64),
            lambda r:r["state"].pop(),
            lambda r:r["closes"].clear(),
            lambda r:r["fills"][0].update(filled_time=3),
            lambda r:r["fills"][0].update(fee=1),
            lambda r:r["state"][0]["post_fill"].update(equity=999),
            lambda r:r["closes"][0].update(net_profit=21),
        ):
            with self.subTest(change=change):
                r=replay();change(r)
                with self.assertRaises(ValueError):
                    stress(r)

    def test_reject_unknown_carry_missing_settings_and_cancellation(self):
        for kw in (dict(carry_cost_by_bar={123:1}),dict(carry_cost_by_bar=None),
                   dict(commission_bps=-1),dict(slippage_bps="nan"),
                   dict(cancelled=lambda:True)):
            with self.subTest(kw=kw),self.assertRaises(ValueError):
                stress(**kw)

    def test_monte_carlo_is_reproducible_and_research_only(self):
        _,curve=stress()
        kw=dict(initial_capital=1000,paths=200,block_bars=4,seed=42)
        a=block_bootstrap(curve,**kw)
        b=block_bootstrap(curve,**kw)
        self.assertEqual(a,b)
        self.assertLessEqual(a["return_pct"]["p5"],a["return_pct"]["p95"])
        self.assertFalse(a["execution_allowed"])
        self.assertGreaterEqual(a["fraction_paths_with_loss"],0)
        self.assertLessEqual(a["fraction_paths_with_loss"],1)

    def test_bootstrap_flat_path_and_fail_closed(self):
        kw=dict(initial_capital=1000,paths=100,block_bars=4,seed=42)
        report=block_bootstrap([1000]*25,**kw)
        self.assertEqual(report["return_pct"],dict(p5=0,p50=0,p95=0))
        self.assertEqual(report["max_drawdown_pct"],dict(p5=0,p50=0,p95=0))
        for equity, overrides in (([1000]*19,{}),([1000]*24+[0],{}),
                                  ([1000]*25,dict(block_bars=20)),
                                  ([1000]*25,dict(cancelled=lambda:True))):
            with self.assertRaises(ValueError):
                block_bootstrap(equity,**(kw|overrides))

    def test_walk_forward_plan_never_overlaps_validation_and_training(self):
        from ahv10_robustness import walk_forward_plan
        for rolling in (True,False):
            report=walk_forward_plan(development_bars=1000,train_bars=400,
                                     validation_bars=100,embargo_bars=20,rolling=rolling)
            self.assertEqual(report["state"],"planned_not_executed")
            prior_stop=0
            for fold in report["folds"]:
                self.assertEqual(fold["train"][1],fold["embargo"][0])
                self.assertEqual(fold["embargo"][1],fold["validation"][0])
                self.assertGreaterEqual(fold["validation"][0],prior_stop)
                self.assertLessEqual(fold["validation"][1],1000)
                self.assertEqual(fold["train"][1]-fold["train"][0],
                                 400 if rolling else fold["train"][1])
                prior_stop=fold["validation"][1]
        with self.assertRaises(ValueError):
            walk_forward_plan(development_bars=450,train_bars=400,
                              validation_bars=100,embargo_bars=20)
