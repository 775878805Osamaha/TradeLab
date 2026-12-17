import sqlite3
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from local_worker import LocalLab
from pine_runtime import PineRuntime
from strategy_registry import SOURCE_LIMIT

PINE = '//@version=6\nstrategy("offline draft")\nplot(close)\n'


class StrategyRegistryTest(unittest.TestCase):
    def setUp(self):
        fixture = TemporaryDirectory()
        self.addCleanup(fixture.cleanup)
        self.root = Path(fixture.name)
        self.lab = LocalLab(self.root)
        self.registry = self.lab.strategy_registry()

    def test_frozen_versions_and_real_pine_compilation(self):
        args = dict(engine_version="dev-2026.12", author="owner")
        v1 = self.registry.freeze("mean-test", PINE, {"z": True, "window": 21}, **args)
        self.assertEqual(v1, self.registry.freeze("mean-test", PINE,
                         {"window": 21, "z": True}, **args))
        v2 = self.registry.freeze("mean-test", PINE, {"window": 32, "z": True},
                                  expected_parent=v1["revision_sha256"], **args)
        reopened = LocalLab(self.root).strategy_registry()
        self.assertEqual(reopened.get(v1["revision_sha256"])["state"], "DRAFT")
        self.assertEqual((v2["version"], v2["parent_sha256"]), (2, v1["revision_sha256"]))
        self.assertEqual(reopened.get(v2["revision_sha256"])["settings"]["parameters"]["window"], 32)
        self.assertIsNotNone(PineRuntime(reopened.source(v2["revision_sha256"])).broker)
        self.assertIsNone(self.lab.once(), "freezing a draft cannot schedule or run a job")

    def test_concurrent_updates_cannot_mutate_head_or_cross_strategies(self):
        args = dict(engine_version="v1", author="owner")
        origin = self.registry.freeze("alpha", PINE, {}, **args)
        parent = origin["revision_sha256"]

        def try_submit(seed):
            try:
                return LocalLab(self.root).strategy_registry().freeze(
                    "alpha", PINE, {"seed": seed}, expected_parent=parent, **args)
            except ValueError as e:
                self.assertIn("head changed", str(e))
                return None

        with ThreadPoolExecutor(max_workers=4) as workers:
            outcomes = list(workers.map(try_submit, range(4)))
        self.assertEqual(sum(outcome is not None for outcome in outcomes), 1)
        with self.assertRaisesRegex(ValueError, "head changed"):
            self.registry.freeze("unrelated", PINE, {}, expected_parent=parent, **args)

    def test_rejects_missing_version_bad_parameters_and_artifact_tampering(self):
        args = dict(engine_version="v1", author="owner")
        for source, params in [
            ("strategy('missing version')", {}),
            (PINE + " " * SOURCE_LIMIT, {}),
            (PINE, {"number": float("inf")}),
            (PINE, {"object": {}}),
        ]:
            with self.assertRaises(ValueError):
                self.registry.freeze("beta", source, params, **args)
        row = self.registry.freeze("beta", PINE, {}, **args)
        path = self.root / row["source_sha256"]
        path.write_bytes(b"invalid source")
        with self.assertRaisesRegex(ValueError, "integrity"):
            self.registry.source(row["revision_sha256"])
        conn = sqlite3.connect(self.lab.queue.path)
        try:
            conn.execute("UPDATE strategy_revisions_v1 SET settings_json='{}'")
            conn.commit()
        finally:
            conn.close()
        with self.assertRaisesRegex(ValueError, "revision integrity"):
            self.registry.get(row["revision_sha256"])


    def test_lineage_constrains_scope_and_survives_reopening(self):
        args = dict(engine_version="v1", author="owner")
        a = self.registry.freeze("alpha", PINE, {}, **args)
        b = self.registry.freeze("alpha", PINE, {"window": 15},
                                 expected_parent=a["revision_sha256"], **args)
        other = self.registry.freeze("beta", PINE, {}, **args)
        reopened = LocalLab(self.root).strategy_registry()
        with patch.object(reopened._lab, "get", side_effect=AssertionError("source opened")):
            self.assertEqual(reopened.lineage("alpha"), (a, b))
            self.assertEqual(reopened.lineage("beta"), (other,))
            self.assertEqual(reopened.lineage("unseen"), ())
            with self.assertRaisesRegex(ValueError, "strategy identity"):
                reopened.lineage("Alpha")

    def test_lineage_rejects_missing_parent_even_if_descendant_digest_is_valid(self):
        args = dict(engine_version="v1", author="owner")
        a = self.registry.freeze("alpha", PINE, {}, **args)
        b = self.registry.freeze("alpha", PINE, {"window": 15},
                                 expected_parent=a["revision_sha256"], **args)
        with sqlite3.connect(self.lab.queue.path) as db:
            db.execute("DELETE FROM strategy_revisions_v1 WHERE revision_sha256=?",
                       (a["revision_sha256"],))
        self.assertEqual(self.registry.get(b["revision_sha256"]), b)
        with self.assertRaisesRegex(ValueError, "lineage integrity"):
            self.registry.lineage("alpha")

    def test_lineage_rejects_reordered_versions_with_unchanged_revision_digests(self):
        args = dict(engine_version="v1", author="owner")
        a = self.registry.freeze("alpha", PINE, {}, **args)
        self.registry.freeze("alpha", PINE, {"window": 15},
                             expected_parent=a["revision_sha256"], **args)
        with sqlite3.connect(self.lab.queue.path) as db:
            db.execute("UPDATE strategy_revisions_v1 SET version=3 WHERE version=1")
        with self.assertRaisesRegex(ValueError, "lineage integrity"):
            self.registry.lineage("alpha")

    def test_lineage_checks_read_budget_even_for_preexisting_rows(self):
        args = dict(engine_version="v1", author="owner")
        parent = None
        for length in range(3):
            parent = self.registry.freeze("alpha", PINE, {"length": length},
                                          expected_parent=parent, **args)["revision_sha256"]
        with patch("strategy_registry.MAX_REVISIONS", 2):
            with self.assertRaisesRegex(ValueError, "registry quota"):
                self.registry.lineage("alpha")
