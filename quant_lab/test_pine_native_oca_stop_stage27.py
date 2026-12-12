"""Original TradingView Pine Logs: BTCUSDT standard 5m, 2026-12-07 UTC."""
from decimal import Decimal as D
import unittest
from pine_runtime import Bar, PineRuntime

FIRST = 1796601600000
STEP = 300000
# Volume was not logged and is unused by this strategy. Only OHLC is
# reproduced here; the zero placeholder is not a source-volume claim.
OHLC = (
    (46428.48,46483.24,46369.52,46483.24),
    (46484.15,46640.63,46443.78,46640.63),
    (46640.62,46663.48,46508.99,46578.47),
    (46578.47,46578.47,46460.90,46525.13),
    (46525.14,46693.55,46516.67,46611.59),
    (46611.58,46660.32,46446.73,46460.45),
    (46462.43,46614.47,46428.34,46612.97),
    (46612.98,46700.00,46517.32,46536.12),
    (46536.11,46666.00,46484.41,46605.35),
    (46605.34,46605.35,46466.66,46474.30),
    (46474.31,46641.82,46385.59,46398.88),
    (46403.51,46423.62,46119.60,46201.72),
)
BARS = tuple(Bar(FIRST+i*STEP,FIRST+(i+1)*STEP,*o,0)
             for i,o in enumerate(OHLC))

class NativeOcaStopAmendment(unittest.TestCase):
    def test_pine_v5_and_v6_original_log_projection(self):
        for version in (5,6):
            with self.subTest(version=version):
                # Local no-margin profile is the reference's explicit margin=0.
                src=f'''//@version={version}
strategy("Stage27 native receipt", process_orders_on_close=false)
if time == {FIRST}
    strategy.order("upper", strategy.long, qty=1, stop=math.round_to_mintick(close + 20000*syminfo.mintick), oca_name="G", oca_type=strategy.oca.cancel)
    strategy.order("lower", strategy.short, qty=1, stop=math.round_to_mintick(close - 12000*syminfo.mintick), oca_name="G", oca_type=strategy.oca.cancel)
if time == {FIRST+STEP} and strategy.position_size == 0
    strategy.order("upper", strategy.long, qty=1.5, stop=math.round_to_mintick(close + 2500*syminfo.mintick), oca_name="G", oca_type=strategy.oca.cancel)
plot(strategy.position_size)
'''
                r=PineRuntime(src,chart_symbol="BINANCE:BTCUSDT",chart_timeframe="5",
                              symbol_mintick=.01,symbol_pointvalue=1,exchange_timezone="UTC")
                for i,b in enumerate(BARS):
                    r.step(b)
                    observed=(r.broker.position_size,r.broker.position_avg_price)
                    self.assertEqual(observed,(D("0"),None) if i<4 else (D("1.5"),D("46665.63")))
                    if i in (0,1):
                        self.assertEqual({x.order.id: x.order.stop for x in r.broker.pending_orders},
                          {"upper":D("46683.24" if i==0 else "46665.63"),"lower":D("46363.24")})
                self.assertEqual(tuple((BARS[x.filled_bar].time,x.order_id,x.price,x.quantity)
                                       for x in r.broker.fills),
                                 ((1796602800000,"upper",D("46665.63"),D("1.5")),))
                self.assertFalse(r.broker.pending_orders)
