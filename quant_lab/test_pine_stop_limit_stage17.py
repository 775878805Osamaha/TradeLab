"""Flat historical Stop-Limit orders with close processing."""
from decimal import Decimal as D
import unittest

from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_broker_price_entry_stage12 import evaluate


class CloseStopLimitTests(unittest.TestCase):
    def broker(self):
        return PineBroker(StrategyConfig(process_orders_on_close=True, slippage_ticks=3,
                                          commission_percent=".1"))

    def test_amend_unarmed_and_persist_after_activation_before_retrace(self):
        for side, original, amended, activation, later, expected in (
                ("long", (125, 96), (105, 98), (100, 108, 99, 107), (103, 108, 97, 98), 98),
                ("short", (75, 104), (95, 102), (100, 101, 92, 93), (97, 103, 92, 102), 102)):
            b = self.broker()
            with self.subTest(side=side):
                evaluate(b, 0, 100, 110, 90)
                b.entry("SL", side, 2, stop=original[0], limit=original[1])
                self.assertIsNone(b.on_bar_close(0, 100))
                # The previously visited extreme is past the amended stop.
                self.assertIsNone(evaluate(b, 1, 100, 110, 91))
                b.entry("SL", side, "1.25", stop=amended[0], limit=amended[1])
                self.assertIsNone(b.on_bar_close(1, 100))
                self.assertFalse(b.fills)
                self.assertIsNone(evaluate(b, 2, *activation))
                p = b.pending_orders[0]
                self.assertEqual((p.submitted_bar, p.activated_bar, p.quantity), (0, 2, D("1.25")))
                self.assertIsNone(b.on_bar_close(2, activation[-1]))
                f = evaluate(b, 3, *later)
                self.assertEqual((f.price, f.quantity, f.phase, f.fee),
                                 (D(expected), D("1.25"), "intrabar", D(expected)*D(".00125")))
                self.assertEqual(f.filled_bar, 3)
                self.assertFalse(b.pending_orders)

    def test_equal_open_stop_arms_and_limit_fills_later_in_same_bar(self):
        b = self.broker()
        evaluate(b, 0, 100, 102, 98)
        b.entry("S", "short", stop=95, limit=98)
        b.on_bar_close(0, 100)
        f = evaluate(b, 1, 95, 101, 91, 94)
        # Opening print arms the stop; the sell limit subsequently triggers
        # at its price without the strategy's stop/market slippage.
        self.assertEqual((f.phase, f.side, f.price), ("intrabar", "sell", D(98)))

    def test_modified_order_cancellation_and_fail_closed_active_amendment(self):
        b = self.broker()
        evaluate(b, 0, 100, 104, 99)
        b.entry("L", "long", stop=108, limit=96)
        b.entry("L", "long", "1.25", stop=105, limit=99)
        b.cancel("L")
        b.on_bar_close(0, 100)
        self.assertIsNone(evaluate(b, 1, 105, 109, 98, 101))
        self.assertFalse(b.fills)
        b.entry("L", "long", stop=105, limit=98)
        b.on_bar_close(1, 101)
        self.assertIsNone(evaluate(b, 2, 106, 108, 100, 106))
        before = b.pending_orders
        self.assertEqual(before[0].activated_bar, 2)
        with self.assertRaisesRegex(PineBrokerError, "cancel the pending"):
            b.entry("L", "long", "1.25", stop=110, limit=101)
        self.assertEqual(b.pending_orders, before)
        self.assertIsNone(b.on_bar_close(2, 106))
        evaluate(b, 3, 105, 108, 99, 104)
        self.assertTrue(b.cancel("L"))
        b.on_bar_close(3, 104)
        self.assertIsNone(evaluate(b, 4, 98, 108, 96, 101))

    def test_conflicting_mark_and_unsupported_mutations_fail_without_fill(self):
        b = self.broker()
        evaluate(b, 0, 100, 102, 98)
        b.entry("L", "long", stop=105, limit=99)
        pending = b.pending_orders
        for name, side, levels in (("other", "long", {"stop": 106, "limit": 99}),
                                   ("L", "short", {"stop": 95, "limit": 99}),
                                   ("L", "long", {"limit": 99}),
                                   ("L", "long", {"stop": 106}),
                                   ("L", "long", {"stop": 106, "limit": 107}),
                                   ("L", "long", {"stop": 99, "limit": 98})):
            with self.subTest(name=name, side=side, levels=levels):
                with self.assertRaises(PineBrokerError):
                    b.entry(name, side, **levels)
                self.assertEqual(b.pending_orders, pending)
        with self.assertRaisesRegex(PineBrokerError, "marketable stop on the close tick"):
            b.on_bar_close(0, 105)
        self.assertFalse(b.fills)
        self.assertEqual(b.pending_orders, pending)
        b.on_bar_close(0, 100)
        evaluate(b, 1, 105, 108, 100, 103)
        with self.assertRaisesRegex(PineBrokerError, "eligible activated limit"):
            b.on_bar_close(1, 98)
        self.assertFalse(b.fills)
        self.assertEqual(b.pending_orders[0].activated_bar, 1)

    def test_replay_of_ambiguous_new_activation_rolls_back_state(self):
        b = self.broker()
        evaluate(b, 0, 100, 104, 98)
        b.entry("L", "long", stop=108, limit=103)
        b.on_bar_close(0, 100)
        pending = b.pending_orders
        # High-first activates and fills; low-first activates but does not fill.
        with self.assertRaisesRegex(PineBrokerError, "equidistant"):
            b.on_bar_open(1, 105, high=109, low=101, close=107)
        self.assertEqual(b.pending_orders, pending)
        self.assertFalse(b.fills)
        self.assertIsNone(evaluate(b, 1, 105, 109, 104, 107))
        self.assertEqual(b.pending_orders[0].activated_bar, 1)
