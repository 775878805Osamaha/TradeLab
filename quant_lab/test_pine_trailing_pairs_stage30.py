"""Local contract checks for the TradingView v5/v6 trailing activation rule."""
from decimal import Decimal as D
from tempfile import TemporaryDirectory
import unittest

from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineError, PineRuntime
from test_pine_replay_session import MIN, create


def fixture(version, direction, absolute, points, *, offset=200):
    src = f"""//@version={version}
strategy("Trailing activation pair", pyramiding=1, process_orders_on_close=true)
if bar_index == 0
    strategy.entry("E",strategy.{direction},qty=2)
if bar_index == 1
    strategy.exit("T","E",qty=1.5,trail_price={absolute},trail_points={points},trail_offset={offset})
plot(strategy.position_size)
"""
    path = [(100,101,99,100), (100,101,99,100), (100,104,97,99), (99,107,97,101)]
    if direction == "short":
        path = [(200-o, 200-l, 200-h, 200-c) for o,h,l,c in path]
    bars = tuple(Bar(i*MIN,(i+1)*MIN,*ohlc,1) for i,ohlc in enumerate(path))
    return src, bars


class PineTrailingActivationPairTests(unittest.TestCase):
    def test_v5_absolute_v6_earliest_both_directions(self):
        for direction, sign in (("long",1), ("short",-1)):
            for version, activate, exit_at, realized, price in (
                (5, 6, 3, 5, 5), (6, 3, 2, 2, 2)
            ):
                with self.subTest(direction=direction, version=version):
                    source, bars = fixture(version, direction, 100+sign*6, 300)
                    rt = PineRuntime(source)
                    rt.step(bars[0])
                    rt.step(bars[1])
                    self.assertEqual(rt.broker.pending_orders[0].activation, D(100+sign*activate))
                    rt.step(bars[2])
                    rt.step(bars[3])
                    fill = rt.broker.fills[-1]
                    self.assertEqual(fill.action, "exit_trailing")
                    self.assertEqual(fill.filled_bar, exit_at)
                    self.assertEqual(fill.phase, "intrabar")
                    self.assertEqual(fill.price, D(100+sign*price))
                    self.assertEqual(fill.quantity, D("1.5"))
                    self.assertEqual(rt.broker.position_size, D(sign)*D(".5"))
                    self.assertEqual(rt.broker.closed_trades[-1].net_profit, D(realized)*D("1.5"))

    def test_v6_absolute_can_win_or_tie(self):
        for direction, sign in (("long",1), ("short",-1)):
            for points in (300, 600):
                source, bars = fixture(6, direction, 100+sign*3, points)
                rt = PineRuntime(source)
                rt.step(bars[0])
                rt.step(bars[1])
                self.assertEqual(rt.broker.pending_orders[0].activation, D(100+sign*3))
                rt.step(bars[2])
                self.assertEqual(rt.broker.fills[-1].price, D(100+sign*2))

    def test_v5_does_not_revalidate_ignored_relative_level(self):
        source, bars = fixture(5, "long", 106, 300.5)
        rt = PineRuntime(source)
        rt.step(bars[0])
        rt.step(bars[1])
        self.assertEqual(rt.broker.pending_orders[0].activation, D(106))
        source, bars = fixture(6, "long", 106, 300.5)
        rt = PineRuntime(source)
        rt.step(bars[0])
        with self.assertRaisesRegex(PineError, "whole ticks"):
            rt.step(bars[1])
        self.assertFalse(rt.broker.pending_orders)

    def test_resolved_activation_survives_authenticated_checkpoint(self):
        source, bars = fixture(6, "short", 94, 300)
        scripts = (ReplayScript("pair",source),)
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointStore(tmp) as store:
                s = create(bars,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                s.seek(2)
                s.persist_checkpoint()
                expected = s.seek(4).scripts
            with ReplayCheckpointStore(tmp) as store:
                s = create(bars,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                observed = s.seek(4).scripts
                self.assertEqual(s.checkpoint_restore_status, ("disk",0))
                self.assertEqual(observed, expected)
