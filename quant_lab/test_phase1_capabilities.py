from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from access_policy import READ_GRANTS
from local_worker import LocalLab
from test_local_worker import sample_for_api


class Phase1CapabilitiesTest(TestCase):
    def test_deterministic_projection_and_real_trusted_job_observation(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            csv, manifest = sample_for_api(root)
            lab = LocalLab(root / "lab")
            job = lab.enqueue_development("seed", csv, manifest, 500)
            before = lab.phase1_capabilities()
            self.assertEqual(before, lab.phase1_capabilities())
            self.assertEqual(len(before["roles"]), 7)
            self.assertEqual([row["role"] for row in before["roles"]], [
                "chief_of_staff", "market_scout", "strategy_researcher",
                "independent_validator", "portfolio_manager", "risk_officer", "execution_trader",
            ])
            self.assertFalse(before["paper_execution_enabled"])

            lease = lab.queue.claim()
            report = lab.phase1_capabilities(seed_job_id=job)
            roles = {row["role"]: row for row in report["roles"]}
            for role, row in roles.items():
                self.assertEqual(row["read_capabilities"], sorted(READ_GRANTS[role]))
                self.assertFalse(row["validation_enabled"])
                self.assertFalse(row["execution_enabled"])
                self.assertEqual(row["runtime_status"], "not_observed")
                expected = ({"kind": "development", "state": "running"}
                            if "jobs:read" in READ_GRANTS[role] else None)
                self.assertEqual(row["job_observation"], expected)
            self.assertFalse(report["paper_execution_enabled"])
            lab.queue.stop(lease.job_id)
            stopped = lab.phase1_capabilities(seed_job_id=job)
            self.assertEqual(stopped["roles"][0]["job_observation"]["state"], "stopped")
            with self.assertRaisesRegex(ValueError, "known development"):
                lab.phase1_capabilities(seed_job_id="f"*64)
