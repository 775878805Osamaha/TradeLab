"""A copy optimization cannot change order, fill, or trade accounting."""
from copy import deepcopy
from decimal import Decimal
import unittest
from unittest.mock import patch

import pine_runtime
from pine_broker_snapshot import snapshot_broker_for_bar
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig


def opened_broker():
    b = PineBroker(StrategyConfig(process_orders_on_close=True))
    b.on_bar_open(0, "100")
    b.entry("entry", "long", qty=4)
    b.on_bar_close(0, "100")
    return b


class BrokerSnapshotTests(unittest.TestCase):
    def test_detached_lists_and_position_but_shared_immutable_rows(self):
        original = opened_broker()
        original.on_bar_open(1, "104")
        original.close("entry", qty=1)
        original.on_bar_close(1, "104")
        original.remembered_trade = original.closed_trades[-1]
        original.remembered_ledger = original._fills
        before = original.snapshot(0, 0)
        copy = snapshot_broker_for_bar(original)
        self.assertEqual(copy.snapshot(0, 0), before)
        self.assertIsNot(copy._position, original._position)
        self.assertIsNot(copy._closed, original._closed)
        self.assertIsNot(copy._fills, original._fills)
        self.assertIs(copy.closed_trades[-1], copy.remembered_trade)
        self.assertIs(copy.fills[-1], original.fills[-1])
        self.assertIs(copy._fills, copy.remembered_ledger)
        copy.on_bar_open(2, "105")
        copy.close("entry", qty=1)
        copy.on_bar_close(2, "105")
        self.assertEqual(copy.position_size, Decimal(2))
        self.assertEqual(original.snapshot(0, 0), before)
        self.assertEqual(original.position_size, Decimal(3))

    def test_rollback_of_queued_entry_does_not_touch_committed_history(self):
        original = PineBroker()
        original.on_bar_open(0, "100")
        original.entry("entry", "long", qty=4)
        original.exit("exit", "entry", stop=98, limit=104)
        original.on_bar_close(0, "100")
        before = original.snapshot(0, 0)
        copy = snapshot_broker_for_bar(original)
        with self.assertRaises(PineBrokerError):
            copy.on_bar_open(1, 100, high=99, low=98, close=100)
        self.assertEqual(copy.snapshot(0, 0), before)
        self.assertEqual(original.snapshot(0, 0), before)
        copy.on_bar_open(1, 100, high=103, low=99, close=103)
        copy.on_bar_close(1, 103)
        self.assertEqual(copy.position_size, Decimal(4))
        self.assertEqual(original.snapshot(0, 0), before)

    def test_other_mutable_state_keeps_deepcopy_behavior(self):
        original = opened_broker()
        original.extension = {"history": [[], original.fills[0]]}
        original.extension["self"] = original
        copy = snapshot_broker_for_bar(original)
        self.assertIs(copy.extension["self"], copy)
        self.assertIs(copy.extension["history"][1], copy.fills[0])
        copy.extension["history"][0].append(42)
        self.assertEqual(original.extension["history"][0], [])

    def test_subclasses_and_non_broker_rows_use_legacy_deepcopy(self):
        class Child(PineBroker):
            pass
        b = Child()
        b.mutable = {"key": []}
        copy = snapshot_broker_for_bar(b)
        self.assertIs(type(copy), Child)
        copy.mutable["key"].append(7)
        self.assertEqual(b.mutable["key"], [])
        # Nonstandard storage is never silently shared by the optimized route.
        a = opened_broker()
        a._closed.append({"not_a_broker_row": []})
        copy = snapshot_broker_for_bar(a)
        copy._closed[-1]["not_a_broker_row"].append(9)
        self.assertEqual(a._closed[-1]["not_a_broker_row"], [])

    def test_exact_frozen_row_with_custom_mutable_field_falls_back(self):
        class TaggedId(str):
            pass
        order_id = TaggedId("entry")
        order_id.tags = []
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        b.on_bar_open(0, 100)
        b.entry(order_id, "long", qty=1)
        b.on_bar_close(0, 100)
        copy = snapshot_broker_for_bar(b)
        copy.fills[-1].order_id.tags.append("private extension")
        self.assertEqual(b.fills[-1].order_id.tags, [])
        self.assertIsNot(b.fills[-1], copy.fills[-1])

    def test_runtime_receipts_match_legacy_path_for_reversals_and_fees(self):
        script = """//@version=6
strategy("snapshot differential", process_orders_on_close=true, commission_type=strategy.commission.percent, commission_value=0.25)
if bar_index % 3 == 0
    strategy.entry("L", strategy.long, qty=3)
if bar_index % 3 == 2
    strategy.entry("S", strategy.short, qty=2)
plot(strategy.position_size)
"""

        def run(copy_function):
            with patch.object(pine_runtime, "snapshot_broker_for_bar", copy_function):
                e = pine_runtime.PineRuntime(script, audit_strategy=True)
                receipts = []
                for i in range(90):
                    close = 100 + i % 4
                    tick = e.step(pine_runtime.Bar(i*60000, (i+1)*60000, 100, 105, 99, close, 2))
                    receipts.append((tick, e.last_strategy_receipt))
                return receipts, e.broker.snapshot(0, 0)

        self.assertEqual(run(deepcopy), run(snapshot_broker_for_bar))
