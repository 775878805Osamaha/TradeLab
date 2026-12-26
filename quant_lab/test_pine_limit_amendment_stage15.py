"""Scoped same-ID standalone limit modifications, offline historical broker."""
from decimal import Decimal as D
import unittest

from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_broker_price_entry_stage12 import evaluate


class LimitAmendmentTests(unittest.TestCase):
    def test_both_sides_amend_price_and_quantity_without_retroactive_fill(self):
        for side, first, amended, next_bar, fill_side in (
                ("long", 87, 95, (100, 103, 93, 99), "buy"),
                ("short", 113, 105, (100, 108, 97, 101), "sell")):
            with self.subTest(side=side):
                broker = PineBroker(StrategyConfig(commission_percent=".1"))
                evaluate(broker, 0, 100, 104, 97)
                broker.entry("L", side, 2, limit=first)
                broker.on_bar_close(0, 100)
                # This bar would have filled the amended price but not the old one.
                self.assertIsNone(evaluate(broker, 1, 100, 109, 91))
                self.assertTrue(broker.entry("L", side, "1.25", limit=amended))
                self.assertIsNone(broker.on_bar_close(1, 100))
                self.assertFalse(broker.fills)
                fill = evaluate(broker, 2, *next_bar)
                self.assertEqual((fill.order_id, fill.side, fill.phase, fill.quantity, fill.price,
                                  fill.submitted_bar, fill.filled_bar, fill.fee),
                                 ("L", fill_side, "intrabar", D("1.25"), D(amended), 0, 2,
                                  D(amended) * D(".00125")))
                self.assertFalse(broker.pending_orders)

    def test_on_close_uses_only_close_and_does_not_apply_limit_slippage(self):
        b = PineBroker(StrategyConfig(process_orders_on_close=True, slippage_ticks=2))
        evaluate(b, 0, 100, 103, 91)
        b.entry("L", "long", 2, limit=90)
        self.assertIsNone(b.on_bar_close(0, 100))
        self.assertIsNone(evaluate(b, 1, 100, 106, 97, 99))
        b.entry("L", "long", 3, limit=101)
        fill = b.on_bar_close(1, 99)
        self.assertEqual((fill.price, fill.quantity, fill.phase), (99, 3, "close"))

    def test_invalid_or_unsupported_amendment_leaves_original_order_intact(self):
        b = PineBroker()
        evaluate(b, 0, 100, 104, 92)
        b.entry("L", "long", limit=91)
        original = b.pending_orders
        for name, side, data in (("other", "long", {"limit": 92}),
                                 ("L", "short", {"limit": 110}),
                                 ("L", "long", {"stop": 110}),
                                 ("L", "long", {}),
                                 ("L", "long", {"limit": 105}),
                                 ("L", "long", {"limit": "92.001"})):
            with self.subTest(name=name, side=side, data=data):
                with self.assertRaises(PineBrokerError):
                    b.entry(name, side, **data)
                self.assertEqual(b.pending_orders, original)
        b.entry("L", "long", limit=94)
        self.assertTrue(b.cancel("L"))
        b.on_bar_close(0, 100)
        self.assertIsNone(evaluate(b, 1, 90, 106, 89))
        self.assertFalse(b.fills)


    def test_compiled_pine_script_uses_amended_order_across_bars(self):
        from pine_runtime import Bar, PineRuntime

        runtime = PineRuntime("""//@version=6
strategy("same ID", initial_capital=1000000, process_orders_on_close=true)
if bar_index == 0
    strategy.entry("E", strategy.long, qty=2, limit=90)
if bar_index == 1
    strategy.entry("E", strategy.long, qty=1.25, limit=105)
if bar_index == 2
    strategy.close("E")
plot(strategy.position_size)
""", audit_strategy=True, symbol_mintick=0.01)
        states = [runtime.step(Bar(i * 60_000, (i + 1) * 60_000, 100, 109, 91, 100, 1))
                  for i in range(4)]
        self.assertEqual([r.plots[0][1] for r in states], [0, 0, 1.25, 0])
        entry, exit_fill = runtime.broker.fills
        self.assertEqual((entry.price, entry.quantity, entry.submitted_bar, entry.filled_bar),
                         (100, D("1.25"), 0, 1))
        self.assertEqual((exit_fill.price, exit_fill.quantity, exit_fill.filled_bar),
                         (100, D("1.25"), 2))


class LimitAmendmentReceiptTests(unittest.TestCase):
    def test_capture_requires_one_finite_ordered_record_per_expected_bar(self):
        from pine_limit_amendment_stage15_receipt import START, STEP, WINDOW, rows

        valid = [f"date,OMXAMEND15|{i}|{START+i*STEP}|100|0|NaN|NaN|0|NaN|NaN"
                 for i in range(WINDOW)]
        encode = lambda records: ("Date,Message\n" + "\n".join(records) + "\n").encode()
        self.assertEqual(rows(encode(valid))[0], (D(100), 0, None, None, 0, None, None))
        for records in (valid[:-1], [valid[0]]+valid, [valid[1], valid[0]]+valid[2:],
                        [valid[0].replace("|100|", "|Infinity|")]+valid[1:]):
            with self.assertRaises(ValueError):
                rows(encode(records))


if __name__ == "__main__":
    unittest.main()
