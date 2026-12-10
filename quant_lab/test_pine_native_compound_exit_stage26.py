"""Four scoped TradingView Strategy Report receipts after the next-open entry."""
from decimal import Decimal as D
import unittest

from pine_runtime import Bar, PineRuntime

_FIRST = 1796928000000
_ROWS = (
    (47398.36, 47518.62, 47335.47, 47505.61, 84.94234),
    (47505.60, 47518.73, 47357.34, 47435.23, 61.6768),
    (47435.24, 47498.38, 47400.09, 47416.49, 76.64646),
    (47416.50, 47453.71, 47354.91, 47430.58, 128.78226),
    (47430.58, 47449.96, 47361.61, 47420.18, 60.12872),
    (47418.68, 47515.35, 47378.98, 47496.62, 92.47533),
)
_BARS = tuple(Bar(_FIRST+i*300000,_FIRST+(i+1)*300000,*row)
              for i,row in enumerate(_ROWS))


class NativeCompoundExitTests(unittest.TestCase):
    def test_v5_v6_filled_single_position_and_two_absolute_brackets(self):
        for v in (5,6):
            for side in ("long","short"):
                with self.subTest(v=v,side=side):
                    long=side=="long"
                    entry=2 if long else 4
                    near=(47430,47400) if long else (47400,47470)
                    far=(47440,47380) if long else (47360,47465)
                    # The original native probe explicitly disabled margin;
                    # the equivalent offline configuration has no margin policy.
                    pine=f'''//@version={v}
strategy("Native compound test", process_orders_on_close=false)
if time == {_BARS[entry-1].time}
    strategy.entry("E", strategy.{side}, qty=2)
if time == {_BARS[entry].time} and strategy.position_size != 0
    strategy.exit("far", from_entry="E", qty=1.75, limit={far[0]}, stop={far[1]})
    strategy.exit("near", from_entry="E", qty=1.25, limit={near[0]}, stop={near[1]})
plot(strategy.position_size)
'''
                    rt=PineRuntime(pine,chart_symbol="BINANCE:BTCUSDT",chart_timeframe="5",
                                   symbol_mintick=.01,symbol_pointvalue=1,exchange_timezone="UTC")
                    for bar in _BARS:rt.step(bar)
                    fill=D("47435.24" if long else "47430.58")
                    self.assertEqual([(x.entry_id,x.exit_id,x.entry_bar,x.exit_bar,x.entry_price,x.exit_price,x.quantity)
                                      for x in rt.broker.closed_trades],
                                     [("E","near",entry,entry+1,fill,D(near[0]),D(".25")),
                                      ("E","far",entry,entry+1,fill,D(far[0] if long else far[1]),D("1.75"))])
                    self.assertEqual(rt.broker.position_size,0)
