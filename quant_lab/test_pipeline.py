import json
from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from lab import Idea, simulate
from market_data import Dataset, MarketBar
from pipeline import arabic_report, development, judge_final, metrics


def dataset(start=0, stop=500, provider="binance"):
    t = datetime(2025,1,1,tzinfo=timezone.utc)
    rows = []
    for i in range(start,stop):
        opening = t+timedelta(hours=i)
        c = 100+i/100
        rows.append(MarketBar(opening,c,c+1,c-1,c+.5,100,opening+timedelta(hours=1)))
    return Dataset(tuple(rows), {"provider":provider,"symbol":"BTCUSDT","timeframe":"1h",
                   "sha256":f"{start:064x}","scope":{},"tick_size":None,
                   "price_basis":"last_trade"})


class PipelineTests(unittest.TestCase):
    def test_dev_independent_of_final_and_exact_split(self):
        r = development(dataset(0,401),502)
        self.assertEqual((r["train_bars"],r["validation_bars"],r["final_bars"]), (301,100,101))
        self.assertEqual(r["variants_tested"],800)
        self.assertEqual(r["independent_strategy_families"],1)
        self.assertNotIn("holdout",r)
        self.assertFalse(r["risk_approval"])
        self.assertIn("800",arabic_report(r))
        with self.assertRaisesRegex(ValueError,"exactly 401"):
            development(dataset(0,402),502)

    def test_final_same_period_repacked_and_candidate_rejected(self):
        proposal = development(dataset(0,400),500)
        # Explicit fixture finalist: this is a functional gate test, not performance evidence.
        proposal["selected"] = {"fast":2,"slow":5,"edge":0}
        with TemporaryDirectory() as tmp:
            db = Path(tmp)/"ledger.sqlite"
            out = judge_final(dataset(400,500),proposal,db)
            self.assertFalse(out["approval"])
            self.assertFalse(out["verdict"]["passed"])
            self.assertIn("2.0",out["verdict"]["cost_scenarios"])
            self.assertIn("عينة صفقات",arabic_report(out))
            self.assertNotIn("NaN",json.dumps(out,allow_nan=False))
            with self.assertRaisesRegex(ValueError,"already used"):
                judge_final(dataset(400,500),proposal,db)
            repacked=dataset(400,500)
            repacked.receipt["sha256"]="7"*64
            altered={**proposal,"selected":{"fast":3,"slow":6,"edge":0}}
            with self.assertRaisesRegex(ValueError,"overlapping"):
                judge_final(repacked,altered,db)

    def test_invalid_windows_never_create_reservation(self):
        proposal = development(dataset(0,400),500)
        proposal["selected"] = {"fast":2,"slow":5,"edge":0}
        with TemporaryDirectory() as tmp:
            db=Path(tmp)/"ledger.sqlite"
            with self.assertRaisesRegex(ValueError,"overlaps"):
                judge_final(dataset(399,499),proposal,db)
            with self.assertRaisesRegex(ValueError,"gap"):
                judge_final(dataset(401,501),proposal,db)
            with self.assertRaisesRegex(ValueError,"different provider"):
                judge_final(dataset(400,500,"ctrader"),proposal,db)
            with self.assertRaisesRegex(ValueError,"no finalist"):
                judge_final(dataset(400,500),{**proposal,"selected":None},db)
            self.assertFalse(db.exists())

    def test_crash_after_claim_does_not_allow_look_again(self):
        proposal = development(dataset(0,400),500)
        proposal["selected"]={"fast":2,"slow":5,"edge":0}
        with TemporaryDirectory() as tmp:
            db=Path(tmp)/"ledger.sqlite"
            with patch("pipeline.assess",side_effect=RuntimeError("crash")):
                with self.assertRaisesRegex(RuntimeError,"crash"):
                    judge_final(dataset(400,500),proposal,db)
            with self.assertRaisesRegex(ValueError,"already used"):
                judge_final(dataset(400,500),proposal,db)

    def test_trace_and_metrics_reconcile_cash_and_costs(self):
        data=dataset(0,40)
        idea=Idea(2,5,0)
        r=simulate(data.bars,idea,capture=True)
        self.assertEqual([e["type"] for e in r["events"]],["entry","exit"])
        self.assertEqual(r["events"][0]["at"],data.bars[5].time.isoformat())
        self.assertEqual(r["events"][1]["at"],data.bars[-1].close_time.isoformat())
        self.assertAlmostEqual(sum(e["execution_cost"] for e in r["events"]),r["transaction_costs"])
        self.assertAlmostEqual(r["equity"][-1]-1,r["net_profit"])
        m=metrics(data.bars,idea)
        self.assertIsNone(m["trade_return_interval"])
        self.assertNotIn("events",m)


if __name__=="__main__":
    unittest.main()
