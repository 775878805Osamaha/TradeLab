"""Compare aligned closed bars from independent TradingView and TradeLab runs.

Input budget is only for offline evidence; this does not affect product limits.
The caller verifies the provenance of the TradingView export. This tool
verifies numerical agreement; it cannot certify provenance from numbers alone.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
from decimal import Decimal, InvalidOperation, localcontext
from pathlib import Path

BAR_FIELDS = ("open", "high", "low", "close", "volume")
SERIES = {
    "EMA": ("ema",),
    "SMA": ("sma",),
    "WMA": ("wma",),
    "RSI": ("rsi",),
    "MACD": ("macd", "macd_signal", "macd_hist"),
    "Supertrend": ("supertrend", "supertrend_direction"),
    "ATR": ("atr",),
    "ADX": ("adx",),
    "DMI": ("di_plus", "di_minus", "adx"),
    "Bollinger Bands": ("bb_basis", "bb_upper", "bb_lower"),
    "VWAP": ("vwap",),
    "Volume": ("volume_plot",),
    "Stochastic": ("stoch_k", "stoch_d"),
}
FIELDS = tuple(dict.fromkeys(field for fields in SERIES.values() for field in fields))
MAX_BYTES = 32 * 1024 * 1024
MAX_ROWS = 50000
NULLS = {"", "na", "NaN"}
ABSOLUTE = Decimal("1e-8")


def _number(raw: str | None, *, allow_null: bool = False) -> Decimal | None:
    if not isinstance(raw, str) or len(raw) > 64:
        raise ValueError("invalid numeric field")
    raw = raw.strip()
    if allow_null and raw in NULLS:
        return None
    try:
        value = Decimal(raw)
    except InvalidOperation as exc:
        raise ValueError("invalid numeric field") from exc
    if not value.is_finite() or abs(value.adjusted()) > 30:
        raise ValueError("nonfinite or unbounded numeric field")
    return value


def read_csv(path: Path, fields: tuple[str, ...]):
    with path.open("rb") as source:
        raw = source.read(MAX_BYTES + 1)
    if not raw or len(raw) > MAX_BYTES:
        raise ValueError("evidence file outside size limits")
    table = csv.DictReader(io.StringIO(raw.decode("utf-8-sig"), newline=""))
    headers = table.fieldnames or []
    if (
        len(headers) != len(set(headers))
        or not set(("utc_open_ms", "confirmed", *BAR_FIELDS, *fields)).issubset(headers)
    ):
        raise ValueError("missing or duplicate evidence columns")
    bars = []
    prior = -1
    for row in table:
        if len(bars) == MAX_ROWS or None in row or any(v is None for v in row.values()):
            raise ValueError("evidence row count or shape")
        if row["confirmed"] != "1":
            raise ValueError("only explicitly confirmed closed bars qualify")
        raw_time = row["utc_open_ms"]
        if not raw_time.isascii() or not raw_time.isdigit() or len(raw_time) > 15:
            raise ValueError("invalid UTC open time")
        opened = int(raw_time)
        if opened <= prior:
            raise ValueError("duplicate or unordered UTC open time")
        prior = opened
        inputs = tuple(_number(row[field]) for field in BAR_FIELDS)
        outputs = {field: _number(row[field], allow_null=True) for field in fields}
        bars.append((opened, inputs, outputs))
    return bars, hashlib.sha256(raw).hexdigest()


def compare(
    tv_file: Path,
    tradelab_file: Path,
    *,
    minimum_finite: int = 100,
    names: tuple[str, ...] = tuple(SERIES),
):
    if minimum_finite < 100:
        raise ValueError("at least 100 finite comparisons per series required")
    if not names or len(set(names)) != len(names) or any(name not in SERIES for name in names):
        raise ValueError("unknown or duplicate indicator selection")
    fields = tuple(dict.fromkeys(field for name in names for field in SERIES[name]))
    tv, tv_digest = read_csv(tv_file, fields)
    tl, tl_digest = read_csv(tradelab_file, fields)
    if len(tv) != len(tl) or not tv:
        raise ValueError("closed-bar row counts do not match")
    if any((a[0], a[1]) != (b[0], b[1]) for a, b in zip(tv, tl, strict=True)):
        raise ValueError("UTC and OHLCV must match exactly before comparing indicators")

    results = {
        field: {"finite": 0, "both_na": 0, "mismatches": 0, "first_mismatch_bar": None}
        for field in fields
    }
    with localcontext() as context:
        context.prec = 64
        for i, (a, b) in enumerate(zip(tv, tl, strict=True)):
            for field in fields:
                expected, actual = a[2][field], b[2][field]
                result = results[field]
                if expected is None and actual is None:
                    result["both_na"] += 1
                    continue
                equal = False
                if expected is not None and actual is not None:
                    result["finite"] += 1
                    if field in {"supertrend_direction", "volume_plot"}:
                        equal = expected == actual
                    else:
                        delta = abs(expected - actual)
                        equal = delta <= ABSOLUTE
                if not equal:
                    result["mismatches"] += 1
                    if result["first_mismatch_bar"] is None:
                        result["first_mismatch_bar"] = i
    indicators = {
        title: (
            "numeric_match"
            if all(
                not results[field]["mismatches"]
                and results[field]["finite"] >= minimum_finite
                for field in SERIES[title]
            )
            else "not_qualified"
        )
        for title in names
    }
    return {
        "schema": "tradelab.preview.indicators.numeric-comparison.v1",
        "provenance_verified": False,
        "rows": len(tv),
        "minimum_finite": minimum_finite,
        "absolute_tolerance": str(ABSOLUTE),
        "tradingview_input_sha256": tv_digest,
        "tradelab_input_sha256": tl_digest,
        "indicators": indicators,
        "series": results,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tradingview_csv", type=Path)
    parser.add_argument("tradelab_csv", type=Path)
    parser.add_argument("--indicator", choices=SERIES, action="append",
                        help="compare only this indicator; repeat to select several")
    args = parser.parse_args()
    try:
        receipt = compare(args.tradingview_csv, args.tradelab_csv,
                          names=tuple(args.indicator or SERIES))
    except (ValueError, OSError, csv.Error) as exc:
        # OSError strings can contain local paths.
        parser.exit(2, (str(exc) if isinstance(exc, ValueError) else "cannot read evidence") + "\n")
    print(json.dumps(receipt, indent=2))
    return int("not_qualified" in receipt["indicators"].values())


if __name__ == "__main__":
    raise SystemExit(main())
