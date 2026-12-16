from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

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
