"""Bounded, local Solana mint evidence; never source authentication or risk clearance."""
import argparse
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


def inspect_mint(raw, *, expected_sha256, expected_mint, expected_cluster,
                 expected_source, evaluation_ms, max_age_ms):
    """Inspect an already admitted envelope. Only a separately pinned input is trusted.

    The request proves what the envelope claims was requested; Solana responses
    do not echo the queried account, attest finality, or authenticate the endpoint.
    The caller owns acquisition, cluster/source verification, and the pin.
    """
    if (not isinstance(raw, bytes) or not 0 < len(raw) <= _MAX_BYTES
            or not isinstance(expected_sha256, str)
            or not re.fullmatch(r"[0-9a-f]{64}", expected_sha256)):
        raise ValueError("invalid evidence bytes or pin")
    digest = sha256(raw).hexdigest()
    if not compare_digest(digest, expected_sha256):
        raise ValueError("mint evidence pin mismatch")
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
                         parse_constant=_bad_number, parse_float=_bad_number)
    except (UnicodeError, RecursionError) as exc:
        raise ValueError("invalid evidence JSON") from exc
    _keys(doc, ("schema", "cluster", "source", "received_at_ms", "request", "response"))
    if (doc["schema"] != "tradelab.solana.mint_capture.v1"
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
            or request["method"] != "getAccountInfo"
            or not isinstance(request["params"], list) or len(request["params"]) != 2
            or request["params"][0] != mint):
        raise ValueError("mint request not bound to response")
    opts = request["params"][1]
    _keys(opts, ("encoding", "commitment"), ("minContextSlot",))
    if opts["encoding"] != "jsonParsed" or opts["commitment"] != "finalized":
        raise ValueError("requires jsonParsed and requested finalized commitment")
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
    value = result["value"]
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
    if not isinstance(supply, str) or not re.fullmatch(r"0|[1-9][0-9]{0,19}", supply):
        raise ValueError("noncanonical raw supply")
    _uint(int(supply))
    for field, key in (("mintAuthority", "mint_authority"), ("freezeAuthority", "freeze_authority")):
        address = info[field]
        report[key] = {"state": "absent", "address": None} if address is None else {
            "state": "present", "address": _key(address),
        }
    return {**report, "status": "observed_legacy_mint", "supply_raw": supply,
            "decimals": _uint(info["decimals"], 255)}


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
    args = parser.parse_args(argv)
    try:
        report = inspect_mint(
            _read_local_capture(args.capture), expected_sha256=args.sha256,
            expected_mint=args.mint, expected_cluster=args.cluster, expected_source=args.source,
            evaluation_ms=args.evaluation_ms, max_age_ms=args.max_age_ms,
        )
    except (ValueError, OSError):
        parser.exit(2, "Local Solana mint capture could not be verified.\n")
    print(json.dumps(report, sort_keys=True, separators=(",", ":"), ensure_ascii=True, allow_nan=False))


if __name__ == "__main__":
    main()
