import math
import unittest
from datetime import datetime,timedelta,timezone
from lab import Bar, Idea, Policy, research, signals, simulate, lab

def fixture(n=600):
    start=datetime(2024,1,1,tzinfo=timezone.utc)
    return [Bar(start+timedelta(hours=i),100+i*.01+2*math.sin(i/5),
                100+i*.01+2*math.sin((i+.5)/5),100) for i in range(n)]

class QuantTests(unittest.TestCase):
    def test_800_distinct_ideas(self):
        self.assertEqual(len(set(research())),800)
    def test_no_future_signal(self):
        bars=fixture()
        self.assertEqual(signals(bars,Idea(3,9,0))[:120],
                         signals(bars[:120],Idea(3,9,0)))
    def test_costs_reduce_return(self):
        bars=fixture()
        self.assertLessEqual(simulate(bars,Idea(3,9,0),1.5)["return"],
                             simulate(bars,Idea(3,9,0))["return"]+1e-12)
    def test_flat_market_no_trades(self):
        bars=[Bar(b.time,100,100,1) for b in fixture()]
        self.assertEqual(simulate(bars,Idea(3,9,0))["trades"],0)
    def test_next_open_gap(self):
        t=datetime(2024,1,1,tzinfo=timezone.utc)
        bars=[Bar(t+timedelta(hours=i),o,c,1) for i,(o,c) in enumerate(
             [(100,100),(100,100),(100,110),(150,150),(150,150)])]
        m=simulate(bars,Idea(1,2,0))
        self.assertLess(m["return"],0)
    def test_hard_daily_halt(self):
        t=datetime(2024,1,1,tzinfo=timezone.utc)
        bars=[Bar(t+timedelta(hours=i),o,c,1) for i,(o,c) in enumerate(
             [(100,100),(100,110),(110,1),(1,1),(1,200),(200,200)])]
        m=simulate(bars,Idea(1,2,0),policy=Policy(position_fraction=1))
        self.assertEqual(m["daily_halts"],1)
        self.assertEqual(m["trades"],1)
    def test_halt_survives_midnight_until_next_open(self):
        t=datetime(2024,1,1,21,tzinfo=timezone.utc)
        bars=[Bar(t+timedelta(hours=i),o,c,1) for i,(o,c) in enumerate(
             [(100,100),(100,110),(110,1),(1,200),(200,200)])]
        m=simulate(bars,Idea(1,2,0),policy=Policy(position_fraction=1))
        self.assertEqual(m["trades"],1)
        self.assertLess(m["return"],-.9)
    def test_report_paper_only(self):
        r=lab(fixture())
        self.assertEqual(r["generated"],800)
        self.assertFalse(r["live_trading"])
        self.assertFalse(r["paper_execution_connected"])
        self.assertLessEqual(r["validation_tested"],12)

if __name__=="__main__":
    unittest.main()
