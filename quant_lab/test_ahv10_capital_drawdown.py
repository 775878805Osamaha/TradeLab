from decimal import Decimal as D
from types import SimpleNamespace
import unittest

from ahv10_acceptance import AcceptanceError
from ahv10_capital_drawdown import compare_capital, compare_terminal_drawdown, position_capital


def state(qty=0, average=None, trades=0):
    return {"position_size": qty, "position_avg_price": average, "open_trades": trades}


def native(i, evaluation, *, capital=0, drawdown=0):
    return SimpleNamespace(index=i,open_ms=20*i,close_ms=20*i+20,
                           values=evaluation | {"capital_held":capital,"native_max_drawdown":drawdown})


class AHVCapitalDrawdownTest(unittest.TestCase):
    def test_capital_absolute_side_and_partial_reduction(self):
        self.assertEqual(position_capital(state()), D(0))
        self.assertEqual(position_capital(state(-3.7,"2652.99",1)),D("9816.063"))
        self.assertEqual(position_capital(state(3.7,"2652.99",1)),D("9816.063"))
        self.assertEqual(position_capital(state(-.9,"2652.99",1)),D("2387.691"))

    def test_capital_rejects_missing_or_multi_trade(self):
        for invalid in (state(1,None,1),state(2,5,2),state(0,None,1),state(1,-5,1)):
            with self.subTest(invalid=invalid), self.assertRaises(AcceptanceError):
                position_capital(invalid)

    def test_capital_native_identity_and_local_different_are_separate(self):
        n = [native(0,state()),native(1,state(2,10,1),capital=20)]
        l = [
            {"time":0,"time_close":20,"evaluation":state()},
            {"time":20,"time_close":40,"evaluation":state(2,11,1)},
        ]
        r = compare_capital(n,l)
        self.assertEqual(r["native_identity"]["matches"],2)
        self.assertEqual(r["locked_local_to_native"]["differences"],1)
        self.assertEqual(r["locked_local_to_native"]["first_difference"]["index"],1)
        l[1]["time_close"] += 1
        with self.assertRaises(AcceptanceError):
            compare_capital(n,l)

    def test_terminal_exact_and_workbook_rounding(self):
        n = [native(0,state()),native(1,state(),drawdown="1835.9963000000002")]
        r = compare_terminal_drawdown(n,{"local":"1835.99630","native_workbook":"1836",
                                        "native_tick_path_observed":False})
        self.assertTrue(r["native_terminal_within_tolerance"])
        self.assertTrue(r["workbook_within_display_tolerance"])
        self.assertFalse(r["per_bar_drawdown_parity_verified"])
        self.assertFalse(r["native_intrabar_equity_path_observed"])

    def test_rejects_bad_history_and_does_not_credit_terminal_mismatch(self):
        recon = {"local":1,"native_workbook":1,"native_tick_path_observed":False}
        for n in ([native(1,state(),drawdown=1)], [native(0,state()),native(2,state(),drawdown=1)],
                  [native(0,state()),native(2,state()),native(2,state())],
                  [native(0,state()),native(1,state(),drawdown=2),native(2,state(),drawdown=1)]):
            with self.assertRaises(AcceptanceError):
                compare_terminal_drawdown(n,recon)
        n = [native(0,state()),native(1,state(),drawdown=2)]
        r = compare_terminal_drawdown(n,recon)
        self.assertFalse(r["native_terminal_within_tolerance"])
        self.assertTrue(r["workbook_within_display_tolerance"])


if __name__=="__main__":
    unittest.main()
