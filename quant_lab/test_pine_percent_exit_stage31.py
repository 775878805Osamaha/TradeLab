"""Quantity-percent sizing must use initial position and existing reservations."""
from decimal import Decimal as D
from tempfile import TemporaryDirectory
import unittest

from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineError, PineRuntime
from test_pine_replay_session import MIN, create


def source(version, *, later="qty_percent=20", first="qty_percent=20"):
    return f"""//@version={version}
strategy("Percentage exits", pyramiding=1, process_orders_on_close=true)
if bar_index == 0
    strategy.entry("E", strategy.long, qty=10)
    strategy.exit("initial", "E", limit=105, {first})
if bar_index == 1
    strategy.exit("later", "E", limit=110, {later})
plot(strategy.position_size)
"""


PATH = tuple(Bar(i*MIN,(i+1)*MIN,*v,1) for i,v in enumerate(
    ((100,102,97,100),(100,107,99,103),(103,112,101,106),(106,108,103,106))))


class PinePercentExitTests(unittest.TestCase):
    def test_successive_exits_use_initial_not_remaining_qty_in_v5_and_v6(self):
        for version in (5,6):
            with self.subTest(version=version):
                runtime=PineRuntime(source(version))
                explicit=PineRuntime(source(version,first="qty=2",later="qty=2"))
                for bar in PATH:
                    self.assertEqual(runtime.step(bar),explicit.step(bar))
                self.assertEqual(runtime.broker.fills,explicit.broker.fills)
                self.assertEqual(runtime.broker.closed_trades,explicit.broker.closed_trades)
                t1,t2=runtime.broker.closed_trades
                self.assertEqual([(t.exit_id,t.exit_bar,t.quantity,t.exit_price) for t in (t1,t2)],
                                 [("initial",1,D(2),D(105)),("later",2,D(2),D(110))])
                self.assertEqual(runtime.broker.position_size,D(6))

    def test_explicit_qty_overrides_percent_and_remaining_is_ceiling(self):
        runtime=PineRuntime(source(6,later="qty_percent=100",first="qty=7, qty_percent=101"))
        for bar in PATH:
            runtime.step(bar)
        self.assertEqual([t.quantity for t in runtime.broker.closed_trades],[D(7),D(3)])
        self.assertEqual(runtime.broker.position_size,D(0))

    def test_percentage_among_competing_reservations_uses_existing_caps(self):
        program="""//@version=6
strategy("Percentage reservations", pyramiding=1, process_orders_on_close=true)
if bar_index == 0
    strategy.entry("E",strategy.long,qty=10)
if bar_index == 1
    strategy.exit("one","E",limit=108,qty_percent=70)
    strategy.exit("two","E",limit=110,qty_percent=70)
plot(strategy.position_size)
"""
        runtime=PineRuntime(program)
        for bar in PATH:
            runtime.step(bar)
        self.assertEqual([(t.exit_id,t.quantity) for t in runtime.broker.closed_trades],
                         [("one",D(7)),("two",D(3))])

    def test_durable_restore_keeps_initial_quantity_after_partial_exit(self):
        script=ReplayScript("p",source(6))
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointStore(tmp) as store:
                s=create(PATH,[script],checkpoint_store=store,stride=8,max_checkpoints=0)
                s.seek(2)
                s.persist_checkpoint()
                expected=s.seek(3).scripts
            with ReplayCheckpointStore(tmp) as store:
                s=create(PATH,[script],checkpoint_store=store,stride=8,max_checkpoints=0)
                self.assertEqual(s.seek(3).scripts,expected)
                self.assertEqual(s.checkpoint_restore_status,("disk",0))

    def test_reject_out_of_profile_values_without_an_exit(self):
        for value in (0,101):
            runtime=PineRuntime(source(6, first=f"qty_percent={value}"))
            with self.assertRaisesRegex(PineError,"qty_percent"):
                runtime.step(PATH[0])

    def test_fractional_trailing_uses_same_sizing(self):
        program="""//@version=6
strategy("Percent trailing", pyramiding=1, process_orders_on_close=true)
if bar_index == 0
    strategy.entry("E",strategy.long,qty=10)
if bar_index == 1
    strategy.exit("tail","E",trail_price=107,trail_points=650,trail_offset=200,qty_percent=12.5)
plot(strategy.position_size)
"""
        runtime=PineRuntime(program)
        for bar in PATH:
            runtime.step(bar)
        self.assertEqual(runtime.broker.closed_trades[-1].quantity,D("1.25"))
