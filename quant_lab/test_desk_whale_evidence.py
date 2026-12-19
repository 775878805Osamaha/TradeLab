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
    MINT, ACCOUNT_A, ACCOUNT_B, AUTHORITY, fixture, largest_fixture, authorities_fixture,
)


def _query(mint=None, largest=None, accounts=None, **overrides):
    mint = _raw(fixture() if mint is None else mint)
    largest = _raw(largest_fixture() if largest is None else largest)
    options = dict(
        expected_mint_sha256=_pin(mint), largest_capture=largest,
        expected_largest_sha256=_pin(largest), expected_mint=MINT, expected_cluster="devnet",
        expected_source="research_capture", evaluation_ms=2000, max_age_ms=1000,
    )
    if accounts is not None:
        raw = _raw(accounts)
        options.update(accounts_capture=raw, expected_accounts_sha256=_pin(raw))
    return desk.read_whale_evidence(mint, **(options | overrides))


class WhaleEvidenceTests(unittest.TestCase):
    def assert_no_identifiers_or_authority(self, result):
        text = canonical(result)
        for key in (ACCOUNT_A, ACCOUNT_B, AUTHORITY):
            self.assertNotIn(key, text)
        for key in ("new_execution", "model_provider_used", "qualification", "risk_approval",
                    "paper_eligible", "execution_allowed", "live_order_authority"):
            self.assertIs(result[key], False)
        evidence = result["evidence"]
        for key in ("token_account_addresses_disclosed", "owner_authority_addresses_disclosed",
                    "beneficial_owners_verified", "full_holder_coverage", "mint_safety_assessed",
                    "finality_attested"):
            self.assertIs(evidence[key], False)
        for key in ("linked_wallets", "developer_concentration", "wallet_flow"):
            self.assertIsNone(evidence[key])

    def test_distinguishes_single_token_account_and_shared_authority_sum(self):
        with patch.object(desk, "_open_existing", side_effect=AssertionError("unexpected workspace")):
            result = _query(accounts=authorities_fixture())
        self.assertEqual((result["alias"], result["selected_roles"]), ("whale", ["order_flow"]))
        self.assertEqual(result["canonical_role_count"], 24)
        self.assertEqual([row["id"] for row in result["roles"]], [r[0] for r in desk._ROLES])
        self.assertEqual(len(desk.operational_capabilities()["capabilities"]), 10)
        evidence = result["evidence"]
        UINT64_MAX = 2**64 - 1
        self.assertEqual(result["evidence_sha256"], _pin(canonical(evidence).encode()))
        ranked = evidence["ranked_token_accounts"]
        self.assertEqual((ranked["rows_observed"], ranked["rpc_rows_cap"]), (2, 20))
        self.assertEqual(ranked["unaccounted_supply_raw"], "1")
        self.assertEqual(ranked["largest_observed_token_account"]["observed_supply_share"], {
            "numerator": str(UINT64_MAX - 615), "denominator": str(UINT64_MAX),
        })
        authority = evidence["account_authority_groups"]
        self.assertEqual(authority["status"], "observed_ranked_prefix")
        self.assertEqual(authority["group_count"], 1)
        self.assertEqual(authority["prefix_rows_requested"], 2)
        self.assertEqual(authority["largest_observed_authority_group"]["observed_supply_share"], {
            "numerator": str(UINT64_MAX - 1), "denominator": str(UINT64_MAX),
        })
        self.assert_no_identifiers_or_authority(result)

    def test_authority_context_not_supplied_and_missing_do_not_remove_rank_evidence(self):
        accounts = authorities_fixture()
        accounts["response"]["result"]["value"][1] = None
        missing = _query(accounts=accounts)
        not_supplied = _query()
        a, b = (r["evidence"] for r in (missing, not_supplied))
        self.assertEqual(a["ranked_token_accounts"], b["ranked_token_accounts"])
        for result, expected, missing_rows in (
            (missing, "withheld_missing_requested_accounts", 1), (not_supplied, "not_supplied", None),
        ):
            summary = result["evidence"]["account_authority_groups"]
            self.assertEqual(summary["status"], expected)
            self.assertEqual(summary["missing_rows"], missing_rows)
            self.assertIsNone(summary["group_count"])
            self.assertIsNone(summary["largest_observed_authority_group"])
            self.assertIsNone(summary["prefix_balance"])
            self.assert_no_identifiers_or_authority(result)

    def test_bad_sources_cannot_enter_observed_evidence(self):
        for kwargs in ({"evaluation_ms": 2001}, {"evaluation_ms": 1000},
                       {"expected_largest_sha256": "0"*64},
                       {"expected_accounts_sha256": "0"*64}):
            with self.subTest(kwargs=kwargs), self.assertRaises(ValueError):
                _query(**kwargs)
        for mode in ("other_mint", "different_slot", "missing_ranked"):
            largest = largest_fixture()
            if mode == "other_mint":
                largest["request"]["params"][0] = ACCOUNT_A
            elif mode == "different_slot":
                largest["response"]["result"]["context"]["slot"] = 23
            else:
                largest["response"]["result"]["value"] = []
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                _query(largest=largest)
        accounts = authorities_fixture()
        accounts["response"]["result"]["context"]["slot"] = 23
        with self.assertRaises(ValueError):
            _query(accounts=accounts)

    @unittest.skipUnless(hasattr(os, "O_NOFOLLOW") and hasattr(os, "O_NONBLOCK"),
                         "safe POSIX capture open required")
    def test_cli_runs_actual_address_free_aggregate_without_workspace(self):
        with TemporaryDirectory() as tmp:
            paths = [Path(tmp) / name for name in ("private-mint", "private-ranks", "private-accounts")]
            blobs = list(map(_raw, (fixture(), largest_fixture(), authorities_fixture())))
            for path, raw in zip(paths, blobs, strict=True):
                path.write_bytes(raw)
            command = [sys.executable, desk.__file__, "--onchain-whale-evidence",
                       "--mint-capture", str(paths[0]), "--mint-sha256", _pin(blobs[0]),
                       "--mint", MINT, "--cluster", "devnet", "--source", "research_capture",
                       "--evaluation-ms", "2000", "--max-age-ms", "1000"]
            ranked = ["--largest-capture", str(paths[1]), "--largest-sha256", _pin(blobs[1])]
            owners = ["--accounts-capture", str(paths[2]), "--accounts-sha256", _pin(blobs[2])]
            ok = subprocess.run(command + ranked + owners, capture_output=True, text=True,
                                cwd=tmp, timeout=6, check=True)
            self.assertEqual(ok.stdout, canonical(_query(accounts=authorities_fixture())) + "\n")
            self.assertEqual(set(Path(tmp).iterdir()), set(paths))
            for extra in ([], ranked + ["--onchain-rug-evidence"],
                          ranked + ["--accounts-capture", str(paths[2])]):
                bad = subprocess.run(command + extra, capture_output=True, text=True, cwd=tmp, timeout=6)
                self.assertEqual((bad.returncode, bad.stdout), (2, ""))
                self.assertNotIn("private-", bad.stderr)
