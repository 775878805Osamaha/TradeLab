"""Multi-market historical development-only reproduction from verified Spot archives."""
import argparse
from datetime import datetime, timedelta, timezone
from hashlib import sha256
import json
from pathlib import Path
import re
from tempfile import TemporaryDirectory
from time import perf_counter
from zipfile import ZipFile

from market_data import load_dataset
from pipeline import arabic_report, development
from research_families import development_families

MARKETS = ("BTCUSDT", "ETHUSDT", "SOLUSDT")
FRAMES = ("1h", "4h")
MONTHS = ("2025-01", "2025-02", "2025-03")
ANNUAL_MONTHS = tuple(f"2025-{n:02d}" for n in range(1,13))
MULTIYEAR_MONTHS = tuple(f"{y}-{m:02d}" for y in range(2021, 2026) for m in range(1, 13))
SOURCE = "https://data.binance.vision/data/spot/monthly/klines"
MAX_ARCHIVE_BYTES = 2 * 1024 * 1024


def _digest(blob):
    return sha256(blob).hexdigest()


def read_checked_zip(root, stem):
    name = stem + ".zip"
    path = root / name
    check = root / (name + ".CHECKSUM")
    if check.stat().st_size > 512 or path.stat().st_size > MAX_ARCHIVE_BYTES:
        raise ValueError("invalid archive/checksum size")
    fields = check.read_text(encoding="ascii").split()
    if (len(fields) != 2 or fields[1].lstrip("*") != name
            or not re.fullmatch(r"[a-f0-9]{64}", fields[0])):
        raise ValueError(f"wrong checksum file for {name}")
    expected = fields[0]
    if _digest(path.read_bytes()) != expected:
        raise ValueError(f"SHA-256 mismatch: {name}")
    with ZipFile(path) as z:
        [item] = z.infolist()
        if item.filename != stem + ".csv" or not 0 < item.file_size <= MAX_ARCHIVE_BYTES:
            raise ValueError(f"unexpected member: {name}")
        raw = z.read(item)
    if not raw.endswith(b"\n"):
        raise ValueError(f"unterminated CSV: {name}")
    return raw, expected


def _manifest(symbol, frame, raw, extracted, *, source_uri=None, timestamp_unit="us"):
    result = {
        "provider": "binance",
        "symbol": symbol,
        "timeframe": frame,
        "extracted_at": extracted,
        "sha256": _digest(raw),
        "format": "binance_klines_csv",
        "timestamp_unit": timestamp_unit,
    }
    if source_uri is not None:
        result["source_uri"] = source_uri
    return result


def _audited_write(folder, stem, raw, manifest):
    csv = folder / (stem + ".csv")
    meta = folder / (stem + ".manifest.json")
    with csv.open("xb") as out:
        out.write(raw)
    with meta.open("x", encoding="utf-8") as out:
        json.dump(manifest, out, indent=2)
    return load_dataset(csv, meta)


def _month_bounds(month):
    if not isinstance(month, str) or not re.fullmatch(r"[0-9]{4}-(0[1-9]|1[0-2])", month):
        raise ValueError("invalid archive month")
    start = datetime.fromisoformat(month + "-01T00:00:00+00:00")
    following = (start.replace(day=28) + timedelta(days=4)).replace(day=1)
    return start, following


def _normalize_klines_us(raw, unit):
    if unit == "us":
        return raw.splitlines(keepends=True)
    # Native Binance close time is inclusive. Expand its final millisecond
    # to the final microsecond, preserving the exclusive candle boundary.
    rows = []
    for row in raw.splitlines(keepends=True):
        fields = row.split(b",")
        fields[0] = str(int(fields[0]) * 1000).encode("ascii")
        fields[6] = str(int(fields[6]) * 1000 + 999).encode("ascii")
        rows.append(b",".join(fields))
    return rows


def run_market(archive_root, output, symbol, frame, extracted, *, months=None, families=False):
    if symbol not in MARKETS or frame not in FRAMES:
        raise ValueError("unsupported study market/frame")
    month_names = tuple(MONTHS if months is None else months)
    if not month_names:
        raise ValueError("archive month list cannot be empty")
    bounds = [_month_bounds(month) for month in month_names]
    if any(left[1] != right[0] for left, right in zip(bounds, bounds[1:])):
        raise ValueError("archive months must be consecutive")
    lineage, chunks = [], []
    preceding_close = None
    # Full public archives exist temporarily for integrity verification;
    # persist only the development slice in the research output directory.
    with TemporaryDirectory(prefix="tradelab-archive-audit-") as temp:
        audit = Path(temp)
        for month, (start, end) in zip(month_names, bounds):
            stem = f"{symbol}-{frame}-{month}"
            url = f"{SOURCE}/{symbol}/{frame}/{stem}.zip"
            raw, zip_sha = read_checked_zip(archive_root, stem)
            unit = "ms" if start.year < 2025 else "us"
            month_data = _audited_write(audit, stem, raw,
                        _manifest(symbol, frame, raw, extracted, source_uri=url, timestamp_unit=unit))
            if month_data.bars[0].time != start or month_data.bars[-1].close_time != end:
                raise ValueError(f"incomplete or mislabeled archive month: {stem}")
            if preceding_close is not None and month_data.bars[0].time != preceding_close:
                raise ValueError(f"missing or overlapping bars at month boundary: {stem}")
            preceding_close = month_data.bars[-1].close_time
            lineage.append({"source_url": url, "checksum_url": url + ".CHECKSUM",
                            "archive_sha256": zip_sha, "receipt": month_data.receipt})
            chunks.extend(_normalize_klines_us(raw, unit))

    source_bars = len(chunks)
    limit = source_bars * 4 // 5
    dev = b"".join(chunks[:limit])
    inp = _audited_write(output, f"{symbol}-{frame}-development", dev,
                         _manifest(symbol, frame, dev, extracted))
    now = perf_counter()
    result = development(inp, source_bars)
    legacy_time = (perf_counter()-now)*1000
    now = perf_counter()
    additional = development_families(inp,source_bars) if families else None
    return {"symbol": symbol, "timeframe": frame, "source_bar_count": source_bars,
            "public_remainder_excluded": source_bars - limit,
            "private_holdout_used": False, "archives": lineage,
            "development_timestamp_unit": "us", "development_sha256": inp.receipt["sha256"],
            "wall_ms": legacy_time,
            "families_wall_ms": (perf_counter()-now)*1000 if families else None,
            "family_report": additional,
            "report": result, "arabic_report": arabic_report(result)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archives", type=Path)
    parser.add_argument("new_output_dir", type=Path)
    parser.add_argument("--symbols", nargs="+", choices=MARKETS, default=MARKETS)
    parser.add_argument("--frames", nargs="+", choices=FRAMES, default=FRAMES)
    period = parser.add_mutually_exclusive_group()
    period.add_argument("--annual-2025", action="store_true")
    period.add_argument("--multiyear-2021-2025", action="store_true")
    period.add_argument("--months", nargs="+", metavar="YYYY-MM")
    parser.add_argument("--families",action="store_true")
    args = parser.parse_args()
    if len(args.symbols) != len(set(args.symbols)) or len(args.frames) != len(set(args.frames)):
        parser.error("duplicate market or frame")
    args.new_output_dir.mkdir(exist_ok=False, mode=0o700)
    extracted = datetime.now(timezone.utc).isoformat()
    runs = [run_market(args.archives, args.new_output_dir, s, f, extracted,
                       months=(MULTIYEAR_MONTHS if args.multiyear_2021_2025 else
                               ANNUAL_MONTHS if args.annual_2025 else args.months),
                       families=args.families)
            for s in args.symbols for f in args.frames]
    with (args.new_output_dir / "long_study.json").open("x", encoding="utf-8") as out:
        json.dump({"mode": "public_historical_development_only_not_holdout",
                   "tuning_thresholds_changed": False, "runs": runs}, out,
                  indent=2, allow_nan=False, ensure_ascii=False)
    for run in runs:
        r = run["report"]
        print(run["symbol"], run["timeframe"], run["source_bar_count"],
              r["development_window"]["bars"], r["variants_tested"],
              r["validation_passed"], f"{run['wall_ms']:.2f} ms",
              "families", run["family_report"]["validation_passed"] if args.families else None)


if __name__ == "__main__":
    main()
