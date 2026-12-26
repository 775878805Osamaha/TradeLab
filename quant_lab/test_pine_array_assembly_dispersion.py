"""Public Pine language examples with independent rational-result witnesses."""
from fractions import Fraction
from math import isclose, sqrt
import unittest

from pine_collections import MAX_ARRAY_SIZE, PineArray, PineCollectionError, dispatch_array
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineError, PineRuntime

SCRIPT = '''
indicator("Array sample assembly")
type Tag
    int count
var Tag origin=Tag.new(0)
var array<Tag> bucket=array.new<Tag>()
array<Tag> incoming=array.from(origin)
array<Tag> alias=array.concat(bucket,incoming)
Tag shared=alias.first()
shared.count := shared.count + 1
var array<float> values=array.new<float>()
array<float> one=array.new<float>(1,bar_index%4==1?na:close)
array<float> latest=values.concat(one)
plot(array.size(bucket))
plot(array.size(incoming))
plot(origin.count)
plot(array.variance(latest))
plot((values).stdev(false))
'''


class ArrayAssemblyDispersionTests(unittest.TestCase):
    def test_alias_dispersion_provisional_and_replay(self):
        for version in (5, 6):
            with self.subTest(version=version):
                code = f'//@version={version}' + SCRIPT
                historical = PineRuntime(code)
                live = PineRuntime(code, object_mutation_journal=True)
                replay = PineRuntime(code)
                restored = None
                values = []
                for i, close in enumerate((8, 4, 1, 5, 11, 12, 9, 1, 3, 5, 7, 8)):
                    t = i * 60_000
                    candle = Bar(t, t + 60_000, 5, max(5, close), min(5, close), close, 1)
                    if i % 4 != 1:
                        values.append(Fraction(close))
                    mean = sum(values) / len(values)
                    squares = sum((value - mean) ** 2 for value in values)
                    variance = float(squares / len(values))
                    stdev = sqrt(float(squares / (len(values) - 1))) if len(values) > 1 else None
                    plots = historical.step(candle).plots
                    self.assertEqual(tuple(value for _, value in plots[:3]), (i + 1, 1, i + 1))
                    self.assertTrue(isclose(plots[3][1], variance, abs_tol=1e-12))
                    if stdev is None:
                        self.assertIsNone(plots[4][1])
                    else:
                        self.assertTrue(isclose(plots[4][1], stdev, abs_tol=1e-12))
                    for _ in range(2):
                        provisional = live.step(Bar(t, t + 60_000, 5, 5, 5, 5, 0),
                                                mode="realtime", confirmed=False)
                        self.assertEqual(provisional.plots[0][1], i + 1)
                    self.assertEqual(live.step(candle, mode="realtime").plots, plots)
                    replay.chart_meta["chart.right_visible_bar_time"] = t
                    row = replay.step(candle, mode="replay")
                    if restored is not None:
                        restored.chart_meta["chart.right_visible_bar_time"] = t
                        self.assertEqual(restored.step(candle, mode="replay"), row)
                    if i == 4:
                        payload = capture(5, (("array", replay),), (("array", row, None),))
                        restored = PineRuntime(code)
                        _, rows = restore(payload, 5, (("array", restored),), candle)
                        self.assertEqual(rows, (("array", row, None),))

    def test_late_pipeline_error_does_not_commit_collection_appends(self):
        for version in (5, 6):
            with self.subTest(version=version):
                code = f'//@version={version}' + SCRIPT + "\nif high > 50\n    Tag invalid = bucket.get(100)"
                observed = PineRuntime(code, object_mutation_journal=True)
                clean = PineRuntime(code)
                first = Bar(0, 60_000, 5, 5, 5, 5, 1)
                next_bar = Bar(60_000, 120_000, 5, 8, 4, 8, 1)
                observed.step(first)
                clean.step(first)
                with self.assertRaises(PineError):
                    observed.step(Bar(60_000, 120_000, 5, 55, 4, 8, 0), mode="realtime", confirmed=False)
                self.assertIsNone(observed.pending)
                self.assertEqual(observed.step(next_bar, mode="realtime").plots, clean.step(next_bar).plots)

    def test_documented_named_options_through_namespace_and_receivers(self):
        body = """
indicator("Named dispersion")
type Sample
    array<float> prices
Sample sample=Sample.new(array.from(2.0,4.0,6.0))
array<float> prices=sample.prices
plot(array.variance(biased=false,id=prices))
plot(prices.variance(biased=false))
plot((sample.prices).variance(biased=false))
plot(array.stdev(id=prices,biased=false))
plot(sample.prices.stdev(biased=false))
plot((prices).variance())
"""
        row = Bar(0, 60_000, 5, 5, 5, 5, 1)
        for version in (5, 6):
            code = f"//@version={version}" + body
            with self.subTest(version=version):
                actual = tuple(value for _, value in PineRuntime(code).step(row).plots)
                expected = (4.0, 4.0, 4.0, 2.0, 2.0, 8 / 3)
                self.assertTrue(all(isclose(x, y, abs_tol=1e-12) for x, y in zip(actual, expected, strict=True)))
                for invalid in ("array.stdev(biased=false)", "array.variance(prices,id=prices)",
                                "prices.stdev(order=false)", "prices.variance(biased=na)"):
                    with self.subTest(invalid=invalid), self.assertRaises(PineError):
                        PineRuntime(code + f"\nplot({invalid})").step(row)

    def test_opaque_concat_keeps_the_receiver_bridge_invariant_atomically(self):
        retained, accepted, foreign = object(), object(), object()

        def destination(obj):
            return "Tag" if obj is retained or obj is accepted else None

        def source(obj):
            return "Tag" if obj is accepted or obj is foreign else None

        a = PineArray("Tag", [retained], destination)
        b = PineArray("Tag", [accepted, foreign], source)
        with self.assertRaises(PineCollectionError):
            dispatch_array("concat", a, b)
        self.assertEqual(a.values, (retained,))
        self.assertEqual(b.values, (accepted, foreign))
        self.assertIs(dispatch_array("concat", a, PineArray("Tag", [accepted], source)), a)
        self.assertEqual(a.values, (retained, accepted))

    def test_budget_sized_statistics_do_not_copy_the_source_array(self):
        import tracemalloc

        count = MAX_ARRAY_SIZE
        array = PineArray("int", (2**53 + i % 2 for i in range(count)))
        tracemalloc.start()
        try:
            tracemalloc.reset_peak()
            self.assertEqual(dispatch_array("variance", array), 0.25)
            self.assertEqual(dispatch_array("stdev", array), 0.5)
            _, peak = tracemalloc.get_traced_memory()
        finally:
            tracemalloc.stop()
        self.assertLess(peak, 256 * 1024)
        self.assertEqual(len(array), count)

    def test_capacity_missing_and_numeric_extremes(self):
        self.assertEqual(dispatch_array("variance", PineArray("int", [2**53, 2**53 + 1, 2**53 + 2])), 2 / 3)
        self.assertEqual(dispatch_array("stdev", PineArray("float", [-1e308, 1e308])), 1e308)
        self.assertEqual(dispatch_array("stdev", PineArray("int", [-(10**308), 10**308])), 1e308)
        self.assertIsNone(dispatch_array("stdev", PineArray("float", [None, None])))
        with self.assertRaises(PineCollectionError):
            dispatch_array("variance", PineArray("float", [-1e308, 1e308]))
        array = PineArray("int", [1] * (MAX_ARRAY_SIZE - 1))
        for incoming in (PineArray("int", [2, 3]), PineArray("float", [1.0]), array):
            with self.assertRaises(PineCollectionError):
                dispatch_array("concat", array, incoming)
            self.assertEqual(len(array), MAX_ARRAY_SIZE - 1)
