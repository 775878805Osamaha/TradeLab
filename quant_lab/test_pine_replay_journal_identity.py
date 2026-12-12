"""Private journal wire shapes must not encode process-local cache identities."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from pine_drawings import _column_pattern, _event_columns
from pine_replay_checkpoint import capture
from pine_replay_checkpoint_binary import MAGIC, decode_binary, encode_binary
from pine_replay_checkpoint_codec import CheckpointError, decode_graph, encode_graph
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore, _ENTRY, _PACK
from pine_replay_session import ReplayScript
from test_pine_replay_session import bar, create


TABLE_TRACE = """//@version=6
indicator("Private shape regression")
var table t = table.new(position.top_left, 2, 2)
table.cell(t, 0, 0, "value", text_color=color.red, bgcolor=color.white)
table.cell_set_text(t, 0, 0, str.tostring(close))
plot(close)
"""


class ReplayJournalIdentityTests(TestCase):
    def test_resume_regenerates_exact_sealed_base_without_rebinding_other_aliases(self):
        bars = tuple(map(bar, range(160)))
        scripts = (ReplayScript("journal", TABLE_TRACE),)

        def session(store):
            return create(bars, scripts, checkpoint_store=store, max_checkpoints=0)

        with TemporaryDirectory() as tmp:
            actual = (32, 64, 96, 112, 128, 144)
            with ReplayCheckpointSegmentStore(tmp, segment_span=80, binary_payload=True) as store:
                writer = session(store)
                for anchor in actual:
                    writer.seek(anchor)
                    writer.persist_checkpoint()
                    if anchor == 96:
                        expected = encode_binary(capture(anchor, writer._engine, writer._rows),
                                                 store.max_raw_bytes)

            early, late = sorted(Path(tmp).glob("*.tlp"))
            good_early, good_late = early.read_bytes(), late.read_bytes()
            early_inode = early.stat().st_ino
            _, offset, size = _ENTRY.unpack_from(good_late, _PACK.size)
            damaged = bytearray(good_late)
            damaged[offset + size - 1] ^= 1
            late.write_bytes(damaged)
            _column_pattern.cache_clear()
            _event_columns.cache_clear()

            with ReplayCheckpointSegmentStore(tmp, segment_span=80, binary_payload=True) as store:
                restored = session(store)
                route = restored._provenance_digest(None)
                with self.assertRaisesRegex(CheckpointError, "unauthenticated"):
                    store.get(route, 96)
                frame = restored.seek(96)
                self.assertEqual((frame.checkpoint_cursor, frame.processed_bars), (64, 32))
                actual = encode_binary(capture(96, restored._engine, restored._rows), store.max_raw_bytes)
                self.assertEqual(actual, expected)
                restore = session(store)
                progress = restore.prepare_index((96, 112, 128, 144), authorized_through=144, resume=True)
                self.assertEqual(progress.reused, 3)
                self.assertEqual(progress.processed_bars, 32)
                self.assertEqual(restore.cursor, 0)
            self.assertEqual(late.read_bytes(), good_late)
            self.assertEqual(early.read_bytes(), good_early)
            self.assertEqual(early.stat().st_ino, early_inode)

    def test_unrelated_equal_references_retain_identity_and_v1_is_rejected(self):
        a, b = tuple(["style"]), tuple(["style"])
        self.assertIsNot(a, b)
        encoded = encode_binary(encode_graph((a, b, a)), 8192)
        self.assertTrue(encoded.startswith(MAGIC))
        left, right, alias = decode_graph(decode_binary(encoded))
        self.assertEqual(left, right)
        self.assertIsNot(left, right)
        self.assertIs(left, alias)
        with self.assertRaises(CheckpointError):
            decode_binary(b"TLRBN001" + encoded[8:])
