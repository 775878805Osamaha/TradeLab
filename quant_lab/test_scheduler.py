from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Event
import unittest
from unittest.mock import patch

try:
    from apscheduler.events import EVENT_JOB_EXECUTED
except ImportError as exc:
    raise unittest.SkipTest("Optional scheduler dependencies not installed") from exc

from scheduler import ResearchSchedule
from test_local_worker import sample_for_api

UTC = timezone.utc


class SchedulerTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        parent = Path(tmp.name)
        self.root = parent / "lab"
        self.now = datetime(2025, 12, 9, 20, 59, tzinfo=UTC)
        self.scheduler = ResearchSchedule(self.root, clock=lambda: self.now)
        data, manifest = sample_for_api(parent)
        self.seed = self.scheduler.lab.enqueue_development("fixture-seed", data, manifest, 500)
        self.scheduler.lab.once()

    def register(self, hour=0, grace=300):
        return self.scheduler.register("nightly", self.seed, hour=hour, minute=0, grace=grace)

    def test_aden_night_is_previous_utc_day_and_one_slot(self):
        row = self.register()
        self.assertEqual(row["mode"], "immutable_development_recheck")
        expected = self.now + timedelta(minutes=1)
        self.assertEqual(row["next_due"], int(expected.timestamp()))
        self.assertEqual(self.scheduler.tick(), [])
        self.now = expected
        [job] = self.scheduler.tick()
        self.assertEqual(self.scheduler.tick(), [])
        restart = ResearchSchedule(self.root, clock=lambda: self.now)
        self.assertEqual(restart.tick(), [])
        self.assertEqual(restart.status()[0]["next_due"], int((expected + timedelta(days=1)).timestamp()))
        self.assertEqual(restart.audit("nightly")[0]["job_id"], job)
        self.assertEqual(restart.lab.once(), job)
        self.assertEqual(restart.lab.queue.status(job)["state"], "completed")

    def test_downtime_skips_old_slots_with_bounded_catchup(self):
        self.register(hour="*", grace=90)
        self.now = datetime(2025, 12, 10, 5, 1, tzinfo=UTC)
        [job] = self.scheduler.tick()
        entries = self.scheduler.audit("nightly")
        self.assertEqual([e["event"] for e in entries], ["enqueued", "misfire_skipped"])
        self.assertEqual(entries[0]["slot"], int(self.now.timestamp()) - 60)
        self.now += timedelta(hours=1)
        # A worker not yet available must not create another scheduled job.
        self.assertEqual(self.scheduler.tick(), [])
        self.assertEqual(self.scheduler.audit("nightly")[0]["event"], "prior_job_not_terminal")
        self.assertEqual(self.scheduler.lab.queue.status(job)["state"], "queued")

    def test_two_dispatchers_can_only_emit_one_slot(self):
        self.register(hour="*")
        self.now += timedelta(minutes=1)
        second = ResearchSchedule(self.root, clock=lambda: self.now)
        with ThreadPoolExecutor(2) as pool:
            results = list(pool.map(lambda s: s.tick(), [self.scheduler, second]))
        self.assertEqual(sum(map(len, results)), 1)
        self.assertEqual(len(self.scheduler.audit("nightly")), 1)

    def test_crash_after_queue_commit_recovers_same_request(self):
        self.register()
        self.now += timedelta(minutes=1)
        with patch.object(self.scheduler, "_audit", side_effect=RuntimeError("simulated crash")):
            with self.assertRaises(RuntimeError):
                self.scheduler.tick()
        self.assertEqual(self.scheduler.audit("nightly"), [])
        [job] = ResearchSchedule(self.root, clock=lambda: self.now).tick()
        self.assertEqual([e["event"] for e in self.scheduler.lab.queue.audit(job)], ["queued"])
        self.assertEqual(self.scheduler.tick(), [])

    def test_crash_after_commit_then_missed_slot_does_not_overlap(self):
        self.register(hour="*")
        self.now += timedelta(minutes=1)
        with patch.object(self.scheduler, "_audit", side_effect=RuntimeError("crash")):
            with self.assertRaises(RuntimeError):
                self.scheduler.tick()
        self.now += timedelta(hours=1)
        restart = ResearchSchedule(self.root, clock=lambda: self.now)
        [recovered] = restart.tick()
        events = restart.audit("nightly")
        self.assertEqual([e["event"] for e in events], ["prior_job_not_terminal", "recovered_enqueue"])
        self.assertEqual(events[0]["job_id"], events[1]["job_id"])
        self.assertEqual(recovered, events[0]["job_id"])

    def test_pause_resume_skips_paused_slots_and_plan_cannot_change(self):
        first = self.register()
        self.assertEqual(first, self.register())
        with self.assertRaises(ValueError):
            self.register(hour=1)
        self.scheduler.set_enabled("nightly", False)
        self.now += timedelta(minutes=1)
        self.scheduler.set_enabled("nightly", True)
        self.assertEqual(self.scheduler.tick(), [])
        self.assertEqual(self.scheduler.audit("nightly")[0]["event"], "resumed")

    def test_actual_apscheduler_dispatch_reaches_persistent_queue(self):
        self.register()
        self.now += timedelta(minutes=1)
        triggered = Event()
        outputs = []
        runner = self.scheduler.dispatcher(seconds=1)

        def receive(event):
            outputs.extend(event.retval)
            triggered.set()

        runner.add_listener(receive, EVENT_JOB_EXECUTED)
        runner.start()
        try:
            self.assertTrue(triggered.wait(timeout=5))
        finally:
            runner.shutdown(wait=True)
        self.assertEqual(len(outputs), 1)
        self.assertEqual(self.scheduler.lab.queue.status(outputs[0])["state"], "queued")


if __name__ == "__main__":
    unittest.main()
