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
