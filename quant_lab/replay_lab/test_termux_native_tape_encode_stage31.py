from pathlib import Path
from random import Random
from struct import pack
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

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

    def test_native_delta_matches_reference_bytes_and_rejects_same_bad_commands(self):
        from pine_replay_checkpoint_delta import create_delta, restore_delta
        rng = Random(4901)
        base = rng.randbytes(120_000)
        variants = (b"", base[:241], base, base[:8000] + b"new wire" + base[8015:],
                    rng.randbytes(200_000))
        for wire in variants:
            delta, _ = create_delta(base, wire, binary=True)
            reference = restore_delta(base, delta, len(wire))
            native = self.native.restore_delta(base, delta, len(wire), CheckpointError)
            self.assertIs(type(native), bytes)
            self.assertEqual(reference, native)
            self.assertEqual(native, wire)
        for delta, size in (
            (b"\0" * 7, 1), (pack(">II", 1, 0), 1),
            (pack(">II", len(base) + 1, 1), 1), (pack(">II", 0, 1), 1),
            (pack(">II", 1, 1), 2), (pack(">II", 1, 3), 2),
            (pack(">II", 1, 1) * 65_537, 65_537),
        ):
            with self.subTest(size=size, wire_len=len(delta)):
                with self.assertRaises(CheckpointError) as reference:
                    restore_delta(base, delta, size)
                with self.assertRaises(CheckpointError) as native:
                    self.native.restore_delta(base, delta, size, CheckpointError)
                self.assertEqual(str(native.exception), str(reference.exception))

    def test_native_delta_is_below_authentication_and_cancellable_python_fallback(self):
        import pine_replay_checkpoint_segments as segments
        from pine_replay_checkpoint_codec import decode_graph

        random = Random(4902)
        shared = [random.randrange(1_000_000_000) for _ in range(17_000)]
        cyclic = []
        cyclic.append(cyclic)
        first = [shared, shared, cyclic, {"cursor": 1}]
        second = [shared, shared, cyclic, {"cursor": 2}]
        route = "e" * 64
        with TemporaryDirectory() as tmp, segments.ReplayCheckpointSegmentStore(
                tmp, segment_span=128, binary_payload=True, compact_binary_delta=True) as store:
            store.put(route, 1, encode_graph(first))
            store.put(route, 2, encode_graph(second))
            self.assertGreater(store.last_put["copied_bytes"], 0)
            reference = store.get(route, 2)
            with patch.object(segments, "_native_restore_delta", wraps=self.native.restore_delta) as native:
                accelerated = store.get(route, 2)
                self.assertEqual(reference, accelerated)
                restored = decode_graph(accelerated)
                self.assertIs(restored[0], restored[1])
                self.assertIs(restored[2], restored[2][0])
                self.assertEqual(native.call_count, 1)
                self.assertEqual(store.get(route, 2, cancelled=lambda: False), reference)
                self.assertEqual(native.call_count, 1)
                with self.assertRaises(CheckpointCancelled):
                    store.get(route, 2, cancelled=lambda: True)
                self.assertEqual(native.call_count, 1)

                file, = Path(tmp).glob("*.tlp")
                intact = file.read_bytes()
                file.write_bytes(intact[:-1] + bytes([intact[-1] ^ 1]))
                with self.assertRaisesRegex(CheckpointError, "unauthenticated"):
                    store.get(route, 2)
                self.assertEqual(native.call_count, 1)

                _, offset, length = segments._ENTRY.unpack_from(intact, segments._PACK.size)
                damaged = bytearray(intact)
                damaged[offset + length - 1] ^= 1
                file.write_bytes(damaged)
                with self.assertRaisesRegex(CheckpointError, "unauthenticated"):
                    store.get(route, 2)
                self.assertEqual(native.call_count, 1)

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
