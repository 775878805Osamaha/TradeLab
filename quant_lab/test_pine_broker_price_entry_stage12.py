"""Scoped next-bar historical price entries through the shared position ledger."""
from decimal import Decimal as D
import unittest

from pine_strategy import PineBroker, PineBrokerError, StrategyConfig


def evaluate(broker, i, opening, high=None, low=None, close=None):
    close = opening if close is None else close
    fill = broker.on_bar_open(i, opening, high=high, low=low, close=close)
    broker.mark_close(i, close)
    return fill


class PriceEntryTests(unittest.TestCase):
    def broker_at_submission(self, **options):
        broker = PineBroker(StrategyConfig(**options))
        # Earlier high/low breaches intentionally precede order submission.
        evaluate(broker, 0, 100, 119, 81, 100)
        return broker

    def test_cancel_and_unknown_id_preserve_the_pending_entry(self):
        b = self.broker_at_submission()
        b.entry("x", "long", 2, limit=90)
        self.assertFalse(b.cancel("other"))
        self.assertEqual(b.pending_orders[0].id, "x")
        self.assertTrue(b.cancel("x"))
        self.assertEqual(b.pending_orders, ())
        self.assertFalse(b.cancel_all())
        b.entry("x", "long", 2, limit=90)
        self.assertTrue(b.cancel_all())
        b.on_bar_close(0, 100)
        self.assertIsNone(evaluate(b, 1, 85, 120, 84, 100))
        self.assertEqual(b.fills, ())

    def test_next_bar_favorable_long_limit_and_market_exit_share_ledger(self):
        b = self.broker_at_submission(tick_size=".10", slippage_ticks=2, commission_percent="1")
        b.entry("x", "long", "1.25", limit="99.90")
        self.assertIsNone(b.on_bar_close(0, 100))
        self.assertEqual(b.fills, ())
        f = evaluate(b, 1, 99, 100, "97.90", "99.10")
        self.assertEqual((f.filled_bar, f.submitted_bar, f.phase, f.side, f.quantity, f.price, f.fee),
                         (1, 0, "open", "buy", D("1.25"), D(99), D("1.2375")))
        self.assertEqual(b.position_size, D("1.25"))
        self.assertEqual(b.pending_orders, ())
        self.assertTrue(b.close("x"))
        b.on_bar_close(1, "99.10")
        f = evaluate(b, 2, 103)
        self.assertEqual((f.side, f.price, f.fee), ("sell", D("102.80"), D("1.285")))
        (trade,) = b.closed_trades
        self.assertEqual((trade.entry_bar, trade.exit_bar, trade.net_profit), (1, 2, D("2.2275")))

    def test_bracket_can_attach_after_price_entry_fill_without_using_earlier_ohlc(self):
        b = self.broker_at_submission()
        b.entry("x", "long", 2, limit=99)
        b.on_bar_close(0, 100)
        f = evaluate(b, 1, 99, 112, 88, 100)
        self.assertEqual((f.price, f.quantity), (D(99), D(2)))
        self.assertTrue(b.exit("bracket", "x", qty=1, stop=95, limit=102))
        b.on_bar_close(1, 100)
        self.assertEqual(len(b.fills), 1)
        f = evaluate(b, 2, 100, 103, 98, 102)
        self.assertEqual((f.phase, f.price, f.quantity), ("intrabar", D(102), D(1)))
        self.assertEqual(b.position_size, D(1))
        self.assertEqual(b.closed_trades[0].exit_reason, "exit_limit")

    def test_short_intrabar_limit_uses_exact_limit_not_bar_high(self):
        b = self.broker_at_submission()
        b.entry("short", "short", limit=105)
        b.on_bar_close(0, 100)
        f = evaluate(b, 1, 100, 111, 97, 100)
        self.assertEqual((f.phase, f.side, f.price), ("intrabar", "sell", D(105)))

    def test_stop_gap_and_intrabar_slippage_on_both_sides(self):
        for side, stop, bar, expected in [
                ("long", 102, (107, 108, 103, 105), ("open", "buy", D("107.02"))),
                ("short", 98, (93, 104, 91, 101), ("open", "sell", D("92.98"))),
                ("long", 102, (100, 104, 97, 100), ("intrabar", "buy", D("102.02"))),
                ("short", 98, (100, 104, 97, 100), ("intrabar", "sell", D("97.98")))]:
            with self.subTest(side=side, bar=bar):
                b = self.broker_at_submission(slippage_ticks=2)
                b.entry(side, side, stop=stop)
                b.on_bar_close(0, 100)
                f = evaluate(b, 1, *bar)
                self.assertEqual((f.phase, f.side, f.price), expected)

    def test_stop_limit_waits_for_activation_then_persists_until_pullback(self):
        b = self.broker_at_submission(slippage_ticks=3)
        b.entry("sl", "long", stop=108, limit=103)
        b.on_bar_close(0, 100)
        self.assertIsNone(evaluate(b, 1, 100, 102, 97, 101))
        self.assertIsNone(b.pending_orders[0].activated_bar)
        b.on_bar_close(1, 101)
        self.assertIsNone(evaluate(b, 2, 105, 109, 104, 107))
        self.assertEqual(b.pending_orders[0].activated_bar, 2)
        b.on_bar_close(2, 107)
        f = evaluate(b, 3, 104, 107, 100, 102)
        self.assertEqual((f.price, f.phase, f.submitted_bar, f.filled_bar),
                         (D(103), "intrabar", 0, 3))

    def test_cancel_after_activation_and_reject_modification(self):
        b = self.broker_at_submission()
        b.entry("sl", "long", stop=108, limit=103)
        b.on_bar_close(0, 100)
        evaluate(b, 1, 105, 109, 104, 107)
        with self.assertRaisesRegex(PineBrokerError, "cancel the pending"):
            b.entry("sl", "long", limit=106)
        self.assertEqual(b.pending_orders[0].activated_bar, 1)
        self.assertTrue(b.cancel("sl"))
        b.on_bar_close(1, 107)
        evaluate(b, 2, 100, 110, 97, 100)
        self.assertFalse(b.fills)

    def test_fail_closed_profile_and_no_bracket_attachment_before_fill(self):
        b = self.broker_at_submission()
        for args, pattern in [({"stop": 99}, "marketable stop"),
                              ({"limit": 101}, "marketable limit"),
                              ({"stop": 108, "limit": 108}, "marketable stop-limit"),
                              ({"limit": "99.995"}, "instrument ticks")]:
            with self.subTest(args=args):
                with self.assertRaisesRegex(PineBrokerError, pattern):
                    b.entry("x", "long", **args)
                self.assertEqual(b.pending_orders, ())
        b.entry("x", "long", limit=99)
        with self.assertRaisesRegex(PineBrokerError, "bracket linked"):
            b.exit("e", "x", stop=95)
        self.assertTrue(b.cancel_all())
        onclose = self.broker_at_submission(process_orders_on_close=True)
        with self.assertRaisesRegex(PineBrokerError, "on-close price entries support only limits or stops"):
            onclose.entry("x", "long", stop=105, limit=104)
        onclose.entry("x", "long")
        self.assertEqual(onclose.on_bar_close(0, 100).price, D(100))
        self.assertEqual(onclose.position_size, D(1))

    def test_rejected_ambiguous_bar_rolls_back_entire_broker(self):
        b = self.broker_at_submission()
        b.entry("x", "long", stop=108, limit=103)
        b.on_bar_close(0, 100)
        # One equal-distance path activates then fills; the other only activates.
        before = b.snapshot(0, 0)
        with self.assertRaisesRegex(PineBrokerError, "equidistant"):
            evaluate(b, 1, 105, 110, 100, 106)
        self.assertEqual(b.snapshot(0, 0), before)
        with self.assertRaisesRegex(PineBrokerError, "requires closed OHLC"):
            b.on_bar_open(1, 105)
        self.assertEqual(b.snapshot(0, 0), before)
        f = evaluate(b, 1, 107, 110, 100, 109)
        self.assertEqual((f.price, f.filled_bar), (D(103), 1))


class PriceEntryRuntimeTests(unittest.TestCase):
    def test_named_limit_cancellation_runs_through_compiler_and_broker(self):
        from pine_runtime import Bar, PineRuntime
        r = PineRuntime("""//@version=6
strategy("named limit")
if bar_index == 0
    strategy.entry("a", strategy.long, qty=2, limit=94)
if bar_index == 1
    strategy.cancel("a")
plot(strategy.position_size)
""", audit_strategy=True, symbol_mintick=0.01)
        bars = ((100, 109, 91, 100), (101, 107, 98, 104), (93, 102, 90, 100))
        for index, item in enumerate(bars):
            self.assertEqual(r.step(Bar(60000*index, 60000*(index+1), *item, 1)).plots, (("Plot", 0),))
        self.assertEqual(r.broker.fills, ())

    def test_first_five_reference_arguments_positional_stop_limit(self):
        from pine_runtime import Bar, PineRuntime
        r = PineRuntime("""//@version=6
strategy("positional pullback")
if bar_index == 0
    strategy.entry("b", strategy.long, 1.5, 103, 108)
plot(strategy.position_size)
""", audit_strategy=True, symbol_mintick=0.01)
        bars = ((100, 109, 91, 100), (105, 109, 104, 107), (104, 107, 100, 102))
        self.assertEqual([r.step(Bar(60000*i,60000*(i+1),*item,1)).plots[0][1]
                          for i,item in enumerate(bars)], [0,0,1.5])
        (fill,) = r.broker.fills
        self.assertEqual((fill.submitted_bar,fill.filled_bar,fill.price), (0,2,D(103)))


if __name__ == "__main__":
    unittest.main()
