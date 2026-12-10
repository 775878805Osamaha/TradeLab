import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from pine_frontend import PineError
from pine_replay_checkpoint_codec import encode_graph
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
import pine_replay_index_inspection as audit
from pine_replay_session import ReplayCancelled
from test_pine_replay_index_host import session


@unittest.skipUnless(sys.platform == "linux" and not hasattr(sys, "getandroidapilevel"),
                     "isolated audit is Linux-host-only")
class ParallelAuditTests(unittest.TestCase):
    def test_checks_hmac_and_graph_preserves_authorized_prefix_and_file_bytes(self):
        with TemporaryDirectory() as folder, ReplayCheckpointSegmentStore(
            folder, segment_span=16, binary_payload=True
        ) as store:
            writer = session(store)
            writer.prepare_index([8, 16, 24, 32], authorized_through=32)
            route = writer._provenance_digest(None)
            # A valid record signature is not a valid state graph.
            store.put(route, 40, encode_graph((999, (), ())))
            bad_mac = Path(folder) / store._name(route, 16)
            data = bytearray(bad_mac.read_bytes())
            data[-1] ^= 1
            bad_mac.write_bytes(data)

            def contents():
                return {p.name: (p.stat().st_ino, p.read_bytes()) for p in Path(folder).glob("*.tlp")}

            before = contents()
            replay = session(store)
            events = []
            self.assertEqual(audit.verify_index(replay, authorized_through=32, workers=3), (4, 1))
            self.assertEqual(audit.verify_index(replay, authorized_through=40, workers=4,
                                                 progress=lambda *row: events.append(row)), (5, 2))
            self.assertEqual(audit.verify_index(replay, authorized_through=40), (5, 2))
            self.assertEqual([checked for checked, _, _ in events], list(range(1, 6)))
            self.assertTrue(all(total == 5 for _, total, _ in events))
            self.assertEqual(events[-1], (5, 5, 2))
            self.assertEqual(replay.cursor, 0)
            self.assertEqual(contents(), before)

    def test_cancel_after_progress_reaps_all_processes(self):
        with TemporaryDirectory() as folder, ReplayCheckpointSegmentStore(
            folder, segment_span=16, binary_payload=True
        ) as store:
            replay = session(store)
            replay.prepare_index([8, 16, 24, 32], authorized_through=32)
            fork = os.fork
            children, events = [], []

            def recording_fork():
                pid = fork()
                if pid > 0:
                    children.append(pid)
                return pid

            with patch.object(audit.os, "fork", side_effect=recording_fork):
                with self.assertRaises(ReplayCancelled):
                    audit.verify_index(replay, authorized_through=32, workers=4,
                                       cancelled=lambda: bool(events),
                                       progress=lambda *row: events.append(row))
            self.assertEqual(len(events), 1)
            self.assertEqual(len(children), 4)
            for child in children:
                with self.assertRaises(ChildProcessError):
                    os.waitpid(child, os.WNOHANG)
            self.assertEqual(replay.cursor, 0)

    def test_unauthorized_worker_types_and_host_rejected(self):
        with TemporaryDirectory() as folder, ReplayCheckpointSegmentStore(
            folder, segment_span=16, binary_payload=True
        ) as store:
            replay = session(store)
            for value in (0, 5, True, 2.0):
                with self.assertRaisesRegex(PineError, "worker count"):
                    audit.verify_index(replay, authorized_through=8, workers=value)
            with patch.object(audit, "active_count", return_value=2):
                with self.assertRaisesRegex(PineError, "single-threaded"):
                    audit.verify_index(replay, authorized_through=8, workers=2)
            with patch.object(audit.os, "listdir", return_value=["11", "12"]):
                with self.assertRaisesRegex(PineError, "single-threaded"):
                    audit.verify_index(replay, authorized_through=8, workers=2)

    def test_worker_bug_does_not_publish_success(self):
        with TemporaryDirectory() as folder, ReplayCheckpointSegmentStore(
            folder, segment_span=16, binary_payload=True
        ) as store:
            replay = session(store)
            replay.prepare_index([8, 16], authorized_through=16)
            with patch.object(audit, "_record_rejected", side_effect=RuntimeError("internal")):
                with self.assertRaisesRegex(PineError, "ended before completing"):
                    audit.verify_index(replay, authorized_through=16, workers=2)
            self.assertEqual(replay.cursor, 0)
