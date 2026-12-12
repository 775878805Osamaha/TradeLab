from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from pine_replay_index_inspection import inspect_index, verify_index
from pine_replay_session import ReplayCancelled
from runtime_probe.replay_worker import ReplayProtocol
from test_pine_replay_index_host import session


class LazyIndexTests(unittest.TestCase):
    def test_reopen_authenticates_directories_without_restoring_or_advancing(self):
        with tempfile.TemporaryDirectory() as d:
            with ReplayCheckpointSegmentStore(d, segment_span=16, binary_payload=True) as store:
                session(store).prepare_index([8, 16, 24, 32], authorized_through=32)
            before = {p.name: (p.stat().st_ino, p.read_bytes()) for p in Path(d).glob("*.tlp")}
            with ReplayCheckpointSegmentStore(d, segment_span=16, binary_payload=True) as store:
                replay = session(store)
                with patch.object(store, "_read_record", side_effect=AssertionError("unexpected state read")):
                    self.assertEqual(inspect_index(replay, authorized_through=32), 4)
                    self.assertEqual(inspect_index(replay, authorized_through=23), 2)
                    self.assertEqual(replay.cursor, 0)
                # The count did not warm any trusted graph or pre-move the viewport.
                self.assertEqual(verify_index(replay, authorized_through=32), (4, 0))
                self.assertEqual(replay.cursor, 0)
                self.assertEqual(replay.seek(24).scripts, session().seek(24).scripts)
            after = {p.name: (p.stat().st_ino, p.read_bytes()) for p in Path(d).glob("*.tlp")}
            self.assertEqual(before, after)

    def test_authenticated_manifest_does_not_admit_corrupt_record(self):
        with tempfile.TemporaryDirectory() as d, ReplayCheckpointSegmentStore(
            d, segment_span=16, binary_payload=True
        ) as store:
            replay = session(store)
            replay.prepare_index([8, 16], authorized_through=16)
            pack, = Path(d).glob("*.tlp")
            damaged = bytearray(pack.read_bytes())
            damaged[-1] ^= 1  # Damage only the independently authenticated second record.
            pack.write_bytes(damaged)
            self.assertEqual(inspect_index(replay, authorized_through=16), 2)
            self.assertEqual(verify_index(replay, authorized_through=16), (2, 1))
            self.assertEqual(replay.cursor, 0)
            landed = replay.seek(16)
            self.assertEqual(landed.scripts, session().seek(16).scripts)
            self.assertEqual(landed.checkpoint_cursor, 8)
            self.assertEqual(replay.checkpoint_restore_status, ("disk", 1))
            self.assertEqual(pack.read_bytes(), damaged)
            self.assertEqual(session(store).seek(7).processed_bars, 7)

    def test_tampered_pack_manifest_is_never_counted(self):
        with tempfile.TemporaryDirectory() as d, ReplayCheckpointSegmentStore(
            d, segment_span=16, binary_payload=True
        ) as store:
            replay = session(store)
            replay.prepare_index([8, 16], authorized_through=16)
            pack, = Path(d).glob("*.tlp")
            damaged = bytearray(pack.read_bytes())
            damaged[52] ^= 1
            pack.write_bytes(damaged)
            self.assertEqual(inspect_index(replay, authorized_through=16), 0)
            self.assertEqual(replay.seek(16).processed_bars, 16)

    def test_verification_is_cancellable_and_wire_is_host_fenced(self):
        with tempfile.TemporaryDirectory() as d, ReplayCheckpointSegmentStore(
            d, segment_span=16, binary_payload=True
        ) as store:
            replay = session(store)
            replay.prepare_index([8, 16], authorized_through=16)
            with self.assertRaises(ReplayCancelled):
                inspect_index(replay, authorized_through=16, cancelled=lambda: True)
            updates = []
            with self.assertRaises(ReplayCancelled):
                verify_index(replay, authorized_through=16, cancelled=lambda: bool(updates),
                                    progress=lambda *state: updates.append(state))
            self.assertEqual(updates, [(1, 2, 0)])
            self.assertEqual(replay.cursor, 0)
            request = {"version": 1, "generation": 0, "command": "inspect_index"}
            for route, accepted in [(None, False), ("0"*64, False),
                                    (replay._provenance_digest(None), True)]:
                protocol = ReplayProtocol(checkpoint_store=store,
                                          index_authorization=None if route is None else (route, 8))
                protocol.session = replay
                reply = protocol.handle(request)
                self.assertEqual(reply["ok"], accepted)
                if accepted:
                    self.assertEqual(reply["authenticated_index_candidates"], 1)
                    self.assertEqual(reply["cursor"], 0)
                    self.assertNotIn("frame", reply)
                    self.assertFalse(protocol.handle(request | {"generation": 1})["ok"])


    def test_wire_audit_rejects_tampered_state_without_publishing_or_repairing_it(self):
        with tempfile.TemporaryDirectory() as d, ReplayCheckpointSegmentStore(
            d, segment_span=16, binary_payload=True
        ) as store:
            replay = session(store)
            replay.prepare_index([8, 16, 24], authorized_through=24)
            first = sorted(Path(d).glob("*.tlp"))[0]
            damaged = bytearray(first.read_bytes())
            damaged[-1] ^= 1
            first.write_bytes(damaged)
            request = {"version": 1, "generation": 0, "command": "verify_index"}
            for authorization in (None, ("0" * 64, 16)):
                protocol = ReplayProtocol(checkpoint_store=store, index_authorization=authorization)
                protocol.session = replay
                events = []
                self.assertFalse(protocol.handle(request, progress=events.append)["ok"])
                self.assertEqual(events, [])
            protocol = ReplayProtocol(checkpoint_store=store,
                                      index_authorization=(replay._provenance_digest(None), 16))
            protocol.session = replay
            for invalid in (request | {"targets": [24]}, request | {"generation": 1}):
                self.assertFalse(protocol.handle(invalid)["ok"])
            events = []
            reply = protocol.handle(request, progress=events.append)
            self.assertTrue(reply["ok"])
            self.assertEqual(reply["index_audit"], {"checked": 2, "rejected": 1})
            self.assertEqual(reply["cursor"], 0)
            self.assertNotIn("frame", reply)
            self.assertNotIn("drawings", reply)
            self.assertEqual(events, [
                {"version": 1, "event": "index_audit_progress", "generation": 0,
                 "checked": count, "total": 2, "rejected": count - 1} for count in (1, 2)])
            self.assertEqual(first.read_bytes(), damaged)
            events.clear()
            cancelled = protocol.handle(request, progress=events.append, cancelled=lambda: bool(events))
            self.assertFalse(cancelled["ok"])
            self.assertEqual(cancelled["error"]["type"], "ReplayCancelled")
            self.assertNotIn("index_audit", cancelled)
            self.assertEqual(replay.cursor, 0)
