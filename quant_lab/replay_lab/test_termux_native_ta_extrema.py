"""Differential coverage of the opt-in exact Native TA reducer."""
from collections import deque
from copy import deepcopy
import math
from pathlib import Path
import random
from tempfile import TemporaryDirectory
import unittest

from pine_replay_checkpoint_binary import encode_binary
from pine_replay_checkpoint_codec import encode_graph
from pine_runtime import Bar, PineRuntime
from pine_ta import recent_extrema
from pine_ta_extrema_experiment import native_extrema_experiment
from pine_ta_window import TAScalarWindow
from termux_native_tape import _compile


class NativeTAExtremaTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.native = _compile(Path(__file__).with_name("native_ta_extrema.c"),
                              Path(tmp.name), host_smoke=True, module_name="_tl_ta_extrema")

    def test_numeric_ordering_gaps_ties_and_exact_object_identity(self):
        rng = random.Random(47)
        values = [None, 0, 0., -0., -1, -0.5, 1, 1.5, 2**53, 2**53+1,
                  float(2**53), -(2**53+1), -(2.**53), 2**1024, -(2**1024)]
        inputs = [(rng.choices(values, k=64), rng.randint(1, 64)) for _ in range(200)]
        inputs += [([None, None, None], 3), ([None, -0., None, 0., None], 5),
                   ([None, -0., None], 3), ([2**53+1, float(2**53)], 2)]
        for rows, limit in inputs:
            for high in (True, False):
                for offsets in (True, False):
                    for kind in (deque, TAScalarWindow):
                        window = kind(rows)
                        expected = recent_extrema(window, limit, high, offsets)
                        actual = self.native.recent_extrema(window, kind, limit, high, offsets)
                        self.assertIs(type(actual), type(expected))
                        self.assertEqual(actual, expected)
                        if type(actual) is float:
                            self.assertIs(actual, expected)
                            self.assertEqual(math.copysign(1, actual), math.copysign(1, expected))

    def test_foreign_values_and_different_lengths_use_reference(self):
        class MutableInt(int):
            pass

        for item in (True, float("nan"), float("inf"), MutableInt(4)):
            window = deque([1, item])
            value = recent_extrema(window, 2, True, False)
            with native_extrema_experiment(self.native) as counts:
                self.assertIs(recent_extrema(window, 2, True, False), value)
            self.assertEqual(counts, {"native_calls": 0, "fallback_calls": 1})
        # A trusted host oddity: original fixed reducer visits every row.
        with native_extrema_experiment(self.native) as counts:
            self.assertEqual(recent_extrema(deque([99, 1, 0]), 2, True, False, fixed=True), 99)
        self.assertEqual(counts, {"native_calls": 0, "fallback_calls": 0})
        self.assertIs(self.native.recent_extrema(deque([1]), list, 1, True, False), NotImplemented)

    def test_pine_versions_realtime_recalculation_and_checkpoint_wire_format(self):
        source = '''//@version=6
indicator("Synthetic differential")
k = 3 + bar_index % 11
v = bar_index % 7 == 0 ? na : close
plot(ta.highest(v, 11))
plot(ta.lowest(v, 11))
plot(ta.highestbars(v, k))
plot(ta.lowestbars(v, k))
'''
        for version in (5, 6):
            a = PineRuntime(source.replace("version=6", f"version={version}"))
            for i in range(100):
                close = 98. + i % 5
                bar = Bar(i*60000, (i+1)*60000, 100, 104, 96, close, 1)
                if i == 0:
                    b = deepcopy(a)
                for confirmed in (False, False, True):
                    expected = a.step(bar, mode="realtime", confirmed=confirmed)
                    with native_extrema_experiment(self.native) as counts:
                        actual = b.step(bar, mode="realtime", confirmed=confirmed)
                    self.assertEqual(actual, expected)
                    self.assertEqual(counts["fallback_calls"], 0)
                    self.assertEqual(encode_binary(encode_graph(a.ta), 100_000),
                                     encode_binary(encode_graph(b.ta), 100_000))
            self.assertGreater(counts["native_calls"], 0)

    def test_scope_restored_after_error_and_refuses_nesting(self):
        with self.assertRaisesRegex(ValueError, "stop"):
            with native_extrema_experiment(self.native):
                with self.assertRaisesRegex(RuntimeError, "ALREADY_ACTIVE"):
                    with native_extrema_experiment(self.native):
                        self.fail("nested experiment admitted")
                raise ValueError("stop")
        with native_extrema_experiment(self.native) as counts:
            self.assertEqual(recent_extrema(deque([1, 2]), 2, True, False), 2)
        self.assertEqual(counts["native_calls"], 1)
