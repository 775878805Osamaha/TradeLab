"""Strict offline audits for provider-attributed, fully closed OHLCV snapshots."""
from __future__ import annotations

import argparse
import csv
import hashlib
import hmac
import io
import json
import math
import re
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from pathlib import Path
from urllib.parse import urlsplit

UTC = timezone.utc
EPOCH = datetime(1970, 1, 1, tzinfo=UTC)
FRAMES = dict(zip(
    ("1m", "2m", "3m", "4m", "5m", "10m", "15m", "30m", "1h", "2h", "4h", "6h", "8h", "12h"),
    (60, 120, 180, 240, 300, 600, 900, 1800, 3600, 7200, 14400, 21600, 28800, 43200),
))
BINANCE_FRAMES = frozenset(FRAMES) - {"2m", "4m", "10m"}
BINANCE_FORMAT = "binance_klines_csv"
BINANCE_ARCHIVE_WINDOW = "binance_sealed_ohlcv_csv"
NORMALIZED_FORMAT = "normalized_ohlcv_csv"
COLUMNS = ("timestamp", "close_time", "open", "high", "low", "close", "volume")
NUMBER = re.compile(r"[0-9]{1,24}(?:\.[0-9]{1,24})?")
ISO = re.compile(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,6})?(?:Z|[+-]\d\d:\d\d)")
TOKEN = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.:-]{0,79}")
HASH = re.compile(r"[a-fA-F0-9]{64}")
MAX_BYTES = 128 * 1024 * 1024


@dataclass(frozen=True)
class MarketBar:
    time: datetime
    open: float
    high: float
    low: float
    close: float
    volume: float
    close_time: datetime  # Exclusive end, including Binance's final microsecond.


@dataclass(frozen=True)
class Dataset:
    bars: tuple[MarketBar, ...]
    receipt: dict


def _iso(raw):
    if not isinstance(raw, str) or not ISO.fullmatch(raw):
        raise ValueError("timestamp must be ISO 8601 with explicit offset")
    return datetime.fromisoformat(raw.replace("Z", "+00:00")).astimezone(UTC)


def _fmt(value):
    return value.isoformat().replace("+00:00", "Z")


def _number(raw, *, positive=False):
    if not isinstance(raw, str) or not NUMBER.fullmatch(raw):
        raise ValueError("expected a finite, nonnegative decimal string")
    value = Decimal(raw)
    if positive and not value > 0:
        raise ValueError("price or instrument parameter must be positive")
    return value


def _on_tick(price, tick):
    n1, d1 = price.as_integer_ratio()
    n2, d2 = tick.as_integer_ratio()
    return n1 * d2 % (d1 * n2) == 0


def _token(raw, name):
    if not isinstance(raw, str) or not TOKEN.fullmatch(raw):
        raise ValueError(f"invalid {name}")
    return raw


def _source_uri(raw, provider):
    if raw is None:
        return None
    if not isinstance(raw, str) or not raw or len(raw) > 2048 or re.search(r"[\s\x00-\x1f\\]", raw):
        raise ValueError("invalid source_uri")
    parsed = urlsplit(raw)
    if (parsed.scheme != "https" or not parsed.hostname or parsed.port not in (None, 443)
            or parsed.username is not None or parsed.password is not None or parsed.query or parsed.fragment):
        raise ValueError("source_uri must be HTTPS without credentials, query, or fragment")
    if provider == "binance" and parsed.hostname not in {
        "data.binance.vision", "data-api.binance.vision", "data.binance.com", "api.binance.com",
    }:
        raise ValueError("Binance source_uri is not a recognized Binance host")
    return raw


def _object(pairs):
    result = {}
    for k, v in pairs:
        if k in result:
            raise ValueError(f"duplicate manifest field {k}")
        result[k] = v
    return result


def _epoch(raw, unit):
    if not re.fullmatch(r"[0-9]{1,17}", raw):
        raise ValueError("invalid Binance epoch")
    try:
        return EPOCH + timedelta(microseconds=int(raw) * unit)
    except OverflowError as exc:
        raise ValueError("Binance open/close epoch outside supported dates; check timestamp_unit") from exc


def _session_ranges(raw, step, extracted):
    if not isinstance(raw, list) or not raw:
        raise ValueError("cTrader requires declared UTC trading-session intervals")
    sessions = []
    for pair in raw:
        if not isinstance(pair, list) or len(pair) != 2:
            raise ValueError("session interval must be [start, end]")
        t0, t1 = map(_iso, pair)
        if (t0 < EPOCH or t0 >= t1 or t1 > extracted
                or t0.second or t0.microsecond or (t1 - t0) % step):
            raise ValueError("session interval must cover an integral number of closed bars")
        if sessions and t0 < sessions[-1][1]:
            raise ValueError("sessions overlap or are not ordered")
        sessions.append((t0, t1))
    return sessions


def load_dataset(path, manifest_path) -> Dataset:
    """Verify raw byte digest, full expected windows, OHLCV and source attribution.

    The manifest is supplied by the caller: this audits content and temporal
    integrity, not who acquired it. No network, credentials, or gap-filling.
    """
    with Path(manifest_path).open("rb") as handle:
        manifest_bytes = handle.read(2 * 1024 * 1024 + 1)

    def read_data():
        with Path(path).open("rb") as handle:
            return handle.read(MAX_BYTES + 1)

    return _load_dataset_snapshot(manifest_bytes, read_data)


def load_dataset_bytes(raw: bytes, manifest_bytes: bytes) -> Dataset:
    """Parse already captured immutable bytes using identical admission rules."""
    if type(raw) is not bytes or type(manifest_bytes) is not bytes:
        raise ValueError("market snapshots require immutable bytes")
    return _load_dataset_snapshot(manifest_bytes, lambda: raw)


def _load_dataset_snapshot(manifest_bytes, read_data) -> Dataset:
    if not manifest_bytes or len(manifest_bytes) > 2 * 1024 * 1024:
        raise ValueError("manifest must be nonempty and at most 2 MiB")
    m = json.loads(manifest_bytes, object_pairs_hook=_object)
    if not isinstance(m, dict):
        raise ValueError("manifest must be a JSON object")
    required = {"provider", "symbol", "timeframe", "format", "extracted_at", "sha256"}
    if required - m.keys():
        raise ValueError("manifest missing required fields")
    provider = _token(m["provider"], "provider")
    symbol = _token(m["symbol"], "symbol")
    frame = _token(m["timeframe"], "timeframe")
    form = _token(m["format"], "format")
    sha = m["sha256"]
    if not isinstance(sha, str) or not HASH.fullmatch(sha):
        raise ValueError("manifest sha256 must be a 64-character hex SHA-256")
    extracted = _iso(m["extracted_at"])
    if not EPOCH < extracted <= datetime.now(UTC):
        raise ValueError("extracted_at must be a past UTC instant")
    step_seconds = FRAMES.get(frame)
    if step_seconds is None:
        raise ValueError("only listed fixed-duration intraday timeframes are supported")
    step = timedelta(seconds=step_seconds)
    source_uri = _source_uri(m.get("source_uri"), provider)
    valid_fields = required | {"source_uri", "tick_size"}
    scope = {}
    tick = _number(m["tick_size"], positive=True) if "tick_size" in m else None
    sessions = []
    archive_bounds = None
    unit = None
    if provider == "binance":
        if not re.fullmatch(r"[A-Z0-9]{5,24}", symbol) or frame not in BINANCE_FRAMES:
            raise ValueError("unsupported Binance Spot symbol syntax or timeframe")
        if form == BINANCE_FORMAT:
            valid_fields |= {"timestamp_unit"}
            if m.get("timestamp_unit") not in ("ms", "us"):
                raise ValueError("Binance requires timestamp_unit ms/us")
            unit = 1000 if m["timestamp_unit"] == "ms" else 1
        elif form == BINANCE_ARCHIVE_WINDOW:
            # Structural audit only. A manifest supplied to this parser cannot
            # authenticate itself; the bridge independently mounts sealed data.
            valid_fields |= {"archive_sha256"}
            if (not isinstance(m.get("archive_sha256"), str)
                    or not HASH.fullmatch(m["archive_sha256"]) or tick is None
                    or source_uri is not None):
                raise ValueError("sealed OHLCV snapshot requires archive pin and tick size")
        else:
            raise ValueError("unsupported Binance Spot CSV format")
        if source_uri and urlsplit(source_uri).hostname == "data.binance.vision":
            folder = rf"/klines/{symbol}/{frame}/{symbol}-{frame}-"
            pattern = r"/data/spot/(daily|monthly)" + folder + r"(\d{4}-\d{2})(-\d{2})?\.zip"
            match = re.fullmatch(pattern, urlsplit(source_uri).path)
            if match is None or ((match[1] == "daily") != (match[3] is not None)):
                raise ValueError("archive URI does not match declared Spot symbol and timeframe")
            archive_start = _iso(match[2] + (match[3] or "-01") + "T00:00:00Z")
            archive_end = (
                archive_start + timedelta(days=1) if match[1] == "daily"
                else (archive_start.replace(day=28) + timedelta(days=4)).replace(day=1)
            )
            archive_bounds = (archive_start, archive_end)
        scope = {"market": "spot", "volume_basis": "base_asset",
                 "timestamp_unit": m.get("timestamp_unit", "iso8601")}
        if form == BINANCE_ARCHIVE_WINDOW:
            scope["archive_sha256"] = m["archive_sha256"]
    elif provider == "ctrader":
        valid_fields |= {"account_scope", "server", "symbol_id", "price_basis", "contract_size", "sessions"}
        if form != NORMALIZED_FORMAT or tick is None:
            raise ValueError("cTrader requires normalized OHLCV CSV and explicit tick_size")
        if m.get("price_basis") not in ("bid", "ask", "mid"):
            raise ValueError("cTrader requires explicit bid/ask/mid price_basis")
        sessions = _session_ranges(m.get("sessions"), step, extracted)
        scope = {
            "account_scope": _token(m.get("account_scope"), "pseudonymous account_scope"),
            "server": _token(m.get("server"), "server"),
            "symbol_id": _token(m.get("symbol_id"), "symbol_id"),
            "price_basis": m["price_basis"],
            "contract_size": str(_number(m.get("contract_size"), positive=True)),
            "volume_basis": "ticks",
            "sessions": [[_fmt(a), _fmt(b)] for a, b in sessions],
        }
    else:
        raise ValueError("only binance and ctrader providers are allowed")
    if m.keys() - valid_fields:
        raise ValueError("unknown manifest field; never include credentials")
    raw = read_data()
    if not raw or len(raw) > MAX_BYTES:
        raise ValueError("input must be nonempty and at most 128 MiB")
    digest = hashlib.sha256(raw).hexdigest()
    if not hmac.compare_digest(digest, sha.lower()):
        raise ValueError("input SHA-256 does not match manifest")

    rows = csv.reader(io.StringIO(raw.decode("utf-8-sig"), newline=""), strict=True)
    if form in (NORMALIZED_FORMAT, BINANCE_ARCHIVE_WINDOW) and tuple(next(rows, ())) != COLUMNS:
        raise ValueError("normalized CSV columns must be: " + ",".join(COLUMNS))
    bars = []
    si = 0
    expected_next = sessions[0][0] if sessions else None
    for row in rows:
        try:
            if form == BINANCE_FORMAT:
                if len(row) != 12:
                    raise ValueError("native Binance CSV requires exactly 12 fields")
                t = _epoch(row[0], unit)
                end = _epoch(row[6], unit) + timedelta(microseconds=unit)
                vals = row[1:6]
                if ((t - EPOCH) % step
                        or end != t + step):
                    raise ValueError("native Binance open/close timestamps not on the declared UTC timeframe")
            else:
                if len(row) != 7:
                    raise ValueError("normalized CSV requires exactly seven fields")
                t, end = map(_iso, row[:2])
                vals = row[2:]
                if t < EPOCH or end != t + step or (form == BINANCE_ARCHIVE_WINDOW and (t - EPOCH) % step):
                    raise ValueError("close must be exclusive and on the declared timeframe")
            if end > extracted:
                raise ValueError("unclosed candle after extraction cutoff")
            if expected_next is not None and t != expected_next:
                raise ValueError("gap, duplicate, out-of-order, or out-of-session candle")
            if sessions and si == len(sessions):
                raise ValueError("extra candle beyond declared trading sessions")
            o, h, low, c = (_number(v, positive=True) for v in vals[:4])
            v = _number(vals[4])
            if low > min(o, c) or h < max(o, c):
                raise ValueError("inconsistent OHLC bounds")
            if tick is not None and not all(_on_tick(x, tick) for x in (o, h, low, c)):
                raise ValueError("price not aligned to declared tick_size")
            if provider == "ctrader" and v != v.to_integral_value():
                raise ValueError("cTrader tick volume must be integral")
            prices = tuple(map(float, (o, h, low, c)))
            # Downstream backtests use float; refuse materially collapsed adjacent prices.
            if (len(set(prices)) != len({o, h, low, c}) or not all(map(math.isfinite, prices))
                    or (tick is not None and float(tick) < math.ulp(max(prices)))):
                raise ValueError("price precision cannot be represented by this engine")
            bars.append(MarketBar(t, *prices, float(v), end))
            expected_next = end
            if sessions and end == sessions[si][1]:
                si += 1
                if si < len(sessions):
                    expected_next = sessions[si][0]
            elif sessions and end > sessions[si][1]:
                raise ValueError("candle crosses declared session close")
        except (ValueError, OverflowError) as exc:
            raise ValueError(f"line {rows.line_num}: {exc}") from exc
    if not bars or (sessions and si != len(sessions)):
        raise ValueError("empty data or incomplete declared session coverage")
    if archive_bounds and (bars[0].time, bars[-1].close_time) != archive_bounds:
        raise ValueError("incomplete or mismatched declared Binance archive period")
    receipt = {
        "schema": "tradelab.market-data.audit.v1",
        "provenance": "caller_attributed_not_authenticated",
        "sha256": digest,
        "manifest_sha256": hashlib.sha256(manifest_bytes).hexdigest(),
        "bytes": len(raw), "provider": provider, "symbol": symbol, "timeframe": frame,
        "format": form, "source_uri": source_uri, "extracted_at": _fmt(extracted),
        "first_open": _fmt(bars[0].time), "last_close_exclusive": _fmt(bars[-1].close_time),
        "bar_count": len(bars), "tick_size": str(tick) if tick is not None else None,
        "price_basis": scope.get("price_basis", "last_trade"),
        "spread_available": False, "gaps_filled": 0, "scope": scope,
    }
    return Dataset(tuple(bars), receipt)


def write_receipt(dataset: Dataset, output):
    """Create a new receipt, never replace prior evidence."""
    with Path(output).open("x", encoding="utf-8") as file:
        json.dump(dataset.receipt, file, indent=2, sort_keys=True, allow_nan=False)
        file.write("\n")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv")
    parser.add_argument("manifest")
    parser.add_argument("--receipt", required=True)
    args = parser.parse_args(argv)
    try:
        write_receipt(load_dataset(args.csv, args.manifest), args.receipt)
    except (ValueError, OSError, csv.Error) as exc:
        parser.exit(2, f"Market-data audit failed: {exc}\n")


if __name__ == "__main__":
    main()
