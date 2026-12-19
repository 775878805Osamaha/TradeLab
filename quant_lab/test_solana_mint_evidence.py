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


if __name__ == "__main__":
    unittest.main()
