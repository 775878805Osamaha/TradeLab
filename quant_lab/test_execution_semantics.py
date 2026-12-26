"""Offline reconciliation of the published, synthetic single-price traces."""
from decimal import Decimal as D
import json
from pathlib import Path
import unittest

REPORT = Path(__file__).resolve().parents[1]/"flutter_app/assets/research/execution-audit.json"


class SemanticsTests(unittest.TestCase):
    def setUp(self):
        self.rows = json.loads(REPORT.read_text())["synthetic"]

    def test_activation_before_resting_limit_and_gap(self):
        gaps = [r for r in self.rows if r["difference"]]
        self.assertEqual(len(self.rows), 11)
        self.assertCountEqual([(r["kind"],r["qty"]) for r in gaps],
                              [(k,q) for k in ("limit","stop_limit") for q in ("0.2","0.5")])
        for row in gaps:
            t = row["trace"]
            stop = row["kind"]=="stop_limit"
            i,limit = (4,104) if stop else (2,95)
            self.assertEqual(t["activated"], [2] if stop else [])
            events = [["accepted",0]] + ([["triggered",2]] if stop else [])
            self.assertEqual(t["events"],events+[["filled",i],["filled",5]])
            self.assertGreater(t["prices"][i-1],limit)
            self.assertLess(t["prices"][i],limit)
            self.assertEqual(row["difference"],dict(bar=i,fill=0,field="price",
                left=str(t["prices"][i]),right=f"{limit}.00"))
            for engine,price in (("pine",t["prices"][i]),("nautilus",limit)):
                fill = t[engine]["fills"][0]
                self.assertEqual((fill[0],D(fill[3])),(i,price))

    def test_cash_and_all_equity_marks(self):
        for r in self.rows:
            t = r["trace"]
            for k in ("pine","nautilus"):
                cash,units = D(10000),D(0)
                self.assertEqual(len(t[k]["equity"]),len(t["prices"]))
                for i,mark in enumerate(t["prices"]):
                    for ix,side,q,p,fee in t[k]["fills"]:
                        if ix == i:
                            self.assertEqual(D(fee),D(q)*D(p)*D("0.0001"))
                            delta = D(q) if side=="buy" else -D(q)
                            units += delta
                            cash -= delta*D(p)+D(fee)
                    self.assertEqual(cash+units*mark,D(t[k]["equity"][i]))
                self.assertEqual(units,0)
                self.assertEqual(cash,D(t[k]["cash"]))
            if not r["difference"]:
                self.assertEqual(list(map(D,t["pine"]["equity"])),list(map(D,t["nautilus"]["equity"])))

    def test_cancel_precedes_gap_and_stop_is_not_a_limit(self):
        for r in self.rows:
            trace = r["trace"]
            for engine in ("pine","nautilus"):
                fills = trace[engine]["fills"]
                if r["kind"]=="cancel":
                    self.assertEqual(trace["events"],[["accepted",0],["canceled",1]])
                    self.assertEqual(fills,[])
                    self.assertLess(min(trace["prices"][2:]),95)
                else:
                    self.assertEqual([f[1] for f in fills],["buy","sell"])
                    self.assertEqual(fills[-1][0],5)
                    self.assertEqual([D(f[2]) for f in fills],[D(r["qty"])]*2)
                    if r["kind"]=="stop":
                        self.assertEqual(fills[0][0],2)
                        self.assertEqual(D(fills[0][3]),109)
                    if r["kind"]=="market":
                        self.assertEqual(fills[0][0],0)
                        tick = D("0.01") * r["ticks"]
                        self.assertEqual(D(fills[0][3]),100+tick)
                        self.assertEqual(D(fills[1][3]),105-tick)

    def test_trace_report_covers_exact_fixture_grid(self):
        expected = {(kind,qty,0) for kind in ("market","limit","stop","stop_limit","cancel")
                    for qty in ("0.2","0.5")}
        expected.add(("market","0.5",1))
        self.assertCountEqual(expected,[(r["kind"],r["qty"],r["ticks"]) for r in self.rows])
        for r in self.rows:
            trace = r["trace"]
            self.assertEqual(len(trace["prices"]),6)
            self.assertEqual(trace["prices"][0],100)
            for name in ("pine","nautilus"):
                self.assertEqual(D(trace[name]["cash"]),D(trace[name]["equity"][-1]))
