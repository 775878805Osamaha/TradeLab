"""Synthetic, narrow test cases; no private bars or trades are embedded."""
from decimal import Decimal as D
from types import SimpleNamespace
import unittest

from ahv10_acceptance import AcceptanceError, Bar
from ahv10_drawdown import compare_intrabar_drawdown, compare_native_drawdown_prefix


def b(n,o,h,l,c):
    return Bar(1000*n,1000*(n+1),o,h,l,c,1)


def case(exit_at,amount,native,*,phase="intrabar",exit_bar=1,direction="long",action="exit_stop"):
    side="buy" if direction=="long" else "sell"
    return {"fills":[{"action":"entry","fee":0,"phase":"close","filled_bar":0,"price":10,
                      "quantity":1,"side":side},
                     {"action":action,"fee":0,"phase":phase,"filled_bar":exit_bar,
                      "price":exit_at,"quantity":1}],
            "closes":[{"fee":0,"entry_bar":0,"entry_price":10,"exit_bar":exit_bar,
                       "exit_price":exit_at,"quantity":1,"exit_reason":action,
                       "net_profit":amount,"direction":direction}],
            "margin":[],
            "strategy_tester_summary":{"full_strategy_tester_max_drawdown_intrabar":native}}


class IntrabarDrawdownScope(unittest.TestCase):
    def test_excludes_preentry_low_and_poststop_low(self):
        bars=[b(0,15,20,1,10),b(1,10,11,4,10)]
        r=compare_intrabar_drawdown(bars,case(7,-3,3))
        self.assertEqual(r["local"],D(3))
        self.assertEqual(r["maximum_at"]["sample_phase"],"at_fill")
        self.assertFalse(r["native_tick_path_observed"])
        self.assertTrue(r["match_within_display"])

    def test_short_favorable_target_does_not_count_high_later_in_path(self):
        bars=[b(0,8,20,1,10),b(1,10,18,7,9)]
        self.assertEqual(compare_intrabar_drawdown(bars,case(8,2,0,direction="short",action="exit_limit"))["local"],D(0))

    def test_open_gap_uses_observed_phase_at_open(self):
        bars=[b(0,10,20,1,10),b(1,7,8,4,5)]
        r=compare_intrabar_drawdown(bars,case(7,-3,3,phase="open"))
        self.assertEqual(r["maximum_at"]["node"],"open")
        later=compare_intrabar_drawdown(bars,case(7,-3,3,phase="intrabar"))
        self.assertEqual(later["samples"],r["samples"]+2)

    def test_partial_margin_reduces_marked_size(self):
        bars=[b(0,10,20,1,10),b(1,10,11,7,8),b(2,8,10,5,8)]
        r=case(6,-4,7,exit_bar=2)
        r["fills"][0]["quantity"]=2
        r["fills"].insert(1,dict(action="margin_call",fee=0,phase="intrabar",
                                 filled_bar=1,price=7,quantity=1))
        r["closes"].insert(0,dict(r["closes"][0],exit_reason="margin_call",
                                  exit_bar=1,exit_price=7,net_profit=-3))
        r["margin"].append(dict(time=1000,price=7,detail=dict(node="low")))
        result=compare_intrabar_drawdown(bars,r)
        self.assertEqual(result["local"],D(7))
        self.assertEqual(result["maximum_at"]["open_quantity"],D(1))

    def test_missing_margin_and_equidistant_path_do_not_silently_match(self):
        bars=[b(0,10,20,1,10),b(1,10,12,8,10)]
        with self.assertRaisesRegex(AcceptanceError,"equidistant"):
            compare_intrabar_drawdown(bars,case(8,-2,2))
        with self.assertRaisesRegex(AcceptanceError,"missing audited margin node"):
            compare_intrabar_drawdown(bars,case(8,-2,2,action="margin_call"))

    def test_prefix_retains_maximum_on_flat_bars_and_reports_native_difference(self):
        bars = [b(0, 10, 20, 1, 10), b(1, 10, 11, 4, 10), b(2, 9, 10, 8, 9)]
        receipt = compare_intrabar_drawdown(bars, case(7, -3, 3), include_prefix=True)
        self.assertEqual(receipt["ohlc_prefix_max_drawdown"], (D(0), D(3), D(3)))
        rows = [SimpleNamespace(index=i, open_ms=bar.time, close_ms=bar.time_close,
                                values={"native_max_drawdown": value})
                for i, (bar, value) in enumerate(zip(bars, (0, 2, 3)))]
        comparison = compare_native_drawdown_prefix(rows, bars, receipt)
        self.assertEqual((comparison["matches"], comparison["differences"]), (2, 1))
        self.assertEqual(comparison["first_difference"]["index"], 1)
        self.assertFalse(comparison["native_tick_path_observed"])
        rows[-1].close_ms += 1
        with self.assertRaisesRegex(AcceptanceError, "alignment"):
            compare_native_drawdown_prefix(rows, bars, receipt)
