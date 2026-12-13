"""Safety and state equivalence for the opt-in CPython broker memo."""
from copy import deepcopy
from pathlib import Path
from types import SimpleNamespace
import tempfile
import unittest
from unittest.mock import patch

from pine_broker_snapshot import snapshot_broker_for_bar
from pine_broker_snapshot_experiment import broker_snapshot_experiment, native_snapshot
from pine_runtime import Bar, PineRuntime
from decimal import Decimal

from pine_strategy import ClosedTrade, Fill, PineBroker, StrategyConfig
from termux_native_tape import _compile


class NativeBrokerSnapshotTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        work = tempfile.TemporaryDirectory()
        cls.addClassCleanup(work.cleanup)
        cls.native = _compile(Path(__file__).with_name("native_broker_snapshot.c"),
                              Path(work.name), host_smoke=True,
                              module_name="_tl_broker_snapshot")

    def test_mutable_rows_fall_back_and_proper_rows_keep_aliases(self):
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        b.on_bar_open(0, 100)
        b.entry("L", "long", qty=2)
        b.on_bar_close(0, 100)
        b.on_bar_open(1, 103)
        b.close("L", qty=1)
        b.on_bar_close(1, 103)
        b.owner_alias = {"broker": b, "ledger": b._fills, "fill": b._fills[-1]}
        result = native_snapshot(self.native, b)
        self.assertEqual(b.snapshot(0, 0), result.snapshot(0, 0))
        self.assertIsNot(result._position, b._position)
        self.assertIs(result.owner_alias["broker"], result)
        self.assertIs(result.owner_alias["ledger"], result._fills)
        self.assertIs(result.owner_alias["fill"], result._fills[-1])
        self.assertIs(result._fills[-1], b._fills[-1])
        b._closed.append({"mutable": []})
        result = native_snapshot(self.native, b)
        result._closed[-1]["mutable"].append("owned copy")
        self.assertEqual(b._closed[-1]["mutable"], [])
        self.assertIsNot(result._fills[-1], b._fills[-1])

    def test_each_tick_and_strategy_receipt_matches_reference(self):
        source = """//@version=6
strategy("Native ledger exercise", process_orders_on_close=true, commission_type=strategy.commission.percent, commission_value=0.25)
if bar_index % 5 == 0
    strategy.entry("L", strategy.long, qty=3)
if bar_index % 5 == 3
    strategy.entry("S", strategy.short, qty=2)
plot(strategy.position_size)
"""

        def run():
            runtime = PineRuntime(source, audit_strategy=True)
            frames = []
            for i in range(120):
                bar = Bar(i*60000, (i+1)*60000, 100, 105, 98, 100+i%4, 1)
                frames.append((runtime.step(bar), runtime.last_strategy_receipt))
            return frames, runtime.broker.snapshot(0, 0)

        expected = run()
        with broker_snapshot_experiment(self.native) as calls:
            self.assertEqual(run(), expected)
            self.assertEqual(calls, [120])
        diagnostics = {}
        with broker_snapshot_experiment(
                self.native, reuse_watched=True, diagnostics=diagnostics) as calls:
            self.assertEqual(run(), expected)
            self.assertEqual(calls, [120])
        self.assertEqual(sum(diagnostics.values()), 120)
        if hasattr(self.native, "ledger_memo_watched"):
            self.assertGreater(diagnostics["cache_hits"], 0)
            self.assertGreater(diagnostics["append_extensions"], 0)
        self.assertEqual(run(), expected)

    def test_exact_dataclass_with_nonstandard_nested_value_deepcopies(self):
        class CustomId(str):
            pass
        name = CustomId("L")
        name.notes = []
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        b.on_bar_open(0, 100)
        b.entry(name, "long", qty=1)
        b.on_bar_close(0, 100)
        c = native_snapshot(self.native, b)
        expected = snapshot_broker_for_bar(b)
        self.assertEqual(c.snapshot(0, 0), expected.snapshot(0, 0))
        c._fills[-1].order_id.notes.append("only copied")
        self.assertEqual(b._fills[-1].order_id.notes, [])
        self.assertIsNot(c._fills[-1], b._fills[-1])

    def test_non_string_row_field_uses_reference_copy(self):
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        b.on_bar_open(0, 100)
        b.entry("L", "long", qty=1)
        b.on_bar_close(0, 100)
        b._fills[-1].__dict__[object()] = 1
        c = native_snapshot(self.native, b)
        self.assertIsNot(c._fills[-1], b._fills[-1])

    def test_shared_attribute_key_still_honors_row_lookup_hooks(self):
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        b.on_bar_open(0, 100)
        b.entry("L", "long", qty=1)
        b.on_bar_close(0, 100)
        ordinary = Fill.__getattribute__

        def missing(self, name):
            if name == "__dict__":
                raise AttributeError(name)
            return ordinary(self, name)

        def invalid(self, name):
            if name == "__dict__":
                raise ValueError("host lookup failure")
            return ordinary(self, name)

        args = b._fills, b._closed, Fill, ClosedTrade, Decimal
        with patch.object(Fill, "__getattribute__", missing):
            self.assertIsNone(self.native.ledger_memo(*args))
        with patch.object(Fill, "__getattribute__", invalid):
            with self.assertRaisesRegex(ValueError, "host lookup failure"):
                self.native.ledger_memo(*args)
        resumed = native_snapshot(self.native, b)
        self.assertIs(resumed._fills[-1], b._fills[-1])

    def test_cache_isolation_and_exact_prefix_or_full_rebuild(self):
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        b.on_bar_open(0, 100)
        b.entry("L", "long", qty=1)
        b.on_bar_close(0, 100)
        old = b._fills[0]
        b.owner_alias = {"broker": b, "ledger": b._fills, "old": old}
        def run(previous=None):
            return self.native.ledger_memo_cached(
                b._fills, b._closed, Fill, ClosedTrade, Decimal, previous)
        memo, first = run()
        memo.clear()  # no visibility into the cache's row-only memo
        memo, reused = run(first)
        self.assertIs(first, reused)
        self.assertIs(memo[id(old)], old)
        c = deepcopy(b, memo)
        self.assertIs(c.owner_alias["broker"], c)
        self.assertIs(c.owner_alias["ledger"], c._fills)
        self.assertIs(c.owner_alias["old"], c._fills[0])
        self.assertIsNot(c._fills, b._fills)
        b._fills.append(old)
        memo, extended = run(first)
        self.assertIsNot(first, extended)
        self.assertIs(memo[id(old)], old)
        self.assertEqual(memo[id(b._fills)], b._fills)
        self.assertIsNot(memo[id(b._fills)], b._fills)
        # Same-size replacement and time-reversal/truncation invalidate old
        # identity prefixes. Detached aliases must be regular deep copies.
        new = Fill("replacement", old.action, old.submitted_bar, old.filled_bar,
                   old.phase, old.side, old.quantity, old.price, old.fee)
        b._fills[:] = [new]
        memo, replaced = run(extended)
        self.assertIsNot(replaced, extended)
        self.assertNotIn(id(old), memo)
        self.assertIs(memo[id(new)], new)
        c = deepcopy(b, memo)
        self.assertIsNot(c.owner_alias["old"], old)
        b._fills.clear()
        memo, cleared = run(replaced)
        self.assertIsNot(cleared, replaced)
        self.assertNotIn(id(new), memo)

    def test_cached_prefix_revalidates_shape_hooks_and_bound(self):
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        b.on_bar_open(0, 100)
        b.entry("L", "long", qty=1)
        b.on_bar_close(0, 100)
        row = b._fills[0]
        args = b._fills, b._closed, Fill, ClosedTrade, Decimal
        _, token = self.native.ledger_memo_cached(*args, None)
        row.__dict__["new_field"] = []
        self.assertIsNone(self.native.ledger_memo_cached(*args, token))
        del row.__dict__["new_field"]
        ordinary = Fill.__getattribute__

        def custom(self, name):
            if name == "__dict__":
                raise ValueError("custom lookup must remain observable")
            return ordinary(self, name)

        with patch.object(Fill, "__getattribute__", custom):
            self.assertIsNone(self.native.ledger_memo_cached(*args, token))
            with self.assertRaisesRegex(ValueError, "custom lookup"):
                native_snapshot(self.native, b)
        b._fills[:] = [row] * 4097
        self.assertIsNone(self.native.ledger_memo_cached(*args, token))
        self.assertEqual(len(native_snapshot(self.native, b)._fills), 4097)

    def test_watched_lease_rejects_in_place_mutation_and_dict_replacement(self):
        cached = getattr(self.native, "ledger_memo_watched", None)
        if cached is None:
            self.skipTest("GIL CPython 3.12+ required")
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        b.on_bar_open(0, 100)
        b.entry("L", "long", qty=1)
        b.on_bar_close(0, 100)
        row = b._fills[0]
        args = b._fills, b._closed, Fill, ClosedTrade, Decimal
        memo, lease = cached(*args, None)
        self.assertIs(memo[id(row)], row)
        self.assertIs(cached(*args, lease)[1], lease)
        self.assertIsNone(cached(*args, None)) # no overlapping watch ownership
        row.__dict__["added"] = []
        self.assertIsNone(cached(*args, lease))
        del row.__dict__["added"]
        self.assertIs(cached(*args, lease)[1], lease)
        original_dict = row.__dict__
        object.__setattr__(row, "__dict__", original_dict | {"added": []})
        self.assertIsNone(cached(*args, lease))
        object.__setattr__(row, "__dict__", original_dict)
        # Growth, rewinds and duplicate row references yield distinct copies
        # of the current ledger container and keep explicit row aliases.
        b._fills.append(row)
        memo, refreshed = cached(*args, lease)
        self.assertIs(refreshed, lease)
        self.assertEqual(memo[id(b._fills)], [row, row])
        self.assertIsNot(memo[id(b._fills)], b._fills)
        b.owner_alias = {"ledger": b._fills, "row": row, "broker": b}
        copied = deepcopy(b, memo)
        self.assertIs(copied.owner_alias["row"], copied._fills[-1])
        self.assertIs(copied.owner_alias["ledger"], copied._fills)
        self.assertIs(copied.owner_alias["broker"], copied)
        b._fills.clear()
        memo, refreshed = cached(*args, lease)
        self.assertNotIn(id(row), memo)

    def test_missing_watcher_api_counts_checked_fallbacks(self):
        legacy = SimpleNamespace(ledger_memo=self.native.ledger_memo,
                                 ledger_memo_cached=self.native.ledger_memo_cached)
        script = """//@version=6
strategy("Legacy API fallback")
strategy.entry("L", strategy.long)
plot(strategy.position_size)
"""
        r = PineRuntime(script, audit_strategy=True)
        bar = Bar(0, 60000, 100, 105, 98, 100, 1)
        expected = PineRuntime(script, audit_strategy=True).step(bar)
        stats = {}
        with broker_snapshot_experiment(legacy, reuse_watched=True, diagnostics=stats):
            self.assertEqual(r.step(bar), expected)
        self.assertEqual(stats, dict(cache_hits=0, append_extensions=0,
                                     full_validations=0, checked_fallbacks=1))

    def test_subclass_keeps_regular_deepcopy(self):
        class BrokerSubclass(PineBroker):
            pass
        b = BrokerSubclass()
        b.payload = {"alias": b, "history": []}
        c = native_snapshot(self.native, b)
        self.assertIs(type(c), BrokerSubclass)
        self.assertIs(c.payload["alias"], c)
        self.assertIsNot(c.payload["history"], b.payload["history"])
        self.assertEqual(c.snapshot(0, 0), deepcopy(b).snapshot(0, 0))
