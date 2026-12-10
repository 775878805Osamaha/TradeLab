"""TradingView v5/v6 native Pine Logs, confirmed standard Binance five-minute bars."""
from decimal import Decimal
import unittest

from pine_runtime import Bar, PineRuntime

ORIGIN = 1796601600000
BAR_MS = 300000
# Logged OHLC; not a volume witness. No input or indicator reads volume.
PRICES = ((46428.48,46483.24,46369.52,46483.24),
          (46484.15,46640.63,46443.78,46640.63),
          (46640.62,46663.48,46508.99,46578.47),
          (46578.47,46578.47,46460.90,46525.13))

class OriginalStopLimitTest(unittest.TestCase):
    def test_native_passive_limit_fills_later_and_commission_matches_display(self):
        for version in (5,6):
            with self.subTest(version=version):
                source=f'''//@version={version}
strategy("Native pinned stop limit", process_orders_on_close=false, commission_type=strategy.commission.percent, commission_value=0.1, slippage=5)
if time == {ORIGIN}
    strategy.entry("E", strategy.long, qty=1.5, stop=math.round_to_mintick(close-100*syminfo.mintick), limit=math.round_to_mintick(close-1000*syminfo.mintick))
plot(strategy.position_size)
'''
                r=PineRuntime(source,chart_symbol="BINANCE:BTCUSDT",chart_timeframe="5",
                              symbol_mintick=.01,symbol_pointvalue=1,exchange_timezone="UTC")
                for i,b in enumerate(PRICES):
                    r.step(Bar(ORIGIN+i*BAR_MS,ORIGIN+(i+1)*BAR_MS,*b,0))
                    self.assertEqual(r.broker.position_size,Decimal('1.5' if i else '0'))
                fill,=r.broker.fills
                self.assertEqual((ORIGIN+fill.filled_bar*BAR_MS,fill.order_id,fill.price,fill.quantity,
                                  fill.fee.quantize(Decimal('.01'))),
                                 (1796601900000,'E',Decimal('46473.24'),Decimal('1.5'),Decimal('69.71')))
