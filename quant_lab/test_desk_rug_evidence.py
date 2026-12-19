from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from pipeline import canonical
import quant_desk_evidence as desk
from test_solana_mint_evidence import MINT, fixture, largest_fixture, authorities_fixture


def _raw(doc):
    return json.dumps(doc, separators=(",", ":")).encode()


def _pin(raw):
    return sha256(raw).hexdigest()


def _query(mint=None, *, with_context=False, **overrides):
    raw = _raw(fixture() if mint is None else mint)
    options = dict(expected_mint_sha256=_pin(raw), expected_mint=MINT, expected_cluster="devnet",
                   expected_source="research_capture", evaluation_ms=2000, max_age_ms=1000)
    if with_context:
        largest, accounts = map(_raw, (largest_fixture(), authorities_fixture()))
        options.update(largest_capture=largest, accounts_capture=accounts,
                       expected_largest_sha256=_pin(largest), expected_accounts_sha256=_pin(accounts))
    return desk.read_rug_evidence(raw, **(options | overrides))


class RugEvidenceTests(unittest.TestCase):
    def test_actual_selected_adapter_reuses_exact_roles_and_records_lineage(self):
        baseline = desk.operational_capabilities()
        with patch.object(desk, "_open_existing", side_effect=AssertionError("unexpected workspace")):
            result = _query(with_context=True)
        self.assertEqual(result["alias"], "rug")
        self.assertEqual(result["selected_roles"], ["strategy_auditor"])
        self.assertEqual(result["canonical_role_count"], 24)
        self.assertEqual([r["id"] for r in result["roles"]], [r[0] for r in desk._ROLES])
        self.assertTrue(result["deterministic_adapter_evaluated"])
        evidence = result["evidence"]
        digest = _pin(canonical(evidence).encode())
        self.assertEqual(result["evidence_sha256"], digest)
        self.assertEqual(result["evidence_hash_scope"], "canonical_projection_not_persisted")
        chosen, = [r for r in result["roles"] if r["selected"]]
        self.assertEqual(chosen["state"], "observed_deterministic")
        self.assertEqual(chosen["tasks"], [{
            "task": "inspect_pinned_solana_authorities",
            "disposition": "disqualifying_observations",
            "receipt_sha256": digest,
            "related_receipt_sha256": _pin(_raw(fixture())),
        }])
        self.assertEqual(evidence["disqualification_reasons"], ["freeze_authority_present"])
        context = evidence["observational_context"]
        self.assertEqual(context["largest_capture_sha256"], _pin(_raw(largest_fixture())))
        self.assertEqual(context["accounts_capture_sha256"], _pin(_raw(authorities_fixture())))
        self.assertEqual(evidence["unknown_reasons"], ["developer_concentration_unverified"])
        self.assertTrue(all(not r["tasks"] for r in result["roles"] if not r["selected"]))
        for key in ("new_execution", "model_provider_used", "qualification", "risk_approval",
                    "paper_eligible", "execution_allowed", "live_order_authority"):
            self.assertIs(result[key], False)
        self.assertEqual(desk.operational_capabilities(), baseline)
        self.assertEqual(len(baseline["capabilities"]), 10)
        self.assertTrue(all(r["status"] == "mapped_not_dispatched" for r in baseline["capabilities"]))

    def test_missing_stale_or_unbound_evidence_cannot_be_promoted(self):
        absent = fixture()
        absent["response"]["result"]["value"] = None
        for result in (_query(absent), _query(evaluation_ms=2001)):
            self.assertEqual(result["evidence"]["finding"], "insufficient_evidence")
            self.assertEqual(result["evidence"]["decision"], "blocked_no_authority")
            self.assertEqual(result["evidence"]["disqualification_reasons"], [])
            self.assertIs(result["execution_allowed"], False)
        for options in ({"expected_mint_sha256": "0" * 64}, {"evaluation_ms": 999},
                        {"expected_cluster": "mainnet-beta"}):
            with self.subTest(options=options), self.assertRaises(ValueError):
                _query(**options)

    @unittest.skipUnless(hasattr(os, "O_NOFOLLOW") and hasattr(os, "O_NONBLOCK"),
                         "safe POSIX capture open required")
    def test_real_cli_is_separate_and_rejects_extra_scope_without_echo(self):
        with TemporaryDirectory() as tmp:
            capture = Path(tmp) / "private-rug-capture.json"
            raw = _raw(fixture())
            capture.write_bytes(raw)
            command = [sys.executable, desk.__file__, "--onchain-rug-evidence",
                       "--mint-capture", str(capture), "--mint-sha256", _pin(raw),
                       "--mint", MINT, "--cluster", "devnet", "--source", "research_capture",
                       "--evaluation-ms", "2000", "--max-age-ms", "1000"]
            result = subprocess.run(command, capture_output=True, text=True, cwd=tmp,
                                    check=True, timeout=5)
            self.assertEqual(result.stdout, canonical(_query()) + "\n")
            self.assertEqual(result.stderr, "")
            self.assertEqual([f.name for f in Path(tmp).iterdir()], [capture.name])
            for extra in (["--operational-capabilities"], ["--root", "private-root"],
                          ["--cluster", "private-extra"], ["--largest-sha256", "a" * 64],
                          ["--accounts-capture", "private-other"],
                          ["--evaluation-m", "private-prefix"]):
                result = subprocess.run(command + extra, capture_output=True, text=True,
                                        cwd=tmp, timeout=5)
                self.assertEqual((result.returncode, result.stdout), (2, ""))
                self.assertNotIn("private-", result.stderr)
