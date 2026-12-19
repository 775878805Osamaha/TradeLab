"""Host-only synthetic fixtures. No APK, private deck, or Android device."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from pine_replay_checkpoint_codec import CheckpointError
from pine_replay_session import ReplayCancelled
from .full_context_synthetic import (
    BYTES_PER_PACK, MAX_ROWS, PACK_LIMIT, STRIDE, TOTAL_LIMIT,
    SyntheticFullReplayHost, SyntheticScope, operator_approval,
)

KEY = bytes.fromhex("45" * 32)  # deterministic synthetic test only


class SyntheticFullContextTests(unittest.TestCase):
    def setUp(self):
        tmp = self.enterContext(TemporaryDirectory())
        self.home = Path(tmp) / "packs"

    def attach(self, scope=None, key=KEY):
        scope = scope or SyntheticScope()
        host = SyntheticFullReplayHost(home=self.home, scope=scope, key=key)
        lease = host.open(operator_approval(scope, key))
        self.addCleanup(host.close, lease)
        return host, lease

    def test_full_shape_and_disk_budget_stay_fixed(self):
        scope = SyntheticScope(MAX_ROWS)
        self.assertEqual((MAX_ROWS, STRIDE, scope.span, len(scope.targets), scope.targets[-1]),
                         (11481, 18, 479, 638, 11481))
        host, _ = self.attach()
        self.assertEqual((host._store.max_bytes, host._store.max_entries, host._store.max_file_bytes),
                         (TOTAL_LIMIT, PACK_LIMIT, BYTES_PER_PACK))
        self.assertEqual((TOTAL_LIMIT, PACK_LIMIT, BYTES_PER_PACK), (64 << 20, 24, 8 << 20))

    def test_hmac_and_feeds_bind_before_opening_store(self):
        plain = SyntheticScope()
        approval = operator_approval(plain, KEY)
        for invalid_scope, key, proof in (
            (SyntheticScope(peer_shift=1), KEY, approval),
            (SyntheticScope(panel_revision=2), KEY, approval),
            (SyntheticScope(through=100), KEY, approval),
            (plain, bytes(32), approval),
            (plain, KEY, approval[:-1] + bytes((approval[-1] ^ 1,))),
        ):
            with self.subTest(scope=invalid_scope, key_ok=key == KEY):
                candidate = SyntheticFullReplayHost(home=self.home, scope=invalid_scope, key=key)
                with self.assertRaisesRegex(ValueError, "approval"):
                    candidate.open(proof)
                self.assertFalse(self.home.exists())

    def test_scope_and_pack_seal_conflicts_do_not_replace_existing_packs(self):
        scope = SyntheticScope()
        host = SyntheticFullReplayHost(home=self.home, scope=scope, key=KEY)
        permit = operator_approval(scope, KEY)
        lease = host.open(permit)
        host.prepare(lease)
        host.close(lease)
        snapshots = {p.name: p.read_bytes() for p in self.home.glob("*.tlp")}
        for conflict, key in ((SyntheticScope(peer_shift=1), KEY), (scope, bytes(32))):
            other = SyntheticFullReplayHost(home=self.home, scope=conflict, key=key)
            with self.assertRaisesRegex(CheckpointError, "scope conflict"):
                other.open(operator_approval(conflict, key))
        (self.home / ".seal").write_bytes(bytes(32))
        with self.assertRaisesRegex(CheckpointError, "scope conflict"):
            host.open(permit)
        self.assertEqual({p.name: p.read_bytes() for p in self.home.glob("*.tlp")}, snapshots)

    def test_wrong_equal_count_is_not_a_complete_plan(self):
        host, lease = self.attach()
        host.prepare(lease)
        # Trusted synthetic test setup: replace a legal plan anchor with a
        # different legally signed, causally computed anchor of this route.
        approved_terminal = host._store._name(host._route, 144)
        (self.home / approved_terminal).unlink()
        host._session.seek(19)
        host._session.persist_checkpoint()
        self.assertEqual(host.audit(lease), {"checked": 8, "rejected": 0, "complete": False})

    def test_cancel_resume_counts_only_and_existing_cursor_unchanged(self):
        host, lease = self.attach()
        host.seek(lease, 9)
        events = []
        with self.assertRaises(ReplayCancelled):
            host.prepare(lease, progress=events.append, cancelled=lambda: len(events) == 2)
        self.assertEqual(events, [{"saved": 1, "requested": 8}, {"saved": 2, "requested": 8}])
        self.assertEqual(host.audit(lease), {"checked": 2, "rejected": 0, "complete": False})
        self.assertEqual(host._session.cursor, 9)
        with self.assertRaises(ReplayCancelled):
            host.seek(lease, 16, cancelled=lambda: True)
        self.assertEqual(host._session.cursor, 9)
        self.assertEqual(host.prepare(lease), {"saved": 8, "requested": 8})
        self.assertEqual(host.audit(lease), {"checked": 8, "rejected": 0, "complete": True})
        self.assertEqual(host._session.cursor, 9)

    def test_disk_reopen_and_corruption_fall_back_to_identical_causal_values(self):
        scope = SyntheticScope()
        permit = operator_approval(scope, KEY)
        host = SyntheticFullReplayHost(home=self.home, scope=scope, key=KEY)
        old = host.open(permit)
        host.prepare(old)
        expected = host.seek(old, 144)
        self.assertEqual(expected["restore_tier"], "disk")
        host.close(old)
        lease = host.open(permit)
        self.addCleanup(host.close, lease)
        with self.assertRaisesRegex(ValueError, "stale"):
            host.seek(old, 1)
        self.assertEqual(host.seek(lease, 144), expected)
        host.seek(lease, 0)
        corrupt = self.home / host._store._name(host._route, 144)
        packet = bytearray(corrupt.read_bytes())
        packet[-1] ^= 1
        corrupt.write_bytes(packet)
        self.assertEqual(host.audit(lease), {"checked": 8, "rejected": 1, "complete": False})
        recovered = host.seek(lease, 144)
        self.assertGreater(recovered["rejected_anchors"], 0)
        for field in ("cursor", "rows", "synthetic_plot"):
            self.assertEqual(recovered[field], expected[field])

    def test_future_feed_and_bar_changes_are_invisible_before_reveal(self):
        a, a_lease = self.attach(SyntheticScope(through=96, future_after=50))
        a.prepare(a_lease)
        prefix_a = a.seek(a_lease, 36)
        with self.assertRaises(ValueError):
            a.seek(a_lease, 97)
        self.assertEqual(a.seek(a_lease, 0)["rows"], [])
        self.home = self.home.with_name("other-synthetic-packs")
        b, b_lease = self.attach(SyntheticScope(through=96, future_after=50, future_shift=1000))
        b.prepare(b_lease)
        prefix_b = b.seek(b_lease, 36)
        self.assertNotEqual(a._route, b._route)
        self.assertEqual(prefix_a, prefix_b)
        self.assertEqual(len(prefix_b["rows"]), 36)
        self.assertTrue(all(row[0] < 36 * 60000 for row in prefix_b["rows"]))
        self.assertNotEqual(a.seek(a_lease, 72)["synthetic_plot"],
                            b.seek(b_lease, 72)["synthetic_plot"])

    def test_progress_cannot_reenter_host_or_open_other_lease(self):
        host, lease = self.attach()
        with self.assertRaisesRegex(RuntimeError, "lease already active"):
            host.open(operator_approval(SyntheticScope(), KEY))

        def attempt_reentry(_):
            with self.assertRaisesRegex(RuntimeError, "busy"):
                host.seek(lease, 5)

        host.prepare(lease, progress=attempt_reentry)
        self.assertTrue(host.audit(lease)["complete"])
        self.assertEqual(host._session.cursor, 0)
