from concurrent.futures import ThreadPoolExecutor
import multiprocessing
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from history_engine.long_job_ledger_prototype import LedgerError, LongJobLedgerPrototype, Policy, Units


KEY = bytes(range(32))  # synthetic public test key
POLICY = Policy("a" * 64, 12, Units(18, 100, 100, 1000), 1080)
ALLOWANCE = Units(6, 20, 20, 100)


def crash_after_reserving(path, old_head, output):
    import os
    ledger = LongJobLedgerPrototype(path, secret=KEY, policy=POLICY, clock_ms=lambda: 1010)
    head, lease = ledger.reserve(expected_head=old_head, end_cursor=6, allowance=ALLOWANCE)
    output.send((head, lease))
    os._exit(71)


class LongJobLedgerPrototypeTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.now = 1000
        self.ledger = self.open()
        self.head = self.ledger.initialize()

    def open(self, *, secret=KEY, policy=POLICY):
        return LongJobLedgerPrototype(self.directory, secret=secret, policy=policy,
                                      clock_ms=lambda: self.now)

    def reserve(self, *, head=None, end=6, allowance=ALLOWANCE):
        return self.ledger.reserve(expected_head=self.head if head is None else head,
                                   end_cursor=end, allowance=allowance)

    def test_atomic_advance_with_stale_writer_and_exact_scope_rejected(self):
        reserved, lease = self.reserve()
        with self.assertRaisesRegex(LedgerError, "stale or rolled-back"):
            self.reserve()
        with self.assertRaisesRegex(LedgerError, "overlapping"):
            self.reserve(head=reserved)
        with self.assertRaisesRegex(LedgerError, "stale or unowned"):
            self.ledger.commit(expected_head=reserved, lease=lease+1, checkpoint_sha256="1"*64)
        committed = self.ledger.commit(expected_head=reserved, lease=lease, checkpoint_sha256="1"*64)
        resumed = self.open().inspect(expected_head=committed)
        self.assertEqual((resumed["cursor"], resumed["checkpoint"]), (6, "1"*64))
        self.assertEqual(resumed["charged"], {"rows": 6, "cpu_ms": 20, "elapsed_ms": 20, "read_bytes": 100})
        wrong = Policy("b"*64, 12, POLICY.budget, POLICY.expires_utc_ms)
        with self.assertRaisesRegex(LedgerError, "scope differs"):
            self.open(policy=wrong).inspect(expected_head=committed)

    def test_abandon_burns_allowance_and_does_not_reset_budget(self):
        head = self.head
        for _ in range(3):
            head, lease = self.reserve(head=head)
            head = self.open().abandon(expected_head=head, lease=lease)
        state = self.open().inspect(expected_head=head)
        self.assertEqual(state["cursor"], 0)
        self.assertIsNone(state["checkpoint"])
        self.assertEqual(state["charged"]["rows"], 18)
        with self.assertRaisesRegex(LedgerError, "cumulative"):
            self.reserve(head=head)

    def test_deadlines_and_clock_regression_cannot_publish_a_checkpoint(self):
        self.now = 1010
        head, lease = self.reserve()
        self.now = 1009
        with self.assertRaisesRegex(LedgerError, "integer"):
            self.ledger.commit(expected_head=head, lease=lease, checkpoint_sha256="c"*64)
        self.now = 1030  # per-reservation tighter deadline
        with self.assertRaisesRegex(LedgerError, "reservation time"):
            self.ledger.commit(expected_head=head, lease=lease, checkpoint_sha256="c"*64)
        self.now = 1080  # expiration is absolute, not renewed by abandonment
        expired = self.ledger.abandon(expected_head=head, lease=lease)
        with self.assertRaisesRegex(LedgerError, "absolute job"):
            self.reserve(head=expired)
        self.assertEqual(self.ledger.inspect(expected_head=expired)["cursor"], 0)

    def test_authentication_and_external_head_detect_tampering_and_rollback(self):
        file = self.directory / "long-job-ledger.json"
        before = file.read_bytes()
        head, _ = self.reserve()
        after = file.read_bytes()
        file.write_bytes(after.replace(b'"cursor":0', b'"cursor":6'))
        with self.assertRaisesRegex(LedgerError, "authentication"):
            self.ledger.inspect(expected_head=head)
        file.write_bytes(before)  # valid HMAC for the old snapshot
        with self.assertRaisesRegex(LedgerError, "rolled-back"):
            self.ledger.inspect(expected_head=head)
        with self.assertRaisesRegex(LedgerError, "authentication"):
            self.open(secret=b"x"*32).inspect(expected_head=self.head)

    def test_reservation_is_durable_across_abrupt_process_exit(self):
        ctx = multiprocessing.get_context("fork")
        parent, child = ctx.Pipe(duplex=False)
        worker = ctx.Process(target=crash_after_reserving, args=(self.directory, self.head, child))
        worker.start()
        child.close()
        try:
            self.assertTrue(parent.poll(5))
            new_head, lease = parent.recv()
        finally:
            parent.close()
            worker.join(5)
            if worker.is_alive():
                worker.kill()
                worker.join()
        self.assertEqual(worker.exitcode, 71)
        self.now = 1020
        retired = self.open().abandon(expected_head=new_head, lease=lease)
        state = self.open().inspect(expected_head=retired)
        self.assertEqual((state["cursor"], state["charged"]["rows"]), (0, 6))

    def test_two_writers_with_same_head_cannot_both_reserve(self):
        def one():
            try:
                return self.open().reserve(expected_head=self.head, end_cursor=6, allowance=ALLOWANCE)
            except LedgerError as exc:
                self.assertIn("stale", str(exc))
                return None
        with ThreadPoolExecutor(max_workers=2) as pool:
            found = [v for v in pool.map(lambda _: one(), range(2)) if v is not None]
        self.assertEqual(len(found), 1)

    def test_checkpoint_never_advances_beyond_scope_and_underfund_is_rejected(self):
        with self.assertRaisesRegex(LedgerError, "underfund"):
            self.reserve(allowance=Units(5, 20, 20, 100))
        with self.assertRaisesRegex(LedgerError, "invalid"):
            self.reserve(end=13)
        with self.assertRaisesRegex(LedgerError, "deadline"):
            self.reserve(allowance=Units(6, 20, 81, 100))
        self.assertEqual(self.ledger.inspect(expected_head=self.head)["charged"]["rows"], 0)
