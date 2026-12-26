import unittest
from decimal import Decimal as D

from pine_strategy import PineBroker, PineBrokerError, StrategyConfig


class BrokerTests(unittest.TestCase):
    def test_market_next_open_does_not_fill_on_submission_or_final_close(self):
        broker = PineBroker()
        self.assertIsNone(broker.on_bar_open(0, 100))
        self.assertTrue(broker.entry("L", "long", 2))
        self.assertEqual(broker.position_size, 0)
        self.assertIsNone(broker.on_bar_close(0, 108))
        self.assertEqual(broker.pending_orders[0].submitted_bar, 0)
        fill = broker.on_bar_open(1, 105)
        self.assertEqual((fill.filled_bar, fill.phase, fill.price), (1, "open", D(105)))
        self.assertEqual((broker.position_size, broker.position_avg_price), (2, D(105)))
        self.assertTrue(broker.close("L"))
        broker.on_bar_close(1, 114)
        self.assertEqual(broker.position_size, 2)
        self.assertEqual(len(broker.fills), 1)
        self.assertEqual(len(broker.pending_orders), 1)

    def test_close_processing_and_immediate_exit_are_distinct(self):
        broker = PineBroker(StrategyConfig(process_orders_on_close=True))
        broker.on_bar_open(0, 90)
        broker.entry("S", "short", 2)
        fill = broker.on_bar_close(0, 100)
        self.assertEqual((fill.filled_bar, fill.phase, broker.position_size), (0, "close", -2))
        broker.on_bar_open(1, 103)
        broker.close_all()
        self.assertEqual(broker.on_bar_close(1, 95).price, 95)
        self.assertEqual(broker.closed_trades[0].gross_profit, 10)

        broker = PineBroker()
        broker.on_bar_open(0, 100)
        broker.entry("L", "long")
        broker.on_bar_close(0, 100)
        broker.on_bar_open(1, 105)
        self.assertTrue(broker.close("L", immediately=True))
        self.assertEqual(broker.on_bar_close(1, 109).phase, "close")
        self.assertEqual(broker.position_size, 0)

    def test_reversal_fill_quantity_costs_and_mark_to_market(self):
        broker = PineBroker(StrategyConfig(initial_capital=1000, tick_size=".25",
                            commission_percent=1, slippage_ticks=2))
        broker.on_bar_open(0, 100)
        broker.entry("L", "long", 2)
        broker.on_bar_close(0, 100)
        buy = broker.on_bar_open(1, 100)
        self.assertEqual((buy.price, buy.quantity, buy.fee), (D("100.50"), 2, D("2.01")))
        self.assertFalse(broker.entry("L2", "long", 10))  # no pyramiding
        broker.entry("S", "short", 3)
        broker.on_bar_close(1, 102)
        sell = broker.on_bar_open(2, 110)
        self.assertEqual((sell.side, sell.quantity, sell.price, sell.fee),
                         ("sell", 5, D("109.50"), D("5.475")))
        self.assertEqual(broker.position_size, -3)
        trade = broker.closed_trades[0]
        self.assertEqual((trade.entry_id, trade.direction, trade.gross_profit, trade.net_profit),
                         ("L", "long", D(18), D("13.8")))
        broker.mark_close(2, 100)
        self.assertEqual(broker.openprofit, D("25.215"))
        self.assertEqual(broker.position_size, -3)
        broker.on_bar_close(2, 100)
        self.assertEqual(broker.equity, D("1039.015"))
        self.assertEqual(broker.netprofit, D("13.80"))

    def test_partial_close_prorates_entry_fee_and_does_not_reverse(self):
        broker = PineBroker(StrategyConfig(commission_percent=1, point_value=2))
        broker.on_bar_open(0, 100)
        broker.entry("L", "long", 4)
        broker.on_bar_close(0, 100)
        broker.on_bar_open(1, 100)
        self.assertFalse(broker.close("incorrect"))
        broker.close("L", 1)
        broker.on_bar_close(1, 105)
        broker.on_bar_open(2, 110)
        self.assertEqual(broker.position_size, 3)
        self.assertEqual(broker.closed_trades[0].entry_fee, 2)
        self.assertEqual(broker.closed_trades[0].exit_fee, D("2.2"))
        self.assertEqual(broker.closed_trades[0].net_profit, D("15.8"))
        broker.close("L", 20)
        broker.on_bar_close(2, 111)
        broker.on_bar_open(3, 115)
        self.assertEqual(broker.closed_trades[1].entry_fee, 6)
        self.assertEqual(broker.position_size, 0)

    def test_cancel_only_before_next_market_tick_and_atomic_conflict(self):
        broker = PineBroker()
        broker.on_bar_open(0, 100)
        broker.entry("L", "long")
        with self.assertRaises(PineBrokerError):
            broker.entry("S", "short")
        self.assertFalse(broker.cancel("MISSING"))
        self.assertTrue(broker.cancel("L"))
        self.assertFalse(broker.cancel_all())
        broker.on_bar_close(0, 101)
        self.assertIsNone(broker.on_bar_open(1, 100))
        broker.entry("L", "long")
        broker.on_bar_close(1, 101)
        broker.on_bar_open(2, 102)
        self.assertFalse(broker.cancel("L"))
        self.assertEqual(broker.position_size, 1)

    def test_invalid_lifecycle_does_not_consume_pending(self):
        broker = PineBroker(StrategyConfig(tick_size=".25"))
        with self.assertRaises(PineBrokerError):
            broker.entry("L", "long")
        broker.on_bar_open(0, 10)
        with self.assertRaises(PineBrokerError):
            broker.on_bar_close(1, 11)
        with self.assertRaises(PineBrokerError):
            broker.entry("L", "long", True)
        broker.entry("L", "long")
        broker.on_bar_close(0, 11)
        with self.assertRaises(PineBrokerError):
            broker.on_bar_open(1, "9.99")
        self.assertEqual(broker.pending_orders[0].id, "L")
        self.assertEqual(broker.on_bar_open(1, 10).price, 10)

    def test_nonpositive_slipped_price_never_executes(self):
        broker = PineBroker(StrategyConfig(tick_size=1, slippage_ticks=3))
        broker.on_bar_open(0, 10)
        broker.entry("S", "short")
        broker.on_bar_close(0, 10)
        with self.assertRaises(PineBrokerError):
            broker.on_bar_open(1, 3)
        self.assertFalse(broker.fills)
        self.assertEqual(broker.pending_orders[0].id, "S")
        self.assertEqual(broker.on_bar_open(1, 4).price, 1)
