"""Bounded, local Solana mint evidence; never source authentication or risk clearance."""
import argparse
from decimal import Decimal
from hashlib import sha256
from hmac import compare_digest
import json
import os
import re
import stat

LEGACY = "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA"
TOKEN_2022 = "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb"
BASE58 = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
_DIGITS = {character: index for index, character in enumerate(BASE58)}
_MAX_BYTES = 8192
_MAX_OWNER_ROWS = 10
_MAX_U64 = (1 << 64) - 1
_SAFE_INT = (1 << 53) - 1


def _unique(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise ValueError("duplicate evidence field")
        obj[key] = value
    return obj


def _bad_number(_):
    raise ValueError("expected exact JSON numbers only")


def _ui_decimal(value):
    if len(value) > 32 or not re.fullmatch(
        r"-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]{1,3})?", value
    ):
        raise ValueError("invalid RPC decimal hint")
    return Decimal(value)


def _key(value):
    if not isinstance(value, str) or not 32 <= len(value) <= 44:
        raise ValueError("invalid Solana public key")
    n = 0
    for char in value:
        digit = _DIGITS.get(char)
        if digit is None:
            raise ValueError("invalid Solana public key")
        n = n * 58 + digit
    if len(value) - len(value.lstrip("1")) + (n.bit_length() + 7) // 8 != 32:
        raise ValueError("invalid Solana public key")
    return value


def _uint(value, limit=_MAX_U64):
    if type(value) is not int or not 0 <= value <= limit:
        raise ValueError("invalid unsigned integer")
    return value


def _keys(obj, required, optional=()):
    if not isinstance(obj, dict) or not set(required) <= obj.keys() <= set(required) | set(optional):
        raise ValueError("unexpected evidence fields")


def _capture(raw, *, expected_sha256, expected_mint, expected_cluster,
             expected_source, evaluation_ms, max_age_ms, schema, method,
             allow_ui_decimal=False, expected_accounts=None):
    if (not isinstance(raw, bytes) or not 0 < len(raw) <= _MAX_BYTES
            or not isinstance(expected_sha256, str)
            or not re.fullmatch(r"[0-9a-f]{64}", expected_sha256)):
        raise ValueError("invalid evidence bytes or pin")
    digest = sha256(raw).hexdigest()
    if not compare_digest(digest, expected_sha256):
        raise ValueError("capture evidence pin mismatch")
    mint = _key(expected_mint)
    if expected_cluster not in ("mainnet-beta", "devnet", "testnet") or (
        not isinstance(expected_source, str)
        or not re.fullmatch(r"[a-z][a-z0-9_-]{0,63}", expected_source)
    ):
        raise ValueError("invalid expected cluster or source")
    _uint(evaluation_ms, _SAFE_INT)
    _uint(max_age_ms, 86_400_000)
    if not max_age_ms:
        raise ValueError("positive freshness policy required")
    try:
        doc = json.loads(raw.decode("utf-8"), object_pairs_hook=_unique,
                         parse_constant=_bad_number, parse_float=_ui_decimal if allow_ui_decimal else _bad_number)
    except (UnicodeError, RecursionError) as exc:
        raise ValueError("invalid evidence JSON") from exc
    _keys(doc, ("schema", "cluster", "source", "received_at_ms", "request", "response"))
    if (doc["schema"] != schema
            or doc["cluster"] != expected_cluster or doc["source"] != expected_source):
        raise ValueError("mint evidence provenance mismatch")
    received = _uint(doc["received_at_ms"], _SAFE_INT)
    if received > evaluation_ms:
        raise ValueError("future mint evidence")
    request, response = doc["request"], doc["response"]
    _keys(request, ("jsonrpc", "id", "method", "params"))
    _keys(response, ("jsonrpc", "id", "result"))
    if (_uint(request["id"], _SAFE_INT) != _uint(response["id"], _SAFE_INT)
            or request["jsonrpc"] != "2.0" or response["jsonrpc"] != "2.0"
            or request["method"] != method
            or not isinstance(request["params"], list) or len(request["params"]) != 2):
        raise ValueError("request not bound to response")
    subject, opts = request["params"]
    if expected_accounts is None:
        if subject != mint:
            raise ValueError("request not bound to mint")
    elif (not isinstance(subject, list) or not 1 <= len(subject) <= _MAX_OWNER_ROWS
          or subject != expected_accounts[:len(subject)]):
        raise ValueError("request not bound to ordered ranked account prefix")
    if method in ("getAccountInfo", "getMultipleAccounts"):
        _keys(opts, ("encoding", "commitment"), ("minContextSlot",))
        if opts["encoding"] != "jsonParsed":
            raise ValueError("parsed accounts require jsonParsed encoding")
    else:
        # Largest Accounts documents commitment only, not minContextSlot.
        _keys(opts, ("commitment",))
    if opts["commitment"] != "finalized":
        raise ValueError("requires explicitly requested finalized commitment")
    result = response["result"]
    _keys(result, ("context", "value"))
    ctx = result["context"]
    _keys(ctx, ("slot",), ("apiVersion",))
    if "apiVersion" in ctx and (
        not isinstance(ctx["apiVersion"], str)
        or not re.fullmatch(r"[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}(?:[-+][A-Za-z0-9.-]{1,32})?",
                            ctx["apiVersion"])
    ):
        raise ValueError("invalid RPC API version")
    slot = _uint(ctx["slot"], _SAFE_INT)
    if slot < _uint(opts.get("minContextSlot", 0), _SAFE_INT):
        raise ValueError("context below requested minimum")
    return digest, mint, received, slot, result["value"], subject


def inspect_mint(raw, *, expected_sha256, expected_mint, expected_cluster,
                 expected_source, evaluation_ms, max_age_ms):
    """Inspect an already admitted envelope. Only a separately pinned input is trusted.

    The request proves what the envelope claims was requested; Solana responses
    do not echo the queried account, attest finality, or authenticate the endpoint.
    The caller owns acquisition, cluster/source verification, and the pin.
    """
    digest, mint, received, slot, value, _ = _capture(
        raw, expected_sha256=expected_sha256, expected_mint=expected_mint,
        expected_cluster=expected_cluster, expected_source=expected_source,
        evaluation_ms=evaluation_ms, max_age_ms=max_age_ms,
        schema="tradelab.solana.mint_capture.v1", method="getAccountInfo",
    )
    report = {
        "schema": "tradelab.solana.mint_evidence.v1",
        "network": "solana", "cluster": expected_cluster, "mint": mint,
        "source": expected_source, "capture_sha256": digest,
        "requested_commitment": "finalized", "finality_attested": False,
        "received_at_ms": received, "context_slot": slot,
        "status": "stale", "program": None, "supply_raw": None, "decimals": None,
        "mint_authority": {"state": "unknown", "address": None},
        "freeze_authority": {"state": "unknown", "address": None},
        "risk_clearance": False, "execution_allowed": False,
    }
    if evaluation_ms - received > max_age_ms:
        return report
    if value is None:
        return {**report, "status": "account_missing"}
    _keys(value, ("data", "owner", "executable", "lamports", "rentEpoch"), ("space",))
    owner = _key(value["owner"])
    if value["executable"] is not False:
        raise ValueError("expected non-executable mint account")
    _uint(value["lamports"])
    _uint(value["rentEpoch"])
    if "space" in value:
        _uint(value["space"])
    report["program"] = owner
    if owner != LEGACY:
        return {**report, "status": "token_2022_unsupported" if owner == TOKEN_2022
                else "program_unsupported"}
    parsed = value["data"]
    _keys(parsed, ("program", "parsed", "space"))
    if (parsed["program"] != "spl-token" or _uint(parsed["space"]) != 82
            or ("space" in value and value["space"] != 82)):
        raise ValueError("not a legacy SPL parsed mint")
    _keys(parsed["parsed"], ("type", "info"))
    if parsed["parsed"]["type"] != "mint":
        raise ValueError("not a parsed mint")
    info = parsed["parsed"]["info"]
    _keys(info, ("decimals", "freezeAuthority", "isInitialized", "mintAuthority", "supply"))
    if info["isInitialized"] is not True:
        raise ValueError("mint is not initialized")
    supply = info["supply"]
    _raw_amount(supply)
    for field, key in (("mintAuthority", "mint_authority"), ("freezeAuthority", "freeze_authority")):
        address = info[field]
        report[key] = {"state": "absent", "address": None} if address is None else {
            "state": "present", "address": _key(address),
        }
    return {**report, "status": "observed_legacy_mint", "supply_raw": supply,
            "decimals": _uint(info["decimals"], 255)}


def _raw_amount(number):
    if not isinstance(number, str) or not re.fullmatch(r"0|[1-9][0-9]{0,19}", number):
        raise ValueError("noncanonical raw amount")
    return _uint(int(number))


def _check_ui_amount(row, amount, decimals):
    # The legacy float is transport-only. The exact UI string, if supplied,
    # must agree with the integer base units; neither drives computations.
    ui = row.get("uiAmount")
    if ui is not None and (
        type(ui) not in (int, Decimal) or not 0 <= ui <= 10**20
        or (type(ui) is Decimal and (not ui.is_finite() or abs(ui.adjusted()) > 324))
    ):
        raise ValueError("invalid UI amount hint")
    if "uiAmountString" not in row:
        return
    value = row["uiAmountString"]
    if not isinstance(value, str) or not re.fullmatch(r"(?:0|[1-9][0-9]{0,19})(?:\.[0-9]{1,255})?", value):
        raise ValueError("invalid exact UI amount")
    integral, _, fractional = value.partition(".")
    fractional = fractional.rstrip("0")
    if (len(fractional) > decimals or
            int(integral + fractional.ljust(decimals, "0")) != amount):
        raise ValueError("UI amount disagrees with raw amount")


def inspect_largest_accounts(mint_capture, largest_capture, *,
                             expected_mint_sha256, expected_largest_sha256,
                             expected_mint, expected_cluster, expected_source,
                             evaluation_ms, max_age_ms):
    """Join separately pinned, same-slot SPL observations; never infer owners."""
    shared = dict(expected_mint=expected_mint, expected_cluster=expected_cluster,
                  expected_source=expected_source, evaluation_ms=evaluation_ms,
                  max_age_ms=max_age_ms)
    mint_evidence = inspect_mint(mint_capture, expected_sha256=expected_mint_sha256, **shared)
    if mint_evidence["status"] != "observed_legacy_mint":
        raise ValueError("fresh observed legacy SPL mint supply required")
    digest, mint, received, slot, rows, _ = _capture(
        largest_capture, expected_sha256=expected_largest_sha256, **shared,
        schema="tradelab.solana.largest_accounts_capture.v1",
        method="getTokenLargestAccounts", allow_ui_decimal=True,
    )
    if slot != mint_evidence["context_slot"] or evaluation_ms - received > max_age_ms:
        raise ValueError("fresh evidence from the exact same context slot required")
    supply = _raw_amount(mint_evidence["supply_raw"])
    decimals = mint_evidence["decimals"]
    if not supply or not isinstance(rows, list) or not 1 <= len(rows) <= 20:
        raise ValueError("positive mint supply and 1–20 observed accounts required")
    addresses = set()
    previous, total = _MAX_U64, 0
    accounts = []
    for row in rows:
        _keys(row, ("address", "amount", "decimals"), ("uiAmount", "uiAmountString"))
        address = _key(row["address"])
        amount = _raw_amount(row["amount"])
        if address == mint or address in addresses or amount > previous:
            raise ValueError("invalid, duplicate or out-of-order token account")
        if _uint(row["decimals"], 255) != decimals:
            raise ValueError("observed decimals differ from legacy mint")
        _check_ui_amount(row, amount, decimals)
        previous = amount
        total += amount
        addresses.add(address)
        accounts.append({"token_account": address, "amount_raw": row["amount"]})
    if not total or total > supply:
        raise ValueError("observed account balances incompatible with mint supply")
    return {
        "schema": "tradelab.solana.largest_accounts_evidence.v1",
        "status": "observed_same_slot_largest_token_accounts",
        "network": "solana", "cluster": expected_cluster, "source": expected_source,
        "mint": mint, "program": LEGACY, "context_slot": slot,
        "mint_capture_sha256": mint_evidence["capture_sha256"], "largest_capture_sha256": digest,
        "mint_received_at_ms": mint_evidence["received_at_ms"], "largest_received_at_ms": received,
        "requested_commitment": "finalized", "finality_attested": False,
        "rows_observed": len(accounts), "rpc_rows_cap": 20, "token_accounts": accounts,
        "decimals": decimals, "mint_supply_raw": str(supply),
        "combined_observed_balance_raw": str(total), "unaccounted_supply_raw": str(supply - total),
        "observed_supply_share": {"numerator": str(total), "denominator": str(supply)},
        "coverage_scope": "observed_token_accounts_only",
        "full_holder_coverage": False, "owners_verified": False, "developer_concentration": None,
        "risk_clearance": False, "execution_allowed": False,
    }


def _observe_token_authority(account, *, mint, decimals, expected_raw):
    _keys(account, ("data", "owner", "executable", "lamports", "rentEpoch"), ("space",))
    if account["owner"] != LEGACY or account["executable"] is not False:
        raise ValueError("expected non-executable legacy SPL token account")
    _uint(account["lamports"])
    _uint(account["rentEpoch"])
    if "space" in account and _uint(account["space"]) != 165:
        raise ValueError("invalid legacy token account size")
    payload = account["data"]
    _keys(payload, ("program", "parsed", "space"))
    if payload["program"] != "spl-token" or _uint(payload["space"]) != 165:
        raise ValueError("invalid legacy token account parser")
    body = payload["parsed"]
    _keys(body, ("type", "info"))
    if body["type"] != "account":
        raise ValueError("expected parsed token account")
    info = body["info"]
    _keys(info, ("mint", "owner", "state", "isNative", "tokenAmount"),
          ("delegate", "delegatedAmount", "rentExemptReserve", "closeAuthority"))
    if (info["mint"] != mint or info["state"] not in ("initialized", "frozen")
            or type(info["isNative"]) is not bool):
        raise ValueError("invalid token account mint or state")
    # Optional delegate/close authority don't replace owner and aren't inferred.
    for key in ("delegate", "closeAuthority"):
        if key in info:
            _key(info[key])
    for key in ("delegatedAmount", "rentExemptReserve"):
        if key in info:
            hint = info[key]
            _keys(hint, ("amount", "decimals"), ("uiAmount", "uiAmountString"))
            _check_ui_amount(hint, _raw_amount(hint["amount"]), _uint(hint["decimals"], 255))
    amount = info["tokenAmount"]
    _keys(amount, ("amount", "decimals"), ("uiAmount", "uiAmountString"))
    if _uint(amount["decimals"], 255) != decimals or amount["amount"] != expected_raw:
        raise ValueError("token account does not match ranked balance")
    units = _raw_amount(amount["amount"])
    _check_ui_amount(amount, units, decimals)
    return _key(info["owner"]), units, info["state"]


def inspect_account_authorities(mint_capture, largest_capture, accounts_capture, *,
                                expected_mint_sha256, expected_largest_sha256,
                                expected_accounts_sha256, expected_mint,
                                expected_cluster, expected_source, evaluation_ms,
                                max_age_ms):
    """Group matching observed token account authorities; never classify owners."""
    shared = dict(expected_mint=expected_mint, expected_cluster=expected_cluster,
                  expected_source=expected_source, evaluation_ms=evaluation_ms,
                  max_age_ms=max_age_ms)
    largest = inspect_largest_accounts(
        mint_capture, largest_capture, expected_mint_sha256=expected_mint_sha256,
        expected_largest_sha256=expected_largest_sha256, **shared,
    )
    ranked = largest["token_accounts"]
    digest, mint, received, slot, accounts, ordered = _capture(
        accounts_capture, expected_sha256=expected_accounts_sha256, **shared,
        schema="tradelab.solana.token_accounts_capture.v1",
        method="getMultipleAccounts", allow_ui_decimal=True,
        expected_accounts=[row["token_account"] for row in ranked],
    )
    if slot != largest["context_slot"] or evaluation_ms - received > max_age_ms:
        raise ValueError("fresh account evidence from the exact same slot required")
    if not isinstance(accounts, list) or len(accounts) != len(ordered):
        raise ValueError("account response count differs from requested prefix")
    matched, missing, grouped = [], [], {}
    for ranked_row, account in zip(ranked[:len(ordered)], accounts, strict=True):
        address = ranked_row["token_account"]
        if account is None:
            missing.append(address)
            continue
        authority, amount, state = _observe_token_authority(
            account, mint=mint, decimals=largest["decimals"], expected_raw=ranked_row["amount_raw"],
        )
        matched.append({"token_account": address, "authority_address": authority,
                        "authority_account_kind": "unknown", "balance_raw": str(amount),
                        "token_account_state": state})
        count, total = grouped.get(authority, (0, 0))
        grouped[authority] = count + 1, total + amount
    supply = largest["mint_supply_raw"]
    # No aggregation at all when requested evidence is missing.
    groups = None if missing else [
        {"authority_address": authority, "authority_account_kind": "unknown",
         "token_account_count": count, "balance_raw": str(amount),
         "observed_supply_share": {"numerator": str(amount), "denominator": supply}}
        for authority, (count, amount) in sorted(grouped.items(), key=lambda item: (-item[1][1], item[0]))
    ]
    return {
        "schema": "tradelab.solana.account_authority_evidence.v1",
        "status": "partial_missing_requested_accounts" if missing
                  else "observed_ranked_prefix_account_authorities",
        "network": "solana", "cluster": expected_cluster, "source": expected_source,
        "mint": mint, "program": LEGACY, "context_slot": slot,
        "mint_capture_sha256": largest["mint_capture_sha256"],
        "largest_capture_sha256": largest["largest_capture_sha256"],
        "accounts_capture_sha256": digest, "accounts_received_at_ms": received,
        "mint_received_at_ms": largest["mint_received_at_ms"],
        "largest_received_at_ms": largest["largest_received_at_ms"],
        "requested_commitment": "finalized", "finality_attested": False,
        "ranked_rows_observed": len(ranked), "prefix_rows_requested": len(ordered),
        "prefix_rows_cap": _MAX_OWNER_ROWS, "matched_rows_observed": len(matched),
        "decimals": largest["decimals"], "mint_supply_raw": supply,
        "missing_token_accounts": missing, "observed_authority_rows": matched,
        "observed_authority_groups": groups,
        "grouping_scope": "token_account_owner_authority_not_beneficial_ownership",
        "beneficial_owners_verified": False, "developer_concentration": None,
        "full_holder_coverage": False, "risk_clearance": False, "execution_allowed": False,
    }


def review_experimental_authorities(
    mint_capture, *, expected_mint_sha256, expected_mint, expected_cluster,
    expected_source, evaluation_ms, max_age_ms, largest_capture=None,
    expected_largest_sha256=None, accounts_capture=None, expected_accounts_sha256=None,
):
    """Report observational research rule findings, not a Risk Officer decision."""
    if ((largest_capture is None) != (expected_largest_sha256 is None)
            or (accounts_capture is None) != (expected_accounts_sha256 is None)
            or (accounts_capture is not None and largest_capture is None)):
        raise ValueError("optional context captures and pins require complete linkage")
    shared = dict(expected_mint=expected_mint, expected_cluster=expected_cluster,
                  expected_source=expected_source, evaluation_ms=evaluation_ms,
                  max_age_ms=max_age_ms)
    mint = inspect_mint(mint_capture, expected_sha256=expected_mint_sha256, **shared)
    context = None
    if largest_capture is not None:
        pins = dict(expected_mint_sha256=expected_mint_sha256,
                    expected_largest_sha256=expected_largest_sha256)
        if accounts_capture is not None:
            context = inspect_account_authorities(
                mint_capture, largest_capture, accounts_capture,
                expected_accounts_sha256=expected_accounts_sha256, **pins, **shared,
            )
        else:
            context = inspect_largest_accounts(mint_capture, largest_capture, **pins, **shared)

    checks, disqualifiers, missing = [], [], []
    for field in ("mint_authority", "freeze_authority"):
        evidence = mint[field]
        status = evidence["state"]
        if status == "present":
            outcome = "disqualifying_observation"
            disqualifiers.append(field + "_present")
        elif status == "absent":
            outcome = "no_authority_observed"
        else:
            outcome = "unavailable"
            missing.append(field + "_unknown")
        checks.append({"rule": field, "observation": status, "outcome": outcome,
                       "authority_address": evidence["address"]})
    # Ownership attribution has not been qualified. Neither top account
    # balances nor SPL token-account authority groups count as developer proof.
    checks.append({
        "rule": "developer_concentration", "outcome": "unavailable",
        "experimental_threshold_bps": 400, "observed_developer_share": None,
    })
    missing.append("developer_concentration_unverified")
    return {
        "schema": "tradelab.solana.experimental_authorities_review.v1",
        "profile": "strict_legacy_spl_authorities_research_only",
        "network": "solana", "cluster": mint["cluster"], "source": mint["source"],
        "mint": mint["mint"], "context_slot": mint["context_slot"],
        "mint_status": mint["status"], "mint_capture_sha256": mint["capture_sha256"],
        "mint_received_at_ms": mint["received_at_ms"], "evaluation_ms": evaluation_ms,
        "max_age_ms": max_age_ms, "requested_commitment": "finalized",
        "finality_attested": False, "checks": checks, "unknown_reasons": missing,
        "disqualification_reasons": disqualifiers,
        "finding": "disqualifying_observations" if disqualifiers else "insufficient_evidence",
        "observational_context": None if context is None else {
            "status": context["status"],
            "largest_capture_sha256": context["largest_capture_sha256"],
            "accounts_capture_sha256": context.get("accounts_capture_sha256"),
            "use": "record_only_not_developer_evidence",
        },
        "decision": "blocked_no_authority", "risk_approval": False,
        "qualification": False, "paper_eligible": False,
        "execution_allowed": False, "live_order_authority": False,
    }


def _read_local_capture(path):
    """Open one caller-chosen regular file without following a final symlink."""
    nofollow = getattr(os, "O_NOFOLLOW", None)
    nonblock = getattr(os, "O_NONBLOCK", None)
    if nofollow is None or nonblock is None:
        raise OSError("safe capture open unavailable")
    fd = os.open(path, os.O_RDONLY | nofollow | nonblock | getattr(os, "O_CLOEXEC", 0))
    try:
        meta = os.fstat(fd)
        if not stat.S_ISREG(meta.st_mode) or not 0 < meta.st_size <= _MAX_BYTES:
            raise ValueError("invalid capture file")
        raw = bytearray()
        while len(raw) <= _MAX_BYTES:
            chunk = os.read(fd, _MAX_BYTES + 1 - len(raw))
            if not chunk:
                break
            raw.extend(chunk)
        if len(raw) > _MAX_BYTES:
            raise ValueError("invalid capture file")
        return bytes(raw)
    finally:
        os.close(fd)


class _ArgumentParser(argparse.ArgumentParser):
    def error(self, message):
        # argparse may include argument values. Treat all of them as private.
        self.exit(2, "Invalid Solana mint evidence arguments; see --help.\n")


class _Once(argparse.Action):
    def __call__(self, parser, namespace, values, option_string=None):
        if getattr(namespace, self.dest) is not None:
            parser.error("duplicate argument")
        setattr(namespace, self.dest, values)


def main(argv=None):
    parser = _ArgumentParser(description="Inspect one independently pinned local Solana mint capture.",
                             allow_abbrev=False)
    parser.add_argument("--capture", required=True, action=_Once, metavar="FILE")
    parser.add_argument("--sha256", required=True, action=_Once, metavar="HASH")
    parser.add_argument("--mint", required=True, action=_Once, metavar="ADDRESS")
    parser.add_argument("--cluster", required=True, action=_Once)
    parser.add_argument("--source", required=True, action=_Once)
    parser.add_argument("--evaluation-ms", required=True, action=_Once, type=int)
    parser.add_argument("--max-age-ms", required=True, action=_Once, type=int)
    parser.add_argument("--largest-capture", action=_Once, metavar="FILE")
    parser.add_argument("--largest-sha256", action=_Once, metavar="HASH")
    parser.add_argument("--accounts-capture", action=_Once, metavar="FILE")
    parser.add_argument("--accounts-sha256", action=_Once, metavar="HASH")
    parser.add_argument("--review-experimental-rules", action="count", default=0)
    args = parser.parse_args(argv)
    if args.review_experimental_rules > 1:
        parser.error("duplicate experimental review option")
    if ((args.accounts_capture is None) != (args.accounts_sha256 is None)
            or args.accounts_capture is not None and args.largest_capture is None):
        parser.error("paired account capture/pin and pinned largest capture required")
    if (args.largest_capture is None) != (args.largest_sha256 is None):
        parser.error("paired capture and pin required")
    try:
        raw = _read_local_capture(args.capture)
        shared = dict(expected_mint=args.mint, expected_cluster=args.cluster,
                      expected_source=args.source, evaluation_ms=args.evaluation_ms,
                      max_age_ms=args.max_age_ms)
        if args.review_experimental_rules:
            report = review_experimental_authorities(
                raw, expected_mint_sha256=args.sha256,
                largest_capture=None if args.largest_capture is None
                else _read_local_capture(args.largest_capture),
                accounts_capture=None if args.accounts_capture is None
                else _read_local_capture(args.accounts_capture),
                expected_largest_sha256=args.largest_sha256,
                expected_accounts_sha256=args.accounts_sha256, **shared,
            )
        elif args.largest_capture is None:
            report = inspect_mint(raw, expected_sha256=args.sha256, **shared)
        else:
            largest = _read_local_capture(args.largest_capture)
            pins = dict(expected_mint_sha256=args.sha256,
                        expected_largest_sha256=args.largest_sha256)
            if args.accounts_capture is None:
                report = inspect_largest_accounts(raw, largest, **pins, **shared)
            else:
                report = inspect_account_authorities(
                    raw, largest, _read_local_capture(args.accounts_capture),
                    expected_accounts_sha256=args.accounts_sha256, **pins, **shared,
                )
    except (ValueError, OSError):
        parser.exit(2, "Local Solana mint capture could not be verified.\n")
    print(json.dumps(report, sort_keys=True, separators=(",", ":"), ensure_ascii=True, allow_nan=False))


if __name__ == "__main__":
    main()
