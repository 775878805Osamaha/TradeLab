"""Scoped strategy.order amendments for resting stop and limit orders."""
from decimal import Decimal as D
import unittest

from pine_runtime import Bar, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_oca_stage19 import settled, submit


class OcaAmendmentTests(unittest.TestCase):
    def test_v5_v6_amendment_is_causal_and_cancels_peer(self):
        for version in (5,6):
            with self.subTest(version=version):
                runtime = PineRuntime(f"""//@version={version}
strategy("same-group stop amendment")
if bar_index == 0
    strategy.order("up", strategy.long, qty=1, stop=115, oca_name="G", oca_type=strategy.oca.cancel)
    strategy.order("down", strategy.short, qty=1, stop=95, oca_name="G", oca_type=strategy.oca.cancel)
if bar_index == 1
    strategy.order("up", strategy.long, qty=1.5, stop=106, oca_name="G", oca_type=strategy.oca.cancel)
plot(strategy.position_size)
""", audit_strategy=True)
                for i,prices in enumerate(((100,101,99,100),(100,111,97,100),(100,107,90,100))):
                    runtime.step(Bar(i*60000,(i+1)*60000,*prices,1))
                    if i == 1:
                        self.assertFalse(runtime.broker.fills)
                        self.assertEqual([x.order.id for x in runtime.broker.pending_orders], ["up","down"])
                fill, = runtime.broker.fills
                self.assertEqual((fill.order_id,fill.submitted_bar,fill.filled_bar,fill.quantity,fill.price),
                                 ("up",0,2,D("1.5"),D(106)))
                self.assertFalse(runtime.broker.pending_orders)

    def test_amended_limit_reduction_matches_cancel_and_replace_economics(self):
        def run(amend):
            b = PineBroker(StrategyConfig(process_orders_on_close=True, commission_percent=1, slippage_ticks=2))
            b.on_bar_open(0,100)
            b.entry("e","long",4)
            b.on_bar_close(0,100)
            b.on_bar_open(1,100)
            submit(b,"target","short",1,mode="reduce",limit=110)
            submit(b,"protect","short",4,mode="reduce",stop=95)
            b.on_bar_close(1,100)
            b.on_bar_open(2,100,high=107,low=98,close=100)
            if not amend:
                self.assertTrue(b.cancel("target"))
            submit(b,"target","short",1.25,mode="reduce",limit=104)
            b.on_bar_close(2,100)
            settled(b,3,100,105,92)
            return b
        original, replaced = run(True), run(False)
        self.assertEqual(original.closed_trades,replaced.closed_trades)
        self.assertEqual(original.netprofit,replaced.netprofit)
        self.assertEqual(original.paid_fees,replaced.paid_fees)
        self.assertEqual([(f.order_id,f.price,f.quantity) for f in original.fills[1:]],
                         [("target",D(104),D("1.25")),("protect",D("94.98"),D("2.75"))])
        self.assertEqual(original.fills[1].submitted_bar,1)
        self.assertEqual(replaced.fills[1].submitted_bar,2)
        self.assertFalse(original.pending_orders)

    def test_invalid_amendment_is_transactional_and_cap_only_limits_new_ids(self):
        b = PineBroker()
        b.on_bar_open(0,100)
        for i in range(32):
            submit(b,str(i),"long",1,stop=103+i)
        original = b.pending_orders
        for args,kwargs in (
            (("0","short",2),dict(stop=98)),
            (("0","long",2),dict(limit=98)),
            (("0","long",2),dict(stop=103,group="other")),
            (("0","long",2),dict(stop=103,mode="reduce")),
            (("0","long",None),dict(stop=103)),
            (("0","long",2),dict(stop=98)),
        ):
            with self.subTest(args=args,kwargs=kwargs), self.assertRaises(PineBrokerError):
                submit(b,*args,**kwargs)
            self.assertEqual(b.pending_orders,original)
        with self.assertRaisesRegex(PineBrokerError,"32 live legs"):
            submit(b,"extra","long",1,stop=110)
        submit(b,"0","long",2,stop=102)
        self.assertEqual(len(b.pending_orders),32)
        self.assertEqual(b.pending_orders[0].order.quantity,2)
        b.on_bar_close(0,100)
        settled(b,1,100,103,96)
        self.assertEqual([f.order_id for f in b.fills],["0"])
