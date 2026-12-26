from decimal import Decimal as D
import unittest

from pine_strategy import PineBroker, PineBrokerError, StrategyConfig


class CloseLimitTests(unittest.TestCase):
    def broker(self, **kwargs):
        return PineBroker(StrategyConfig(process_orders_on_close=True, **kwargs))

    def test_favorable_buy_and_sell_fill_at_close_not_limit_or_slipped(self):
        for direction, limit, side in (("long", 105, "buy"), ("short", 95, "sell")):
            with self.subTest(direction=direction):
                broker = self.broker(slippage_ticks=3, commission_percent=1)
                broker.on_bar_open(0, 101, high=110, low=90, close=100)
                broker.mark_close(0, 100)
                broker.entry("E", direction, 2, limit=limit)
                self.assertFalse(broker.fills)
                fill = broker.on_bar_close(0, 100)
                self.assertEqual((fill.submitted_bar, fill.filled_bar, fill.phase, fill.side), (0, 0, "close", side))
                self.assertEqual((fill.quantity, fill.price, fill.fee), (2, D(100), D(2)))
                self.assertFalse(broker.pending_orders)

    def test_passive_order_does_not_peek_earlier_in_submission_bar(self):
        broker = self.broker()
        broker.on_bar_open(4, 101, high=110, low=90, close=100)
        broker.mark_close(4, 100)
        broker.entry("B", "long", 1, limit=95)
        self.assertIsNone(broker.on_bar_close(4, 100))
        self.assertEqual(len(broker.pending_orders), 1)
        fill = broker.on_bar_open(5, 94, high=99, low=90, close=98)
        self.assertEqual((fill.price, fill.phase, fill.submitted_bar), (D(94), "open", 4))

    def test_cancel_during_evaluation_prevents_favorable_close_fill(self):
        broker = self.broker()
        broker.on_bar_open(0, 100)
        broker.entry("B", "long", limit=105)
        self.assertFalse(broker.cancel("not-B"))
        self.assertTrue(broker.cancel("B"))
        self.assertIsNone(broker.on_bar_close(0, 100))
        self.assertFalse(broker.fills)

    def test_reject_unverified_close_profiles_without_mutating_order_state(self):
        broker = self.broker()
        broker.on_bar_open(0, 100)
        with self.assertRaisesRegex(PineBrokerError, "marketable stop"):
            broker.entry("S", "long", stop=95, limit=101)
        self.assertFalse(broker.pending_orders)
        with self.assertRaisesRegex(PineBrokerError, "limit verification requires"):
            self.broker(limit_verification_ticks=1)

    def test_runtime_limit_named_arguments_and_pre_fill_plot(self):
        from pine_runtime import Bar, PineRuntime

        runtime = PineRuntime("""//@version=6
strategy("on-close limit", process_orders_on_close=true)
if bar_index == 0
    strategy.entry("E", strategy.long, qty=2, limit=105)
plot(strategy.position_size)
""", audit_strategy=True, symbol_mintick=0.01)
        result = runtime.step(Bar(0, 60000, 101, 109, 90, 100, 1))
        self.assertEqual(result.plots, (("Plot", 0),))
        fill, = runtime.broker.fills
        self.assertEqual((fill.filled_bar, fill.phase, fill.price), (0, "close", D(100)))
        result = runtime.step(Bar(60000, 120000, 101, 109, 90, 100, 1))
        self.assertEqual(result.plots, (("Plot", 2),))
