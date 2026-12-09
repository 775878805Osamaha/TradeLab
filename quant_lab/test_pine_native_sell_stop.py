"""Minimal native evidence cases for explicit bounded historical sell-stop profile."""
import unittest
from decimal import Decimal
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig


class NativeSellStopTests(unittest.TestCase):
    def broker(self):
        return PineBroker(StrategyConfig(tick_size=".001",process_orders_on_close=True,
                                         verified_sell_stop_grid=True))

    def test_native_discriminating_floor(self):
        b=self.broker()
        b.on_bar_open(0,"4420")
        b.entry("E","long")
        b.exit("X","E",stop="4419.0246")
        b.on_bar_close(0,"4420")
        self.assertEqual(b.pending_orders[0].requested_stop,Decimal("4419.0246"))
        self.assertEqual(b.pending_orders[0].stop,Decimal("4419.024"))
        self.assertIsNone(b.on_bar_open(1,"4420",high="4421",low="4419.025",close="4420"))
        self.assertEqual(b.position_size,1)
        b.on_bar_close(1,"4420")
        q=b.on_bar_open(2,"4420",high="4421",low="4419.023",close="4420")
        self.assertEqual(q.price,Decimal("4419.024"))
        self.assertEqual(b.position_size,0)

    def test_exact_native_stop_and_unchanged_limit(self):
        b=self.broker()
        b.on_bar_open(0,"4421.76")
        b.entry("E","long")
        b.exit("X","E",stop="4400.282222588338",limit="4471.76")
        b.on_bar_close(0,"4421.76")
        q=b.on_bar_open(1,"4409.489",high="4411",low="4395.92",close="4400")
        self.assertEqual((q.action,q.price),("exit_stop",Decimal("4400.282")))

    def test_scope_stays_fail_closed(self):
        b=self.broker()
        b.on_bar_open(0,"4420")
        b.entry("E","short")
        with self.assertRaisesRegex(PineBrokerError,"outside instrument ticks"):
            b.exit("X","E",stop="4430.0001")
        b=PineBroker(StrategyConfig(tick_size=".001",process_orders_on_close=True))
        b.on_bar_open(0,"4420")
        b.entry("E","long")
        with self.assertRaisesRegex(PineBrokerError,"outside instrument ticks"):
            b.exit("X","E",stop="4419.0246")
