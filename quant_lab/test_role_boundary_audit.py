"""Exercise the offline validator with real temporary development receipts."""
import json
import unittest
from unittest.mock import patch

import intent_risk_review
import role_runtime as runtime
import test_intent_backtest as fixture
from pipeline import canonical


class BoundaryAuditTest(unittest.TestCase):
    def setUp(self):
        self.h = fixture.IntentBacktestTest()
        self.h.setUp()
        self.addCleanup(self.h.doCleanups)
        self.lab = self.h.lab
        self.identifier, _ = self.h.freeze()

    def audit(self):
        return runtime.audit_boundaries(self.lab, self.identifier)

    def test_cli_reopens_read_only_and_does_not_relabel_development_as_holdout(self):
        with self.assertRaises(ValueError):
            self.audit()
        before = runtime.run(self.lab, self.identifier)
        with patch("role_runtime.load_verified_record", side_effect=AssertionError("data load")), \
                patch("intent_validation.run_backtest", side_effect=AssertionError("rerun")), \
                patch.object(self.lab, "put", side_effect=AssertionError("write")):
            report = self.audit()
        self.assertEqual(json.loads(self.h.invoke("audit-research-boundaries", self.identifier).stdout),
                         report)
        self.assertEqual(report["role"], "independent_validator")
        self.assertEqual(report["timeline_terminal_sha256"], before["stages"][-1]["evidence_sha256"])
        self.assertEqual([report[k] for k in ("bars", "context_bars", "embargo_bars", "evaluation_bars")],
                         [400, 200, 5, 195])
        self.assertEqual(report["evaluation_open_ms"], 1735689600000 + 205 * 60000)
        self.assertEqual(report["evaluation_end_ms"], 1735689600000 + 400 * 60000)
        self.assertEqual(report["risk_state"], "review_absent_blocked")
        self.assertIsNone(report["risk_evidence_sha256"])
        self.assertFalse(any(report[k] for k in ("independent_holdout", "qualification",
                                                "paper_eligible", "risk_approval", "execution_allowed")))
        self.assertEqual(report["selection_warning"], "full_development_already_available_not_out_of_sample")
        self.assertIsNone(intent_risk_review.review(self.lab, self.identifier))
        self.assertEqual(self.lab.queue.status(self.h.job)["state"], "queued")
        self.assertEqual(runtime.read(self.lab, self.identifier), before)

    def test_risk_review_is_preserved_and_damaged_evidence_never_becomes_absence(self):
        runtime.run(self.lab, self.identifier)
        prior = intent_risk_review.review(self.lab, self.identifier, persist=True)
        audit = self.audit()
        self.assertEqual(audit["risk_state"], "recorded_veto")
        self.assertEqual(audit["risk_evidence_sha256"], prior["sha256"])
        self.assertFalse(audit["risk_approval"] or audit["execution_allowed"])
        self.assertEqual(intent_risk_review.review(self.lab, self.identifier), prior)
        (self.h.root / prior["sha256"]).write_bytes(b"damaged-test-evidence")
        with self.assertRaises(ValueError):
            self.audit()

    def test_relinked_consistent_hashes_still_require_matching_geometry_and_source(self):
        terminal = runtime.run(self.lab, self.identifier)["stages"][-1]
        checkpoint = json.loads(self.lab.get(terminal["evidence_sha256"]))
        original = self.lab.get(checkpoint["adapter_sha256"])
        for key, value in [
            ("evaluation_open_ms", 1735701900001), ("evaluation_end_ms", 1735713599999),
            ("prior_context_range", [False, 200]), ("embargo_range", [200, 204]),
            ("evaluation_range", [204, 400]), ("strategy_revision_sha256", "0" * 64),
            ("development_data_sha256", "0" * 64), ("result.bars", 195.0),
            ("result.source_sha256", "0" * 64), ("result.input_sha256", "0" * 64),
            ("selection_warning", "independent"), ("independent_holdout", True),
        ]:
            with self.subTest(key=key):
                changed = json.loads(original)
                if key.startswith("result."):
                    changed["result"][key.split(".")[1]] = value
                else:
                    changed[key] = value
                digest = self.lab.put(canonical(changed).encode())
                phase = self.lab.put(canonical(dict(checkpoint, adapter_sha256=digest)).encode())
                with self.lab.queue._transaction() as db:
                    db.execute("UPDATE intent_forward_v1 SET report_sha256=? "
                               "WHERE experiment_sha256=?", (digest, self.identifier))
                    db.execute("UPDATE local_role_steps_v1 SET digest=? WHERE intent=? AND phase=3",
                               (phase, self.identifier))
                with self.assertRaisesRegex(ValueError, "boundary evidence"):
                    self.audit()

    def test_refuses_rejected_program_without_exposing_supplied_identifier(self):
        row = self.lab.strategy_registry().freeze(
            "boundary-rejected", fixture.STRATEGY + "\nplot(unknown_fixture_identifier)\n",
            {}, author="local-author", engine_version="test")
        identifier = self.lab.record_development_intent(row["revision_sha256"],
                                                        self.h.job)["experiment_sha256"]
        self.assertEqual(runtime.run(self.lab, identifier)["state"], "rejected")
        reply = self.h.invoke("audit-research-boundaries", identifier)
        self.assertNotEqual(reply.returncode, 0)
        self.assertEqual(reply.stdout, "")
        self.assertNotIn(identifier, reply.stderr)
        self.assertNotIn("Traceback", reply.stderr)

    def test_read_error_is_fail_closed(self):
        runtime.run(self.lab, self.identifier)
        with patch("intent_risk_review.review", side_effect=OSError("private-path")):
            with self.assertRaisesRegex(ValueError, "^development boundary evidence unavailable or inconsistent$"):
                self.audit()


if __name__ == "__main__":
    unittest.main()
