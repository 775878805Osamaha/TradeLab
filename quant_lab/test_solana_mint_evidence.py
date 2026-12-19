from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

import solana_mint_evidence as seam
from solana_mint_evidence import inspect_mint, LEGACY, TOKEN_2022

MINT = "So11111111111111111111111111111111111111112"
AUTHORITY = "8Jornc27vtAYPkwDzsZVgLQchAYyC8nD7aCNPCDV8Qk2"


def fixture():
    # Synthetic wire fixture; these numbers are not known market observations.
    return {
        "schema": "tradelab.solana.mint_capture.v1",
        "cluster": "devnet", "source": "research_capture", "received_at_ms": 1000,
        "request": {"jsonrpc": "2.0", "id": 7, "method": "getAccountInfo",
                    "params": [MINT, {"encoding": "jsonParsed", "commitment": "finalized",
                                      "minContextSlot": 21}]},
        "response": {"jsonrpc": "2.0", "id": 7, "result": {
            "context": {"slot": 22, "apiVersion": "2.2.3"},
            "value": {"owner": LEGACY, "executable": False, "lamports": 1461600,
                      "rentEpoch": 18446744073709551615, "space": 82,
                      "data": {"program": "spl-token", "space": 82,
                               "parsed": {"type": "mint", "info": {
                                   "decimals": 9, "freezeAuthority": AUTHORITY,
                                   "isInitialized": True, "mintAuthority": None,
                                   "supply": "18446744073709551615",
                               }}}}}}
    }


def inspect(obj=None, *, raw=None, **changes):
    if raw is None:
        raw = json.dumps(fixture() if obj is None else obj).encode()
    args = dict(expected_sha256=sha256(raw).hexdigest(), expected_mint=MINT,
                expected_cluster="devnet", expected_source="research_capture",
                evaluation_ms=2000, max_age_ms=1000)
    return inspect_mint(raw, **(args | changes))


class MintEvidenceTest(unittest.TestCase):
    def test_authority_projection_exact_u64_and_no_permission(self):
        out = inspect()
        self.assertEqual(out["context_slot"], 22)
        self.assertEqual(out["supply_raw"], "18446744073709551615")
        self.assertEqual(out["decimals"], 9)
        self.assertEqual(out["status"], "observed_legacy_mint")
        self.assertEqual(out["mint_authority"], {"state": "absent", "address": None})
        self.assertEqual(out["freeze_authority"], {"state": "present", "address": AUTHORITY})
        for flag in ("risk_clearance", "execution_allowed", "finality_attested"):
            self.assertIs(out[flag], False)

    def test_stale_missing_and_other_program_are_not_healthy(self):
        cases = [(fixture(), "stale", {"evaluation_ms": 2001})]
        missing = fixture()
        missing["response"]["result"]["value"] = None
        cases.append((missing, "account_missing", {}))
        for owner, status in [(TOKEN_2022, "token_2022_unsupported"),
                              ("11111111111111111111111111111111", "program_unsupported")]:
            obj = fixture()
            obj["response"]["result"]["value"]["owner"] = owner
            cases.append((obj, status, {}))
        for obj, status, kwargs in cases:
            with self.subTest(status=status):
                result = inspect(obj, **kwargs)
                self.assertEqual(result["status"], status)
                self.assertEqual(result["mint_authority"]["state"], "unknown")
                self.assertEqual(result["freeze_authority"]["state"], "unknown")
                self.assertIsNone(result["supply_raw"])
                self.assertFalse(result["execution_allowed"])

    def test_independent_provenance_pin_and_decision_cutoff(self):
        for kwargs in ({"expected_sha256": "0" * 64}, {"expected_mint": AUTHORITY},
                       {"expected_cluster": "mainnet-beta"}, {"expected_source": "other"},
                       {"evaluation_ms": 999}, {"max_age_ms": 0}, {"max_age_ms": True}):
            with self.subTest(kwargs=kwargs), self.assertRaises(ValueError):
                inspect(**kwargs)

    def test_rpc_scope_and_slot_are_bound(self):
        for field, bad in [("id", True), ("jsonrpc", "1.0")]:
            obj = fixture()
            obj["response"][field] = bad
            with self.subTest(field=field), self.assertRaises(ValueError):
                inspect(obj)
        for option, bad in [("commitment", "confirmed"), ("encoding", "base64"),
                            ("minContextSlot", 23), ("minContextSlot", True)]:
            obj = fixture()
            obj["request"]["params"][1][option] = bad
            with self.subTest(option=option), self.assertRaises(ValueError):
                inspect(obj)

    def test_no_untrusted_extra_fields_or_guessing_missing_authority(self):
        for field, bad in [("freezeAuthority", 1), ("mintAuthority", "1" * 33),
                           ("isInitialized", False), ("decimals", True),
                           ("supply", "18446744073709551616"), ("supply", "001"),
                           ("supply", 1), ("instructions", "untrusted external text")]:
            obj = fixture()
            obj["response"]["result"]["value"]["data"]["parsed"]["info"][field] = bad
            with self.subTest(field=field, bad=bad), self.assertRaises(ValueError):
                inspect(obj)
        obj = fixture()
        del obj["response"]["result"]["value"]["data"]["parsed"]["info"]["mintAuthority"]
        with self.assertRaises(ValueError):
            inspect(obj)

    def test_duplicate_field_and_resource_bounds(self):
        for raw in (b'{"schema":1,"schema":2}', b" " * 8193,
                    b"[" * 1500 + b"0" + b"]" * 1500, b'{"x":NaN}', b'{"x":1.0}', b"\xff"):
            with self.subTest(size=len(raw)), self.assertRaises(ValueError):
                inspect(raw=raw)

    def test_legacy_kind_and_shape_required(self):
        for field, bad in [("program", "spl-token-2022"), ("space", 165),
                           ("parsed", {"type": "account", "info": {}})]:
            obj = fixture()
            obj["response"]["result"]["value"]["data"][field] = bad
            with self.subTest(field=field), self.assertRaises(ValueError):
                inspect(obj)


    def test_optional_api_version_does_not_accept_unknown_types(self):
        obj = fixture()
        context = obj["response"]["result"]["context"]
        del context["apiVersion"]
        self.assertEqual(inspect(obj)["context_slot"], 22)
        for bad in (True, 12, "https://example.org", "1.2.3-" + "x" * 33):
            context["apiVersion"] = bad
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                inspect(obj)

    @unittest.skipUnless(hasattr(os, "O_NOFOLLOW") and hasattr(os, "O_NONBLOCK"),
                         "safe POSIX capture open required")
    def test_cli_outputs_only_canonical_evidence_and_rejects_unsafe_input(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "private-capture.json"
            raw = json.dumps(fixture()).encode()
            path.write_bytes(raw)
            def invoke(capture=path, data=raw, *, pin=None, extra=()):
                return subprocess.run([
                    sys.executable, seam.__file__, "--capture", str(capture),
                    "--sha256", pin or sha256(data).hexdigest(), "--mint", MINT,
                    "--cluster", "devnet", "--source", "research_capture",
                    "--evaluation-ms", "2000", "--max-age-ms", "1000", *extra,
                ], capture_output=True, text=True, check=False, timeout=3)

            good = invoke()
            self.assertEqual((good.returncode, good.stderr), (0, ""))
            self.assertEqual(good.stdout, json.dumps(inspect(raw=raw), sort_keys=True,
                                                      separators=(",", ":")) + "\n")
            link = root / "private-alias.json"
            link.symlink_to(path)
            fifo = root / "private-pipe.json"
            os.mkfifo(fifo)
            large = root / "private-large.json"
            large.write_bytes(b"x" * 8193)
            malformed = root / "private-malformed.json"
            duplicate = b'{"sentinel-private-value":1,"sentinel-private-value":2}'
            malformed.write_bytes(duplicate)
            for result in (
                invoke(link), invoke(fifo), invoke(large),
                invoke(malformed, duplicate), invoke(pin="0" * 64),
                invoke(extra=("--source", "sentinel-private-value")),
                invoke(extra=("--unexpected", "sentinel-private-value")),
            ):
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, "")
                self.assertNotIn("private-", result.stderr)
                self.assertNotIn("sentinel-private-value", result.stderr)
                self.assertNotIn(MINT, result.stderr)


ACCOUNT_A = "FYjHNoFtSQ5uijKrZFyYAxvEr87hsKXkXcxkcmkBAf4r"
ACCOUNT_B = "BnsywxTcaYeNUtzrPxQUvzAWxfzZe3ZLUJ4wMMuLESnu"


def largest_fixture():
    return {
        "schema": "tradelab.solana.largest_accounts_capture.v1",
        "cluster": "devnet", "source": "research_capture", "received_at_ms": 1001,
        "request": {"jsonrpc": "2.0", "id": 8, "method": "getTokenLargestAccounts",
                    "params": [MINT, {"commitment": "finalized"}]},
        "response": {"jsonrpc": "2.0", "id": 8, "result": {
            "context": {"slot": 22, "apiVersion": "2.2.3"},
            "value": [
                {"address": ACCOUNT_A, "amount": "18446744073709551000", "decimals": 9,
                 "uiAmount": 18446744073.70955, "uiAmountString": "18446744073.709551"},
                {"address": ACCOUNT_B, "amount": "614", "decimals": 9,
                 "uiAmount": 6.14e-7, "uiAmountString": "0.000000614"},
            ],
        }},
    }


def join(largest=None, mint=None, *, raw=None, **overrides):
    mint_raw = json.dumps(fixture() if mint is None else mint).encode()
    if raw is None:
        raw = json.dumps(largest_fixture() if largest is None else largest).encode()
    args = dict(expected_mint_sha256=sha256(mint_raw).hexdigest(),
                expected_largest_sha256=sha256(raw).hexdigest(), expected_mint=MINT,
                expected_cluster="devnet", expected_source="research_capture",
                evaluation_ms=2000, max_age_ms=1000)
    return seam.inspect_largest_accounts(mint_raw, raw, **(args | overrides))


class LargestAccountEvidenceTest(unittest.TestCase):
    def test_observed_share_is_exact_without_holder_or_finality_claims(self):
        report = join()
        self.assertEqual(report["combined_observed_balance_raw"], "18446744073709551614")
        self.assertEqual(report["unaccounted_supply_raw"], "1")
        self.assertEqual(report["observed_supply_share"], {
            "numerator": "18446744073709551614", "denominator": "18446744073709551615",
        })
        self.assertEqual([a["token_account"] for a in report["token_accounts"]],
                         [ACCOUNT_A, ACCOUNT_B])
        self.assertEqual((report["rows_observed"], report["rpc_rows_cap"]), (2, 20))
        self.assertIsNone(report["developer_concentration"])
        for key in ("full_holder_coverage", "owners_verified", "risk_clearance",
                    "execution_allowed", "finality_attested"):
            self.assertIs(report[key], False)

    def test_wrong_pin_future_wrong_slot_source_and_unknown_mint_reject(self):
        for args in ({"expected_largest_sha256": "0" * 64}, {"evaluation_ms": 1000},
                     {"evaluation_ms": 2001}):
            with self.subTest(args=args), self.assertRaises(ValueError):
                join(**args)
        for focus, value in (("cluster", "mainnet-beta"), ("source", "other_capture")):
            data = largest_fixture()
            data[focus] = value
            with self.subTest(focus=focus), self.assertRaises(ValueError):
                join(data)
        data = largest_fixture()
        data["response"]["result"]["context"]["slot"] = 23
        with self.assertRaises(ValueError):
            join(data)
        for owner in (TOKEN_2022, "11111111111111111111111111111111"):
            mint = fixture()
            mint["response"]["result"]["value"]["owner"] = owner
            with self.subTest(owner=owner), self.assertRaises(ValueError):
                join(mint=mint)
        mint = fixture()
        mint["response"]["result"]["value"] = None
        with self.assertRaises(ValueError):
            join(mint=mint)

    def test_bad_rows_reject_before_any_observed_ratio(self):
        for mode in ("duplicate", "reordered", "mint", "other_decimals", "unknown_field",
                     "bad_ui", "negative", "over_supply", "no_rows", "more_than_cap", "no_balance"):
            data = largest_fixture()
            result = data["response"]["result"]
            rows = result["value"]
            if mode == "duplicate":
                rows[1]["address"] = ACCOUNT_A
            elif mode == "reordered":
                rows.reverse()
            elif mode == "mint":
                rows[1]["address"] = MINT
            elif mode == "other_decimals":
                rows[1]["decimals"] = 8
            elif mode == "unknown_field":
                rows[0]["owner"] = AUTHORITY
            elif mode == "bad_ui":
                rows[1]["uiAmountString"] = "0.000000613"
            elif mode == "negative":
                rows[1]["amount"] = "-1"
            elif mode == "over_supply":
                rows[1].update(amount="616", uiAmountString="0.000000616")
            elif mode == "no_rows":
                rows.clear()
            elif mode == "more_than_cap":
                result["value"] *= 11
            else:
                for row in rows:
                    row.update(amount="0", uiAmount=None, uiAmountString="0")
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                join(data)
        raw = json.dumps(largest_fixture()).encode().replace(b"6.14e-07", b"1e999999999999999999999")
        with self.assertRaises(ValueError):
            join(raw=raw)

    @unittest.skipUnless(hasattr(os, "O_NOFOLLOW") and hasattr(os, "O_NONBLOCK"),
                         "safe POSIX capture open required")
    def test_existing_cli_requires_and_consumes_both_new_arguments(self):
        with TemporaryDirectory() as tmp:
            a, b = Path(tmp) / "mint.json", Path(tmp) / "largest.json"
            mint_raw = json.dumps(fixture()).encode()
            largest_raw = json.dumps(largest_fixture()).encode()
            a.write_bytes(mint_raw)
            b.write_bytes(largest_raw)
            command = [sys.executable, seam.__file__, "--capture", str(a),
                       "--sha256", sha256(mint_raw).hexdigest(), "--mint", MINT,
                       "--cluster", "devnet", "--source", "research_capture",
                       "--evaluation-ms", "2000", "--max-age-ms", "1000",
                       "--largest-capture", str(b)]
            result = subprocess.run(command, capture_output=True, text=True, timeout=3)
            self.assertEqual((result.returncode, result.stdout), (2, ""))
            result = subprocess.run(command + ["--largest-sha256", sha256(largest_raw).hexdigest()],
                                    capture_output=True, text=True, timeout=3, check=True)
            self.assertEqual(json.loads(result.stdout), join())


def authorities_fixture(largest=None):
    ranked = (largest_fixture() if largest is None else largest)["response"]["result"]["value"]
    return {
        "schema": "tradelab.solana.token_accounts_capture.v1",
        "cluster": "devnet", "source": "research_capture", "received_at_ms": 1002,
        "request": {"jsonrpc": "2.0", "id": 9, "method": "getMultipleAccounts",
                    "params": [[row["address"] for row in ranked],
                               {"encoding": "jsonParsed", "commitment": "finalized", "minContextSlot": 22}]},
        "response": {"jsonrpc": "2.0", "id": 9, "result": {
            "context": {"slot": 22, "apiVersion": "2.2.3"},
            "value": [
                {"owner": LEGACY, "space": 165, "executable": False, "lamports": 123456,
                 "rentEpoch": 18446744073709551615,
                 "data": {"program": "spl-token", "space": 165,
                          "parsed": {"type": "account",
                                     "info": {"mint": MINT, "owner": AUTHORITY,
                                              "state": "initialized" if i == 0 else "frozen",
                                              "isNative": False,
                                              "tokenAmount": {k: v for k, v in row.items() if k != "address"}}}}}
                for i, row in enumerate(ranked)
            ],
        }},
    }


def inspect_authorities(obj=None, *, largest=None, **override):
    raw = lambda document: json.dumps(document, separators=(",", ":")).encode()
    mint, ranks, accounts = (
        raw(fixture()), raw(largest_fixture() if largest is None else largest),
        raw(authorities_fixture(largest) if obj is None else obj),
    )
    pins = dict(expected_mint_sha256=sha256(mint).hexdigest(),
                expected_largest_sha256=sha256(ranks).hexdigest(),
                expected_accounts_sha256=sha256(accounts).hexdigest(),
                expected_mint=MINT, expected_cluster="devnet", expected_source="research_capture",
                evaluation_ms=2000, max_age_ms=1000)
    return seam.inspect_account_authorities(mint, ranks, accounts, **(pins | override))


class AccountAuthorityEvidenceTest(unittest.TestCase):
    def test_groups_observed_authority_not_beneficial_ownership(self):
        result = inspect_authorities()
        self.assertEqual([x["token_account_state"] for x in result["observed_authority_rows"]],
                         ["initialized", "frozen"])
        self.assertEqual(result["observed_authority_groups"], [{
            "authority_address": AUTHORITY, "authority_account_kind": "unknown",
            "token_account_count": 2, "balance_raw": "18446744073709551614",
            "observed_supply_share": {
                "numerator": "18446744073709551614", "denominator": "18446744073709551615"},
        }])
        self.assertIsNone(result["developer_concentration"])
        for key in ("finality_attested", "beneficial_owners_verified", "full_holder_coverage",
                    "risk_clearance", "execution_allowed"):
            self.assertIs(result[key], False)

    def test_missing_slots_are_unknown_and_supported_prefix_is_honest(self):
        data = authorities_fixture()
        result = data["response"]["result"]
        result["value"][1] = None
        joined = inspect_authorities(data)
        self.assertEqual(joined["missing_token_accounts"], [ACCOUNT_B])
        self.assertIsNone(joined["observed_authority_groups"])
        self.assertEqual(joined["status"], "partial_missing_requested_accounts")
        self.assertEqual(joined["matched_rows_observed"], 1)
        result["value"].pop()
        data["request"]["params"][0].pop()
        joined = inspect_authorities(data)
        self.assertEqual((joined["prefix_rows_requested"], joined["ranked_rows_observed"]), (1, 2))
        self.assertIs(joined["full_holder_coverage"], False)

    def test_order_slots_amounts_owner_kind_and_capture_pins_fail_closed(self):
        for mode in ("request_reorder", "unknown_requested", "response_reorder", "other_slot",
                     "short_response", "future", "other_source", "mint", "spl_2022",
                     "wrong_amount", "unknown_owner", "bad_decimals", "bad_state", "extensions"):
            data = authorities_fixture()
            result = data["response"]["result"]
            first = result["value"][0]
            info = first["data"]["parsed"]["info"]
            if mode == "request_reorder":
                data["request"]["params"][0].reverse()
            elif mode == "unknown_requested":
                data["request"]["params"][0][1] = AUTHORITY
            elif mode == "response_reorder":
                result["value"].reverse()
            elif mode == "other_slot":
                result["context"]["slot"] = 23
            elif mode == "short_response":
                result["value"].pop()
            elif mode == "future":
                data["received_at_ms"] = 2001
            elif mode == "other_source":
                data["source"] = "other"
            elif mode == "mint":
                info["mint"] = ACCOUNT_A
            elif mode == "spl_2022":
                first["owner"] = TOKEN_2022
            elif mode == "wrong_amount":
                info["tokenAmount"]["amount"] = "7"
            elif mode == "unknown_owner":
                info["owner"] = None
            elif mode == "bad_decimals":
                info["tokenAmount"]["decimals"] = True
            elif mode == "bad_state":
                info["state"] = "uninitialized"
            else:
                info["extensions"] = []
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                inspect_authorities(data)
        with self.assertRaises(ValueError):
            inspect_authorities(expected_accounts_sha256="0" * 64)

    def test_max_supported_prefix_fits_unmodified_byte_cap(self):
        def public_key(seed):
            n = int.from_bytes(sha256(bytes([seed])).digest(), "big")
            digits = ""
            while n:
                n, digit = divmod(n, 58)
                digits = seam.BASE58[digit] + digits
            return digits
        largest = largest_fixture()
        largest["response"]["result"]["value"] = [
            {"address": public_key(i), "amount": str(20-i), "decimals": 9,
             "uiAmount": (20-i)/10**9, "uiAmountString": f"0.0000000{20-i:02}"}
            for i in range(1, 12)
        ]
        data = authorities_fixture(largest)
        with self.assertRaises(ValueError):
            inspect_authorities(data, largest=largest)
        data["request"]["params"][0].pop()
        data["response"]["result"]["value"].pop()
        result = inspect_authorities(data, largest=largest)
        self.assertEqual(result["matched_rows_observed"], 10)
        self.assertEqual(result["observed_authority_groups"][0]["balance_raw"], "145")

    @unittest.skipUnless(hasattr(os, "O_NOFOLLOW") and hasattr(os, "O_NONBLOCK"),
                         "safe POSIX capture open required")
    def test_owner_cli_explicit_three_pairs(self):
        with TemporaryDirectory() as tmp:
            paths = [Path(tmp) / name for name in ("mint", "largest", "accounts")]
            blobs = [json.dumps(x, separators=(",", ":")).encode()
                     for x in (fixture(), largest_fixture(), authorities_fixture())]
            for path, blob in zip(paths, blobs, strict=True):
                path.write_bytes(blob)
            command = [sys.executable, seam.__file__, "--capture", str(paths[0]),
                       "--sha256", sha256(blobs[0]).hexdigest(), "--mint", MINT,
                       "--cluster", "devnet", "--source", "research_capture",
                       "--evaluation-ms", "2000", "--max-age-ms", "1000",
                       "--largest-capture", str(paths[1]), "--largest-sha256",
                       sha256(blobs[1]).hexdigest(), "--accounts-capture", str(paths[2])]
            bad = subprocess.run(command, capture_output=True, text=True, timeout=3)
            self.assertEqual((bad.returncode, bad.stdout), (2, ""))
            good = subprocess.run(command + ["--accounts-sha256", sha256(blobs[2]).hexdigest()],
                                  capture_output=True, text=True, timeout=3, check=True)
            self.assertEqual(json.loads(good.stdout), inspect_authorities())


def run_review(mint=None, *, with_largest=False, accounts=None, **override):
    raw = lambda document: json.dumps(document, separators=(",", ":")).encode()
    mint_raw = raw(fixture() if mint is None else mint)
    largest_raw = raw(largest_fixture()) if with_largest else None
    accounts_raw = None if accounts is None else raw(accounts)
    pins = dict(expected_mint_sha256=sha256(mint_raw).hexdigest(), expected_mint=MINT,
                expected_cluster="devnet", expected_source="research_capture",
                evaluation_ms=2000, max_age_ms=1000, largest_capture=largest_raw,
                expected_largest_sha256=None if largest_raw is None
                else sha256(largest_raw).hexdigest(), accounts_capture=accounts_raw,
                expected_accounts_sha256=None if accounts_raw is None
                else sha256(accounts_raw).hexdigest())
    return seam.review_experimental_authorities(mint_raw, **(pins | override))


class ExperimentalAuthorityReviewTest(unittest.TestCase):
    def assert_blocked(self, result):
        self.assertEqual(result["decision"], "blocked_no_authority")
        for key in ("qualification", "risk_approval", "paper_eligible", "execution_allowed",
                    "finality_attested", "live_order_authority"):
            self.assertIs(result[key], False)

    def test_present_authorities_separately_and_combined(self):
        for mint_address, freeze_address, expected in (
            (AUTHORITY, None, ["mint_authority_present"]),
            (None, AUTHORITY, ["freeze_authority_present"]),
            (AUTHORITY, AUTHORITY, ["mint_authority_present", "freeze_authority_present"]),
            (None, None, []),
        ):
            doc = fixture()
            info = doc["response"]["result"]["value"]["data"]["parsed"]["info"]
            info.update(mintAuthority=mint_address, freezeAuthority=freeze_address)
            result = run_review(doc)
            self.assertEqual(result["disqualification_reasons"], expected)
            self.assertEqual(result["finding"],
                             "disqualifying_observations" if expected else "insufficient_evidence")
            self.assertEqual(result["unknown_reasons"], ["developer_concentration_unverified"])
            self.assert_blocked(result)

    def test_unknown_is_not_observed_safety_under_missing_stale_or_token2022(self):
        missing = fixture()
        missing["response"]["result"]["value"] = None
        unsupported = fixture()
        unsupported["response"]["result"]["value"]["owner"] = TOKEN_2022
        for doc, settings in [(missing, {}), (unsupported, {}), (fixture(), {"evaluation_ms": 2001})]:
            result = run_review(doc, **settings)
            self.assertEqual(result["finding"], "insufficient_evidence")
            self.assertEqual(result["disqualification_reasons"], [])
            self.assertEqual(result["unknown_reasons"], [
                "mint_authority_unknown", "freeze_authority_unknown", "developer_concentration_unverified",
            ])
            self.assert_blocked(result)

    def test_nearly_all_supply_under_an_authority_is_not_developer_evidence(self):
        doc = fixture()
        info = doc["response"]["result"]["value"]["data"]["parsed"]["info"]
        info["mintAuthority"] = info["freezeAuthority"] = None
        for accounts in (None, authorities_fixture()):
            result = run_review(doc, with_largest=True, accounts=accounts)
            self.assertEqual(result["finding"], "insufficient_evidence")
            self.assertEqual(result["disqualification_reasons"], [])
            self.assertEqual(result["checks"][-1], {
                "rule": "developer_concentration", "outcome": "unavailable",
                "experimental_threshold_bps": 400, "observed_developer_share": None,
            })
            context = result["observational_context"]
            self.assertEqual(context["use"], "record_only_not_developer_evidence")
            self.assertEqual(context["accounts_capture_sha256"] is None, accounts is None)
            self.assert_blocked(result)

    def test_no_future_unpinned_or_ambiguous_optional_context(self):
        for kwargs in ({"expected_mint_sha256": "0"*64}, {"evaluation_ms": 999},
                       {"accounts": authorities_fixture()},
                       {"with_largest": True, "expected_largest_sha256": "0"*64},
                       {"with_largest": True, "expected_largest_sha256": None}):
            with self.subTest(kwargs=kwargs), self.assertRaises(ValueError):
                run_review(**kwargs)
        other_slot = authorities_fixture()
        other_slot["response"]["result"]["context"]["slot"] = 23
        with self.assertRaises(ValueError):
            run_review(with_largest=True, accounts=other_slot)

    @unittest.skipUnless(hasattr(os, "O_NOFOLLOW") and hasattr(os, "O_NONBLOCK"),
                         "safe POSIX capture open required")
    def test_explicit_cli_review_is_deterministic_and_duplicate_rejected(self):
        raw = json.dumps(fixture(), separators=(",", ":")).encode()
        with TemporaryDirectory() as tmp:
            file = Path(tmp) / "capture"
            file.write_bytes(raw)
            command = [sys.executable, seam.__file__, "--capture", str(file),
                       "--sha256", sha256(raw).hexdigest(), "--mint", MINT,
                       "--cluster", "devnet", "--source", "research_capture",
                       "--evaluation-ms", "2000", "--max-age-ms", "1000",
                       "--review-experimental-rules"]
            a, b = (subprocess.run(command, capture_output=True, text=True,
                                   timeout=3, check=True) for _ in range(2))
            self.assertEqual(a.stdout, b.stdout)
            self.assertEqual(json.loads(a.stdout), run_review())
            bad = subprocess.run(command + ["--review-experimental-rules"], capture_output=True,
                                 text=True, timeout=3)
            self.assertEqual((bad.returncode, bad.stdout), (2, ""))


if __name__ == "__main__":
    unittest.main()
