"""Immediate standalone stop entry: market after confirmed-close activation."""
from decimal import Decimal as D
from tempfile import TemporaryDirectory
import unittest

from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_broker_price_entry_stage12 import evaluate
from test_pine_replay_session import MIN, create


class ImmediateStopMarketStage29(unittest.TestCase):
    def test_open_fills_even_after_gap_back_behind_stop(self):
        for direction, stop, gap, price, side in (
                ("long", 99, 95, "95.05", "buy"),
                ("short", 101, 105, "104.95", "sell")):
            with self.subTest(direction=direction):
                b = PineBroker(StrategyConfig(commission_percent=1, slippage_ticks=5))
                evaluate(b, 0, 100, 110, 90, 100)
                b.entry("E", direction, "1.5", stop=stop)
                self.assertIsNone(b.pending_orders[0].activated_bar)
                self.assertIsNone(b.on_bar_close(0, 100))
                self.assertEqual(b.pending_orders[0].activated_bar, 0)
                # The whole later bar is on the ineligible side of the old
                # stop barrier. A resting stop would never fill here.
                f = evaluate(b, 1, gap, gap+1, gap-1, gap)
                self.assertEqual((f.side, f.phase, f.filled_bar, f.price, f.quantity, f.fee),
                                 (side, "open", 1, D(price), D("1.5"), D(price)*D(".015")))
                self.assertFalse(b.pending_orders)

    def test_close_processing_applies_slippage_and_fee_only_once(self):
        for direction, stop, price in (("long", 99, "100.05"),("short", 101, "99.95")):
            with self.subTest(direction=direction):
                b = PineBroker(StrategyConfig(process_orders_on_close=True,
                                              commission_percent=1, slippage_ticks=5))
                evaluate(b, 0, 100, 110, 90, 100)
                b.entry("E", direction, "1.5", stop=stop)
                self.assertFalse(b.fills)
                f = b.on_bar_close(0, 100)
                self.assertEqual((f.phase,f.filled_bar,f.price,f.fee),
                                 ("close",0,D(price),D(price)*D(".015")))
                evaluate(b, 1, 100, 101, 99, 100)
                self.assertEqual(b.fills, (f,))

    def test_rejected_unconfirmed_close_cancellation_and_same_tick_unknown(self):
        b = PineBroker()
        evaluate(b,0,100,102,98)
        with self.assertRaisesRegex(PineBrokerError, "strictly better"):
            b.entry("x", "long", stop=100)
        b.entry("x","long",stop=99)
        with self.assertRaisesRegex(PineBrokerError, "confirmed close mark"):
            b.on_bar_close(0,101)
        self.assertIsNone(b.pending_orders[0].activated_bar)
        self.assertTrue(b.cancel("x"))
        b.on_bar_close(0,100)
        self.assertIsNone(evaluate(b,1,100,103,97))
        self.assertFalse(b.fills)

    def test_new_stop_activates_only_at_submission_close(self):
        b = PineBroker()
        evaluate(b, 0, 100, 110, 95, 100)
        b.entry("E", "long", stop=105)
        b.on_bar_close(0, 100)
        self.assertIsNone(b.pending_orders[0].activated_bar)
        self.assertIsNone(evaluate(b, 1, 102, 103, 99, 101))
        b.on_bar_close(1,101)
        f = evaluate(b,2,102,106,99,103)
        self.assertEqual((f.phase,f.price),("intrabar",D(105)))

    def test_original_v6_log_open_price_slippage_and_commission(self):
        # TradingView Pine Logs, 5m BINANCE:BTCUSDT 07 Dec 2026, 00:00 UTC.
        # This native open is already beyond the stop. It verifies price,
        # phase and fees, not a gap-back: the local tests distinguish that.
        b = PineBroker(StrategyConfig(commission_percent=".1", slippage_ticks=5))
        evaluate(b, 0, "46428.48", "46483.24", "46369.52", "46483.24")
        b.entry("E29", "long", "1.5", stop="46483.23")
        b.on_bar_close(0,"46483.24")
        f = evaluate(b, 1, "46484.15", "46640.63", "46443.78", "46640.63")
        self.assertEqual((f.phase, f.filled_bar, f.order_id, f.price, f.quantity, f.fee.quantize(D(".001"))),
                         ("open", 1, "E29", D("46484.20"), D("1.5"), D("69.726")))

    def test_both_dialects_preserve_triggered_order_across_disk_replay(self):
        bars = tuple(Bar(i*MIN,(i+1)*MIN,*prices,1) for i,prices in enumerate(
            ((100,110,90,100),(95,96,94,95),(96,97,95,96))))
        for version in (5,6):
            with self.subTest(version=version), TemporaryDirectory() as tmp:
                source = f"""//@version={version}
strategy("Immediate better stop market", slippage=5)
if bar_index == 0
    strategy.entry("x", strategy.long, qty=1.5, stop=99)
plot(strategy.position_size)
"""
                direct = PineRuntime(source, audit_strategy=True, symbol_mintick=.01)
                for bar in bars:
                    direct.step(bar)
                self.assertEqual([(f.filled_bar,f.price,f.quantity) for f in direct.broker.fills],
                                 [(1,D("95.05"),D("1.5"))])
                scripts = (ReplayScript("s",source,{"symbol_mintick":.01}),)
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
