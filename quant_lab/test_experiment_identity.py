from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch

from local_worker import LocalLab
from test_local_worker import sample_for_api
from test_strategy_registry import PINE


class ExperimentIdentityTest(TestCase):
    def test_equal_verified_intents_dedupe_without_binding_execution(self):
        with TemporaryDirectory() as directory:
            path = Path(directory)
            lab = LocalLab(path / "lab")
            csv, manifest = sample_for_api(path)
            first = lab.enqueue_development("first", csv, manifest, 500)
            second = lab.enqueue_development("second", csv, manifest, 500)
            draft = lab.strategy_registry().freeze(
                "draft", PINE, {}, engine_version="v1", author="owner")
            revision = draft["revision_sha256"]
            lab.queue.stop(first)
            a, b = (lab.experiment_identity(revision, job) for job in (first, second))
            self.assertEqual(a["experiment_sha256"], b["experiment_sha256"])
            self.assertEqual((a["seed_job_state"], b["seed_job_state"]), ("stopped", "queued"))
            self.assertEqual(a["status"], "intent_only")
            self.assertNotIn("result_sha256", a)
            self.assertEqual(lab.queue.status(second)["state"], "queued")
            changed = lab.strategy_registry().freeze(
                "draft", PINE, {"length": 2}, engine_version="v1", author="owner",
                expected_parent=revision)
            self.assertNotEqual(a["experiment_sha256"], lab.experiment_identity(
                changed["revision_sha256"], first)["experiment_sha256"])
            with self.assertRaisesRegex(ValueError, "unknown strategy revision"):
                lab.experiment_identity("f"*64, first)
            (lab.root / lab.queue.status(first)["input_sha256"]).write_text("incomplete")
            with self.assertRaisesRegex(ValueError, "integrity"):
                lab.experiment_identity(revision, first)

    def test_durable_deduplication_across_workers_does_not_touch_seed_jobs(self):
        with TemporaryDirectory() as directory:
            path = Path(directory)
            lab = LocalLab(path / "lab")
            csv, manifest = sample_for_api(path)
            jobs = [lab.enqueue_development(f"seed-{i}", csv, manifest, 500) for i in range(4)]
            rev = lab.strategy_registry().freeze(
                "draft", PINE, {}, engine_version="v1", author="owner")["revision_sha256"]
            before = [lab.queue.status(job) for job in jobs]
            with ThreadPoolExecutor(max_workers=4) as workers:
                records = list(workers.map(
                    lambda job: LocalLab(path / "lab").record_development_intent(rev, job), jobs))
            self.assertEqual(len({row["experiment_sha256"] for row in records}), 1)
            self.assertEqual(sum(row["new_record"] for row in records), 1)
            self.assertEqual([lab.queue.status(job) for job in jobs], before)
            for row in records:
                self.assertEqual(row["status"], "intent_only")
                self.assertNotIn("result_sha256", row)
            reopened = LocalLab(path / "lab")
            self.assertFalse(reopened.record_development_intent(rev, jobs[0])["new_record"])
            with sqlite3.connect(lab.queue.path) as db:
                self.assertEqual(db.execute("SELECT count(*) FROM development_intents_v1").fetchone()[0], 1)
            (lab.root / before[0]["input_sha256"]).write_text("unverified")
            with self.assertRaisesRegex(ValueError, "integrity"):
                reopened.record_development_intent(rev, jobs[0])

    def test_local_cap_does_not_prevent_deduplication_or_allow_tampered_metadata(self):
        with TemporaryDirectory() as directory:
            path = Path(directory)
            lab = LocalLab(path / "lab")
            csv, manifest = sample_for_api(path)
            job = lab.enqueue_development("seed", csv, manifest, 500)
            registry = lab.strategy_registry()
            opts = dict(engine_version="v1", author="owner")
            a = registry.freeze("alpha", PINE, {}, **opts)["revision_sha256"]
            b = registry.freeze("beta", PINE, {}, **opts)["revision_sha256"]
            with patch("experiment_identity._MAX_RECORDED_INTENTS", 1):
                self.assertTrue(lab.record_development_intent(a, job)["new_record"])
                self.assertFalse(lab.record_development_intent(a, job)["new_record"])
                with self.assertRaisesRegex(ValueError, "intent quota"):
                    lab.record_development_intent(b, job)
            with sqlite3.connect(lab.queue.path) as db:
                db.execute("UPDATE development_intents_v1 SET strategy_revision_sha256=?", (b,))
            with self.assertRaisesRegex(ValueError, "metadata integrity"):
                lab.record_development_intent(a, job)
            self.assertEqual(lab.queue.status(job)["state"], "queued")
