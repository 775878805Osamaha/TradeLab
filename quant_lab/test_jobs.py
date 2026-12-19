from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, replace
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest

from jobs import JobQueue, StaleLease


class ResearchJobTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.path = Path(self.folder.name) / "jobs.sqlite3"
        self.now = 100.
        self.queue = JobQueue(self.path, clock=lambda: self.now)
        self.dataset = "a" * 64
        self.receipt = "b" * 64
        self.checkpoint = "c" * 64
        self.result = "d" * 64

    def add(self, request_id="run-1", **overrides):
        spec = dict(kind="development", provider="binance", symbol="BTCUSDT",
                    timeframe="1m", input_sha256=self.dataset, receipt_sha256=self.receipt)
        return self.queue.enqueue(request_id, **(spec | overrides))

    def test_enqueue_dedupes_and_refuses_mutated_inputs(self):
        id1 = self.add()
        self.assertEqual(id1, self.add())
        self.assertEqual(len(self.queue.audit(id1)), 1)
        with self.assertRaisesRegex(ValueError, "different research input"):
            self.add(receipt_sha256="e" * 64)
        with self.assertRaisesRegex(ValueError, "different research input"):
            self.add(symbol="ETHUSDT")
        self.assertEqual(self.queue.status(id1)["input_sha256"], self.dataset)
        self.assertNotIn("lease_token", self.queue.status(id1))

    def test_registered_research_only(self):
        for bad in (
            {"kind":"live"}, {"kind":"paper"}, {"kind":"judge"},
            {"kind":"../../script.py"}, {"symbol":"../ETH"},
            {"kind":"breakout", "timeframe":"1h"},
            {"kind":"breakout", "provider":"ctrader"},
            {"timeframe":"0m"}, {"input_sha256":"/tmp/file"},
        ):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                self.add(**bad)
        with self.assertRaises(ValueError):
            self.queue.run_one({"exec": lambda lease: self.result})

    def test_concurrent_worker_claim_is_atomic(self):
        id1 = self.add()
        barrier = threading.Barrier(6)
        def contender():
            q = JobQueue(self.path, clock=lambda: self.now)
            barrier.wait(timeout=5)
            return q.claim()
        with ThreadPoolExecutor(max_workers=6) as workers:
            leases = list(workers.map(lambda _: contender(), range(6)))
        winners = [lease for lease in leases if lease is not None]
        self.assertEqual(len(winners), 1)
        self.assertEqual(winners[0].job_id, id1)
        self.assertEqual(winners[0].generation, 1)
        self.assertEqual([e["event"] for e in self.queue.audit(id1)], ["queued","claimed"])

    def test_restart_recovers_checkpoint_and_rejects_expired_owner(self):
        id1 = self.add()
        first = self.queue.claim(4)
        self.queue.checkpoint(first, self.checkpoint)
        reopened = JobQueue(self.path, clock=lambda: self.now)
        self.assertIsNone(reopened.claim(4))
        self.now += 4
        self.assertTrue(reopened.status(id1)["lease_expired"])
        with self.assertRaises(StaleLease):
            reopened.complete(first, self.result)
        recovered = reopened.claim(4)
        self.assertEqual(recovered.generation, 2)
        self.assertNotEqual(recovered.token, first.token)
        self.assertEqual(recovered.checkpoint_sha256, self.checkpoint)
        for stale_call in (
            lambda: reopened.renew(first), lambda: reopened.fail(first),
            lambda: reopened.checkpoint(first, "e" * 64),
        ):
            with self.assertRaises(StaleLease):
                stale_call()
        reopened.complete(recovered, self.result)
        self.assertEqual(reopened.status(id1)["result_sha256"], self.result)

    def test_stop_persists_and_revokes_publish_authority(self):
        id1 = self.add()
        first = self.queue.claim()
        reopened = JobQueue(self.path, clock=lambda: self.now)
        self.assertTrue(reopened.stop(id1))
        self.assertFalse(reopened.stop(id1))
        self.assertEqual(reopened.status(id1)["state"], "stopped")
        self.assertEqual(self.add(), id1)
        self.assertIsNone(self.queue.claim())
        with self.assertRaises(StaleLease):
            self.queue.complete(first, self.result)

    def test_renew_and_retry_limits(self):
        id1 = self.add(max_attempts=2)
        first = self.queue.claim(4)
        self.now += 2
        renewed = self.queue.renew(first, 10)
        self.assertEqual(renewed.expires_at, 112)
        self.now += 3
        self.assertIsNone(self.queue.claim())
        self.assertEqual(self.queue.fail(renewed), "queued")
        last = self.queue.claim(1)
        self.now += 1
        self.assertIsNone(self.queue.claim())
        self.assertEqual(self.queue.status(id1)["state"], "failed")
        with self.assertRaises(StaleLease):
            self.queue.complete(last, self.result)

    def test_concurrent_completion_retries_are_logically_once_and_survive_restart(self):
        job_id = self.add()
        lease = self.queue.claim(4)
        self.queue.checkpoint(lease, self.checkpoint)
        self.queue.checkpoint(lease, self.checkpoint)
        barrier = threading.Barrier(5)
        def finish(_):
            q = JobQueue(self.path, clock=lambda: self.now)
            barrier.wait(timeout=5)
            q.complete(lease, self.result)
        with ThreadPoolExecutor(max_workers=5) as pool:
            list(pool.map(finish, range(5)))
        self.now += 200
        reopened = JobQueue(self.path, clock=lambda: self.now)
        reopened.complete(lease, self.result)
        self.assertEqual(reopened.status(job_id)["result_sha256"], self.result)
        self.assertEqual([row["event"] for row in reopened.audit(job_id)],
                         ["queued", "claimed", "checkpoint", "completed"])
        with self.assertRaises(StaleLease):
            reopened.complete(lease, "e" * 64)
        with self.assertRaises(StaleLease):
            reopened.complete(replace(lease, token="0" * 32), self.result)
        self.assertNotIn(lease.token, repr(reopened.audit(job_id)))

    def test_process_exit_after_commit_before_ack_survives_reopen_and_retry(self):
        job_id = self.add()
        lease = self.queue.claim(10)
        code = """
import json,os,sys
from jobs import JobQueue,Lease
raw=json.load(sys.stdin)
JobQueue(sys.argv[1],clock=lambda:101.).complete(Lease(**raw["lease"]),raw["digest"])
os._exit(77)
"""
        child = subprocess.run([sys.executable, "-c", code, str(self.path)],
                               cwd=Path(__file__).resolve().parent,
                               input=json.dumps({"lease": asdict(lease), "digest": self.result}),
                               text=True, capture_output=True, timeout=15)
        self.assertEqual(child.returncode, 77, child.stderr)
        self.assertEqual(child.stdout, "")
        self.now += 100
        reopened = JobQueue(self.path, clock=lambda: self.now)
        self.assertEqual(reopened.status(job_id)["state"], "completed")
        reopened.complete(lease, self.result)
        self.assertIsNone(reopened.claim())
        self.assertEqual([event["event"] for event in reopened.audit(job_id)],
                         ["queued","claimed","completed"])

    def test_prior_generation_cannot_ack_retry_after_reassigned_worker_completes(self):
        job_id = self.add()
        stale = self.queue.claim(1)
        self.now += 1
        current = self.queue.claim(4)
        self.assertEqual(stale.job_id, job_id)
        self.queue.complete(current, self.result)
        with self.assertRaises(StaleLease):
            self.queue.complete(stale, self.result)

    def test_worker_callback_outside_db_transaction(self):
        reserved = self.add("leave-for-worker")
        breakout = self.add("run-now", kind="breakout")
        def compute(lease):
            self.assertEqual(lease.job_id, breakout)
            self.assertEqual(lease.input_sha256, self.dataset)
            # The callback can open a different connection while it computes.
            self.queue.checkpoint(lease, self.checkpoint)
            return self.result
        self.assertEqual(self.queue.run_one({"breakout": compute}), breakout)
        self.assertEqual(self.queue.status(breakout)["result_sha256"], self.result)
        self.assertEqual(self.queue.status(reserved)["state"], "queued")
        self.assertIsNone(self.queue.run_one({"breakout": compute}))

    def test_worker_exception_requeues_without_unsafe_audit_text(self):
        run = self.add(max_attempts=1)
        def compute(lease):
            raise RuntimeError("example secret never persist")
        with self.assertRaises(RuntimeError):
            self.queue.run_one({"development": compute})
        self.assertEqual(self.queue.status(run)["state"], "failed")
        self.assertNotIn("secret", repr(self.queue.audit(run)))


if __name__ == "__main__":
    unittest.main()
