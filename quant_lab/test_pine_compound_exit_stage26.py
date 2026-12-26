"""Compound bracket behavior in the scoped offline historical broker."""
from decimal import Decimal as D
import unittest

from pine_broker_snapshot import snapshot_broker_for_bar
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_broker_price_entry_stage12 import evaluate


class CompoundExitTests(unittest.TestCase):
    def broker(self, side="long", **config):
        broker = PineBroker(StrategyConfig(process_orders_on_close=True, **config))
        evaluate(broker, 0, 100, 101, 99)
        broker.entry("E", side, 2)
        broker.on_bar_close(0, 100)
        evaluate(broker, 1, 100, 101, 99)
        return broker

    def orders(self, broker, side="long"):
        long = side == "long"
        # On the favorable path, near fills first even though far reserves first.
        broker.exit("far", "E", qty="1.75", stop=93 if long else 107,
                    limit=110 if long else 90)
        broker.exit("near", "E", qty="1.25", stop=95 if long else 105,
                    limit=104 if long else 96)
        self.assertEqual([(o.id, o.quantity) for o in broker.pending_orders],
                         [("far", D("1.75")), ("near", D(".25"))])
        broker.on_bar_close(1, 100)

    def test_first_leg_of_each_bracket_controls_its_own_reserved_quantity(self):
        for side, highs_lows, expected in (
            ("long", (107, 90), [("near","exit_limit","104"),("far","exit_stop","92.97")]),
            ("short", (110, 93), [("near","exit_limit","96"),("far","exit_stop","107.03")]),
            ("long", (114, 92), [("near","exit_stop","94.97"),("far","exit_stop","92.97")]),
            ("short", (108, 86), [("near","exit_stop","105.03"),("far","exit_stop","107.03")]),
        ):
            with self.subTest(side=side, bar=highs_lows):
                broker = self.broker(side, slippage_ticks=3, commission_percent=".1")
                self.orders(broker, side)
                evaluate(broker, 2, 100, *highs_lows)
                fills = broker.fills[1:]
                self.assertEqual([(f.order_id,f.action,f.price) for f in fills],
                                 [(name,kind,D(price)) for name,kind,price in expected])
                self.assertEqual([f.quantity for f in fills], [D(".25"), D("1.75")])
                self.assertTrue(all(f.phase == "intrabar" for f in fills))
                self.assertEqual(sum(t.entry_fee for t in broker.closed_trades), broker.fills[0].fee)
                self.assertEqual(sum(t.net_profit for t in broker.closed_trades), broker.netprofit)
                self.assertEqual(broker.position_size, 0)
                self.assertFalse(broker.pending_orders)

    def test_pending_bracket_survives_other_fill_with_own_stop(self):
        broker = self.broker()
        self.orders(broker)
        evaluate(broker, 2, 100, 105, 98)
        self.assertEqual([(x.id,x.stop,x.limit) for x in broker.pending_orders],
                         [("far",D(93),D(110))])
        broker.on_bar_close(2, 100)
        evaluate(broker, 3, 100, 103, 92)
        self.assertEqual([f.action for f in broker.fills],["entry", "exit_limit", "exit_stop"])

    def test_path_disagreement_rejects_before_fills_and_restores_bar(self):
        broker = self.broker()
        self.orders(broker)
        pending = broker.pending_orders
        with self.assertRaisesRegex(PineBrokerError, "equidistant"):
            evaluate(broker, 2, 100, 111, 89)
        self.assertEqual(broker.position_size, 2)
        self.assertFalse(broker.closed_trades)
        self.assertEqual(broker.pending_orders, pending)
        evaluate(broker, 2, 100, 111, 88)
        self.assertEqual([f.action for f in broker.fills],["entry", "exit_limit", "exit_limit"])

    def test_slippage_failure_does_not_apply_prior_leg(self):
        broker = self.broker(slippage_ticks=9500)
        broker.exit("stop","E",qty=1,stop=90)
        broker.exit("limit","E",qty=1,limit=110)
        broker.on_bar_close(1,100)
        with self.assertRaisesRegex(PineBrokerError,"nonpositive"):
            evaluate(broker,2,100,111,80)
        self.assertEqual(len(broker.fills),1)
        self.assertFalse(broker.closed_trades)
        self.assertEqual(broker.position_size,2)
        self.assertEqual([order.id for order in broker.pending_orders], ["stop","limit"])

    def test_stop_price_collision_rejected_and_cancel_resizes_remaining_order(self):
        broker = self.broker()
        broker.exit("A", "E", qty="1.5", stop=95, limit=105)
        with self.assertRaisesRegex(PineBrokerError, "distinct resting prices"):
            broker.exit("B", "E", qty="1.5", stop=95, limit=108)
        broker.exit("B", "E", qty="1.5", stop=92, limit=108)
        copy = snapshot_broker_for_bar(broker)
        copy.cancel("A")
        self.assertEqual(copy.pending_orders[0].quantity,D("1.5"))
        self.assertEqual(broker.pending_orders[-1].quantity,D(".5"))
        self.assertEqual([o.stop for o in broker.pending_orders],[D(95),D(92)])

    def test_both_pine_versions_route_compound_orders_into_runtime_ledger(self):
        from pine_runtime import Bar, PineRuntime

        for version in (5, 6):
            with self.subTest(version=version):
                runtime = PineRuntime(f"""//@version={version}
strategy("Reserved exits", process_orders_on_close=true)
if bar_index == 0
    strategy.entry("E", strategy.long, qty=2)
if bar_index == 1
    strategy.exit("far", from_entry="E", qty=1.75, stop=93, limit=110)
    strategy.exit("near", from_entry="E", qty=1.25, stop=95, limit=104)
plot(strategy.position_size)
""", symbol_mintick=.01, audit_strategy=True)
                for index, (high,low) in enumerate(((101,99),(114,90),(107,90))):
                    start = index*60000
                    runtime.step(Bar(start,start+60000,100,high,low,100,1))
                    if index == 1:
                        # Eligible bars must be strictly after placement.
                        self.assertEqual(len(runtime.broker.fills),1)
                self.assertEqual([(t.exit_id,t.exit_price,t.quantity)
                                  for t in runtime.broker.closed_trades],
                                 [("near",D(104),D(".25")),("far",D(93),D("1.75"))])
                self.assertEqual(runtime.last_strategy_receipt.evaluation.position,None)
