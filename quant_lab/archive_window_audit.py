"""Find clean contiguous Binance Spot windows using integrity, not returns."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import BadZipFile

from long_binance_research import (
    FRAMES, MARKETS, SOURCE, _audited_write, _manifest, _month_bounds,
    read_checked_zip,
)


def audit_windows(root, symbol, frame, months, extracted):
    if symbol not in MARKETS or frame not in FRAMES:
        raise ValueError("unsupported study market/frame")
    months = tuple(months)
    bounds = [_month_bounds(month) for month in months]
    if not bounds or any(a[1] != b[0] for a, b in zip(bounds, bounds[1:])):
        raise ValueError("archive months must be consecutive and nonempty")
    accepted, rejected, windows = [], [], []
    active = None
    with TemporaryDirectory(prefix="tradelab-archive-window-") as tmp:
        for month, (start, end) in zip(months, bounds):
            stem = f"{symbol}-{frame}-{month}"
            url = f"{SOURCE}/{symbol}/{frame}/{stem}.zip"
            row = {"month": month, "source_url": url, "checksum_url": url + ".CHECKSUM"}
            try:
                raw, digest = read_checked_zip(root, stem)
                row["verified_zip_sha256"] = digest
                unit = "ms" if start.year < 2025 else "us"
                data = _audited_write(Path(tmp), stem, raw, _manifest(
                    symbol, frame, raw, extracted, source_uri=url, timestamp_unit=unit))
                if data.bars[0].time != start or data.bars[-1].close_time != end:
                    raise ValueError("incomplete or mislabeled archive month")
            except FileNotFoundError:
                row["reason"] = "missing local archive/checksum; origin availability unknown"
            except (ValueError, UnicodeError, OSError, BadZipFile) as exc:
                row["reason"] = str(exc)
            else:
                row.update({"bars": len(data.bars), "receipt": data.receipt})
                accepted.append(row)
                if active is None:
                    active = {"first_month": month, "months": 0, "bars": 0}
                    windows.append(active)
                active["last_month"] = month
                active["months"] += 1
                active["bars"] += len(data.bars)
                continue
            rejected.append(row)
            active = None
    return {
        "symbol": symbol, "timeframe": frame, "data_integrity_only": True,
        "accepted": accepted, "rejected": rejected, "clean_windows": windows,
        "longest_clean_window": max(windows, key=lambda w: w["months"], default=None),
    }


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("archives", type=Path)
    p.add_argument("report", type=Path)
    p.add_argument("--symbol", choices=MARKETS, required=True)
    p.add_argument("--frame", choices=FRAMES, required=True)
    p.add_argument("--start-year", type=int, required=True)
    p.add_argument("--end-year", type=int, required=True)
    args = p.parse_args()
    if not 2017 <= args.start_year <= args.end_year <= datetime.now(timezone.utc).year:
        p.error("invalid year range")
    months = (f"{y}-{m:02d}" for y in range(args.start_year, args.end_year + 1)
              for m in range(1, 13))
    result = audit_windows(args.archives, args.symbol, args.frame, months,
                           datetime.now(timezone.utc).isoformat())
    with args.report.open("x", encoding="utf-8") as out:
        json.dump(result, out, indent=2, allow_nan=False)
        out.write("\n")
    print(result["longest_clean_window"])


if __name__ == "__main__":
    main()
