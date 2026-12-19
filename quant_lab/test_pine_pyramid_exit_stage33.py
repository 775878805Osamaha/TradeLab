"""Scoped named fixed-price pyramid exits; no broad TradingView claim."""
from decimal import Decimal as D
from tempfile import TemporaryDirectory
import unittest

from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineError, PineRuntime
from test_pine_replay_session import MIN, create


PATH = tuple(Bar(i*MIN, (i+1)*MIN, *v, 1) for i, v in enumerate((
    (100, 102, 97, 100), (100, 103, 98, 101), (101, 103, 99, 102),
    (102, 108, 101, 104), (104, 113, 101, 107), (107, 108, 105, 106),
)))


def script(version=6, rule="ANY", source="B", first="qty_percent=25",
           second="qty_percent=25", second_entry="B", first_price="limit=106"):
    return f"""//@version={version}
strategy("Named pyramid exits", pyramiding=2, close_entries_rule="{rule}", process_orders_on_close=true)
if bar_index == 0
    strategy.entry("A", strategy.long, qty=12)
if bar_index == 1
    strategy.entry("{second_entry}", strategy.long, qty=8)
if bar_index == 2
    strategy.exit("part1", "{source}", {first_price}, {first})
if bar_index == 3
    strategy.exit("part2", "{source}", limit=110, {second})
plot(strategy.position_size)
"""


class PinePyramidExitTests(unittest.TestCase):
    def test_named_any_and_fifo_select_correct_lot_and_use_original_size(self):
        for version in (5, 6):
            for rule, source, size in (("ANY", "B", 2), ("FIFO", "A", 3)):
                with self.subTest(version=version, rule=rule):
                    percent = PineRuntime(script(version, rule, source))
                    explicit = PineRuntime(script(version, rule, source, f"qty={size}", f"qty={size}"))
                    for bar in PATH:
                        self.assertEqual(percent.step(bar), explicit.step(bar))
                    self.assertEqual(percent.broker.fills, explicit.broker.fills)
                    self.assertEqual(percent.broker.closed_trades, explicit.broker.closed_trades)
                    self.assertEqual([(t.entry_id, t.exit_id, t.quantity, t.exit_price)
                                      for t in percent.broker.closed_trades],
                                     [(source, "part1", D(size), D(106)),
                                      (source, "part2", D(size), D(110))])
                    self.assertEqual(percent.broker.position_size, D(20 - 2 * size))

    def test_stop_bracket_and_explicit_quantity_precedence(self):
        runtime = PineRuntime(script(first="qty=1.5, qty_percent=140",
                                     first_price="limit=106, stop=101"))
        for bar in PATH:
            runtime.step(bar)
        # Open is nearer low, so stop executes before the target.
        first, second = runtime.broker.closed_trades
        self.assertEqual((first.exit_price, first.quantity, first.exit_id), (D(101), D("1.5"), "part1"))
        self.assertEqual(second.quantity, D(2))

    def test_ambiguous_or_unsupported_pyramid_interactions_reject(self):
        for raw, expected in (
            (script(rule="FIFO"), "oldest lot"),
            (script(source="A", second_entry="A"), "unique live entry ID"),
            (script(first="qty_percent=101"), "qty_percent"),
            (script(first_price="limit=101"), "resting prices"),
            (script(first_price="profit=12"), "absolute stop/limit"),
        ):
            with self.subTest(expected=expected):
                runtime = PineRuntime(raw)
                runtime.step(PATH[0])
                runtime.step(PATH[1])
                with self.assertRaisesRegex(PineError, expected):
                    runtime.step(PATH[2])

    def test_market_order_fenced_until_bracket_cancelled(self):
        pending = script().replace('if bar_index == 3', 'if bar_index == 3 and false')
        raw = pending.replace('plot(strategy.position_size)',
                              'if bar_index == 2\n    strategy.close("B")\nplot(strategy.position_size)')
        runtime = PineRuntime(raw)
        for bar in PATH[:2]:
            runtime.step(bar)
        with self.assertRaisesRegex(PineError, "cancel the pyramid price exit"):
            runtime.step(PATH[2])
        cancelled = raw.replace('    strategy.close("B")',
                                '    strategy.cancel("part1")\n    strategy.close("B")')
        runtime = PineRuntime(cancelled)
        for bar in PATH:
            runtime.step(bar)
        self.assertEqual([(t.entry_id, t.exit_id, t.quantity) for t in runtime.broker.closed_trades],
                         [("B", "B", D(8))])

    def test_short_target_gap_keeps_named_lot_and_amendment_is_not_retroactive(self):
        raw = script().replace("strategy.long", "strategy.short").replace("limit=106", "limit=95")
        raw = raw.replace('if bar_index == 3', 'if bar_index == 3').replace(
            'strategy.exit("part2", "B", limit=110, qty_percent=25)',
            'strategy.exit("part1", "B", limit=100, qty_percent=50)')
        runtime = PineRuntime(raw)
        for bar in PATH[:4]:
            runtime.step(bar)
        self.assertEqual(runtime.broker.pending_orders[0].quantity, D(4))
        self.assertFalse(runtime.broker.closed_trades)
        # The amended level is hit by a gap, while the former level is not.
        runtime.step(Bar(4*MIN, 5*MIN, 97, 99, 96, 98, 1))
        trade, = runtime.broker.closed_trades
        self.assertEqual((trade.entry_id, trade.direction, trade.exit_price, trade.quantity),
                         ("B", "short", D(97), D(4)))
        self.assertEqual(runtime.broker.position_size, D(-16))

    def test_ambiguous_two_leg_bar_rolls_back_pyramid_state(self):
        runtime = PineRuntime(script(first_price="limit=107, stop=97"))
        for bar in PATH[:3]:
            runtime.step(bar)
        before = (runtime.broker.pending_orders, runtime.broker.fills, runtime.broker.closed_trades)
        with self.assertRaisesRegex(PineError, "equidistant"):
            runtime.step(Bar(3*MIN, 4*MIN, 102, 107, 97, 104, 1))
        after = (runtime.broker.pending_orders, runtime.broker.fills, runtime.broker.closed_trades)
        self.assertEqual(after, before)
        self.assertEqual(runtime.broker.position_size, D(20))

    def test_durable_checkpoint_restores_pending_bracket_and_partial_ledger(self):
        strategy = ReplayScript("pyramid", script())
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointStore(tmp) as store:
                session = create(PATH, [strategy], checkpoint_store=store, stride=8, max_checkpoints=0)
                session.seek(4)
                session.persist_checkpoint()
                expected = session.seek(5).scripts
            with ReplayCheckpointStore(tmp) as store:
                session = create(PATH, [strategy], checkpoint_store=store, stride=8, max_checkpoints=0)
                self.assertEqual(session.seek(5).scripts, expected)
                self.assertEqual(session.checkpoint_restore_status, ("disk", 0))
