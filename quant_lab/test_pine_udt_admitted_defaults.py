"""Built-in candle defaults and namespace shallow copy without data leakage."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError
from pine_future_access_audit import observe_future_reads
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime

MIN = 60_000
SCHEMA = """type Stamp
    int at = time
    float price = hlc3
    int index = bar_index
    bool ready
    array<int> items
"""
BODY = """var Stamp original = Stamp.new(items=array.from(5))
var Stamp shallow = Stamp.copy(original)
Stamp deep = Stamp.new(original.at, original.price, original.index, original.ready, original.items.copy())
Stamp current = Stamp.new()
Stamp reprice = Stamp.new(price=9)
original.price := original.price + 1
array.push(shallow.items, bar_index)
plot(original.price, "root")
plot(shallow.price, "price copy")
plot(array.size(original.items), "alias")
plot(array.size(deep.items), "detached")
plot(current.price, "derived")
plot(current.at, "utc")
plot(current.index, "index")
plot(reprice.price, "explicit")
"""


def source(version, body):
    return f'//@version={version}\nindicator("Candle objects")\n{SCHEMA}{body}'


def bar(i, c, high=None, *, frame=MIN, offset=100 * MIN, volume=1):
    return Bar(offset + i * frame, offset + (i + 1) * frame, 5,
               high if high is not None else max(5, c) + 2, min(5, c) - 1, c, volume)


class CandleObjectTests(unittest.TestCase):
    def test_versioned_defaults_alias_journal_and_exact_durable_replay(self):
        rows = [bar(i, c) for i, c in enumerate((6, 1, 8, 4, 20, 3, 7, 8))]
        for version in (5, 6):
            body = BODY + ('plot(na(current.ready) ? 1 : 0, "missing")\n' if version == 5
                           else 'plot(current.ready ? 1 : 0, "missing")\n')
            for compact in (False, True):
                with self.subTest(version=version, compact=compact):
                    script = source(version, body)
                    historical = PineRuntime(script, compact_object_storage=compact)
                    live = PineRuntime(script, compact_object_storage=compact, object_mutation_journal=True)
                    durable = PineRuntime(script, compact_object_storage=compact)
                    restored = PineRuntime(script, compact_object_storage=compact)
                    for i, candle in enumerate(rows):
                        baseline = historical.step(candle)
                        self.assertEqual(tuple(dict(baseline.plots).values()),
                            (7 + i, 6, i + 2, i + 1, candle.hlc3, candle.time, i, 9,
                             1 if version == 5 else 0))
                        provisional = bar(i, 5, high=5, volume=0)
                        for _ in range(2):
                            tick = live.step(provisional, mode="realtime", confirmed=False)
                            self.assertEqual(dict(tick.plots)["alias"], i + 2)
                        self.assertEqual(live.step(candle, mode="realtime").plots, baseline.plots)
                        durable.chart_meta["chart.right_visible_bar_time"] = candle.time
                        actual = durable.step(candle, mode="replay")
                        if i == 3:
                            receipt = capture(4, (("x", durable),), (("x", actual, None),))
                            restore(receipt, 4, (("x", restored),), candle)
                        elif i > 3:
                            restored.chart_meta["chart.right_visible_bar_time"] = candle.time
                            self.assertEqual(restored.step(candle, mode="replay"), actual)

    def test_explicit_caller_shadow_does_not_capture_schema_default(self):
        script = '''//@version=6
indicator("default scope")
type LastTrade
    float value = close
make(float close) =>
    LastTrade tmp = LastTrade.new()
    tmp.value
plot(make(999))
'''
        self.assertEqual(dict(PineRuntime(script).step(bar(0, 9)).plots)["Plot"], 9)

    def test_namespace_copy_is_not_lost_from_future_value_audit(self):
        script = source(6, """var Stamp state = Stamp.new(items=array.from(1))
int copied_at = 0
if bar_index == 1
    Stamp duplicate = Stamp.copy(state)
    copied_at := duplicate.at
plot(copied_at)
""")
        runtime = PineRuntime(script, compact_object_storage=True, object_mutation_journal=True)
        runtime.step(bar(0, 5))
        with observe_future_reads() as mark:
            cohort = mark(runtime.persistent, committed_bar=1, cell_budget=100_000)
            self.assertEqual(runtime.persistent["state"].fields["at"], 100 * MIN)
            self.assertEqual(dict(runtime.step(bar(1, 9)).plots)["Plot"], 100 * MIN)
            tracked = cohort.snapshot(2)["udt_cells_by_original_value_access"]["udt:Stamp"]
        self.assertEqual(tracked["copied_without_direct_read"], tracked["cells"])

    def test_late_failure_rolls_back_shallow_aliases_and_arrays(self):
        for version in (5, 6):
            script = source(version, BODY + 'if high > 50\n    int nope = original.items.get(100)\n')
            engine = PineRuntime(script, compact_object_storage=True, object_mutation_journal=True)
            oracle = PineRuntime(script)
            self.assertEqual(engine.step(bar(0, 6)).plots, oracle.step(bar(0, 6)).plots)
            with self.assertRaises(PineError):
                engine.step(bar(1, 7, high=51), mode="realtime", confirmed=False)
            self.assertEqual(engine.step(bar(1, 8), mode="realtime").plots,
                             oracle.step(bar(1, 8)).plots)

    def test_approved_remote_defaults_choose_sealed_child_and_not_chart(self):
        for version in (5, 6):
            script = source(version, '''remote() =>
    Stamp fresh = Stamp.new()
    Stamp copy = Stamp.copy(fresh)
    copy.price
plot(request.security("EX:B", "2", remote()[1], lookahead=barmerge.lookahead_on))
''')
            market = [bar(i, 5 + i, frame=MIN * 2, offset=0) for i in range(4)]
            flags = dict(chart_symbol="EX:A", chart_timeframe="1", feeds={("EX:B", "2"): market})
            historical, live = PineRuntime(script, **flags), PineRuntime(script, **flags)
            context = RequestContext("realtime")
            for i in range(8):
                candle = Bar(i * MIN, (i+1) * MIN, 999, 999, 999, 999, 1)
                expected = None if i < 2 else market[i // 2 - 1].hlc3
                self.assertEqual(dict(historical.step(candle).plots)["Plot"], expected)
                actual = live.step(candle, mode="realtime", request_context=context,
                                   request_observation=RequestObservation((i + 1) * MIN))
                self.assertEqual(dict(actual.plots)["Plot"], expected)

    def test_missing_wrong_types_and_dynamic_defaults_reject(self):
        for code in ('Stamp nope = Stamp.copy(12)', 'Stamp old = na\nStamp nope = Stamp.copy(old)',
                     'Stamp nope = Stamp.copy()', 'Stamp nope = Stamp.copy(Stamp.new(), Stamp.new())',
                     'type Other\n    int n\nStamp nope = Stamp.copy(Other.new())',
                     'type Bad\n    int n = time + 1'):
            with self.subTest(code=code), self.assertRaises(PineError):
                PineRuntime(source(6, code + '\nplot(close)')).step(bar(0, 10))
