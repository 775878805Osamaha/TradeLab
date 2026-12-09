from datetime import datetime, timedelta, timezone
from importlib.util import find_spec
from math import sin
from types import SimpleNamespace
import unittest

from market_data import MarketBar
from vectorbt_screen import _development_window, _orders_for_positions, screen

SHA = "a" * 64


def sample():
    t = datetime(2025,1,1,tzinfo=timezone.utc)
    step = timedelta(hours=1)
    bars = []
    for i in range(400):
        price = 100.+sin(i/3.)*.4+i*.001
        end = t+step*(i+1)
        bars.append(MarketBar(t+step*i,price,price+.5,price-.5,price+.01,2.,end))
    return SimpleNamespace(bars=tuple(bars),receipt={
        "provider":"binance","scope":{"market":"spot"},"sha256":SHA,
    })


class VectorbtBoundaryTests(unittest.TestCase):
    def test_exact_development_window_and_no_validation_rows(self):
        data=sample()
        self.assertEqual(_development_window(data,study_bars=500,
                                             development_sha256=SHA),data.bars[:300])
        with self.assertRaisesRegex(ValueError,"80%"):
            _development_window(data,study_bars=501+5,development_sha256=SHA)
        with self.assertRaisesRegex(ValueError,"SHA"):
            _development_window(data,study_bars=500,development_sha256="b"*64)
        data.receipt["scope"]["market"]="futures"
        with self.assertRaisesRegex(ValueError,"Spot"):
            _development_window(data,study_bars=500,development_sha256=SHA)

    @unittest.skipUnless(find_spec("vectorbt") is not None,"Private optional VectorBT profile")
    def test_executed_800_and_audited_fixed_candidate(self):
        data=sample()
        result=screen(data,study_bars=500,development_sha256=SHA)
        self.assertEqual(result["screened_configurations"],800)
        self.assertEqual(len(result["ranking"]),800)
        self.assertFalse(result["routing_allowed"])
        self.assertFalse(result["validation_ran"])
        self.assertFalse(result["model"]["daily_halt_simulated"])
        audit=result["fixed_candidate_audit"]
        self.assertEqual(audit["status"],"matched_fixed_candidate_only",audit)
        self.assertGreater(audit["events"],0)
        self.assertEqual(audit["equity_bars"],300)

    @unittest.skipUnless(find_spec("numpy") is not None,"NumPy optional")
    def test_next_open_and_terminal_no_entry(self):
        import numpy as np
        held=np.array([[True,False,False],[True,True,True],[True,True,False],
                       [True,False,False],[False,False,True]])
        o=np.array([10.,11.,12.,13.,14.])
        sizes,price,terminal=_orders_for_positions(held,o,o+.5,np)
        self.assertEqual(sizes[:,0].tolist(),[0.,.1,0.,0.,-1.])
        self.assertEqual(price[-1,0],14.5)
        self.assertEqual(sizes[:,1].tolist(),[0.,0.,.1,0.,-1.])
        self.assertEqual(price[-1,1],14.)
        self.assertEqual(sizes[:,2].tolist(),[0.,0.,.1,-1.,0.])
        self.assertEqual(terminal.tolist(),[True,False,False])

    @staticmethod
    def family_fixture():
        data = sample()
        bars = []
        for i,b in enumerate(data.bars):
            o = 100.+2*sin(i/11.)+.004*i
            c = o+.06*sin(i/2.)
            c += 2.5 if i%29==22 else -2.7 if i%47==25 else 0.
            bars.append(MarketBar(b.time,o,max(o,c)+.2,min(o,c)-.2,c,2.,b.close_time))
        return SimpleNamespace(bars=tuple(bars),receipt=data.receipt)

    @unittest.skipUnless(find_spec("numpy") is not None and find_spec("pandas") is not None,
                         "NumPy and pandas optional")
    def test_all_family_targets_independent_and_causal_including_early_exit(self):
        from dataclasses import replace
        import numpy as np
        import pandas as pd
        from research_families import catalog, positions
        from vectorbt_screen import _family_target_columns
        bars = self.family_fixture().bars
        ideas = catalog()
        actual = _family_target_columns(bars,ideas,np,pd)
        self.assertEqual(actual.shape,(400,96))
        self.assertTrue(np.array_equal(actual,np.column_stack([positions(bars,i) for i in ideas])))
        bumped = (*bars[:150],*(replace(b,close=b.close+2) for b in bars[150:]))
        self.assertTrue(np.array_equal(actual[:150],_family_target_columns(bumped,ideas,np,pd)[:150]))

    @unittest.skipUnless(find_spec("vectorbt") is not None,"Private optional VectorBT profile")
    def test_all_896_vector_and_reference_comparisons_present(self):
        result = screen(self.family_fixture(),study_bars=500,development_sha256=SHA,
                        extended_families=True)
        p = result["comparison"]
        self.assertEqual(result["screened_configurations"],896)
        self.assertEqual(len(result["ranking"]),896)
        self.assertEqual(result["independent_strategy_families"],5)
        self.assertEqual(sum(p["status_counts"].values()),896)
        self.assertEqual(sum(p["family_status_counts"]["sma_cross"].values()),800)
        self.assertFalse(any(key.startswith("different_") for key in p["status_counts"]),p)
        for name in ("time_series_momentum","donchian_breakout","mean_reversion","atr_range_expansion"):
            self.assertEqual(sum(p["family_status_counts"][name].values()),24)
            self.assertGreater(p["family_status_counts"][name].get("matched",0),0,name)
        self.assertFalse(result["routing_allowed"])

    def test_audit_distinguishes_signal_mismatch_risk_and_no_orders(self):
        from vectorbt_screen import _compare
        bars = sample().bars[:2]
        targets = [False,False]
        empty = {"daily_halts":0,"events":[],"equity":[1.,1.]}
        self.assertEqual(_compare(bars,empty,targets,targets,[],[1.,1.],False)["status"],
                         "inconclusive_no_orders")
        self.assertEqual(_compare(bars,empty,targets,[False,True],[],[1.,1.],False)["bar"],1)
        halt = {**empty,"daily_halts":1}
        self.assertEqual(_compare(bars,halt,targets,targets,[],[1.,1.],False)["status"],
                         "not_comparable_daily_halt")
        self.assertEqual(_compare(bars,empty,targets,targets,[],[1.,.99],False)["bar"],1)
