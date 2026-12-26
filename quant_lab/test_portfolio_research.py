import importlib.util
from dataclasses import replace
from datetime import datetime, timedelta, timezone
import math
import unittest

from portfolio_research import AllocationBlocked, StrategyReturns, allocate


def sleeves():
    start=datetime(2025,1,1,tzinfo=timezone.utc)
    grid=tuple(start+timedelta(minutes=i) for i in range(150))
    return [
        StrategyReturns(str(j), f"{j+1:064x}",f"{j+10:064x}",f"{j+20:064x}",
            f"binance:ASSET{j}",grid,
            tuple((j+2)*.0005*math.sin((i+1)*(j+4)) for i in range(len(grid))))
        for j in range(3)
    ]


@unittest.skipUnless(importlib.util.find_spec("skfolio") is not None, "optional skfolio absent")
class PortfolioResearchTests(unittest.TestCase):
    def test_actual_solver_simplex_no_approval_and_disjoint_cutoff(self):
        s=sleeves()
        cutoff=s[0].closes[99]
        r=allocate(s,train_through=cutoff)
        self.assertEqual(r["engine"]["library"],"skfolio")
        self.assertAlmostEqual(sum(row["weight"] for row in r["allocations"]),1)
        self.assertLessEqual(max(row["weight"] for row in r["allocations"]),.6500001)
        self.assertEqual(r["train"]["bars"],100)
        self.assertEqual(r["evaluation"]["optimized"]["bars"],50)
        self.assertEqual(r["evaluation"]["start"],s[0].closes[100].isoformat())
        self.assertFalse(r["risk_approval"])
        self.assertFalse(r["execution_allowed"])
        self.assertIn("equal_weight_baseline",r["evaluation"])

    def test_evaluation_perturbation_cannot_refit_weights(self):
        s=sleeves()
        a=allocate(s,train_through=s[0].closes[99])
        s[0]=replace(s[0],returns=s[0].returns[:100]+(.003,)*50)
        b=allocate(s,train_through=s[0].closes[99])
        self.assertEqual(a["train"]["fit_sha256"],b["train"]["fit_sha256"])
        self.assertEqual(a["allocations"],b["allocations"])
        self.assertNotEqual(a["evaluation"]["evaluation_sha256"],b["evaluation"]["evaluation_sha256"])
        self.assertNotEqual(a["evaluation"]["optimized"],b["evaluation"]["optimized"])

    def test_exposure_concentration_blocks_and_enforces_cap(self):
        a,b,c=sleeves()
        same_a=replace(a,exposure_group="same")
        same_b=replace(b,exposure_group="same")
        with self.assertRaisesRegex(AllocationBlocked,"infeasible"):
            allocate([same_a,same_b],train_through=a.closes[99])
        r=allocate([same_a,same_b,c],train_through=a.closes[99],max_group_weight=.60)
        self.assertLessEqual(r["group_weights"]["same"],.6000001)

    def test_bad_grid_cutoff_and_returns_fail_closed(self):
        a,b,c=sleeves()
        with self.assertRaisesRegex(AllocationBlocked,"close grid"):
            allocate([a,replace(b,closes=b.closes[1:]),c],train_through=a.closes[99])
        with self.assertRaisesRegex(AllocationBlocked,"insufficient"):
            allocate([a,b,c],train_through=a.closes[49])
        with self.assertRaisesRegex(AllocationBlocked,"closing timestamp"):
            allocate([a,b,c],train_through=a.closes[99]+timedelta(seconds=5))
        broken=replace(b,returns=(float("nan"),*b.returns[1:]))
        with self.assertRaisesRegex(AllocationBlocked,"simple returns"):
            allocate([a,broken,c],train_through=a.closes[99])
        shifted=tuple(t.astimezone(timezone(timedelta(hours=3))) for t in b.closes)
        with self.assertRaisesRegex(AllocationBlocked,"UTC"):
            allocate([a,replace(b,closes=shifted),c],train_through=a.closes[99])

    def test_flat_collinear_and_duplicate_fail_closed(self):
        a,b,c=sleeves()
        with self.assertRaisesRegex(AllocationBlocked,"flat"):
            allocate([a,replace(b,returns=(0.,)*150),c],train_through=a.closes[99])
        with self.assertRaisesRegex(AllocationBlocked,"correlation"):
            allocate([a,replace(b,returns=a.returns),c],train_through=a.closes[99])
        with self.assertRaisesRegex(AllocationBlocked,"duplicate strategy ID"):
            allocate([a,a,c],train_through=a.closes[99])
        with self.assertRaisesRegex(AllocationBlocked,"duplicate strategy and market"):
            clone=replace(a,strategy_id="new_name")
            allocate([a,clone,c],train_through=a.closes[99])
