"""One-shot Preview Spot probes at its unchanged eight-second deadline."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
from math import isfinite
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from urllib.parse import urlencode

from binance_attributed_research import project_curl

HOST = "data-api.binance.vision"
SYMBOLS = ("BTCUSDT", "ETHUSDT")
BODY_LIMIT = 16 * 1024
DEADLINE_SECS = 8


def _url(symbols):
    if symbols == SYMBOLS:
        query = {"symbols": json.dumps(symbols, separators=(",", ":"))}
    elif symbols in ((SYMBOLS[0],), (SYMBOLS[1],)):
        query = {"symbol": symbols[0]}
    else:
        raise ValueError("unsupported preview ticker")
    return f"https://{HOST}/api/v3/ticker/24hr?{urlencode(query)}"


def _unique_items(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate ticker response key")
        result[key] = value
    return result


def _status(body, symbols, now_ms):
    if len(body) > BODY_LIMIT:
        return "oversize", {}
    try:
        payload = json.loads(body, object_pairs_hook=_unique_items)
        if len(symbols) == 1:
            payload = [payload]
        if not isinstance(payload, list) or len(payload) != len(symbols):
            return "envelope_mismatch", {}
        ages = {}
        for row in payload:
            if not isinstance(row, dict):
                return "envelope_mismatch", {}
            symbol = row["symbol"]
            last_raw, change_raw, close = row["lastPrice"], row["priceChangePercent"], row["closeTime"]
            if symbol not in symbols or symbol in ages or type(close) is not int:
                return "envelope_mismatch", {}
            if type(last_raw) not in (int, float, str) or type(change_raw) not in (int, float, str):
                return "invalid_stats", {}
            last, change = float(last_raw), float(change_raw)
            if (close <= 0 or not isfinite(last) or last <= 0
                    or not isfinite(change) or change < -100):
                return "invalid_stats", {}
            ages[symbol] = now_ms - close
        return ("verified_fresh" if all(-5_000 <= a <= 90_000 for a in ages.values())
                else "stale_or_future"), ages
    except (ValueError, TypeError, KeyError, OverflowError, RecursionError):
        return "invalid_stats", {}


def _restricted(row):
    return (row["retry_after_observed"]
            or any(400 <= row[field] < 500 for field in ("http_status", "connect_status")))


def probe(symbols, *, runner=subprocess.run):
    """Retain only known milestone labels, timing, statuses and validated ages."""
    url = _url(symbols)
    started = datetime.now(timezone.utc)
    with TemporaryDirectory(prefix="spot-preview-probe-") as directory:
        body_file = Path(directory) / "body"
        args = ["curl", "-q", "--silent", "--show-error", "--proto", "=https",
                "--connect-timeout", str(DEADLINE_SECS), "--max-time", str(DEADLINE_SECS),
                "--max-filesize", str(BODY_LIMIT), "--header", "accept: application/json",
                "--header", "cache-control: no-cache", "--verbose", "--trace-time",
                "--output", str(body_file), "--write-out", "%{json}\n%header{retry-after}",
                url]
        try:
            result = runner(args, capture_output=True, timeout=DEADLINE_SECS + 1, check=False)
            row = project_curl(result.returncode, result.stdout, result.stderr)
        except (FileNotFoundError, subprocess.TimeoutExpired):
            return {"symbols": symbols, "started_utc": started.isoformat(),
                    "outcome": "curl_not_completed", "transport": None}
        ended = datetime.now(timezone.utc)
        outcome, ages = "unverified_transport", {}
        if _restricted(row):
            outcome = "restriction_observed_stop"
        elif row["curl_exit"] == 0 and row["http_status"] == 200:
            try:
                with body_file.open("rb") as reader:
                    outcome, ages = _status(reader.read(BODY_LIMIT + 1), symbols,
                                             int(ended.timestamp() * 1000))
            except OSError:
                outcome = "body_unavailable"
        return {"symbols": symbols, "started_utc": started.isoformat(),
                "finished_utc": ended.isoformat(), "outcome": outcome,
                "snapshot_age_ms": ages, "transport": row}


def trial(*, batch=False, request=probe):
    """Run just one arm. This never switches controls on timeout or denial."""
    if batch:
        rows = [request(SYMBOLS)]
    else:
        # Mirror simultaneous Preview calls: the independent requests may
        # already be in flight when either result reports a restriction.
        with ThreadPoolExecutor(max_workers=2) as pool:
            rows = list(pool.map(request, ((s,) for s in SYMBOLS)))
    return {"schema": 1, "scope": "public_preview_24h_spot_only",
            "host": HOST, "mode": "fixed_pair_control" if batch else "independent_preview_requests",
            "deadline_seconds": DEADLINE_SECS, "rows": rows,
            "restriction_observed_stop": any(
                row["outcome"] == "restriction_observed_stop" for row in rows),
            "verified_symbols": [s for row in rows if row["outcome"] == "verified_fresh"
                                 for s in row["symbols"]]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixed-pair-control", action="store_true",
                        help="one documented two-symbol query; diagnostic only")
    args = parser.parse_args()
    receipt = trial(batch=args.fixed_pair_control)
    print(json.dumps(receipt, sort_keys=True, indent=2))
    return 3 if receipt["restriction_observed_stop"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
