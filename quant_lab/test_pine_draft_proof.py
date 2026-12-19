import unittest
from unittest.mock import patch

from test_strategy_registry import StrategyRegistryTest


class CompileDraftProof(unittest.TestCase):
    def setUp(self):
        StrategyRegistryTest.setUp(self)

    def freeze(self, source, strategy_id="sample"):
        return self.registry.freeze(strategy_id, source, {}, engine_version="test-v1", author="owner")

    def test_valid_pine_versions_confirm_real_compile_without_runtime(self):
        for version in (5,6):
            draft = self.freeze(f'//@version={version}\nstrategy("compile only")\nstrategy.entry("L", strategy.long)\n',
                                f"version-{version}")
            with patch("pine_runtime.PineRuntime", side_effect=AssertionError("runtime invoked")):
                proof = self.registry.compile_draft(draft["revision_sha256"])
            self.assertEqual((proof["outcome"], proof["pine_version"], proof["executed"]),
                             ("accepted",version,False))
            self.assertEqual(proof["source_sha256"], draft["source_sha256"])
            self.assertEqual(proof["diagnostics"], [])
            self.assertEqual(self.registry.get(draft["revision_sha256"]), draft)
        self.assertIsNone(self.lab.once())

    def test_compiler_diagnostic_source_location_and_length(self):
        draft = self.freeze('//@version=6\nstrategy("reject")\nplot(missing_' + 'x'*400 + ')\n')
        result = self.registry.compile_draft(draft["revision_sha256"])
        self.assertEqual(result["outcome"], "rejected")
        diagnostic, = result["diagnostics"]
        self.assertEqual((diagnostic["code"], diagnostic["line"], diagnostic["column"]),
                         ("compiler_reject",3,6))
        self.assertIn("unresolved identifier", diagnostic["message"])
        self.assertEqual(len(diagnostic["message"]),240)
        self.assertTrue(diagnostic["truncated"])
        self.assertEqual(result["state"],"DRAFT")

    def test_token_budget_never_calls_compiler_or_promotes(self):
        draft = self.freeze('//@version=6\nstrategy("budget")\n' + 'plot(close)\n'*1024)
        with patch("pine_draft_proof.compile_pine", side_effect=AssertionError("unchecked work")):
            result = self.registry.compile_draft(draft["revision_sha256"])
        self.assertEqual(result["outcome"],"not_checked")
        self.assertEqual(result["diagnostics"][0]["code"],"verifier_budget")
        self.assertEqual(self.registry.get(draft["revision_sha256"]), draft)

    def test_unknown_and_corrupt_draft_not_attested(self):
        with self.assertRaisesRegex(ValueError, "unknown strategy revision"):
            self.registry.compile_draft("0"*64)
        draft = self.freeze('//@version=6\nstrategy("compile only")\n')
        with patch.object(self.lab, "get", return_value=b"other valid-looking bytes"):
            with self.assertRaisesRegex(ValueError, "does not match its pinned source"):
                self.registry.compile_draft(draft["revision_sha256"])
