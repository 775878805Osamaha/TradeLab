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
from test_desk_rug_evidence import _pin, _raw
from test_solana_mint_evidence import (
    ACCOUNT_A, ACCOUNT_B, AUTHORITY, MINT, authorities_fixture, fixture, largest_fixture,
)


def _samples(accounts=True):
    mint, largest = _raw(fixture()), _raw(largest_fixture())
    args = {
        "expected_mint_sha256": _pin(mint), "expected_largest_sha256": _pin(largest),
        "expected_mint": MINT, "expected_cluster": "devnet", "expected_source": "research_capture",
        "evaluation_ms": 2000, "max_age_ms": 1000, "largest_capture": largest,
    }
    if accounts:
        account_capture = _raw(authorities_fixture())
        args.update(accounts_capture=account_capture, expected_accounts_sha256=_pin(account_capture))
    return mint, args


def _pins(mint, args):
    return {f"expected_{alias}_evidence_sha256": call(mint, **args)["evidence_sha256"]
            for alias, call in (("rug", desk.read_rug_evidence), ("whale", desk.read_whale_evidence))}


class OnchainComparisonTests(unittest.TestCase):
    def test_reproduced_clash_does_not_clear_rug_findings_or_reveal_ids(self):
        mint, args = _samples()
        pins = _pins(mint, args)
        with patch.object(desk, "_open_existing", side_effect=AssertionError("unexpected workspace")):
            result = desk.read_onchain_comparison(mint, **args, **pins)
        self.assertEqual(result["aliases_consulted"], ["rug", "whale"])
        self.assertEqual(result["canonical_role_count"], 24)
        self.assertEqual(result["snapshot"]["context_slot"], 22)
        self.assertEqual(result["snapshot"]["mint_capture_sha256"], _pin(mint))
        self.assertEqual(result["rug"]["finding"], "disqualifying_observations")
        self.assertEqual(result["rug"]["disqualification_reasons"], ["freeze_authority_present"])
        self.assertEqual(result["whale"]["ranked_rows_observed"], 2)
        self.assertEqual(result["whale"]["authority_group_count"], 1)
        self.assertEqual(result["whale"]["largest_observed_authority_group"]["amount_raw"],
                         str(2**64 - 2))
        self.assertEqual(result["whale"]["largest_observed_token_account"]["amount_raw"],
                         str(2**64 - 1 - 615))
        for address in (ACCOUNT_A, ACCOUNT_B, AUTHORITY):
            self.assertNotIn(address, canonical(result))
        for flag in ("risk_approval", "paper_eligible", "execution_allowed", "live_order_authority",
                     "model_provider_used", "qualification", "beneficial_owners_verified"):
            self.assertIs(result[flag], False)

    def test_same_raw_at_different_asof_cannot_mix_projections(self):
        mint, args = _samples()
        pins = _pins(mint, args)
        other_clock = _pins(mint, args | {"evaluation_ms": 1999})
        no_accounts = _pins(*_samples(accounts=False))
        for overrides in ({"expected_rug_evidence_sha256": other_clock["expected_rug_evidence_sha256"]},
                          {"expected_whale_evidence_sha256": no_accounts["expected_whale_evidence_sha256"]},
                          {"expected_whale_evidence_sha256": "1"*64},
                          {"expected_whale_evidence_sha256": pins["expected_rug_evidence_sha256"]},
                          {"expected_largest_sha256": "0"*64},
                          {"evaluation_ms": 1000}, {"evaluation_ms": 2001}):
            with self.subTest(overrides=overrides), self.assertRaises(ValueError):
                desk.read_onchain_comparison(mint, **(args | pins | overrides))

    def test_unsupported_projection_version_even_if_resealed_is_rejected(self):
        mint, args = _samples()
        pins = _pins(mint, args)
        whale = desk.read_whale_evidence(mint, **args)
        whale["evidence"]["schema"] = "tradelab.solana.whale_observations.v2"
        whale["evidence_sha256"] = _pin(canonical(whale["evidence"]).encode())
        with patch.object(desk, "read_whale_evidence", return_value=whale), self.assertRaises(ValueError):
            desk.read_onchain_comparison(mint, **args,
                                         **(pins | {"expected_whale_evidence_sha256": whale["evidence_sha256"]}))

    def test_explicitly_missing_context_remains_unknown(self):
        mint, args = _samples(accounts=False)
        result = desk.read_onchain_comparison(mint, **args, **_pins(mint, args))
        self.assertEqual(result["whale"]["authority_group_status"], "not_supplied")
        self.assertIsNone(result["whale"]["largest_observed_authority_group"])
        self.assertIsNone(result["snapshot"]["accounts_capture_sha256"])
        self.assertIsNone(result["developer_concentration"])

    @unittest.skipUnless(hasattr(os, "O_NOFOLLOW") and hasattr(os, "O_NONBLOCK"),
                         "safe POSIX capture open required")
    def test_actual_cli_runs_three_separate_routes_without_writes(self):
        with TemporaryDirectory() as tmp:
            path, ranks = Path(tmp) / "private-mint", Path(tmp) / "private-ranked"
            mint, args = _samples(accounts=False)
            path.write_bytes(mint)
            ranks.write_bytes(args["largest_capture"])
            command = [sys.executable, desk.__file__, "--mint-capture", str(path),
                       "--mint-sha256", _pin(mint), "--mint", MINT, "--cluster", "devnet",
                       "--source", "research_capture", "--evaluation-ms", "2000",
                       "--max-age-ms", "1000", "--largest-capture", str(ranks),
                       "--largest-sha256", _pin(args["largest_capture"])]
            def invoke(arguments):
                return subprocess.run(command + arguments, capture_output=True, text=True,
                                      cwd=tmp, check=False, timeout=6)

            retained = []
            for alias in ("rug", "whale"):
                run = invoke(["--onchain-" + alias + "-evidence"])
                self.assertEqual((run.returncode, run.stderr), (0, ""))
                retained.extend([f"--{alias}-evidence-sha256",
                                 json.loads(run.stdout)["evidence_sha256"]])
            valid = invoke(["--onchain-evidence-comparison", *retained])
            self.assertEqual((valid.returncode, valid.stderr), (0, ""))
            self.assertEqual(valid.stdout, canonical(
                desk.read_onchain_comparison(mint, **args, **_pins(mint, args))) + "\n")
            self.assertEqual(set(Path(tmp).iterdir()), {path, ranks})
            for mode in (["--onchain-evidence-comparison"],
                         ["--onchain-evidence-comparison", "--onchain-rug-evidence", *retained],
                         ["--onchain-whale-evidence", *retained]):
                failure = invoke(mode)
                self.assertEqual((failure.returncode, failure.stdout), (2, ""))
                self.assertNotIn("private-", failure.stderr)
