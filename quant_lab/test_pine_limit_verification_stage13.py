"""Scope-bounded price verification tests, no actual trading or native claims."""
from decimal import Decimal as D
import unittest

from pine_frontend import PineError, compile_pine
from pine_price_orders import (
    HistoricalBar, PriceOrder, PriceOrderBook, PriceOrderError, PricePolicy, match_price_order,
)
from pine_runtime import Bar, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig


class PriceLimitVerificationTests(unittest.TestCase):
    def test_long_intrabar_touch_does_not_fill_until_one_more_tick(self):
        order = PriceOrder("a", "buy", "limit", 2, 0, limit=99)
        touch = HistoricalBar(1, 100, 101, 99, 100)
        enter = HistoricalBar(2, 100, 101, "98.75", 100)
        self.assertEqual(match_price_order(order, touch, PricePolicy(".25")).events[0].price, 99)
        policy = PricePolicy(".25", stop_slippage_ticks=5, limit_verification_ticks=1)
        self.assertEqual(match_price_order(order, touch, policy).pending, order)
        (f,) = match_price_order(order, enter, policy).events
        self.assertEqual((f.bar, f.phase, f.price, f.quantity), (2, "intrabar", D(99), D(2)))

    def test_short_verification_uses_higher_trigger_and_same_requested_price(self):
        order = PriceOrder("a", "sell", "limit", 1, 0, limit=101)
        touch = HistoricalBar(1, 100, "101.25", 99, 100)
        two_ticks = HistoricalBar(2, 100, "101.50", 99, 100)
        policy = PricePolicy(".25", limit_verification_ticks=2)
        self.assertEqual(match_price_order(order, touch, policy).pending, order)
        (f,) = match_price_order(order, two_ticks, policy).events
        self.assertEqual((f.bar, f.side, f.price), (2, "sell", D(101)))

    def test_open_already_through_threshold_refuses_without_consuming_state(self):
        engine = PineBroker(StrategyConfig(tick_size=".25", limit_verification_ticks=1))
        engine.on_bar_open(0, 100)
        engine.mark_close(0, 100)
        engine.entry("a", "long", limit=99)
        engine.on_bar_close(0, 100)
        before = engine.snapshot(0, 0)
        with self.assertRaisesRegex(PineBrokerError, "opening print"):
            engine.on_bar_open(1, "98.75", high=101, low=98, close=99)
        self.assertEqual(engine.snapshot(0, 0), before)
        f = engine.on_bar_open(1, 100, high=103, low=98, close=99)
        self.assertEqual((f.filled_bar, f.price), (1, D(99)))

    def test_unrepresentable_threshold_stop_limit_and_competing_profiles_refused(self):
        b = PineBroker(StrategyConfig(tick_size=".25", limit_verification_ticks=1))
        b.on_bar_open(0, 100)
        with self.assertRaisesRegex(PineBrokerError, "threshold"):
            b.entry("a", "long", limit=".25")
        with self.assertRaisesRegex(PineBrokerError, "stop-limit"):
            b.entry("a", "long", stop=102, limit=99)
        self.assertEqual(b.pending_orders, ())
        with self.assertRaisesRegex(PineBrokerError, "no-margin next-bar"):
            StrategyConfig(process_orders_on_close=True, limit_verification_ticks=1)
        with self.assertRaisesRegex(PriceOrderError, "verification ticks"):
            PricePolicy(".01", limit_verification_ticks=True)

    def test_pure_book_verified_on_close_and_marketable_submission_rejected(self):
        book = PriceOrderBook(PricePolicy(".25", limit_verification_ticks=1))
        book.process(HistoricalBar(0, 100, 105, 95, 100))
        for level, close, pattern in [(99, True, "on-close"), (101, False, "marketable")]:
            with self.subTest(level=level, close=close), self.assertRaisesRegex(PriceOrderError, pattern):
                book.submit(PriceOrder("a", "buy", "limit", 1, 0, limit=level), process_on_close=close)
            self.assertIsNone(book.pending)

    def test_stop_market_unchanged_and_bracket_limit_explicitly_refused(self):
        b = PineBroker(StrategyConfig(tick_size=".25", limit_verification_ticks=5, slippage_ticks=1))
        b.on_bar_open(0, 100)
        b.entry("a", "long", stop=102)
        b.on_bar_close(0, 100)
        f = b.on_bar_open(1, 100, high=105, low=97, close=104)
        self.assertEqual(f.price, D("102.25"))
        with self.assertRaisesRegex(PineBrokerError, "bracket exits"):
            b.exit("x", "a", stop=99, limit=107)
        self.assertEqual(b.pending_orders, ())
        self.assertTrue(b.exit("x", "a", stop=99))

    def test_strategy_property_type_and_explicit_tick_for_nonzero(self):
        for invalid in ("true", "1.5", '"1"', "1000001"):
            with self.subTest(value=invalid), self.assertRaisesRegex(PineError, "integer ticks"):
                compile_pine(f'//@version=6\nstrategy("s", backtest_fill_limits_assumption={invalid})\nplot(close)')
        with self.assertRaisesRegex(PineError, "requires explicit symbol_mintick"):
            PineRuntime('//@version=6\nstrategy("s", backtest_fill_limits_assumption=1)\nplot(close)')
        PineRuntime('//@version=6\nstrategy("s", backtest_fill_limits_assumption=0)\nplot(close)')

    def test_strategy_property_reaches_broker_and_changes_fill_bar_only(self):
        def run(ticks):
            r = PineRuntime(f'''//@version=6
strategy("verified limit", backtest_fill_limits_assumption={ticks})
if bar_index == 0
    strategy.entry("L", strategy.long, qty=1.5, limit=99)
plot(strategy.position_size)
''', symbol_mintick=.25)
            for i, prices in enumerate([(100,101,99,100), (100,101,99,100), (100,101,98.75,100)]):
                r.step(Bar(i*60_000, (i+1)*60_000, *prices, 1))
            f, = r.broker.fills
            return f.filled_bar, f.price, f.quantity
        self.assertEqual(run(0), (1,D(99),D("1.5")))
        self.assertEqual(run(1), (2,D(99),D("1.5")))


class GoldLimitProbeTests(unittest.TestCase):
    def test_variants_differ_only_in_declared_property_and_diagnostic_marker(self):
        from pathlib import Path
        from pine_limit_verification_stage13_probe import GoldCase, build_gold_probe
        src = Path(__file__).with_name("pine_price_entry_stage12_probe.pine").read_text()
        case = GoldCase("long", 1730000000000, 1000, "99.000")
        a = build_gold_probe(src, case=case, verify=0)
        b = build_gold_probe(src, case=case, verify=1)
        self.assertEqual(a.replace("backtest_fill_limits_assumption=0", "backtest_fill_limits_assumption=1")
                          .replace("P13LIMIT|VERIFY|0", "P13LIMIT|VERIFY|1"), b)

    def test_fake_or_truncated_treatment_marker_cannot_claim_native_ab(self):
        from pine_limit_verification_stage13_probe import GoldCase, compare_gold
        from pine_price_entry_native_receipt_stage12 import ChartBar
        case = GoldCase("long", 1_700_000_000_000, 1000, "99.000")
        hour = 3_600_000
        t = [case.start_ms + i * hour for i in range(4)]
        bars = tuple(ChartBar(t[i], t[i+1], HistoricalBar(i, *prices)) for i, prices in enumerate(
            ((100,101,99,100), (100,101,99,100), (100,101,"98.99",100))))
        # This is fabricated CSV solely to test integrity gates and the local comparison.
        log = (
            f'Date,Message\nX,P13LIMIT|VERIFY|1\n'
            f'X,P12ORDER|SUB|{t[0]}|0|{t[0]}|TVC:GOLD|60|0.001|1|limit|long|1|99|NaN|2\n'
            f'X,P12ORDER|BAR|0|{t[0]}|{t[1]}|100|101|99|100|NaN|NaN|NaN|NaN\n'
            f'X,P12ORDER|BAR|1|{t[1]}|{t[2]}|100|101|99|100|NaN|NaN|NaN|NaN\n'
            f'X,P12ORDER|BAR|2|{t[2]}|{t[3]}|100|101|98.99|100|{t[2]}|99|1|0.2475\n'
            'X,P12ORDER|END|3\n'
        ).encode()
        self.assertEqual(compare_gold(log, bars=bars, case=case, verify=1)["differences"], ())
        compact = log.replace(b"P13LIMIT|VERIFY|1", b"P13LIMIT|1")
        compact_result = compare_gold(compact, bars=bars, case=case, verify=1,
                                      marker_format="compact-v1")
        self.assertEqual(compact_result["differences"], ())
        self.assertNotEqual(compact_result["raw_sha256"],
                            compare_gold(log, bars=bars, case=case, verify=1)["raw_sha256"])
        with self.assertRaisesRegex(ValueError, "treatment marker"):
            compare_gold(compact, bars=bars, case=case, verify=1)
        with self.assertRaisesRegex(ValueError, "treatment marker"):
            compare_gold(log, bars=bars, case=case, verify=0)
        with self.assertRaisesRegex(ValueError, "treatment marker"):
            compare_gold(log.replace(b"X,P13LIMIT|VERIFY|1\n", b""), bars=bars, case=case, verify=1)
        with self.assertRaisesRegex(ValueError, "incomplete"):
            compare_gold(log.replace(b"X,P12ORDER|END|3\n", b""), bars=bars, case=case, verify=1)


if __name__ == "__main__":
    unittest.main()
