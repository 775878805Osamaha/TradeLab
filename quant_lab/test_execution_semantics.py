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
                            delta = D(q) if side=="buy" else -D(q)
                            units += delta
                            cash -= delta*D(p)+D(fee)
                    self.assertEqual(cash+units*mark,D(t[k]["equity"][i]))
                self.assertEqual(units,0)
                self.assertEqual(cash,D(t[k]["cash"]))
            if not r["difference"]:
                self.assertEqual(list(map(D,t["pine"]["equity"])),list(map(D,t["nautilus"]["equity"])))
