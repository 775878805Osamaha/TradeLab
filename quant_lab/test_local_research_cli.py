"""Owner-local research commands over real metadata; no workers run."""
import json
import os
from pathlib import Path
import subprocess
import sys
import unittest

from test_local_worker import sample_for_api
from test_strategy_registry import PINE, StrategyRegistryTest


class LocalResearchCliTest(unittest.TestCase):
    def setUp(self):
        StrategyRegistryTest.setUp(self)

    def invoke(self, *args):
        module = Path(__file__).resolve().with_name("local_worker.py")
        env = dict(os.environ)
        env.pop("PYTHONPATH", None)
        return subprocess.run(
            [sys.executable, str(module), "--root", str(self.root), *args],
            cwd=module.parent.parent, env=env, check=False,
            text=True, capture_output=True, timeout=10,
        )

    def test_lineage_from_reopened_registry_does_not_print_source_or_settings(self):
        opts = dict(author="private-author", engine_version="private-engine")
        first = self.registry.freeze("alpha", PINE, {}, **opts)
        second = self.registry.freeze(
            "alpha", PINE.replace("offline draft", "عنوان داخلي"),
            {"label": "private-setting"}, expected_parent=first["revision_sha256"], **opts)
        proc = self.invoke("strategy-lineage", "alpha")
        self.assertEqual((proc.returncode, proc.stderr), (0, ""))
        result = json.loads(proc.stdout)
        self.assertEqual(result["scope"], "local_draft_revision_metadata")
        self.assertEqual([r["version"] for r in result["revisions"]], [1, 2])
        self.assertEqual(result["revisions"][1], {
            key: second[key] for key in ("version", "state", "revision_sha256",
                                          "source_sha256", "parent_sha256")
        })
        for text in ("private-", "عنوان داخلي", "strategy(", str(self.root)):
            self.assertNotIn(text, proc.stdout)
        self.assertIsNone(self.lab.once())

    def test_roles_exposes_no_execution_or_runtime_claim(self):
        proc = self.invoke("research-roles")
        self.assertEqual((proc.returncode, proc.stderr), (0, ""))
        result = json.loads(proc.stdout)
        self.assertEqual(len(result["roles"]), 7)
        self.assertFalse(result["paper_execution_enabled"])
        self.assertTrue(all(r["runtime_status"] == "not_observed"
                            and not r["execution_enabled"]
                            for r in result["roles"]))
        self.assertIsNone(self.lab.once())

    def test_invalid_identifiers_are_not_echoed(self):
        for args in (("strategy-lineage", "Private/IDENTIFIER"),
                     ("research-roles", "--seed-job-id", "Private/IDENTIFIER")):
            proc = self.invoke(*args)
            self.assertEqual(proc.returncode, 2)
            self.assertEqual(proc.stdout, "")
            self.assertIn("local research metadata unavailable", proc.stderr)
            self.assertNotIn("Private/IDENTIFIER", proc.stderr)


    def test_draft_compile_uses_real_engine_and_redacts_rejected_source(self):
        opts = dict(author="owner", engine_version="local-v1")
        source = '//@version=5\nindicator("owner label")\nplot(close)\n'
        indicator = self.registry.freeze("indicator", source, {}, **opts)
        strategy = self.registry.freeze("strategy", PINE, {}, **opts)
        rejected = self.registry.freeze(
            "rejected", PINE + "plot(owner_private_identifier)\n", {}, **opts)
        for row, kind, version in ((indicator, "indicator", 5), (strategy, "strategy", 6)):
            r = self.invoke("verify-draft", row["revision_sha256"])
            self.assertEqual((r.returncode, r.stderr), (0, ""))
            proof = json.loads(r.stdout)
            self.assertEqual((proof["script_kind"], proof["pine_version"],
                              proof["outcome"], proof["executed"], proof["state"]),
                             (kind, version, "accepted", False, "DRAFT"))
            self.assertEqual(proof["source_sha256"], row["source_sha256"])
            self.assertNotIn("owner label", r.stdout)
            self.assertEqual(self.registry.get(row["revision_sha256"]), row)
        r = self.invoke("verify-draft", rejected["revision_sha256"])
        self.assertEqual((r.returncode, r.stderr), (0, ""))
        proof = json.loads(r.stdout)
        self.assertEqual((proof["outcome"], proof["script_kind"]), ("rejected", None))
        self.assertEqual(proof["diagnostics"], [
            {"code": "compiler_reject", "line": 4, "column": 6}
        ])
        self.assertNotIn("owner_private_identifier", r.stdout)
        self.assertIsNone(self.lab.once())

    def test_verify_draft_missing_artifact_reports_no_local_path(self):
        row = self.registry.freeze("strategy", PINE, {},
                                   author="owner", engine_version="local-v1")
        (self.root / row["source_sha256"]).unlink()
        r = self.invoke("verify-draft", row["revision_sha256"])
        self.assertEqual((r.returncode, r.stdout), (2, ""))
        self.assertNotIn(str(self.root), r.stderr)
        self.assertNotIn(row["source_sha256"], r.stderr)

    def test_reads_persistent_intent_without_promoting_or_opening_artifacts(self):
        unknown = self.invoke("read-intent", "e" * 64)
        self.assertEqual((unknown.returncode, unknown.stdout), (2, ""))
        csv, manifest = sample_for_api(self.root.parent)
        job = self.lab.enqueue_development("dev", csv, manifest, 500)
        row = self.registry.freeze("strategy", PINE, {},
                                   author="owner", engine_version="local-v1")
        record = self.lab.record_development_intent(row["revision_sha256"], job)
        (self.root / record["development_data_sha256"]).unlink()
        r = self.invoke("read-intent", record["experiment_sha256"])
        self.assertEqual((r.returncode, r.stderr), (0, ""))
        found = json.loads(r.stdout)
        self.assertEqual(found["status"], "intent_only")
        self.assertFalse(found["artifacts_rechecked"])
        self.assertTrue(found["recorded"])
        for key in ("seed_job_id", "seed_job_state", "result_sha256", "new_record"):
            self.assertNotIn(key, found)
        self.assertEqual(self.lab.queue.status(job)["state"], "queued")


    def test_records_verified_intent_twice_but_never_enqueues_a_draft(self):
        csv, manifest = sample_for_api(self.root.parent)
        job = self.lab.enqueue_development("private-request", csv, manifest, 500)
        before_job = self.lab.queue.status(job)
        row = self.registry.freeze("strategy", PINE, {"source_hint": "private-setting"},
                                   author="private-owner", engine_version="local-v1")
        args = ("record-intent", row["revision_sha256"], job)
        proc = self.invoke(*args)
        self.assertEqual((proc.returncode, proc.stderr), (0, ""))
        proof = json.loads(proc.stdout)
        self.assertEqual(proof["status"], "intent_only")
        self.assertTrue(proof["recorded"])
        self.assertTrue(proof["new_record"])
        self.assertTrue(proof["artifacts_rechecked"])
        self.assertFalse(proof["executed"])
        self.assertEqual(proof["strategy_revision_sha256"], row["revision_sha256"])
        for hidden in (job, "private-", "strategy(", str(self.root)):
            self.assertNotIn(hidden, proc.stdout)
        repeated = self.invoke(*args)
        self.assertEqual((repeated.returncode, repeated.stderr), (0, ""))
        self.assertEqual(json.loads(repeated.stdout), {**proof, "new_record": False})
        self.assertEqual(self.lab.queue.status(job), before_job)
        self.assertEqual(self.registry.get(row["revision_sha256"]), row)

        (self.root / proof["development_data_sha256"]).unlink()
        rejected = self.invoke(*args)
        self.assertEqual((rejected.returncode, rejected.stdout), (2, ""))
        self.assertNotIn(job, rejected.stderr)
        self.assertNotIn(proof["development_data_sha256"], rejected.stderr)
        recorded = self.invoke("read-intent", proof["experiment_sha256"])
        self.assertEqual(recorded.returncode, 0)
        self.assertFalse(json.loads(recorded.stdout)["artifacts_rechecked"])


    def test_lists_one_verified_snapshot_and_refuses_partial_corrupt_output(self):
        empty = self.invoke("list-intents")
        self.assertEqual((empty.returncode, json.loads(empty.stdout)["intents"]), (0, []))
        csv, manifest = sample_for_api(self.root.parent)
        job = self.lab.enqueue_development("private-request", csv, manifest, 500)
        revisions = [self.registry.freeze("label_"+str(i), PINE, {"sequence": i},
                                          author="private-owner", engine_version="local-v1")
                     for i in range(3)]
        pins = sorted(self.lab.record_development_intent(row["revision_sha256"], job)
                      ["experiment_sha256"] for row in revisions)
        before = self.lab.queue.status(job)
        (self.root / before["input_sha256"]).unlink()
        proc = self.invoke("list-intents")
        self.assertEqual((proc.returncode, proc.stderr), (0, ""))
        found = json.loads(proc.stdout)
        self.assertEqual([row["experiment_sha256"] for row in found["intents"]], pins)
        self.assertFalse(found["artifacts_rechecked"])
        self.assertFalse(found["executed"])
        for row in found["intents"]:
            self.assertEqual(row["status"], "intent_only")
            self.assertNotIn("seed_job_id", row)
        self.assertNotIn("private-owner", proc.stdout)
        self.assertEqual(self.lab.queue.status(job), before)
        with self.lab.queue._transaction() as db:
            db.execute("UPDATE development_intents_v1 SET development_data_sha256=? "
                       "WHERE experiment_sha256=?", ("0"*64, pins[-1]))
        corrupt = self.invoke("list-intents")
        self.assertEqual((corrupt.returncode, corrupt.stdout), (2, ""))
        self.assertNotIn(pins[-1], corrupt.stderr)

    def test_intent_snapshot_cannot_expand_beyond_existing_quota(self):
        with self.lab.queue._transaction() as db:
            db.execute("CREATE TABLE development_intents_v1 ("
                       "experiment_sha256 TEXT PRIMARY KEY, strategy_revision_sha256 TEXT, "
                       "development_plan_sha256 TEXT, development_data_sha256 TEXT)")
            db.executemany("INSERT INTO development_intents_v1 VALUES (?,?,?,?)",
                           ((f"{i:064x}", "a"*64, "b"*64, "c"*64) for i in range(257)))
        from experiment_identity import list_records
        with self.assertRaisesRegex(ValueError, "quota exceeded"):
            list_records(self.lab)
        proc = self.invoke("list-intents")
        self.assertEqual((proc.returncode, proc.stdout), (2, ""))

    def test_verify_intent_rechecks_real_frozen_inputs_without_worker(self):
        csv, manifest = sample_for_api(self.root.parent)
        job = self.lab.enqueue_development("private", csv, manifest, 500)
        before = self.lab.queue.status(job)
        row = self.registry.freeze("strategy", PINE, {},
                                   author="private-owner", engine_version="local-v1")
        pin = self.lab.record_development_intent(row["revision_sha256"], job)
        identifier = pin["experiment_sha256"]
        proc = self.invoke("verify-intent", identifier)
        self.assertEqual((proc.returncode, proc.stderr), (0, ""))
        checked = json.loads(proc.stdout)
        self.assertTrue(checked["artifacts_rechecked"])
        self.assertFalse(checked["executed"])
        self.assertEqual(checked["status"], "intent_only")
        self.assertNotIn("private", proc.stdout)
        self.assertEqual(self.lab.queue.status(job), before)
        self.assertEqual(self.registry.get(row["revision_sha256"]), row)
        for artifact in (row["source_sha256"], before["input_sha256"], before["receipt_sha256"]):
            path = self.root / artifact
            original = path.read_bytes()
            path.write_bytes(b"corruption")
            rejected = self.invoke("verify-intent", identifier)
            self.assertEqual((rejected.returncode, rejected.stdout), (2, ""))
            self.assertNotIn(artifact, rejected.stderr)
            path.write_bytes(original)
            self.assertEqual(self.invoke("verify-intent", identifier).returncode, 0)
        self.assertFalse(json.loads(self.invoke("read-intent", identifier).stdout)
                         ["artifacts_rechecked"])


    def test_verify_intent_checks_development_admission_before_artifact_reads(self):
        from unittest.mock import patch
        from experiment_identity import verify_record
        csv, manifest = sample_for_api(self.root.parent)
        job = self.lab.enqueue_development("dev", csv, manifest, 500)
        row = self.registry.freeze("strategy", PINE, {},
                                   author="owner", engine_version="local-v1")
        receipt = self.lab.record_development_intent(row["revision_sha256"], job)
        with self.lab.queue._transaction() as db:
            db.execute("UPDATE research_jobs SET kind='unqualified_test' WHERE job_id=?", (job,))
        with patch.object(self.lab, "get", side_effect=AssertionError("artifact read")) as read:
            with self.assertRaisesRegex(ValueError, "development seed"):
                verify_record(self.lab, receipt["experiment_sha256"])
            read.assert_not_called()

    def test_intent_inspection_distinguishes_strategy_indicator_and_rejection(self):
        csv, manifest = sample_for_api(self.root.parent)
        job = self.lab.enqueue_development("dev", csv, manifest, 500)
        before = self.lab.queue.status(job)
        sources = [
            ("strategy", PINE, True, "accepted", "strategy"),
            ("indicator", '//@version=6\nindicator("hidden label")\nplot(close)\n',
             False, "accepted", "indicator"),
            ("invalid", PINE + "plot(hidden_bad_identifier)\n", False, "rejected", None),
        ]
        for name, source, confirmed, outcome, kind in sources:
            row = self.registry.freeze(name, source, {}, author="owner", engine_version="local-v1")
            receipt = self.lab.record_development_intent(row["revision_sha256"], job)
            proc = self.invoke("inspect-intent", receipt["experiment_sha256"])
            self.assertEqual((proc.returncode, proc.stderr), (0, ""))
            proof = json.loads(proc.stdout)
            self.assertEqual(proof["scope"], "local_development_preflight_only")
            self.assertIs(proof["strategy_declaration_confirmed"], confirmed)
            self.assertEqual(proof["compile"]["outcome"], outcome)
            self.assertEqual(proof["compile"]["script_kind"], kind)
            self.assertTrue(proof["intent"]["artifacts_rechecked"])
            self.assertFalse(proof["validation_performed"])
            self.assertFalse(proof["executed"])
            self.assertEqual(proof["compile"]["state"], "DRAFT")
            self.assertNotIn("hidden", proc.stdout)
            self.assertEqual(self.registry.get(row["revision_sha256"]), row)
        self.assertEqual(self.lab.queue.status(job), before)

    def test_rechecks_opened_immutable_market_bytes_without_reopening_files(self):
        from unittest.mock import patch
        from experiment_identity import verify_record
        csv, manifest = sample_for_api(self.root.parent)
        job = self.lab.enqueue_development("dev", csv, manifest, 500)
        row = self.registry.freeze("strategy", PINE, {},
                                   author="owner", engine_version="local-v1")
        pin = self.lab.record_development_intent(row["revision_sha256"], job)
        with patch.object(Path, "open", side_effect=AssertionError("unexpected path reopen")):
            proof = verify_record(self.lab, pin["experiment_sha256"])
            self.assertTrue(proof["artifacts_rechecked"])
            self.assertFalse(proof["executed"])
            completed_job = self.lab.once()
        self.assertEqual(completed_job, job)
        self.assertEqual(self.lab.queue.status(job)["state"], "completed")
