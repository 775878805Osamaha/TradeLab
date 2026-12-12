from decimal import Decimal as D, localcontext
import unittest

from pine_equity_sizing import EquityPercentSizing
from pine_runtime import Bar, PineError, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig


class EquityPercentSizingTest(unittest.TestCase):
    def test_exact_boundary_never_rounds_up(self):
        with localcontext() as ctx:
            ctx.prec=4
            s=EquityPercentSizing("100",".1")
            self.assertEqual(D("2.9"),s.quantity(equity="11999.9999999999",exchange_price=4000,point_value=1))

    def test_notional_step_and_rejection_scope(self):
        s=EquityPercentSizing(50,".25")
        self.assertEqual(D("0.5"),s.quantity(equity=100,exchange_price=11,point_value=7))
        self.assertEqual(0,s.quantity(equity=-1,exchange_price=11,point_value=7))
        for fields in ({},dict(process_orders_on_close=True,slippage_ticks=1),
                       dict(process_orders_on_close=True,commission_percent="0.1")):
            with self.assertRaises(PineBrokerError):
                StrategyConfig(diagnostic_equity_sizing=s,**fields)

    def test_queues_bracket_against_actual_sized_order(self):
        b=PineBroker(StrategyConfig(initial_capital=10000,tick_size=".001",process_orders_on_close=True,
                                     diagnostic_equity_sizing=EquityPercentSizing(100,".1")))
        b.on_bar_open(0,4500)
        b.mark_close(0,4400)
        b.entry("A","long")
        b.exit("X","A",stop=4350,limit=4450)
        self.assertEqual(D("2.2"),b.on_bar_close(0,4400).quantity)
        b.on_bar_open(1,4300, high=4430,low=4250,close=4400)
        self.assertEqual(D("-220"),b.netprofit)

    def test_opt_in_runtime_and_explicit_quantity(self):
        src='''//@version=6
strategy("S", process_orders_on_close=true, initial_capital=100)
if bar_index == 0
    strategy.entry("L", strategy.long, qty=1)
if bar_index == 1
    strategy.close("L")
if bar_index == 2
    strategy.entry("S", strategy.short)
'''
        plan=EquityPercentSizing(100,".1")
        with self.assertRaises(PineError):
            PineRuntime(src,diagnostic_equity_sizing=plan)
        run=PineRuntime(src,symbol_mintick=.01,symbol_pointvalue=1,diagnostic_equity_sizing=plan)
        for i,p in enumerate((10,20,30)):
            run.step(Bar(i*60000,(i+1)*60000,p,p,p,p,1))
        self.assertEqual(D("-3.6"),run.broker.position_size)

    def test_unmodeled_reversal_fails_closed(self):
        b=PineBroker(StrategyConfig(initial_capital=10000,process_orders_on_close=True,
                                     diagnostic_equity_sizing=EquityPercentSizing(100,".1")))
        b.on_bar_open(0,100)
        b.entry("L","long")
        b.on_bar_close(0,100)
        b.on_bar_open(1,100)
        with self.assertRaisesRegex(PineBrokerError,"reversal"):
            b.entry("S","short")
