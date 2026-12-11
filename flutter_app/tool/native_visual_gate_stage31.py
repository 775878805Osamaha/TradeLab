"""Private TradingView plot calibration and exact source-input fence.

Raster comparison never consumes substitute market data. Grid calibration
alone is useful even when paid CSV or authenticated Native Logs are blocked.
"""
import argparse
from decimal import Decimal, InvalidOperation
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re

from PIL import Image

from native_chart_geometry import fit
from pine_pixel_compare import strict_object

_STEP = 300_000
_PALETTES = {"light": frozenset({211}), "dark": frozenset({47, 48})}
_MAX_BYTES = 4 << 20
_NUMBER = re.compile(r"[0-9]{1,14}(?:\.[0-9]{1,8})?\Z")
_LOG = re.compile(r"TL31\|([0-9]{13})((?:\|[0-9.]+){5})(?![\w.|])")


def _raw(path, digest):
    with path.open("rb") as f:
        value = f.read(_MAX_BYTES + 1)
    if len(value) > _MAX_BYTES or sha256(value).hexdigest() != digest:
        raise ValueError("Evidence exceeds its limit or fingerprint differs")
    return value


def _json(raw):
    return json.loads(raw, object_pairs_hook=strict_object)


def _range(start, end):
    if (type(start) is not int or type(end) is not int or start % _STEP or
            end % _STEP or not 0 < end - start <= 500 * _STEP):
        raise ValueError("Expected a bounded inclusive five-minute UTC range")
    return tuple(range(start, end + 1, _STEP))


def _decimal(value):
    if not isinstance(value, str) or not _NUMBER.fullmatch(value):
        raise ValueError("Expected exact finite decimal source text")
    try:
        return Decimal(value)
    except InvalidOperation as e:
        raise ValueError("Invalid candle number") from e


def _row(values):
    o, h, l, c, v = map(_decimal, values)
    if not 0 < l <= min(o, c) <= max(o, c) <= h or v < 0:
        raise ValueError("Invalid OHLCV envelope")
    return o, h, l, c, v


def _native(raw, expected):
    rows = {}
    for line in raw.decode("utf-8-sig").splitlines():
        if "TL31|" not in line:
            continue
        match = _LOG.search(line)
        if match is None or line.count("TL31|") != 1:
            raise ValueError("Malformed TradingView log row")
        t = int(match[1])
        if t not in expected or t in rows:
            raise ValueError("Out-of-range or repeated TradingView candle")
        rows[t] = _row(match[2][1:].split("|"))
    if tuple(rows) != expected:
        raise ValueError("TradingView log does not cover every ordered closed candle")
    return rows


def _candidate(raw, expected):
    records = _json(raw)
    if type(records) is not list or len(records) != len(expected):
        raise ValueError("Candidate rows must cover the exact range")
    result = {}
    for row, start in zip(records, expected, strict=True):
        if (type(row) is not list or len(row) < 7 or type(row[0]) is not int
                or type(row[6]) is not int or row[0] != start or row[6] != start + _STEP - 1):
            raise ValueError("Missing, reordered or unsealed candidate candle")
        result[start] = _row(row[1:6])
    return result


def qualify(native, candidate, *, start, end):
    expected = _range(start, end)
    a, b = _native(native, expected), _candidate(candidate, expected)
    fields = ("open", "high", "low", "close", "volume")
    mismatches = [
        {"open_utc_ms": t, "fields": [f for f, x, y in zip(fields, a[t], b[t]) if x != y]}
        for t in expected if a[t] != b[t]
    ]
    return {"exact_source_ohlcv": not mismatches, "candles_compared": len(expected),
            "fields_compared": 5 * len(expected), "mismatches": mismatches,
            "native_logs_sha256": sha256(native).hexdigest(),
            "candidate_ohlcv_sha256": sha256(candidate).hexdigest()}


def calibrate(raw, spec):
    expected = _range(spec["start_open_ms"], spec["end_open_ms"])
    if spec["symbol"] != "BINANCE:BTCUSDT" or spec["timeframe"] != "5" or spec["timezone"] != "UTC":
        raise ValueError("Capture identity or timeframe does not match the scoped witness")
    if spec["theme"] not in _PALETTES:
        raise ValueError("Unknown native palette")
    with Image.open(BytesIO(raw), formats=("PNG",)) as original:
        if (original.mode not in ("RGB", "RGBA") or getattr(original, "n_frames", 1) != 1
                or list(original.size) != spec["image_size"] or original.width * original.height > 4_000_000):
            raise ValueError("Require a bounded, matching-size lossless chart PNG")
        image = original.convert("RGB")
    left, top, right, bottom = spec["plot_box"]
    if (any(type(v) is not int for v in (left, top, right, bottom)) or
            not 0 <= left < right <= image.width or not 0 <= top < bottom <= image.height):
        raise ValueError("Invalid integer plot bounds")
    color = _PALETTES[spec["theme"]]
    pixel = image.load()

    def support(locations):
        return sum(1 for p in locations if (pixel[p][0] in color and len(set(pixel[p])) == 1))

    prices, times = [], []
    for price, y in spec["price_marks"]:
        if type(y) is not int or not top <= y < bottom or support((x, y) for x in range(left, right)) < 40:
            raise ValueError("Price mark has no independently measured native grid support")
        prices.append((float(_decimal(price)), y))
    for t, x in spec["time_marks"]:
        if type(t) is not int or t not in expected or type(x) is not int or not left <= x < right or support((x, y) for y in range(top, bottom)) < 40:
            raise ValueError("Time mark has no independently measured native grid support")
        times.append(((t - expected[0]) // _STEP, x))
    px, py = fit(times, 1), fit(prices, -1)
    # Ensure time marks calibrate the declared viewport, not a shifted range.
    first_center, last_center = px.at(0), px.at(len(expected) - 1)
    if not (left - 1 <= first_center < left + px.slope + 1
            and right - px.slope - 1 < last_center <= right + 1):
        raise ValueError("Native ruler positions do not bound the declared first and last candles")
    return {
        "reference_sha256": sha256(raw).hexdigest(),
        "scope": "native grid calibration, not TradeLab raster parity",
        "viewport": {
            "theme": spec["theme"], "pixel_dimensions": list(image.size), "plot_box": spec["plot_box"],
            "open_utc_ms": [expected[0], expected[-1]], "candles_across_plot": len(expected),
            "first_center_x": first_center, "last_center_x": last_center,
            "bar_spacing_px": px.slope,
            "price_fit_origin_y": py.origin, "price_fit_px_per_unit": py.slope,
            "max_time_mark_residual_px": px.max_residual,
            "max_price_mark_residual_px": py.max_residual,
            "verified_marks": {"price": len(prices), "time": len(times)},
        },
        "exact_source_ohlcv": None,
        "tradelab_pixel_parity": "not_tested",
    }


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("capture_spec", type=Path)
    p.add_argument("--native-logs", type=Path)
    p.add_argument("--native-sha256")
    p.add_argument("--candidate-data", type=Path)
    p.add_argument("--candidate-sha256")
    args = p.parse_args()
    spec = _json(args.capture_spec.read_bytes())
    report = calibrate(_raw(args.capture_spec.parent / spec["file"], spec["reference_sha256"]), spec)
    fields = (args.native_logs, args.native_sha256, args.candidate_data, args.candidate_sha256)
    if any(fields):
        if not all(fields):
            p.error("both independently pinned input documents are required")
        report.update(qualify(_raw(args.native_logs, args.native_sha256),
                              _raw(args.candidate_data, args.candidate_sha256),
                              start=spec["start_open_ms"], end=spec["end_open_ms"]))
    print(json.dumps(report, indent=2, sort_keys=True, allow_nan=False))
    return int(report["exact_source_ohlcv"] is False)


if __name__ == "__main__":
    raise SystemExit(main())
