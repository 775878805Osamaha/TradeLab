"""Owner-local console for TradeLab public historical data (no broker auth)."""
from argparse import ArgumentParser
from dataclasses import asdict
from datetime import date, datetime, timezone
from decimal import Decimal
from itertools import islice
import json
from pathlib import Path
import sys

from .binance_archive import BinanceArchiveKey, INTERVAL_MS, download_binance_archive
from .binance_keepalive import download_binance_keepalive
from .deep_replay import DeepReplayTimeline
from .exchange import export_part, import_part
from .jobs import IndexedCoverageError, backtest_indexed, sync_binance_archives
from .reconcile import audit_daily_replacement
from .store import HistoryStore, INGEST_ROWS, SeriesKey


def _utc(value):
    moment = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if moment.tzinfo is None or moment.utcoffset().total_seconds():
        raise ValueError("timestamp requires UTC offset Z or +00:00")
    if moment.microsecond % 1000:
        raise ValueError("timestamp precision is millisecond UTC")
    delta = moment - datetime(1970, 1, 1, tzinfo=timezone.utc)
    return (delta.days*86400 + delta.seconds)*1000 + delta.microseconds//1000


def _path(path):
    path = Path(path)
    candidates = (*path.parts, *path.resolve().parts)
    if any("holdout" in token.casefold() for token in candidates):
        raise ValueError("this console will not accept a Holdout path")
    return path


def _periods(first, end, bucket):
    start = date.fromisoformat(first)
    stop = date.fromisoformat(end)
    if stop <= start:
        raise ValueError("archive range needs increasing dates")
    if bucket == "monthly" and (start.day != 1 or stop.day != 1):
        raise ValueError("monthly archive plan requires first-of-month bounds")
    while start < stop:
        yield start.isoformat() if bucket == "daily" else start.isoformat()[:7]
        if bucket == "daily":
            start = date.fromordinal(start.toordinal()+1)
        else:
            start = date(start.year + (start.month == 12), start.month % 12 + 1, 1)


def _encode(value):
    if isinstance(value, Decimal):
        return str(value)
    raise TypeError("unexpected receipt value")


def main(argv=None):
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--db", required=True, type=_path,
                        help="private app-owned SQLite path")
    parser.add_argument("--symbol", default="BTCUSDT", choices=("BTCUSDT", "ETHUSDT"))
    parser.add_argument("--interval", default="1m", choices=tuple(INTERVAL_MS))
    command = parser.add_subparsers(dest="command", required=True)
    sync = command.add_parser("sync")
    sync.add_argument("--first", required=True)
    sync.add_argument("--end-exclusive", required=True)
    sync.add_argument("--bucket", choices=("daily", "monthly"), default="monthly")
    sync.add_argument("--keepalive", action="store_true",
                      help="reuse one canonical HTTPS tunnel for checksum and ZIP (curl required)")
    repair = command.add_parser("audit-daily",
                                help="verify daily replacement for a quarantined official month")
    repair.add_argument("--month", required=True, help="YYYY-MM")
    repair.add_argument("--rejected-month-sha256", required=True)
    repair.add_argument("--daily-pins-json", required=True, type=_path,
                        help="official digest per UTC day, local JSON object")
    repair.add_argument("--publish-verified", action="store_true",
                        help="admit exact complete daily coverage; default is audit only")
    coverage = command.add_parser("coverage", help="show exact local slots and gap ranges")
    coverage.add_argument("--first", required=True, type=_utc)
    coverage.add_argument("--end-exclusive", required=True, type=_utc)
    coverage.add_argument("--receipt", action="store_true",
                          help="include series identity and an unsigned local row digest")
    navigate = command.add_parser("seek")
    navigate.add_argument("--through", required=True, type=_utc)
    runner = command.add_parser("backtest")
    runner.add_argument("--first", required=True, type=_utc)
    runner.add_argument("--end-exclusive", required=True, type=_utc)
    runner.add_argument("--script", required=True, type=_path)
    read = command.add_parser("import")
    read.add_argument("--part", required=True, type=_path)
    read.add_argument("--sha256", required=True)
    read.add_argument("--edition", required=True)
    read.add_argument("--allow-gaps", action="store_true")
    write = command.add_parser("export")
    write.add_argument("--first", required=True, type=_utc)
    write.add_argument("--end-exclusive", required=True, type=_utc)
    write.add_argument("--folder", required=True, type=_path,
                       help="new local folder; never overwrites an existing export")
    write.add_argument("--format", choices=("csv", "parquet"), default="csv")
    args = parser.parse_args(argv)
    key = SeriesKey("binance", args.symbol, INTERVAL_MS[args.interval])
    opener = HistoryStore.open_readonly if args.command == "coverage" else HistoryStore
    try:
        store_context = opener(args.db)
    except FileNotFoundError:
        if args.command != "coverage":
            raise
        raise ValueError("local archive not found") from None
    with store_context as store:
        if args.command == "sync":
            payload = asdict(sync_binance_archives(
                store, key, _periods(args.first, args.end_exclusive, args.bucket),
                bucket=args.bucket, downloader=(download_binance_keepalive if args.keepalive
                                                else download_binance_archive)))
        elif args.command == "audit-daily":
            with args.daily_pins_json.open("rb") as raw:
                packet = raw.read(4097)
                if len(packet) > 4096:
                    raise ValueError("daily checksum map exceeds fixed bounds")
            def unique(items):
                data = dict(items)
                if len(data) != len(items):
                    raise ValueError("duplicate daily checksum key")
                return data
            pins = json.loads(packet, object_pairs_hook=unique)
            month = BinanceArchiveKey(args.symbol,args.interval,"monthly",args.month)
            payload = asdict(audit_daily_replacement(
                store,key,month,rejected_month_sha256=args.rejected_month_sha256,daily_pins=pins,
                downloader=download_binance_keepalive,publish=args.publish_verified))
        elif args.command == "coverage":
            window = {"start_ms": args.first, "end_ms": args.end_exclusive}
            if args.receipt:
                breakdown, row_sha = store.coverage_receipt(key, **window)
            else:
                breakdown = store.coverage_breakdown(key, **window)
            report = breakdown.coverage
            details = asdict(breakdown)
            del details["coverage"]
            payload = {"scope": "local_store_only", "start_ms": args.first,
                       "end_ms": args.end_exclusive, **report._asdict(),
                       "gap_preview_truncated": report.gap_ranges > len(report.gap_preview),
                       "local_breakdown": details}
            if args.receipt:
                payload["local_row_receipt"] = {
                    "schema": "tradelab.local-archive-coverage.v1",
                    "series": asdict(key),
                    "row_sha256": row_sha,
                    "source_authenticated": False,
                }
        elif args.command == "seek":
            newest = store.read_page(key, limit=1)
            covered = newest.rows[-1].end_ms if newest.rows else 0
            frame = DeepReplayTimeline(store, key, covered_through_ms=covered).seek(args.through)
            payload = {"requested_close_ms": frame.requested_close_ms,
                       "last_confirmed_close_ms": frame.last_confirmed_close_ms,
                       "visible_rows": len(frame.rows), "exact_close": frame.exact_close,
                       "outside_sealed_coverage": frame.outside_sealed_coverage}
        elif args.command == "backtest":
            with args.script.open("rb") as script:
                raw = script.read(128 * 1024 + 1)
                if len(raw) > 128 * 1024:
                    raise ValueError("script exceeds the local text limit")
            payload = asdict(backtest_indexed(
                store, key, raw.decode("utf-8"), start_ms=args.first,
                end_ms=args.end_exclusive,
                closed_at_ms=_utc(datetime.now(timezone.utc).isoformat(timespec="milliseconds"))))
        elif args.command == "import":
            payload = import_part(store, key, args.part, sha256=args.sha256,
                                  part_id=args.edition, allow_gaps=args.allow_gaps)._asdict()
        else:
            if args.first >= args.end_exclusive:
                raise ValueError("export range needs increasing time")
            args.folder.mkdir(mode=0o700)
            parts, rows = 0, 0
            records = iter(store.iter_rows(key, from_open_ms=args.first,
                                           before_open_ms=args.end_exclusive,
                                           closed_at_ms=args.end_exclusive))
            # Manifest is flushed using a temporary name; an interrupted export
            # leaves explicit partial evidence, never a terminal manifest.
            with (args.folder / ".manifest.partial").open("x") as manifest:
                while page := tuple(islice(records, INGEST_ROWS)):
                    file = args.folder / f"part-{parts:06d}.{args.format}"
                    report = export_part(key, page, file)
                    manifest.write(json.dumps({"file": file.name, **report}) + "\n")
                    parts += 1
                    rows += len(page)
            if rows == 0:
                raise ValueError("no verified rows in export range")
            (args.folder / ".manifest.partial").rename(args.folder / "manifest.jsonl")
            payload = {"rows": rows, "parts": parts, "format": args.format}
    print(json.dumps(payload, default=_encode, ensure_ascii=True))


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("Cancelled; verified archive parts remain resumable.", file=sys.stderr)
        raise SystemExit(130)
    except IndexedCoverageError as exc:
        print(json.dumps({"error": "indexed_backtest_coverage", "scope": "local_store_only",
                          **asdict(exc.diagnostic)}), file=sys.stderr)
        raise SystemExit(1)
    except ValueError as exc:
        print(str(exc), file=sys.stderr)
        raise SystemExit(1)
