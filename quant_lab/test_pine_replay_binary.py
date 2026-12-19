import math
from pathlib import Path
from random import Random
from struct import pack_into
from tempfile import TemporaryDirectory
from unittest import TestCase

from pine_replay_checkpoint_binary import HEAD, MAGIC, MAX_DEPTH, MAX_VALUES, decode_binary, encode_binary
from pine_replay_checkpoint_codec import CheckpointCancelled, CheckpointError, decode_graph, encode_graph
from pine_replay_checkpoint_segments import _ENTRY, _PACK, ReplayCheckpointSegmentStore
from pine_replay_session import ReplayCancelled, ReplayScript
from test_pine_replay_session import IND, STRAT, bar, create


class BinaryCheckpointTests(TestCase):
    def test_graph_round_trip_and_string_identity_never_becomes_reference(self):
        parts = [None, True, False, 17, -(1 << 63), (1 << 63)-1,
                 [5000], "السعر", "السعر", "emoji \N{CHART WITH UPWARDS TREND}",
                 "isolated\ud800", "", -0.0, [float(x)/7 for x in range(256)]]
        payload = encode_binary(parts, 100_000)
        self.assertEqual(payload[:8], MAGIC)
        out = decode_binary(payload)
        self.assertEqual(out, parts)
        self.assertEqual([type(v) for v in out], [type(v) for v in parts])
        self.assertEqual(math.copysign(1, out[-2]), -1)
        original = {"head": parts, "aliases": [parts, parts]}
        restored = decode_graph(decode_binary(encode_binary(encode_graph(original), 100_000)))
        self.assertEqual(restored, original)
        self.assertIs(restored["aliases"][0], restored["head"])
        self.assertIs(restored["aliases"][0], restored["aliases"][1])

    def test_iterative_decoder_keeps_parent_boundaries_and_scalar_types(self):
        rng = Random(73423)
        atoms = (None, True, 1, False, 0, -17, 1 << 35, -0.0, 1.125, "shared")
        def tree(depth):
            if depth == 0 or rng.random() < .58:
                return rng.choice(atoms)
            return [tree(depth-1) for _ in range(rng.randrange(8))]
        def exact(a, b):
            self.assertIs(type(a), type(b))
            if isinstance(a, list):
                self.assertEqual(len(a), len(b))
                for x, y in zip(a, b):
                    exact(x, y)
            elif isinstance(a, float) and a == 0:
                self.assertEqual(math.copysign(1, a), math.copysign(1, b))
            else:
                self.assertEqual(a, b)
        for _ in range(256):
            original = [[tree(8), [], [400]], [float(i) for i in range(19)], tree(9)]
            self.assertIsNone(exact(decode_binary(encode_binary(original, 128 * 1024)), original))
        # Back-to-back inner and outer closes at the maximum permitted nesting.
        original = 42
        for _ in range(MAX_DEPTH):
            original = [None, original] if original == 42 else [original]
        exact(decode_binary(encode_binary(original, 4096)), original)
        with self.assertRaises(CheckpointError):
            encode_binary([original], 4096)

    def test_bounds_types_finite_and_cancellation(self):
        too_deep = scalar = []
        for _ in range(MAX_DEPTH+2):
            scalar.append([])
            scalar = scalar[0]
        for x in ({"map": 1}, object(), float("inf"), too_deep,
                  [0.0]*32+[float("nan")], "X"*131073, [1 << 80]):
            with self.assertRaises(CheckpointError):
                encode_binary(x, 256 * 1024)
        with self.assertRaises(CheckpointError):
            encode_binary([3.0]*1024, 32)
        valid = encode_binary([3.0]*100_000, 1024*1024)
        with self.assertRaises(CheckpointCancelled):
            decode_binary(valid, cancelled=lambda: True)

    def test_reject_truncation_trailing_data_invalid_opcode_and_lane_integers(self):
        raw = encode_binary([0.123, [513], "a", "aaa", 1 << 53], 65536)
        for x in (raw[:8], raw[:-1], raw+b"\0"):
            with self.assertRaises(CheckpointError):
                decode_binary(x)
        invalids = [(8, MAX_VALUES+1), (12, 0xFFFFFFFE), (16, MAX_VALUES+1), (20, 99),
                    (HEAD.size, 0xF0000000), (HEAD.size, 0x2FFFFFFF)]
        for offset, field in invalids:
            modified = bytearray(raw)
            pack_into("<I", modified, offset, field)
            with self.assertRaises(CheckpointError):
                decode_binary(modified)

    def test_binary_packed_session_reopen_resumes_running_strategy_and_drawing_aliases(self):
        scripts = (ReplayScript("indicator", IND), ReplayScript("strategy", STRAT))
        bars = [bar(i) for i in range(96)]
        baseline = create(bars, scripts, max_checkpoints=0)
        hashes = {i: baseline.seek(i).scripts for i in (16, 32, 33, 40, 42)}
        with TemporaryDirectory() as d:
            with ReplayCheckpointSegmentStore(d, segment_span=32, binary_payload=True) as st:
                p = create(bars, scripts, checkpoint_store=st, max_checkpoints=0)
                p.prepare_index((16, 32, 40), authorized_through=40)
                self.assertEqual(p.cursor, 0)
                r = p._provenance_digest(None)
            with self.assertRaisesRegex(CheckpointError, "codec"):
                ReplayCheckpointSegmentStore(d, segment_span=32)
            with ReplayCheckpointSegmentStore(d, segment_span=32, binary_payload=True) as st:
                p = create(bars, scripts, checkpoint_store=st, max_checkpoints=0)
                for cursor in (42, 33, 16, 40, 32):
                    frame = p.seek(cursor)
                    self.assertEqual(frame.scripts, hashes[cursor])
                    self.assertEqual(p.checkpoint_restore_status, ("disk", 0))
                # Only late record data is damaged; its manifest still stands.
                file = Path(d) / f"{r}.000000.tlp"
                body = bytearray(file.read_bytes())
                _, pos, n = _ENTRY.unpack_from(body, _PACK.size+_ENTRY.size)
                body[pos+n-1] ^= 1
                file.write_bytes(body)
                p = create(bars, scripts, checkpoint_store=st, max_checkpoints=0)
                f = p.seek(32)
                self.assertEqual(f.scripts, hashes[32])
                self.assertEqual(f.checkpoint_cursor, 16)
                self.assertEqual(p.checkpoint_restore_status, ("disk", 1))
                with self.assertRaises(ReplayCancelled):
                    p.seek(40, cancelled=lambda: True)
                self.assertEqual(p.cursor, 32)

    def test_binary_delta_failed_write_preserves_previous_exact_validated_file(self):
        from unittest.mock import patch
        from errno import ENOSPC

        r = "b" * 64
        base = Random(888)
        values = [base.randrange(10_000_000) for _ in range(20000)]
        more = values.copy()
        more[9000:9050] = range(50)
        with TemporaryDirectory() as root, ReplayCheckpointSegmentStore(
            root, segment_span=512, binary_payload=True
        ) as st:
            st.put(r, 16, values)
            st.put(r, 32, more)
            self.assertGreater(st.last_put["copied_bytes"], 32_000)
            self.assertEqual(st.get(r, 32), more)
            failure = OSError(ENOSPC, "test")
            with (patch("pine_replay_checkpoint_store.os.write", side_effect=failure),
                  patch("pine_replay_checkpoint_store.os.writev", side_effect=failure, create=True)):
                with self.assertRaises(OSError):
                    st.put(r, 48, values)
            self.assertEqual(st.candidates(r, 100), (32, 16))
            self.assertEqual(st.get(r, 32), more)
