"""Owner-local research review; synthetic RPC fixtures, not market observations."""
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from pipeline import canonical
import quant_desk_evidence as desk
from test_desk_onchain_comparison import _pins, _samples
from test_desk_rug_evidence import _pin, _raw
from test_solana_mint_evidence import ACCOUNT_A, ACCOUNT_B, AUTHORITY, MINT, authorities_fixture, fixture


class OnchainReviewTests(unittest.TestCase):
    def test_disqualifier_reproduces_and_observed_balances_cannot_rebut_it(self):
        mint, args = _samples()
        pins = _pins(mint, args)
        result = desk.read_onchain_review(mint, **args, **pins)
        self.assertEqual(result, desk.read_onchain_review(mint, **args, **pins))
        self.assertEqual(result["canonical_role_count"], 24)
        self.assertEqual([row["alias"] for row in result["timeline"]],
                         ["rug", "whale", "chief", "journal"])
        self.assertEqual([row["role_id"] for row in result["timeline"]],
                         ["strategy_auditor", "order_flow", "chief_quant", "strategy_auditor"])
        self.assertEqual([row["disposition"] for row in result["timeline"]],
                         ["disqualifying_observations", "context_only",
                          "exclude_from_experimental_research", "reproducible_not_persisted"])
        self.assertEqual(result["reproduced_evidence_sha256"],
                         {"rug": pins["expected_rug_evidence_sha256"],
                          "whale": pins["expected_whale_evidence_sha256"]})
        disposition = result["research_disposition"]
        self.assertEqual(disposition["observed_disqualifiers"], ["freeze_authority_present"])
        self.assertEqual(disposition["unresolved_observations"], ["developer_concentration_unverified"])
        self.assertEqual(disposition["context_only_observations"],
                         ["ranked_token_accounts_not_ownership", "spl_authority_prefix_context_only"])
        self.assertEqual(disposition["decision"], "blocked_no_authority")
        self.assertIs(disposition["official_risk_review_performed"], False)
        digest = _pin(canonical(disposition).encode())
        self.assertEqual(result["research_disposition_sha256"], digest)
        self.assertEqual(result["timeline"][-1]["artifact_sha256"], digest)
        self.assertEqual(result["timeline"][-2]["artifact_sha256"], digest)
        self.assertEqual(result["review_sha256"], _pin(canonical({
            key: value for key, value in result.items() if key != "review_sha256"
        }).encode()))
        for flag in ("model_provider_used", "qualification", "risk_approval", "paper_eligible",
                     "new_execution", "execution_allowed", "live_order_authority"):
            self.assertIs(result[flag], False)
        for value in (ACCOUNT_A, ACCOUNT_B, AUTHORITY):
            self.assertNotIn(value, canonical(result))

    def test_absent_authorities_remain_unknown_with_or_without_owner_context(self):
        mint = fixture()
        mint["response"]["result"]["value"]["data"]["parsed"]["info"]["freezeAuthority"] = None
        mint = _raw(mint)
        for context in ("not_supplied", "missing_rows", "observed"):
            _, args = _samples(accounts=context == "observed")
            args["expected_mint_sha256"] = _pin(mint)
            if context == "missing_rows":
                missing = authorities_fixture()
                missing["response"]["result"]["value"][1] = None
                raw = _raw(missing)
                args.update(accounts_capture=raw, expected_accounts_sha256=_pin(raw))
            pins = _pins(mint, args)
            with self.subTest(context=context):
                result = desk.read_onchain_review(mint, **args, **pins)
                decision = result["research_disposition"]
                self.assertEqual(decision["outcome"], "insufficient_evidence")
                self.assertEqual(decision["observed_disqualifiers"], [])
                self.assertEqual(decision["unresolved_observations"],
                                 ["developer_concentration_unverified"])
                self.assertIn({
                    "not_supplied": "spl_authority_prefix_not_supplied",
                    "missing_rows": "spl_authority_prefix_incomplete",
                    "observed": "spl_authority_prefix_context_only",
                }[context], decision["context_only_observations"])
                self.assertEqual(decision["decision"], "blocked_no_authority")

    def test_cli_exactly_reproduces_review_and_rejects_mismatched_clock_and_pins(self):
        mint, args = _samples(accounts=False)
        pins = _pins(mint, args)
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            mint_path, ranks_path = root / "owner-local-mint", root / "owner-local-ranks"
            mint_path.write_bytes(mint)
            ranks_path.write_bytes(args["largest_capture"])
            command = [
                sys.executable, desk.__file__, "--onchain-evidence-review",
                "--mint-capture", str(mint_path), "--mint-sha256", _pin(mint),
                "--mint", MINT, "--cluster", "devnet", "--source", "research_capture",
                "--max-age-ms", "1000", "--largest-capture", str(ranks_path),
                "--largest-sha256", args["expected_largest_sha256"],
            ]
            def invoke(clock, options):
                return subprocess.run(command + ["--evaluation-ms", str(clock), *options],
                                      capture_output=True, cwd=tmp, check=False, timeout=15)
            def pin_args(*, rug, whale):
                return ["--rug-evidence-sha256", rug, "--whale-evidence-sha256", whale]
            retained = pin_args(rug=pins["expected_rug_evidence_sha256"],
                               whale=pins["expected_whale_evidence_sha256"])
            valid = invoke(2000, retained)
            self.assertEqual((valid.returncode, valid.stderr), (0, b""))
            self.assertEqual(json.loads(valid.stdout), desk.read_onchain_review(mint, **args, **pins))
            for clock, options in ((1999, retained), (2001, retained), (2000, []),
                                   (2000, retained + ["--onchain-evidence-review"]),
                                   (2000, retained + ["--onchain-evidence-comparison"])):
                with self.subTest(clock=clock, options=options):
                    denied = invoke(clock, options)
                    self.assertEqual((denied.returncode, denied.stdout), (2, b""))
                    self.assertNotIn(b"owner-local-", denied.stderr)
            self.assertEqual(set(root.iterdir()), {mint_path, ranks_path})
            self.assertEqual(mint_path.read_bytes(), mint)
            self.assertEqual(ranks_path.read_bytes(), args["largest_capture"])
