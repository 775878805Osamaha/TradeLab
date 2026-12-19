from collections import deque
from decimal import Decimal
from pathlib import Path
from tempfile import TemporaryDirectory
from types import MappingProxyType
import unittest

from replay_lab.termux_native_tape import _compile
from pine_replay_checkpoint_binary import decode_binary, encode_binary
from pine_replay_checkpoint_codec import (
    _BY_CLASS, _decimal, CheckpointCancelled, CheckpointError, check_cancelled, decode_graph, encode_graph, ref_type,
)
from pine_ta_window import TAScalarWindow


class NativeCaptureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.native = _compile(Path(__file__).with_name("native_tape.c"), Path(tmp.name), host_smoke=True)

    def take(self, root, limit=8 << 20, cancel=None):
        return self.native.capture_binary(root, limit, CheckpointError, cancel,
            _BY_CLASS, (MappingProxyType, deque, TAScalarWindow, Decimal), _decimal, ref_type)

    def test_binary_identity_preserves_order_cycles_and_scalar_lanes(self):
        only_numbers = [float(n) for n in range(25)]
        cycle = []
        shared = [7]
        pair = (cycle, shared)
        cycle.extend((pair, shared, only_numbers))
        roots = [cycle, pair, shared, [7], (19,), deque([3], maxlen=7), object(),
                 MappingProxyType({"refs": [ref_type, shared], "n": Decimal("-0.0001")}),
                 {False, "x"}, frozenset(("مؤشر", "\udfff")), {"large": -(1 << 63), "zero": -0.0}]
        expected = encode_binary(encode_graph(roots), 8 << 20)
        self.assertEqual(self.take(roots), expected)
        self.assertEqual(self.take(roots), self.take(roots))
        actual = decode_graph(decode_binary(expected))
        self.assertIs(actual[0][0], actual[1])
        self.assertIs(actual[0][1], actual[2])
        self.assertIsNot(actual[2], actual[3])
        self.assertEqual(self.take(roots, len(expected)), expected)
        with self.assertRaises(CheckpointError):
            self.take(roots, len(expected)-1)

    def test_failure_and_cancellation_leave_no_retained_graph(self):
        for obj in (object.__new__(type("Unregistered", (), {})), float("inf"), Decimal("NaN"), 1<<63):
            with self.subTest(), self.assertRaises(CheckpointError):
                self.take([obj])
        polls = 0
        def poll():
            nonlocal polls
            polls += 1
            return polls >= 3
        with self.assertRaises(CheckpointCancelled):
            self.take([list(range(9_000))], cancel=lambda: check_cancelled(poll))
        self.assertEqual(polls, 3)
        self.assertEqual(self.take([1]), encode_binary(encode_graph([1]), 8<<20))

    def test_lab_writer_keeps_existing_pack_on_cancel_and_interrupted_rename(self):
        from unittest.mock import patch
        from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
        route = "a" * 64
        rng = __import__("random").Random(32)
        base = [rng.randrange(1_000_000) for _ in range(8_192)]
        later = base[:]
        later[2_000] = -1
        with TemporaryDirectory() as temp:
            def open_pack():
                return ReplayCheckpointSegmentStore(temp, segment_span=64, binary_payload=True,
                                                    compact_binary_delta=True)
            with open_pack() as pack:
                pack._put_binary_tape(route, 16, self.take(base))
                with patch("pine_replay_checkpoint_store.os.replace", side_effect=OSError("interrupted rename")):
                    with self.assertRaises(OSError):
                        pack._put_binary_tape(route, 32, self.take(later))
                with self.assertRaises(CheckpointCancelled):
                    pack._put_binary_tape(route, 32, self.take(later), cancelled=lambda: True)
                self.assertEqual(pack.candidates(route, 40), (16,))
                self.assertEqual(decode_graph(pack.get(route, 16)), base)
                self.assertFalse(list(Path(temp).glob(".write.*")))
            with open_pack() as pack:
                pack._put_binary_tape(route, 32, self.take(later))
                self.assertEqual(decode_graph(pack.get(route, 32)), later)
            f, = Path(temp).glob("*.tlp")
            with f.open("r+b") as fh:
                fh.seek(-1, 2)
                last = fh.read(1)
                fh.seek(-1, 2)
                fh.write(bytes([last[0] ^ 1]))
            with open_pack() as pack:
                self.assertEqual(decode_graph(pack.get(route, 16)), base)
                with self.assertRaises(CheckpointError):
                    pack.get(route, 32)
                pack._put_binary_tape(route, 32, self.take(later))
                self.assertEqual(decode_graph(pack.get(route, 32)), later)

    def test_non_runtime_mapping_backing_fails_closed_without_tuple_dereference(self):
        class NonRuntimeMap(dict):
            def items(self):
                return [["valid Python sequence, not a runtime exact tuple", "value"]]
        with self.assertRaises(CheckpointError):
            self.take(MappingProxyType(NonRuntimeMap({"key": "value"})))
