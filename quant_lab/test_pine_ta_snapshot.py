from collections import deque
from copy import deepcopy
from unittest import TestCase

from pine_series_ops import SeriesCall
from pine_ta import TACall
from pine_ta_extended import DynamicExtremaCall, MACDCall
from pine_ta_snapshot import snapshot_ta
from pine_ta_statistics import TAStatisticsCall


class TransactionalTASnapshot(TestCase):
    def test_large_numeric_history_matches_reference_and_preserves_state(self):
        call = SeriesCall("sum")
        for i in range(5002):
            call.update(float(i), 4999)
        independent = snapshot_ta(call)
        reference = deepcopy(call)
        for value in (None, -0.0, -3.25, 10.0):
            self.assertEqual(independent.update(value, 4999), reference.update(value, 4999))
            self.assertEqual(independent.values, reference.values)
        self.assertEqual(call.values[-1], 5001.0)
        self.assertEqual(independent.values.maxlen, call.values.maxlen)

    def test_nested_aliases_and_unknown_mutable_samples_are_copied(self):
        call = DynamicExtremaCall("highest")
        future_state = {"mutable": [17]}
        call.values = deque([future_state], maxlen=5)
        call.other = future_state
        cloned = snapshot_ta(call)
        self.assertIs(cloned.other, cloned.values[0])
        self.assertIsNot(cloned.other, call.other)
        cloned.other["mutable"].append(20)
        self.assertEqual(call.other, {"mutable": [17]})

    def test_unknown_cycles_resolve_to_the_new_call_and_preserve_order(self):
        source = DynamicExtremaCall("lowest")
        source.other = {"owner": source, "samples": source.values}
        snapshot = snapshot_ta(source)
        self.assertEqual(tuple(vars(snapshot)), tuple(vars(source)))
        self.assertIs(snapshot.other["owner"], snapshot)
        self.assertIs(snapshot.other["samples"], snapshot.values)
        self.assertIsNot(snapshot.other, source.other)
        self.assertIsNot(snapshot.values, source.values)

    def test_nested_smoothers_and_macd(self):
        scenarios = (
            (TAStatisticsCall("dmi"), lambda v: (v+1, v-1, v, 14, 14)),
            (MACDCall(), lambda v: (v, 4, 8, 3)),
            (TACall("sma"), lambda v: (v, 5)),
        )
        for call, args in scenarios:
            for i in range(25):
                call.update(*args(float(i)))
            left, right, second = snapshot_ta(call), deepcopy(call), snapshot_ta(call)
            for v in range(25, 40):
                self.assertEqual(left.update(*args(float(v))), right.update(*args(float(v))))
            self.assertEqual(snapshot_ta(call).update(*args(99.0)), second.update(*args(99.0)))


class BatchGraphWindows(TestCase):
    def test_bulk_scalar_window_retains_identity_and_checks_special_values(self):
        from pine_replay_checkpoint_codec import CheckpointError, decode_graph, encode_graph
        a = deque((1.0,)*2500, maxlen=5000)
        a.appendleft(-0.0)
        a[1024] = 9
        a[2300] = None
        decoded, alias = decode_graph(encode_graph((a, a)))
        self.assertEqual(decoded, a)
        self.assertEqual(decoded.maxlen, a.maxlen)
        self.assertIs(decoded, alias)
        a[2048] = float("inf")
        document = encode_graph(deque([0.0]*3000))
        document[1][0][2][2048] = a[2048]
        with self.assertRaises(CheckpointError):
            decode_graph(document)


class TypedScalarWindowTests(TestCase):
    def test_public_insertions_certify_exact_atomic_sample_types(self):
        from pine_ta_window import TAScalarWindow
        window = TAScalarWindow([1, -0.0], 5)
        appenders = (
            lambda: window.append([]),
            lambda: window.appendleft([]),
            lambda: window.extend([[]]),
            lambda: window.extendleft([[]]),
            lambda: window.insert(0, []),
            lambda: window.__setitem__(0, []),
            lambda: window.__iadd__([[]]),
        )
        for attempt in appenders:
            with self.assertRaisesRegex(ValueError, "mutable or foreign"):
                attempt()
        self.assertEqual(list(window), [1, -0.0])
        self.assertEqual(window.maxlen, 5)

    def test_admission_is_one_time_unserialized_and_source_never_mutates(self):
        from math import copysign
        from unittest.mock import patch
        from pine_replay_checkpoint_binary import encode_binary
        from pine_replay_checkpoint_codec import decode_graph, encode_graph
        from pine_ta_window import TAScalarWindow
        source = DynamicExtremaCall("highestbars")
        source.values = deque((2, -0.0, None, 2), maxlen=5000)
        source_wire = encode_binary(encode_graph(source), 10000)
        admitted = snapshot_ta(source)
        exact_wire = encode_binary(encode_graph(admitted), 10000)
        self.assertEqual(source_wire, exact_wire)
        self.assertIs(type(admitted.values), TAScalarWindow)
        self.assertIsNot(source.values, admitted.values)
        self.assertEqual(copysign(1, admitted.values[1]), -1)
        restored = decode_graph(encode_graph(admitted))
        self.assertIs(type(restored.values), deque)
        cloned = snapshot_ta(restored)
        with patch("pine_ta_snapshot.atomic_samples", side_effect=AssertionError("rescanned")):
            repeated = snapshot_ta(cloned)
        self.assertEqual(repeated.update(2.0, 3), 0)
        self.assertEqual(len(source.values), 4)
        self.assertEqual(len(admitted.values), 4)
        self.assertEqual(len(restored.values), 4)
        self.assertEqual(len(cloned.values), 4)
        self.assertEqual(len(repeated.values), 5)

    def test_admitted_container_aliases_with_copy_and_checkpoint(self):
        from pine_replay_checkpoint_codec import decode_graph, encode_graph
        call = DynamicExtremaCall("lowest")
        call.values.append(-3.0)
        a, b = decode_graph(encode_graph((call.values, call.values)))
        self.assertIs(a, b)
        self.assertEqual(a[0], -3.0)
        _copy = deepcopy((call.values, call.values))
        self.assertIs(_copy[0], _copy[1])
        self.assertIsNot(_copy[0], call.values)
