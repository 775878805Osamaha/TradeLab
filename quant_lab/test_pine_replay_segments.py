import errno
from contextlib import closing
import os

from pathlib import Path
from random import Random
from select import select
from subprocess import PIPE, Popen
import sys
from tempfile import TemporaryDirectory
from unittest.mock import patch
import unittest
import zlib

from pine_replay_checkpoint_codec import CheckpointCancelled, CheckpointError
from pine_replay_checkpoint_delta import create_delta, restore_delta
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore, _ENTRY, _PACK
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import PineReplaySession, ReplayCancelled, ReplayScript
from test_pine_replay_session import IND, STRAT, bar, create


ROUTE = "c" * 64


class PackedCheckpointTests(unittest.TestCase):
    def test_byte_delta_exact_and_malformed_bounds(self):
        base = b"".join(f"[{Random(i).randrange(1_000_000)}],".encode() for i in range(8192))
        modified = base[:8000] + b'["new"],' + base[8192:]
        delta, shared = create_delta(base, modified)
        self.assertGreater(shared, 20_000)
        self.assertEqual(restore_delta(base, delta, len(modified)), modified)
        for invalid in (delta[:-1], delta + b"\0", bytes.fromhex("ffffffff7fffffff")):
            with self.assertRaises(CheckpointError):
                restore_delta(base, invalid, len(modified))
        with self.assertRaises(CheckpointCancelled):
            restore_delta(base, delta, len(modified), cancelled=lambda: True)

    def test_stored_one_hop_delta_saves_bytes_and_exactly_reopens(self):

        rng = Random(147)
        base = [rng.randrange(1_000_000) for _ in range(12000)]
        a, b = [base[:]], [base[:]]
        b[0][2000:2300] = [1] * 300
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointSegmentStore(tmp, segment_span=64) as meta:
                meta.put(ROUTE, 16, a)
                meta.put(ROUTE, 32, b)
                stat = meta.last_put
                self.assertGreater(stat["copied_bytes"], 50_000)
                self.assertLess(stat["stored_record_bytes"], stat["full_record_bytes"])
                self.assertGreater(meta.put(ROUTE, 64, a), 0)
                self.assertEqual(meta.candidates(ROUTE, 32, limit=1), (32,))
                self.assertEqual(meta.candidates(ROUTE, 31), (16,))
                self.assertEqual(meta.candidates(ROUTE, 64), (64, 32, 16))
                self.assertEqual(len(list(Path(tmp).glob("*.tlp"))), 1)
                self.assertEqual(meta.candidates("a"*64, 64), ())
                with self.assertRaisesRegex(CheckpointError, "base"):
                    meta.put(ROUTE, 16, b)
            with ReplayCheckpointSegmentStore(tmp, segment_span=64) as meta:
                self.assertEqual(meta.get(ROUTE, 32), b)
                self.assertEqual(meta.get(ROUTE, 16), a)
                self.assertEqual(meta.get(ROUTE, 64), a)


    def test_streaming_audit_authenticates_each_record_and_reuses_one_base_per_pack(self):
        import pine_replay_checkpoint_segments as segments
        from pine_replay_checkpoint_binary import encode_binary

        rng = Random(47)
        base = [rng.randrange(1_000_000) for _ in range(16_000)]
        points = (16, 32, 48, 80, 96, 112)
        options = dict(segment_span=64, binary_payload=True)
        with TemporaryDirectory() as tmp, ReplayCheckpointSegmentStore(tmp, **options) as store:
            expected = {}
            for point in points:
                changed = base[:]
                changed[2000] = point
                store.put(ROUTE, point, changed)
                expected[point] = encode_binary(changed, store.max_raw_bytes)
            with patch.object(segments, "_inflate", wraps=segments._inflate) as inflate:
                with closing(store._audit_binary_tapes(ROUTE, points)) as stream:
                    self.assertEqual(dict(stream), expected)
                self.assertEqual(inflate.call_count, len(points))
            with self.assertRaisesRegex(CheckpointError, "complete pack"):
                with closing(store._audit_binary_tapes(ROUTE, (16,))) as stream:
                    list(stream)
            killed = False
            with closing(store._audit_binary_tapes(ROUTE, points, cancelled=lambda: killed)) as stream:
                self.assertEqual(next(stream), (16, expected[16]))
                killed = True
                with self.assertRaises(CheckpointCancelled):
                    next(stream)
            first, _ = sorted(Path(tmp).glob("*.tlp"))
            # Tamper with an individual dependent without changing the manifest.
            original = first.read_bytes()
            first.write_bytes(original[:-1] + bytes([original[-1] ^ 1]))
            with self.assertRaisesRegex(CheckpointError, "unauthenticated"):
                with closing(store._audit_binary_tapes(ROUTE, points)) as stream:
                    list(stream)
            self.assertNotEqual(first.read_bytes(), original)

    def test_fast_inflate_has_same_bounds_and_strict_compressed_envelope(self):
        from pine_replay_checkpoint_segments import _inflate

        source = bytes(range(256)) * 4096
        packed = zlib.compress(source, 3)
        self.assertEqual(_inflate(memoryview(packed), len(source), None),
                         _inflate(memoryview(packed), len(source), lambda: False))
        for compressed, expected in (
            (packed, len(source) - 1), (packed, len(source) + 1),
            (packed[:-1], len(source)), (packed + b"x", len(source)),
            (packed + packed, len(source)), (zlib.compress(source * 2), len(source)),
        ):
            for cancelled in (None, lambda: False):
                with self.subTest(expected=expected, len_wire=len(compressed), cancelled=cancelled),                         self.assertRaises(CheckpointError):
                    _inflate(memoryview(compressed), expected, cancelled)

    def test_verified_record_reads_keep_exact_snapshot_and_cancellation_bound(self):
        import pine_replay_checkpoint_segments as segments
        from pine_replay_checkpoint_codec import decode_graph, encode_graph
        from pine_replay_checkpoint_store import _BLOCK

        rng = Random(47)
        shared = [rng.randrange(1_000_000_000) for _ in range(140_000)]
        base = [shared, shared, 1]
        next_state = [shared, shared, 2]
        with TemporaryDirectory() as tmp, ReplayCheckpointSegmentStore(
                tmp, segment_span=32, binary_payload=True, compact_binary_delta=True) as store:
            store.put(ROUTE, 1, encode_graph(base))
            store.put(ROUTE, 2, encode_graph(next_state))
            self.assertGreater(store.last_put["copied_bytes"], 0)
            pread = os.pread
            events = []
            def short(fd, count, offset):
                events.append(count)
                return pread(fd, min(count, 8191), offset)
            with patch("pine_replay_checkpoint_segments.os.pread", side_effect=short):
                result = decode_graph(store.get(ROUTE, 2))
            self.assertEqual(result, next_state)
            self.assertIs(result[0], result[1])
            self.assertLessEqual(max(events), _BLOCK)
            events.clear()
            with patch("pine_replay_checkpoint_segments.os.pread", side_effect=short):
                with self.assertRaises(CheckpointCancelled):
                    store.get(ROUTE, 2, cancelled=lambda: len(events) >= 8)

            pack, = Path(tmp).glob("*.tlp")
            with pack.open("r+b") as stream:
                stream.seek(-1, os.SEEK_END)
                byte = stream.read(1)
                stream.seek(-1, os.SEEK_END)
                stream.write(bytes([byte[0] ^ 1]))
            with patch.object(segments, "_inflate", wraps=segments._inflate) as unpack:
                with self.assertRaisesRegex(CheckpointError, "unauthenticated"):
                    store.get(ROUTE, 2)
                unpack.assert_not_called()

    def test_writer_reuses_only_the_same_sealed_independent_base(self):
        from pine_replay_checkpoint_segments import _index_base_chunks

        rng = Random(53)
        base = [rng.randrange(1_000_000) for _ in range(9000)]
        changed = base[:]
        changed[1500] = -319
        with TemporaryDirectory() as tmp, ReplayCheckpointSegmentStore(
                tmp, segment_span=64, binary_payload=True) as store:
            with patch("pine_replay_checkpoint_segments._index_base_chunks",
                       wraps=_index_base_chunks) as build:
                store.put(ROUTE, 16, base)
                store.put(ROUTE, 32, changed)
                store.put(ROUTE, 48, base)
                self.assertEqual(build.call_count, 1)
                store.put(ROUTE, 80, base)
                store.put(ROUTE, 96, changed)
                self.assertEqual(build.call_count, 2)
                self.assertEqual(store.get(ROUTE, 32), changed)
                self.assertEqual(store.get(ROUTE, 48), base)
                self.assertEqual(store.get(ROUTE, 96), changed)

    def test_opt_in_compact_partition_keeps_bounds_and_checkpoint_graph_aliases(self):
        from pine_replay_checkpoint_codec import decode_graph, encode_graph
        from pine_replay_checkpoint_delta import _chunks, _delta_against_chunks, _index_base_chunks

        # Four-byte sample words that match the new heuristic. At near
        # maximum raw size no legacy delta limits are widened.
        word = bytes.fromhex("11000040")
        raw = word * ((8 * 1024 * 1024) // len(word))
        bounds = list(_chunks(raw, None, True, compact=True))
        self.assertEqual(bounds[0][0], 0)
        self.assertEqual(bounds[-1][1], len(raw))
        self.assertLessEqual(len(bounds), 32_768)
        self.assertTrue(all(a[1] == b[0] for a, b in zip(bounds, bounds[1:])))
        with self.assertRaises(CheckpointCancelled):
            _index_base_chunks(raw, lambda: True, True, compact=True)
        chunks = _index_base_chunks(raw, None, True, compact=True)
        with self.assertRaises(CheckpointCancelled):
            _delta_against_chunks(chunks, raw, lambda: True, True, compact=True)
        delta, copied = _delta_against_chunks(chunks, raw, None, True, compact=True)
        self.assertEqual(copied, len(raw))
        self.assertEqual(restore_delta(raw, delta, len(raw)), raw)

        rng = Random(73)
        values = [rng.randrange(1_000_000) for _ in range(9000)]
        shared, distinct = [values[:]], [values[:]]
        base = encode_graph([shared, distinct, shared])
        shared[0][2000] = -71
        distinct[0][2000] = -71
        later = encode_graph([shared, distinct, shared])
        settings = {"segment_span": 64, "binary_payload": True}
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointSegmentStore(tmp, compact_binary_delta=True, **settings) as store:
                store.put(ROUTE, 16, base)
                store.put(ROUTE, 32, later)
                for cursor, expected in ((16, base), (32, later)):
                    got = store.get(ROUTE, cursor)
                    self.assertEqual(got, expected)
                    a, b, alias = decode_graph(got)
                    self.assertIs(a, alias)
                    self.assertIsNot(a, b)
                    self.assertEqual(a, b)
            with self.assertRaisesRegex(CheckpointError, "original segment width and codec"):
                ReplayCheckpointSegmentStore(tmp, **settings)
            with ReplayCheckpointSegmentStore(tmp, compact_binary_delta=True, **settings) as store:
                self.assertEqual(store.get(ROUTE, 32), later)

    def test_layout_sweep_visits_exact_anchors_for_nonmultiples(self):
        import json
        from types import SimpleNamespace

        from pine_replay_durable_acceptance import state_sha
        from pine_replay_segment_acceptance import sweep

        bars, script = tuple(bar(i) for i in range(97)), ReplayScript("s", STRAT)
        reference = create(bars, (script,), max_checkpoints=0)
        frame = reference.seek(len(bars))
        expected = state_sha(reference, frame, script.key, ledger=True)
        with TemporaryDirectory() as tmp:
            oracle = Path(tmp) / "oracle.json"
            oracle.write_text(json.dumps({"source_sha": "test", "expected": {"97": expected}}))
            args = SimpleNamespace(oracle=oracle, store=Path(tmp) / "packs",
                                   layout=["18:binary-dense", "32:binary-delta"])
            with patch("pine_replay_segment_acceptance._load_dataset",
                       return_value=(bars, script, "X:A", "1", "test")):
                result = sweep(args)["layouts"]
        for key, cursors in {"18_binary-dense": [18, 36, 54, 72, 90, 97],
                             "32_binary-delta": [32, 64, 96, 97]}.items():
            row = result[key]
            self.assertEqual([r["cursor"] for r in row["trace"]], cursors)
            self.assertEqual(row["retained_anchors"], len(cursors))
            self.assertEqual(row["pack_evictions"], 0)

    def test_delta_rejects_different_authenticated_base_with_same_route_and_cursor(self):
        rng = Random(52)
        base = [rng.randrange(1_000_000) for _ in range(9000)]
        changed = base[:]
        changed[3000] = -777
        with TemporaryDirectory() as tmp, ReplayCheckpointSegmentStore(tmp, segment_span=64) as store:
            from pine_replay_checkpoint_delta import compress
            from pine_replay_checkpoint_segments import _PACK_MAGIC
            import json

            store.put(ROUTE, 16, base)
            store.put(ROUTE, 32, changed)
            self.assertGreater(store.last_put["copied_bytes"], 0)
            path, = Path(tmp).glob("*.tlp")
            prior = path.read_bytes()
            _, offset, length = _ENTRY.unpack_from(prior, _PACK.size + _ENTRY.size)
            genuine_delta = prior[offset:offset + length]
            raw = json.dumps(base[:-1], separators=(",", ":")).encode()
            # Simulate a writer with the device's seal reproducing the same
            # route/cursor but different payload. Per-record HMACs still pass.
            wrong_base = store._seal(ROUTE, 16, 0, len(raw), 0, compress(raw))
            manifest = _PACK.pack(_PACK_MAGIC, bytes.fromhex(ROUTE), 0, 64, 2)
            start = len(manifest) + _ENTRY.size * 2 + 32
            manifest += _ENTRY.pack(16, start, len(wrong_base))
            manifest += _ENTRY.pack(32, start + len(wrong_base), len(genuine_delta))
            path.write_bytes(manifest + store._mac(manifest) + wrong_base + genuine_delta)
            self.assertEqual(store.get(ROUTE, 16), base[:-1])
            with self.assertRaisesRegex(CheckpointError, "base was replaced"):
                store.get(ROUTE, 32)

    def test_corrupt_base_repair_keeps_authenticated_dependents_byte_exact(self):
        for binary in (False, True):
            with self.subTest(binary=binary), TemporaryDirectory() as tmp:
                rng = Random(52)
                base = [rng.randrange(1_000_000) for _ in range(9000)]
                changed = base[:]
                changed[3000] = -777
                config = {"segment_span": 64, "binary_payload": binary}
                with ReplayCheckpointSegmentStore(tmp, **config) as store:
                    store.put(ROUTE, 16, base)
                    store.put(ROUTE, 32, changed)
                    self.assertGreater(store.last_put["copied_bytes"], 0)
                path, = Path(tmp).glob("*.tlp")
                healthy = path.read_bytes()
                _, offset, length = _ENTRY.unpack_from(healthy, _PACK.size)
                damaged = bytearray(healthy)
                damaged[offset + length - 1] ^= 1
                path.write_bytes(damaged)
                with ReplayCheckpointSegmentStore(tmp, **config) as restarted:
                    for cursor in (16, 32):
                        with self.assertRaisesRegex(CheckpointError, "unauthenticated"):
                            restarted.get(ROUTE, cursor)
                    with self.assertRaisesRegex(CheckpointError, "differs"):
                        restarted.put(ROUTE, 16, base[:-1])
                    self.assertEqual(path.read_bytes(), damaged)
                    failure = OSError(errno.ENOSPC, "injected ENOSPC")
                    with (patch("pine_replay_checkpoint_store.os.write", side_effect=failure),
                          patch("pine_replay_checkpoint_store.os.writev", side_effect=failure, create=True)):
                        with self.assertRaises(OSError) as error:
                            restarted.put(ROUTE, 16, base)
                        self.assertEqual(error.exception.errno, errno.ENOSPC)
                    self.assertEqual(path.read_bytes(), damaged)
                    self.assertEqual(restarted.candidates(ROUTE, 64), (32, 16))
                    self.assertEqual(restarted.candidates("a" * 64, 64), ())
                    restarted.put(ROUTE, 16, base)
                    self.assertEqual(path.read_bytes(), healthy)
                with ReplayCheckpointSegmentStore(tmp, **config) as reopened:
                    self.assertEqual(reopened.get(ROUTE, 16), base)
                    self.assertEqual(reopened.get(ROUTE, 32), changed)

    def test_resume_rebuilds_only_corrupt_pack_base_and_reuses_dependents(self):
        scripts = (ReplayScript("indicator", IND), ReplayScript("strategy", STRAT))
        bars = tuple(bar(i) for i in range(512))
        plan = (128, 160, 192, 288, 320, 352)
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointSegmentStore(tmp, segment_span=256, binary_payload=True) as store:
                indexed = create(bars, scripts, checkpoint_store=store, max_checkpoints=0)
                indexed.prepare_index(plan, authorized_through=plan[-1])
            damaged, untouched = sorted(Path(tmp).glob("*.tlp"))
            expected = damaged.read_bytes()
            previous = untouched.stat()
            _, offset, length = _ENTRY.unpack_from(expected, _PACK.size)
            damaged_bytes = bytearray(expected)
            damaged_bytes[offset + length - 1] ^= 1
            damaged.write_bytes(damaged_bytes)
            with ReplayCheckpointSegmentStore(tmp, segment_span=256, binary_payload=True) as store:
                restarted = create(bars, scripts, checkpoint_store=store, max_checkpoints=0)
                self.assertEqual(restarted.prepare_index(plan, authorized_through=plan[-1], resume=True).reused,
                                 len(plan) - 1)
                self.assertEqual(restarted.cursor, 0)
                final = restarted.seek(plan[-1])
                continuous = create(bars, scripts, max_checkpoints=0).seek(plan[-1])
                self.assertEqual(final.processed_bars, 0)
                self.assertEqual(final.scripts, continuous.scripts)
            self.assertEqual(damaged.read_bytes(), expected)
            self.assertEqual(untouched.stat().st_ino, previous.st_ino)
            self.assertEqual(untouched.stat().st_mtime_ns, previous.st_mtime_ns)

    def test_invalid_manifest_cannot_be_repaired_using_untrusted_offsets(self):
        with TemporaryDirectory() as tmp, ReplayCheckpointSegmentStore(tmp, segment_span=32) as store:
            store.put(ROUTE, 8, {"cursor": 8})
            store.put(ROUTE, 16, {"cursor": 16})
            path, = Path(tmp).glob("*.tlp")
            damaged = bytearray(path.read_bytes())
            damaged[_PACK.size + 2 * _ENTRY.size] ^= 1
            path.write_bytes(damaged)
            self.assertEqual(store.candidates(ROUTE, 16), ())
            with self.assertRaisesRegex(CheckpointError, "unauthenticated"):
                store.put(ROUTE, 8, {"cursor": 8})
            self.assertEqual(path.read_bytes(), damaged)

    def test_foreign_format_incompatible_span_and_sparse_retention(self):
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointSegmentStore(tmp, segment_span=10, max_entries=2) as store:
                for x in (1, 2, 11, 12, 21):
                    store.put(ROUTE, x, {"cursor": x})
                self.assertEqual(store.candidates(ROUTE, 100), (21, 12, 11))
                self.assertEqual(store.last_put["evicted_packs"], 1)
            with self.assertRaisesRegex(CheckpointError, "packed"):
                ReplayCheckpointStore(tmp)
            with self.assertRaisesRegex(CheckpointError, "width"):
                ReplayCheckpointSegmentStore(tmp, segment_span=11)
        with TemporaryDirectory() as tmp, ReplayCheckpointStore(tmp):
            with self.assertRaisesRegex(CheckpointError, "legacy"):
                ReplayCheckpointSegmentStore(tmp, segment_span=10)

    def test_enospc_and_interrupted_write_do_not_replace_current_pack(self):
        with TemporaryDirectory() as tmp, ReplayCheckpointSegmentStore(tmp, segment_span=10) as store:
            store.put(ROUTE, 1, {"cursor": 1})
            path, = Path(tmp).glob("*.tlp")
            before = path.read_bytes()
            failure = OSError(errno.ENOSPC, "simulated disk full")
            with (patch("pine_replay_checkpoint_store.os.write", side_effect=failure),
                  patch("pine_replay_checkpoint_store.os.writev", side_effect=failure, create=True)):
                with self.assertRaises(OSError) as error:
                    store.put(ROUTE, 2, {"cursor": 2})
                self.assertEqual(error.exception.errno, errno.ENOSPC)
            self.assertEqual(before, path.read_bytes())
            self.assertFalse(list(Path(tmp).glob(".write.*")))
            # A previously killed worker can leave a staged file. It must
            # not be discoverable as state and the next publish reaps it.
            stage = Path(tmp) / (".write." + "2" * 24)
            stage.touch(mode=0o600)
            self.assertEqual(store.candidates(ROUTE, 10), (1,))
            store.put(ROUTE, 3, {"cursor": 3})
            self.assertFalse(stage.exists())
            self.assertEqual(store.candidates(ROUTE, 10), (3, 1))


    def test_fragmented_pack_keeps_exact_wire_bytes_across_short_writes_and_fallback(self):
        from pine_replay_checkpoint_store import _BLOCK

        rng = Random(46)
        original = [rng.randrange(1_000_000_000) for _ in range(30_000)]
        params = dict(segment_span=64, binary_payload=True, compact_binary_delta=True)
        with (TemporaryDirectory() as a, TemporaryDirectory() as b,
              ReplayCheckpointSegmentStore(a, **params) as ordinary,
              ReplayCheckpointSegmentStore(b, **params) as short):
            # Two stores use the same key so their whole sealed packs, not
            # just the decoded state, can be compared directly.
            short._key = ordinary._key
            write = os.write
            widths = []
            def partial(fd, views):
                widths.append(sum(len(view) for view in views))
                return write(fd, views[0][:max(1, min(17_321, len(views[0])))])
            full_record = []
            for cursor in (4, 8, 32):
                raw = original[:]
                raw[3000] = cursor
                full_record.append(raw)
                ordinary.put(ROUTE, cursor, raw)
                with patch("pine_replay_checkpoint_store.os.writev", side_effect=partial, create=True):
                    short.put(ROUTE, cursor, raw)
            first, = Path(a).glob("*.tlp")
            second, = Path(b).glob("*.tlp")
            self.assertEqual(first.read_bytes(), second.read_bytes())
            self.assertTrue(widths)
            self.assertLessEqual(max(widths), _BLOCK)
            self.assertEqual(short.get(ROUTE, 32), full_record[-1])

            next_state = original[:]
            next_state[3000] = 48
            ordinary.put(ROUTE, 48, next_state)
            with patch("pine_replay_checkpoint_store.os.writev", create=True,
                       side_effect=OSError(errno.ENOSYS, "writev unavailable")):
                short.put(ROUTE, 48, next_state)
            self.assertEqual(first.read_bytes(), second.read_bytes())
            before = second.read_bytes()
            with patch("pine_replay_checkpoint_store.os.writev", return_value=0, create=True):
                with self.assertRaises(OSError) as raised:
                    short.put(ROUTE, 52, next_state)
            self.assertEqual(raised.exception.errno, errno.EIO)
            self.assertEqual(second.read_bytes(), before)
            self.assertFalse(list(Path(b).glob(".write.*")))
            cancelled = False
            def partial_then_cancel(fd, views):
                nonlocal cancelled
                cancelled = True
                return write(fd, views[0][:1])
            with patch("pine_replay_checkpoint_store.os.writev",
                       side_effect=partial_then_cancel, create=True):
                with self.assertRaises(CheckpointCancelled):
                    short.put(ROUTE, 52, next_state, cancelled=lambda: cancelled)
            self.assertEqual(second.read_bytes(), before)
            self.assertFalse(list(Path(b).glob(".write.*")))

    def test_actual_killed_writer_reopens_last_committed_pack(self):
        child = """
import sys
import time
from unittest.mock import patch
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore

def stop_before_publish(*args, **kwargs):
    print("staged", flush=True)
    time.sleep(30)
    raise SystemExit(42)

with ReplayCheckpointSegmentStore(sys.argv[1], segment_span=32) as store:
    with patch("pine_replay_checkpoint_store.os.replace", side_effect=stop_before_publish):
        store.put(sys.argv[2], 2, {"cursor": 2})
"""
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointSegmentStore(tmp, segment_span=32) as store:
                store.put(ROUTE, 1, {"cursor": 1})
            worker = Popen([sys.executable, "-c", child, tmp, ROUTE], cwd=Path(__file__).parent,
                           stdout=PIPE, stderr=PIPE, text=True)
            try:
                # The child is waiting inside the atomic publish hook, with
                # its staged bytes on disk and the lock still held.
                ready, _, _ = select([worker.stdout], [], [], 10)
                self.assertTrue(ready, "checkpoint worker never reached pre-publish")
                self.assertEqual(worker.stdout.readline().strip(), "staged")
                self.assertTrue(list(Path(tmp).glob(".write.*")))
            finally:
                worker.kill()
                worker.communicate(timeout=10)
            self.assertLess(worker.returncode, 0)
            with ReplayCheckpointSegmentStore(tmp, segment_span=32) as store:
                self.assertEqual(store.candidates(ROUTE, 3), (1,))
                self.assertEqual(store.get(ROUTE, 1), {"cursor": 1})
                store.put(ROUTE, 3, {"cursor": 3})
                self.assertEqual(store.candidates(ROUTE, 3), (3, 1))
                self.assertFalse(list(Path(tmp).glob(".write.*")))

    def test_provenance_cursor_cancellation_and_record_corruption(self):
        scripts = (ReplayScript("indicator", IND), ReplayScript("strategy", STRAT))
        bars = tuple(bar(i) for i in range(96))
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointSegmentStore(tmp, segment_span=64) as store:
                continuous = create(bars, scripts, max_checkpoints=0)
                indexed = create(bars, scripts, checkpoint_store=store, max_checkpoints=0)
                expected = {p: continuous.seek(p).scripts for p in (16, 29, 32, 33, 67)}
                progress = []
                indexed.prepare_index((16, 32, 64), authorized_through=64, progress=progress.append)
                self.assertEqual(indexed.cursor, 0)
                self.assertEqual([x.through for x in progress], [16, 32, 64])
                self.assertEqual(indexed.seek(29).scripts, expected[29])
                self.assertEqual(indexed.checkpoint_restore_status, ("disk", 0))
                self.assertEqual(indexed.seek(67).scripts, expected[67])
                self.assertEqual(indexed.seek(33).checkpoint_cursor, 32)
                modified_source = (ReplayScript("indicator", IND+"\n// source changed"), scripts[1])
                modified = create(bars, modified_source, checkpoint_store=store, max_checkpoints=0)
                self.assertEqual(modified.seek(32).processed_bars, 32)
                self.assertNotEqual(modified._provenance_digest(None), indexed._provenance_digest(None))
                route = indexed._provenance_digest(None)
                with self.assertRaises(ReplayCancelled):
                    indexed.prepare_index((1,), authorized_through=64, cancelled=lambda: True)
                self.assertEqual(indexed.cursor, 33)
                pack, = Path(tmp).glob("*.tlp")
                content = bytearray(pack.read_bytes())
                _, pos, amount = _ENTRY.unpack_from(content, _PACK.size + _ENTRY.size)
                content[pos + amount - 1] ^= 0xff
                pack.write_bytes(content)
                with self.assertRaisesRegex(CheckpointError, "unauthenticated"):
                    store.get(route, 32)
                restored = create(bars, scripts, checkpoint_store=store, max_checkpoints=0)
                result = restored.seek(33)
                self.assertEqual(result.scripts, expected[33])
                self.assertEqual(restored.checkpoint_restore_status, ("disk", 1))
                self.assertEqual(result.checkpoint_cursor, 16)


    def test_engine_symbol_and_timeframe_change_invalidate_exact_context(self):
        bars = tuple(bar(i) for i in range(72))
        script = (ReplayScript("indicator", IND),)
        with TemporaryDirectory() as tmp, ReplayCheckpointSegmentStore(tmp, segment_span=32) as store:
            def session(symbol="X:A", timeframe="1"):
                return PineReplaySession(bars, script, symbol=symbol, timeframe=timeframe,
                                         max_checkpoints=0, checkpoint_store=store)

            original = session()
            original.prepare_index((16,), authorized_through=24)
            old_route = original._provenance_digest(None)
            self.assertEqual(session().seek(16).processed_bars, 0)
            for instance in (session(symbol="X:OTHER"), session(timeframe="2")):
                self.assertNotEqual(instance._provenance_digest(None), old_route)
                self.assertEqual(instance.seek(16).processed_bars, 16)
            with patch("pine_replay_checkpoint.runtime_fingerprint", return_value="test-new-engine"):
                instance = session()
                self.assertNotEqual(instance._provenance_digest(None), old_route)
                self.assertEqual(instance.seek(16).processed_bars, 16)

    def test_cancel_crossing_a_manifest_or_json_block(self):
        with TemporaryDirectory() as tmp, ReplayCheckpointSegmentStore(tmp, segment_span=32) as store:
            store.put(ROUTE, 1, {"occupied": "x"*120_000})
            count = 0

            def cancelled():
                nonlocal count
                count += 1
                return count >= 6

            with self.assertRaises(CheckpointCancelled):
                store.get(ROUTE, 1, cancelled=cancelled)
            self.assertEqual(store.get(ROUTE, 1)["occupied"], "x" * 120_000)

    def test_reserved_other_route_never_reuses_cache(self):
        with TemporaryDirectory() as tmp, ReplayCheckpointSegmentStore(tmp, segment_span=64) as store:
            for name in ("1", "2"):
                store.put(name * 64, 10, {"route": name})
            self.assertEqual(store.get("1"*64, 10)["route"], "1")
            self.assertEqual(store.get("2"*64, 10)["route"], "2")


if __name__ == "__main__":
    unittest.main()
