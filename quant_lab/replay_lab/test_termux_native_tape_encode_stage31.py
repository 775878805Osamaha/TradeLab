from pathlib import Path
from random import Random
from tempfile import TemporaryDirectory
import unittest

from pine_replay_checkpoint_binary import encode_binary
from pine_replay_checkpoint_codec import CheckpointCancelled, CheckpointError, check_cancelled, encode_graph
from termux_native_tape import _compile


class NativeTapeEncodeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.native = _compile(Path(__file__).with_name("native_tape.c"), Path(tmp.name), host_smoke=True)

    def test_exact_bytes_across_wire_tags_and_aliases(self):
        rng = Random(416795)
        atoms = [None, True, False, "", "مؤشر", "\ud800", -0.0, 0.0,
                 -(2**63), 2**63-1, 2**27-1, 2**27, -(2**27), -(2**27)-1]
        loop = []
        loop += [loop, [loop], atoms]
        graphs = [encode_graph([loop, loop, loop[:], atoms]), [[float(i) for i in range(4_100)]]]
        for _ in range(100):
            graphs.append([rng.choices(atoms, k=23), [rng.randrange(300_010)],
                           [rng.random() for _ in range(rng.randrange(32))]])
        for graph in graphs:
            with self.subTest():
                expected = encode_binary(graph, 8 << 20)
                self.assertEqual(self.native.encode(graph, 8 << 20, CheckpointError, None), expected)
                self.assertEqual(self.native.encode(graph, len(expected), CheckpointError, None), expected)
                with self.assertRaises(CheckpointError):
                    self.native.encode(graph, len(expected)-1, CheckpointError, None)

    def test_depth_types_nonfinite_and_cancel_fail_closed(self):
        deep = []
        for _ in range(17):
            deep = [deep]
        for graph in ([float("nan")], [[float("inf")] * 17], [1 << 63], [object()], deep, ["a" * 131_073]):
            with self.subTest(), self.assertRaises(CheckpointError):
                self.native.encode(graph, 8 << 20, CheckpointError, None)
        calls = 0
        def cancelled():
            nonlocal calls
            calls += 1
            return calls >= 4
        with self.assertRaises(CheckpointCancelled):
            self.native.encode([[float(i) for i in range(20_000)]], 8 << 20,
                               CheckpointError, lambda: check_cancelled(cancelled))
        self.assertEqual(calls, 4)
        expected = encode_binary([None, 3], 8 << 20)
        self.assertEqual(self.native.encode([None, 3], 8 << 20, CheckpointError, None), expected)
