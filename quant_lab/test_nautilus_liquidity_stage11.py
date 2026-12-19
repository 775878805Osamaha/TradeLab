"""Independent opt-in oracle tests; no venue client required."""
import importlib.util
import unittest
from decimal import Decimal as D

import nautilus_liquidity_stage11 as fixture


def fills(result):
    return [(D(fill["px"]), D(fill["qty"])) for fill in result["fills"]]


@unittest.skipUnless(importlib.util.find_spec("nautilus_trader"), "optional isolated Nautilus wheel")
class NautilusLiquidityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.cases = fixture.run_matrix()

    def test_bar_volume_opposes_price_increments(self):
        r = self.cases
        self.assertEqual(fills(r["bar_1"]), [(D("100"), D(".25")), (D("100.01"), D(".75"))])
        self.assertEqual(fills(r["bar_2"]), [(D("100"), D(".5")), (D("100.01"), D(".5"))])
        self.assertEqual(fills(r["bar_4"]), [(D("100"), D("1"))])
        self.assertEqual(fills(r["bar_1_sell"]), [(D("100"), D(".25")), (D("99.99"), D(".75"))])
        self.assertEqual(fills(r["bar_1"]), fills(r["bar_1_consumption"]))

    def test_probability_ioc_and_bar_toggle(self):
        r = self.cases
        self.assertEqual(fills(r["bar_1_slip_always"]), [(D("100.01"), D(".25")), (D("100.02"), D(".75"))])
        self.assertEqual(fills(r["bar_4_slip_always"]), [(D("100.01"), D("1"))])
        self.assertEqual(fills(r["bar_1_ioc"]), [(D("100"), D(".25"))])
        self.assertEqual((r["bar_1_ioc"]["status"], D(r["bar_1_ioc"]["leaves"])), ("CANCELED", D(".75")))
        self.assertEqual(fills(r["bar_1_no_bar_execution"]), [])
        self.assertEqual(r["bar_1_no_bar_execution"]["status"], "REJECTED")
        self.assertIn("no market", r["bar_1_no_bar_execution"]["rejections"][0])

    def test_trade_size_and_depth_are_different_simulations(self):
        r = self.cases
        self.assertEqual(fills(r["bar_1"]), fills(r["trade_025"]))
        self.assertEqual(fills(r["trade_025"]), fills(r["trade_025_no_trade_execution"]))
        self.assertEqual(fills(r["trade_1"]), [(D("100"), D("1"))])
        expected_depth = [(D("100.01"), D(".25")), (D("100.51"), D(".75"))]
        for key in ("depth_025", "depth_025_consumption", "depth_025_queue_and_consumption"):
            self.assertEqual(fills(r[key]), expected_depth)

    def test_stage10_pair_reproduces_with_same_bar_timestamps_in_two_modes(self):
        from offline_engine_comparison import synthetic
        from offline_nautilus_ohlc import run
        r = run(synthetic("long"))
        self.assertEqual(r["differences"], {"fill_count": [2, 4]})
        self.assertEqual([(x["i"], x["px"], x["qty"], x["side"]) for x in r["native_fills"]],
                         [(1, D("100"), D(".25"), "buy"), (1, D("100.01"), D(".75"), "buy"),
                          (5, D("100"), D(".25"), "sell"), (5, D("99.99"), D(".75"), "sell")])


if __name__ == "__main__":
    unittest.main()
