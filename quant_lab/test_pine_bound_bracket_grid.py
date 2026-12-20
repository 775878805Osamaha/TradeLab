from decimal import Decimal
from math import nextafter, inf
import unittest

from pine_runtime import Bar, PineError, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig

D=Decimal


class BoundInstrumentBracketGridTests(unittest.TestCase):
    def broker(self, *, direction="long", bound=True, **extra):
        opts=dict(instrument_tick_bound=bound, process_orders_on_close=True, tick_size=".01")
        b=PineBroker(StrategyConfig(**(opts|extra)))
        b.on_bar_open(0,100)
        b.mark_close(0,100)
        b.entry("E",direction)
        return b

    def test_long_and_short_protective_trigger_never_rounds_early(self):
        for direction, raw, expected in (
            ("long","99.994","99.99"), ("short","100.006","100.01")
        ):
            with self.subTest(direction=direction):
                b=self.broker(direction=direction)
                b.exit("X","E",stop=raw)
                order=b.pending_orders[-1]
                self.assertEqual(order.requested_stop,D(raw))
                self.assertEqual(order.stop,D(expected))
                b.on_bar_close(0,100)
                # A bar touching the other adjacent tick cannot trigger.
                b.on_bar_open(1,100,high=100,low=100,close=100)
                self.assertEqual(len(b.closed_trades),0)
                b.on_bar_close(1,100)
                trade=b.on_bar_open(2,100,high="100.01",low="99.99",close=100)
                self.assertEqual((trade.action,trade.price),("exit_stop",D(expected)))

    def test_float_ulp_cleanup_does_not_rewrite_real_fraction_or_data(self):
        b=self.broker()
        near=nextafter(102.0, -inf)
        b.exit("X","E",limit=near)
        self.assertEqual(b.pending_orders[-1].requested_limit,D(str(near)))
        self.assertEqual(b.pending_orders[-1].limit,D("102"))
        for wrong in (D(str(near)),str(near),nextafter(near,-inf),102.004):
            with self.subTest(wrong=wrong),self.assertRaisesRegex(PineBrokerError,
                    r"outside instrument ticks \(limit\)"):
                self.broker().exit("X","E",limit=wrong)
        # Neither price-entry requests nor the observed market get that tolerance.
        with self.assertRaisesRegex(PineBrokerError,"outside instrument ticks"):
            PineBroker(StrategyConfig(tick_size=".01",instrument_tick_bound=True)).on_bar_open(0,near)
        e=PineBroker(StrategyConfig(tick_size=".01",instrument_tick_bound=True))
        e.on_bar_open(0,100)
        e.mark_close(0,100)
        with self.assertRaisesRegex(PineBrokerError,"instrument ticks"):
            e.entry("P","long",limit=nextafter(98.0,-inf))

    def test_marketability_missing_binding_and_unqualified_profiles_remain_strict(self):
        with self.assertRaisesRegex(PineBrokerError,"protective stop"):
            self.broker().exit("X","E",stop="100.004")
        for cfg in ({"bound":False},{"process_orders_on_close":False}):
            with self.subTest(cfg=cfg),self.assertRaisesRegex(PineBrokerError,"protective stop"):
                self.broker(**cfg).exit("X","E",stop="99.994")

    def test_costs_do_not_move_triggers_or_slip_resting_limits(self):
        for direction, raw_stop, limit, stop_bar, stop_fill, entry_fill in (
            ("long", "99.994", 102.0, (100, "99.99"), "99.96", "100.03"),
            ("short", "100.006", 98.0, ("100.01", 100), "100.04", "99.97"),
        ):
            for leg in ("stop", "limit"):
                with self.subTest(direction=direction, leg=leg):
                    b = self.broker(direction=direction, commission_percent=".10", slippage_ticks=3)
                    b.exit("X", "E", stop=raw_stop, limit=nextafter(limit, 100))
                    entry = b.on_bar_close(0, 100)
                    self.assertEqual(entry.price, D(entry_fill))
                    self.assertEqual(entry.fee, D(entry_fill) / 1000)
                    b.on_bar_open(1, 100, high=100, low=100, close=100)
                    self.assertFalse(b.closed_trades)
                    b.on_bar_close(1, 100)
                    h, low = stop_bar if leg == "stop" else (max(100, limit), min(100, limit))
                    event = b.on_bar_open(2, 100, high=h, low=low, close=100)
                    price = D(stop_fill) if leg == "stop" else D(str(limit))
                    self.assertEqual((event.action, event.price, event.fee),
                                     ("exit_" + leg, price, price / 1000))
                    self.assertEqual(b.closed_trades[0].net_profit,
                        (price-D(entry_fill)) * (1 if direction=="long" else -1)
                        - (price+D(entry_fill))/1000)

    def test_explicit_standard_chart_routes_by_default_without_research_flags(self):
        code='''//@version=6
strategy("Bound instrument", process_orders_on_close=true)
if bar_index == 0
    strategy.entry("E", strategy.long)
    strategy.exit("X", "E", stop=99.994)
'''
        b=Bar(0,180000,100,100,100,100,1)
        p=PineRuntime(code,symbol_mintick=.01,chart_standard=True)
        self.assertFalse(p.broker.config.verified_protective_stop_grid)
        self.assertFalse(p.broker.config.verified_bracket_limit_float_noise)
        p.step(b)
        self.assertEqual(p.broker.pending_orders[-1].stop,D("99.99"))
        for options in ({"chart_standard":True},{"chart_standard":False,"symbol_mintick":.01},
                        {"symbol_mintick":.01}):
            with self.subTest(options=options),self.assertRaisesRegex(PineError,"protective stop"):
                PineRuntime(code,**options).step(b)
