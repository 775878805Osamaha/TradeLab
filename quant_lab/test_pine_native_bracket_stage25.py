"""Scoped BTCUSDT bar-close fixture, TradingView List of Trades 2026-12-10."""
from datetime import datetime, timezone
from decimal import Decimal as D, ROUND_HALF_UP
import unittest

from pine_runtime import Bar, PineRuntime


class NativeBracketStage25(unittest.TestCase):
    def test_v5_v6_explicit_tick_verification_partial_exit(self):
        # Public official Binance Spot 5m candles; native TradingView chart
        # confirmed the market context separately. Native capture setup disabled
        # margin; the equivalent offline mode uses no margin policy. Runtime
        # broker state replaces the original read-only Pine logging expressions.
        start = 1796928000000
        rows = [
            (47398.36,47518.62,47335.47,47505.61,84.94234),
            (47505.60,47518.73,47357.34,47435.23,61.6768),
            (47435.24,47498.38,47400.09,47416.49,76.64646),
            (47416.50,47453.71,47354.91,47430.58,128.78226),
            (47430.58,47449.96,47361.61,47420.18,60.12872),
        ]
        bars = tuple(Bar(start+i*300000, start+(i+1)*300000, *row) for i,row in enumerate(rows))
        for version in (5, 6):
            for ticks, price, pnl, reason in ((0, "47453.71", "27.71", "exit_limit"),
                                              (2, "47354.91", "-120.50", "exit_stop")):
                with self.subTest(version=version, ticks=ticks):
                    script = f'''//@version={version}
strategy("Native bracket", initial_capital=1000000, backtest_fill_limits_assumption={ticks})
int t0 = 1796928300000
if time == t0 and barstate.isconfirmed
    strategy.entry("E", strategy.long, qty=4)
if time == t0 + 300000 and strategy.position_size == 4 and barstate.isconfirmed
    strategy.exit("B", from_entry="E", qty=1.5, limit=47453.71, stop=47354.91)
plot(strategy.position_size)
'''
                    r = PineRuntime(script, chart_symbol="BINANCE:BTCUSDT", chart_timeframe="5",
                                    symbol_mintick=.01, symbol_pointvalue=1, exchange_timezone="UTC")
                    for b in bars:
                        r.step(b)
                    trade, = r.broker.closed_trades
                    times = [datetime.fromtimestamp(bars[i].time / 1000, timezone.utc).strftime("%H:%M")
                             for i in (trade.entry_bar, trade.exit_bar)]
                    self.assertEqual(times, ["18:50", "18:55"])
                    self.assertEqual((trade.entry_id, trade.exit_id, trade.exit_reason), ("E", "B", reason))
                    self.assertEqual((trade.entry_price, trade.exit_price), (D("47435.24"), D(price)))
                    self.assertEqual((trade.quantity, r.broker.position_size), (D("1.5"), D("2.5")))
                    self.assertEqual(trade.net_profit.quantize(D(".01"), rounding=ROUND_HALF_UP), D(pnl))
