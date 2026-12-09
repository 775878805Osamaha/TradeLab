from decimal import Decimal as D
import unittest

from pine_margin import MarginError, MarginPolicy, liquidation, state
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from pine_runtime import Bar, PineRuntime, PineError


class MarginTests(unittest.TestCase):
    def test_documented_long_equity_pointvalue_and_price(self):
        p=MarginPolicy(20,50,1)
        s=state(p,side=1,quantity=40,entry=100,point_value=1,tick=".01",mark=90,cash=1000)
        self.assertEqual((D("600"),D("720"),D("-120"),D("93.75")),
                         (s.equity,s.required,s.available,s.liquidation_price))
        self.assertEqual((D(24),"documented_four_times"),liquidation(p,s))
        big=state(p,side=1,quantity=40,entry=100,point_value=50,tick=".01",mark=1,cash=50000)
        self.assertEqual(40,liquidation(p,big)[0])
        x=state(MarginPolicy(100,100,1),side=1,quantity=2,entry=100,point_value=1,tick=".01",mark=30,cash=200)
        self.assertIsNone(x.liquidation_price)

    def test_strict_positive_small_deficit_fails_without_explicit_scope(self):
        p=MarginPolicy(100,100,".1")
        before=state(p,side=-1,quantity=100,entry="100",point_value=1,tick=".001",
                     mark="110",cash="11990.1")
        self.assertEqual(D("-9.9"),before.available)
        self.assertEqual(D("109.951"),before.liquidation_price)
        with self.assertRaisesRegex(MarginError,"truncates to zero"):
            liquidation(p,before)

    def test_three_synthetic_sizing_regimes(self):
        for pct, cash, expected in (
                (100,"11990.1",D(1)),
                (100,"11979.1",D(".4")),
                (50,"6495.05",D(1))):
            with self.subTest(pct=pct,cash=cash):
                b=PineBroker(StrategyConfig(initial_capital=cash,tick_size=".001",process_orders_on_close=True,
                     margin=MarginPolicy(100,pct,".1",substep_clip=1)))
                b.on_bar_open(0,"100");b.mark_close(0,"100")
                b.entry("A","short",100)
                b.on_bar_close(0,"100")
                b.on_bar_open(1,"107",high="110",low="103",close="109")
                b.mark_close(1,"109")
                i=b.snapshot(0,0)
                self.assertEqual(expected,i.new_closed[-1].quantity)
                self.assertEqual(D("110"),i.new_closed[-1].exit_price)
                self.assertEqual(-100+expected,b.position_size)
                self.assertGreater(b.margin_liquidation_price,D(110))
                self.assertEqual("high",i.margin_events[0].node)
                self.assertEqual(D("100"),b.position_avg_price)

    def test_partial_resizes_bracket_and_recomputes_equity(self):
        b=PineBroker(StrategyConfig(initial_capital=1010,tick_size=1,process_orders_on_close=True,
                     margin=MarginPolicy(100,100,1,substep_clip=1)))
        b.on_bar_open(0,100);b.entry("e","short",10);b.exit("x","e",stop=120,limit=90)
        b.on_bar_close(0,100)
        b.on_bar_open(1,100,high=101,low=99,close=100);b.mark_close(1,100)
        self.assertEqual(-9,b.position_size)
        self.assertEqual(-1,b.netprofit);self.assertEqual(1009,b.equity)
        self.assertEqual(9,b.pending_orders[0].quantity)
        b.on_bar_close(1,100)
        b.on_bar_open(2,89,high=92,low=88,close=90)
        self.assertEqual(0,b.position_size)
        self.assertEqual(98,b.netprofit)
        self.assertEqual(["margin_call","exit_limit"],[x.exit_reason for x in b.closed_trades])

    def test_coincident_stop_priority_is_opt_in(self):
        for priority in ("reject","bracket"):
            b=PineBroker(StrategyConfig(initial_capital="11990.1",tick_size=".001",process_orders_on_close=True,
                      margin=MarginPolicy(100,100,".1",1,priority)))
            b.on_bar_open(0,"100");b.mark_close(0,"100")
            b.entry("S8","short",100);b.exit("STOP8","S8",stop="109.999")
            b.on_bar_close(0,"100")
            args=dict(high="110",low="103",close="109")
            if priority=="reject":
                with self.assertRaisesRegex(PineBrokerError,"priority unresolved"):
                    b.on_bar_open(1,"107",**args)
                self.assertEqual(-100,b.position_size)
                self.assertEqual(0,len(b.closed_trades))
            else:
                b.on_bar_open(1,"107",**args)
                self.assertEqual(0,b.position_size)
                self.assertEqual(("STOP8",D("109.999"),D(100)),(b.closed_trades[0].exit_id,b.closed_trades[0].exit_price,b.closed_trades[0].quantity))

    def test_margin_declaration_requires_profile_and_checks_entry(self):
        src='''//@version=6
strategy("test",initial_capital=100,process_orders_on_close=true,margin_long=50,margin_short=25)
if bar_index == 0
    strategy.entry("L",strategy.long,qty=3)
plot(strategy.margin_liquidation_price)
'''
        with self.assertRaises(PineError):
            PineRuntime(src)
        r=PineRuntime(src,margin_policy=MarginPolicy(50,25,1),symbol_mintick=1,symbol_pointvalue=1)
        r.step(Bar(0,1,100,100,100,100,10))
        self.assertEqual(0,r.broker.position_size)
        self.assertEqual((),r.broker.fills)

    def test_long_gap_can_liquidate_twice_same_bar(self):
        b=PineBroker(StrategyConfig(initial_capital="5495.95",tick_size=".001",process_orders_on_close=True,
                    margin=MarginPolicy(50,100,".1",1)))
        b.on_bar_open(0,100);b.mark_close(0,100);b.entry("E","long",100)
        b.on_bar_close(0,100)
        b.on_bar_open(1,90,high=95,low=80,close=85)
        b.mark_close(1,85)
        r=b.snapshot(0,0)
        self.assertEqual([("open",D(90),D(1)),("low",D(80),D("45.2"))],
                         [(e.node,e.before.mark,e.liquidated) for e in r.margin_events])
        self.assertEqual(D("53.8"),b.position_size)
        self.assertLess(b.margin_liquidation_price,D(80))
        self.assertEqual(D("3774.95"),b.equity)

    def test_full_liquidation_removes_pending_bracket(self):
        b=PineBroker(StrategyConfig(initial_capital=500,tick_size="1",process_orders_on_close=True,
                    margin=MarginPolicy(50,50,1)))
        b.on_bar_open(0,100);b.entry("e","long",10);b.exit("x","e",limit=200)
        b.on_bar_close(0,100)
        b.on_bar_open(1,50,high=51,low=49,close=50)
        self.assertEqual(0,b.position_size)
        self.assertEqual((),b.pending_orders)
        self.assertIsNone(b.margin_liquidation_price)
        self.assertEqual(10,b.closed_trades[0].quantity)
