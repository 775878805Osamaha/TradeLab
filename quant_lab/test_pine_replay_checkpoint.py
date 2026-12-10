import hmac
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
import zlib

from pine_graph import PineObject
from pine_replay_checkpoint_codec import CheckpointError, decode_graph, encode_graph
from pine_replay_checkpoint_store import ReplayCheckpointStore, _HEADER, _MAGIC
from pine_replay_session import ReplayCancelled, ReplayScript
from pine_runtime import Bar
from test_pine_replay_session import IND, MIN, REMOTE, STRAT, bar, create


class ReplayDurableTests(unittest.TestCase):
    def setUp(self):
        self.bars = tuple(bar(i) for i in range(96))
        observed = {("X:B", "2"): [bar(i, 2 * MIN) for i in range(48)]}
        self.scripts = (ReplayScript("indicator", IND), ReplayScript("strategy", STRAT),
                        ReplayScript("remote", REMOTE, {"observed_feeds": observed}))

    def session(self, store, bars=None, scripts=None):
        return create(self.bars if bars is None else bars, self.scripts if scripts is None else scripts,
                      checkpoint_store=store, stride=8, max_checkpoints=0)

    def test_reopen_restores_exact_aliased_drawing_strategy_and_observed_prefix(self):
        with TemporaryDirectory() as root:
            with ReplayCheckpointStore(root) as writer:
                a = self.session(writer)
                early = a.seek(61)
                early_shapes = a.drawings("indicator")
                self.assertGreater(a.persist_checkpoint(), 0)
                reference = a.seek(86)
            with ReplayCheckpointStore(root) as reader:
                b = self.session(reader)
                restored = b.seek(61)
                self.assertEqual((restored.processed_bars, restored.checkpoint_cursor), (0, 61))
                self.assertEqual(b.checkpoint_restore_status, ("disk", 0))
                self.assertEqual(restored.scripts, early.scripts)
                self.assertEqual(b.drawings("indicator"), early_shapes)
                self.assertEqual(b.seek(86).scripts, reference.scripts)
                self.assertEqual(b.drawings("indicator"), a.drawings("indicator"))

    def test_corrupted_latest_falls_back_to_previous_without_publishing_invalid_state(self):
        with TemporaryDirectory() as root, ReplayCheckpointStore(root) as store:
            a = self.session(store)
            a.seek(32)
            a.persist_checkpoint()
            expected = a.seek(60).scripts
            a.persist_checkpoint()
            latest = next(Path(root).glob("*.000060.tlc"))
            blob = latest.read_bytes()
            latest.write_bytes(blob[:-1] + bytes([blob[-1] ^ 1]))
            b = self.session(store)
            result = b.seek(60)
            self.assertEqual(b.checkpoint_restore_status, ("disk", 1))
            self.assertEqual((result.checkpoint_cursor, result.processed_bars), (32, 28))
            self.assertEqual(result.scripts, expected)

    def test_complete_dataset_identity_and_no_unread_market_payload(self):
        sentinel = 987654321.125
        bars = self.bars[:-1] + (
            Bar(self.bars[-1].time, self.bars[-1].time_close, sentinel, sentinel, sentinel, sentinel, 1),
        )
        with TemporaryDirectory() as root, ReplayCheckpointStore(root) as store:
            a = self.session(store, bars)
            expected = a.seek(40).scripts
            a.persist_checkpoint()
            doc = store.get(a._provenance, 40)
            self.assertNotIn(str(sentinel), json.dumps(doc))
            b = self.session(store, self.bars)
            frame = b.seek(40)
            self.assertEqual(frame.scripts, expected)
            self.assertEqual(frame.processed_bars, 40)
            self.assertNotEqual(a._provenance, b._provenance)
            self.assertNotEqual(b.checkpoint_restore_status[0], "disk")

    def test_known_inputs_and_replay_route_are_bound(self):
        from pine_feed_context import FeedAvailability, FeedIdentity, RequestContext
        src = """//@version=6
indicator("Bound profile")
d = input.int(3, "Size")
plot(close * d)
"""
        one, two = ReplayScript("i", src), ReplayScript("i", src, {"inputs": {"Size": 5}})
        availability = {FeedIdentity("X:B", 2 * MIN): (FeedAvailability(0, 4 * MIN, "unavailable"),)}
        context = RequestContext("replay", "timeline", "pane", availability)
        other = RequestContext("replay", "another", "pane", availability)
        with TemporaryDirectory() as root, ReplayCheckpointStore(root) as store:
            host = create(self.bars, (one,), checkpoint_store=store, request_context=context)
            first = host.seek(24).scripts
            host.persist_checkpoint()
            for script, route in ((one, other), (two, context)):
                focus = create(self.bars, (script,), checkpoint_store=store, request_context=route)
                result = focus.seek(24)
                self.assertNotEqual(focus._provenance, host._provenance)
                self.assertEqual(result.processed_bars, 24)
                self.assertEqual(result.scripts == first, script is one)
            restored = create(self.bars, (one,), checkpoint_store=store, request_context=context)
            self.assertEqual(restored.seek(24).processed_bars, 0)

    def test_cancelled_save_and_restore_preserve_published_state(self):
        with TemporaryDirectory() as root, ReplayCheckpointStore(root) as store:
            a = self.session(store)
            prior = a.seek(64)
            a.persist_checkpoint()
            path = next(Path(root).glob("*.tlc"))
            contents = path.read_bytes()
            a.seek(65)
            with self.assertRaisesRegex(ReplayCancelled, "save cancelled"):
                a.persist_checkpoint(cancelled=lambda: True)
            self.assertEqual(a.cursor, 65)
            self.assertEqual(list(Path(root).glob("*.tlc")), [path])
            self.assertEqual(path.read_bytes(), contents)
            b = self.session(store)
            checks = 0

            def cancel_mid_restore():
                nonlocal checks
                checks += 1
                return checks == 13

            with self.assertRaisesRegex(ReplayCancelled, "restore cancelled"):
                b.seek(64, cancelled=cancel_mid_restore)
            self.assertEqual(b.cursor, 0)
            self.assertEqual(b.seek(64).scripts, prior.scripts)

    def test_older_seek_never_loads_newer_anchor_and_live_pending_cannot_be_saved(self):
        src = """//@version=6
indicator("shared")
type Cell
    float amount
var Cell owner = Cell.new(0.0)
var array<Cell> aliases = array.new<Cell>()
if barstate.isfirst
    array.push(aliases, owner)
owner.amount := owner.amount + close
alias = array.get(aliases, 0)
plot(alias.amount)
"""
        script = (ReplayScript("shared", src),)
        with TemporaryDirectory() as root, ReplayCheckpointStore(root) as store:
            a = self.session(store, scripts=script)
            expected42 = a.seek(42).scripts
            a.seek(64)
            a.persist_checkpoint()
            expected71 = a.seek(71).scripts
            b = self.session(store, scripts=script)
            early = b.seek(42)
            self.assertEqual(early.processed_bars, 42)
            self.assertEqual(early.scripts, expected42)
            self.assertNotEqual(b.checkpoint_restore_status[0], "disk")
            later = b.seek(71)
            self.assertEqual((later.checkpoint_cursor, later.processed_bars), (64, 7))
            self.assertEqual(later.scripts, expected71)
            b._engine[0][1].pending = self.bars[71]  # simulate provisional host state
            with self.assertRaisesRegex(CheckpointError, "closed causal"):
                b.persist_checkpoint()

    def test_wire_node_types_and_immutable_cycles_reject(self):
        node = PineObject("Sample", {})
        node.fields["parent"] = [node]
        result = decode_graph(encode_graph((node, node)))
        self.assertIs(result[0], result[1])
        self.assertIs(result[0].fields["parent"][0], result[0])
        with self.assertRaisesRegex(CheckpointError, "tag"):
            decode_graph([[0], [["record", "untrusted.module.factory", []]]])
        with self.assertRaisesRegex(CheckpointError, "cycle"):
            decode_graph([[0], [["tuple", [[0]]]]])
        with self.assertRaisesRegex(CheckpointError, "bounds"):
            decode_graph([[1], []])


class ReplayFileStoreTests(unittest.TestCase):
    def test_record_count_retention_and_raw_bound(self):
        route = "c" * 64
        with TemporaryDirectory() as root, ReplayCheckpointStore(
                root, max_entries=2, max_bytes=1024, max_raw_bytes=1024) as store:
            for n in (1, 2, 3):
                store.put(route, n, {"value": n})
            self.assertEqual(store.candidates(route, 3), (3, 2))
            with self.assertRaisesRegex(CheckpointError, "raw payload"):
                store.put(route, 4, {"x": "a" * 2000})
            self.assertEqual(store.candidates(route, 4), (3, 2))
            self.assertFalse(list(Path(root).glob(".write.*")))

    def test_hmac_valid_but_bomb_and_wrong_provenance_are_rejected(self):
        with TemporaryDirectory() as root, ReplayCheckpointStore(root, max_raw_bytes=1024) as store:
            name = Path(root) / f"{'a'*64}.000001.tlc"
            for route, payload, expected, problem in (
                    ("a"*64, b"A" * 25000, 1000, "decompression"),
                    ("b"*64, b"[]", 2, "provenance"),
                    ("a"*64, b"[]", 65535, "bounds"),
                    ("a"*64, b"[" * 18 + b"]" * 18, 36, "nesting"),
                    ("a"*64, b"9" * 22, 22, "integer")):
                zipped = zlib.compress(payload)
                body = _HEADER.pack(_MAGIC, bytes.fromhex(route), 1, expected, len(zipped)) + zipped
                name.write_bytes(body + hmac.digest(store._key, body, "sha256"))
                name.chmod(0o600)
                with self.assertRaisesRegex(CheckpointError, problem):
                    store.get("a" * 64, 1)

    def test_directory_and_entries_cannot_follow_links_or_broaden_mode(self):
        with TemporaryDirectory() as root:
            outside = Path(root) / "outside"
            outside.write_text("untouched")
            bad = Path(root) / "unsafe"
            bad.mkdir(mode=0o755)
            bad.chmod(0o755)
            with self.assertRaisesRegex(CheckpointError, "owner-only"):
                ReplayCheckpointStore(bad)
            valid = Path(root) / "valid"
            with ReplayCheckpointStore(valid) as store:
                name = valid / f"{'a'*64}.000001.tlc"
                name.symlink_to(outside)
                with self.assertRaisesRegex(CheckpointError, "unavailable"):
                    store.get("a"*64, 1)
                self.assertEqual(store.candidates("a"*64, 1), ())
                alias = Path(root) / "linkdir"
                alias.symlink_to(valid, target_is_directory=True)
                with self.assertRaises(OSError):
                    ReplayCheckpointStore(alias)
                self.assertEqual(outside.read_text(), "untouched")
            # A regular file with an extra link is not an owner-local trust root.
            os.link(valid / ".seal", Path(root) / "linked-seal")
            with self.assertRaisesRegex(CheckpointError, "regular file"):
                ReplayCheckpointStore(valid)
