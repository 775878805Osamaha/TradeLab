"""Immediate activation of a strictly passive stop-limit child at the close."""
from decimal import Decimal as D
from tempfile import TemporaryDirectory
import unittest

from pine_price_orders import HistoricalBar, PriceOrder, PriceOrderError, match_price_order
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_broker_price_entry_stage12 import evaluate
from test_pine_replay_session import MIN, create


class ImmediateActivationTests(unittest.TestCase):
    def test_long_short_both_execution_profiles_respect_favorable_gap(self):
        for side,stop,limit,opening in (("long",97,95,94),("short",103,105,106)):
            for on_close in (False,True):
                with self.subTest(side=side,on_close=on_close):
                    b = PineBroker(StrategyConfig(process_orders_on_close=on_close,
                                                  commission_percent=1, slippage_ticks=5))
                    evaluate(b,0,101,110,90,100)
                    b.entry("x",side,qty="1.5",stop=stop,limit=limit)
                    self.assertIsNone(b.pending_orders[0].activated_bar)
                    self.assertIsNone(b.on_bar_close(0,100))
                    p, = b.pending_orders
                    self.assertEqual((p.activated_bar,p.submitted_bar),(0,0))
                    with self.assertRaisesRegex(PriceOrderError,"submission bar"):
                        match_price_order(p,HistoricalBar(0,101,110,90,100))
                    f = evaluate(b,1,opening,108,92,100)
                    self.assertEqual((f.phase,f.price,f.quantity,f.fee),
                                     ("open",D(opening),D("1.5"),D(opening)*D(".015")))

    def test_active_limit_survives_non_trigger_bar_and_matches_as_limit(self):
        b = PineBroker()
        evaluate(b,0,100,101,99,100)
        b.entry("x","long",stop=97,limit=95)
        b.on_bar_close(0,100)
        self.assertIsNone(evaluate(b,1,96,96,96,96))
        self.assertEqual(b.pending_orders[0].activated_bar,0)
        b.on_bar_close(1,96)
        # Entire next bar is below the stop, so an unactivated parent cannot
        # produce the same result. Its child is active and fills at 95.
        self.assertEqual(evaluate(b,2,96,96,94,96).price,D(95))

    def test_cancellation_malformed_inputs_and_ambiguous_tick_fail_closed(self):
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        evaluate(b,0,100,101,99)
        for stop,limit in ((100,95),(97,100),(97,101)):
            with self.assertRaisesRegex(PineBrokerError,"marketable stop"):
                b.entry("x","long",stop=stop,limit=limit)
            self.assertFalse(b.pending_orders)
        self.assertTrue(b.entry("x","long",stop=97,limit=95))
        with self.assertRaisesRegex(PineBrokerError,"confirmed close mark"):
            b.on_bar_close(0,101)
        self.assertIsNone(b.pending_orders[0].activated_bar)
        self.assertTrue(b.cancel("x"))
        self.assertIsNone(b.on_bar_close(0,100))
        self.assertFalse(b.fills)

    def test_pine_versions_and_disk_checkpoint_preserve_same_bar_activation(self):
        bars = tuple(Bar(i*MIN,(i+1)*MIN,*prices,1) for i,prices in enumerate(
            ((100,110,90,100),(96,96,96,96),(96,96,94,96))))
        for version in (5,6):
            with self.subTest(version=version), TemporaryDirectory() as tmp:
                source = f"""//@version={version}
strategy("Passive stop-limit activation")
if bar_index == 0
    strategy.entry("x", strategy.long, qty=1.5, stop=97, limit=95)
plot(strategy.position_size)
"""
                direct = PineRuntime(source, audit_strategy=True)
                for bar in bars:
                    direct.step(bar)
                self.assertEqual([(f.filled_bar,f.price,f.quantity) for f in direct.broker.fills],
                                 [(2,D(95),D("1.5"))])
                scripts = (ReplayScript("s",source),)
                with ReplayCheckpointStore(tmp) as store:
                    first = create(bars,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                    first.seek(1)
                    first.persist_checkpoint()
                    expected = first.seek(3).scripts
                with ReplayCheckpointStore(tmp) as store:
                    restored = create(bars,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                    restored.seek(1)
                    self.assertEqual(restored.checkpoint_restore_status,("disk",0))
                    self.assertEqual(restored.seek(3).scripts,expected)
