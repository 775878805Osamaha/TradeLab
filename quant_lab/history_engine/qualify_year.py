"""Owner-only Linux qualification of one exact closed fixture, not an app endpoint.

The 100,000-row app/native gate stays intact. The only extended range is the
designated 2025 BTCUSDT spot fixture and bundled non-private witness strategy.
"""
from __future__ import annotations

import argparse
from contextlib import closing
from dataclasses import asdict
from datetime import datetime, timezone
from hashlib import sha256
from itertools import islice
import json
import os
from pathlib import Path
import resource
import signal
import sqlite3
import stat
import sys
from time import monotonic, process_time

from runtime_probe.contract import MAX_ROWS, to_wire
from runtime_probe.resource_profiles import ProfileName, experimental_profiles

from .backtest import BacktestCancelled, BacktestError, BacktestScope, run_backtest
from .schema import SHA, SeriesKey, update_row_digest
from .store import APP_ID, DB_BYTES, PAGE_BYTES, HistoryStore

PROFILE = experimental_profiles()[ProfileName.ANALYSIS]
KEY = SeriesKey("binance", "BTCUSDT", 60_000)
YEAR_ROWS = 525_600
PAGE = 256
SOURCE = """//@version=6
strategy("Official BTC state witness", initial_capital=100000, process_orders_on_close=true)
var int counter = 0
counter += 1
mean = ta.ema(close, 20)
if counter % 4200 == 1 and counter > 1
    strategy.entry("L", strategy.long, qty=1)
if counter % 4200 == 1000
    strategy.close("L")
plot(mean)
"""


def utc(month):
    if month == 13:
        month, year = 1, 2026
    else:
        year = 2025
    return int(datetime(year, month, 1, tzinfo=timezone.utc).timestamp()) * 1000


FIRST, LAST = utc(1), utc(13)


def _require(condition, message):
    if not condition:
        raise ValueError(message)


def _pin(path, expected, limit):
    _require(type(expected) is str and SHA.fullmatch(expected), "independent SHA-256 pin required")
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as file:
        st = os.fstat(file.fileno())
        _require(stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid()
                 and 0 < st.st_size <= limit and st.st_nlink == 1, "fixture is not an owner-local bounded file")
        digest = sha256()
        for data in iter(lambda: file.read(64 << 10), b""):
            digest.update(data)
        _require(digest.hexdigest() == expected and os.fstat(file.fileno()).st_mtime_ns == st.st_mtime_ns,
                 "fixture pin mismatch")
        return st


def _read_manifest(path, expected):
    pin = _pin(path, expected, 128 << 10)
    with path.open("rb") as file:
        raw = file.read((128 << 10) + 1)
        _require(os.path.samestat(pin, os.fstat(file.fileno())) and sha256(raw).hexdigest() == expected,
                 "manifest changed")
    doc = json.loads(raw)
    parts = doc["verified_partitions"]
    _require(doc["interval"] == "1m" and doc["verified_rows"] == YEAR_ROWS and doc["expected_rows"] == YEAR_ROWS
             and not doc["provider_missing_rows"] and not doc["actual_archive_gaps"]
             and not doc["unacquired_partitions"] and isinstance(parts,list) and len(parts) == 12
             and type(doc["rows_sha256"]) is str and SHA.fullmatch(doc["rows_sha256"]),
             "not the approved exact year fixture")
    for month, part in enumerate(parts, 1):
        count = (utc(month+1)-utc(month))//KEY.timeframe_ms
        _require(part["period"] == f"2025-{month:02}" and part["rows"] == part["expected"] == count
                 and all(type(part[k]) is str and SHA.fullmatch(part[k])
                         for k in ("archive_sha256", "rows_sha256")), "month receipt differs")
    return doc


def _store(path):
    st = path.lstat()
    _require(stat.S_ISREG(st.st_mode) and not st.st_mode & 0o077 and
             not any(os.path.lexists(str(path) + suffix) for suffix in ("-wal","-journal","-shm")),
             "private closed database snapshot required")
    # Reuse the exact bounded indexed row decoder without calling the
    # mutating HistoryStore constructor (no journal, checkpoint or import).
    store = object.__new__(HistoryStore)
    store._conn = sqlite3.connect(path.resolve(strict=True).as_uri()+"?mode=ro&immutable=1",uri=True)
    try:
        db = store._conn
        db.execute("PRAGMA trusted_schema=OFF")
        db.execute("PRAGMA query_only=ON")
        _require(db.execute("PRAGMA application_id").fetchone()[0] == APP_ID and
                 db.execute("PRAGMA user_version").fetchone()[0] == 1 and
                 db.execute("PRAGMA page_size").fetchone()[0] == PAGE_BYTES
                 and db.execute("PRAGMA page_count").fetchone()[0] <= DB_BYTES//PAGE_BYTES,
                 "wrong closed history format")
    except BaseException:
        db.close()
        raise
    return store


def _pages(store, doc, cancelled, progress):
    year = sha256()
    processed = 0
    partitions = doc["verified_partitions"]
    # The independently pinned manifest requires all monthly editions.
    # Reject any known metadata mismatch before consuming the first candle.
    for month, pinned in enumerate(partitions, 1):
        if cancelled():
            raise BacktestCancelled("offline resource deadline; nothing published")
        first, last = utc(month), utc(month+1)
        logical = f"binance-spot-klines/monthly/BTCUSDT-1m-{pinned['period']}"
        metadata = store._conn.execute("""
            SELECT p.first_open,p.end,p.rows,p.row_sha,e.sha
            FROM completed_parts p JOIN editions e USING(provider,venue,symbol,frame,logical_id)
            WHERE p.provider=? AND p.venue=? AND p.symbol=? AND p.frame=? AND p.logical_id=?
        """, (*KEY.identity(), logical)).fetchone()
        _require(metadata == (first,last,pinned["rows"],pinned["rows_sha256"],pinned["archive_sha256"]),
                 "stored month provenance does not match verified archive receipt")

    for month, pinned in enumerate(partitions, 1):
        if cancelled():
            raise BacktestCancelled("offline resource deadline; nothing published")
        first, last = utc(month), utc(month+1)
        digest, n = sha256(), 0
        with closing(store.iter_rows(KEY, from_open_ms=first, before_open_ms=last, closed_at_ms=last)) as rows:
            def verified_rows():
                nonlocal n
                while True:
                    if cancelled():
                        raise BacktestCancelled("offline resource deadline; nothing published")
                    row = next(rows, None)
                    if row is None:
                        return
                    if cancelled():
                        raise BacktestCancelled("offline resource deadline; nothing published")
                    update_row_digest(digest, row)
                    update_row_digest(year, row)
                    n += 1
                    yield row
            verified = verified_rows()
            while batch := tuple(islice(verified, PAGE)):
                yield batch
        _require(n == pinned["rows"] and digest.hexdigest() == pinned["rows_sha256"],
                 "consumed month rows differ from recorded digest")
        processed += n
        if month < len(partitions):
            progress({"period":pinned["period"],"verified_rows":processed})
    _require(processed == YEAR_ROWS and year.hexdigest() == doc["rows_sha256"],
             "consumed year does not match verified row digest")
    if cancelled():
        raise BacktestCancelled("offline resource deadline; nothing published")
    progress({"period":partitions[-1]["period"],"verified_rows":processed})


def qualify(db, db_sha, receipt, receipt_sha, *, cancelled, progress):
    # Independent fixture scope. The on-device/per-request gate is asserted
    # before entering the owner-local Linux qualification path.
    try:
        BacktestScope("binance",KEY.symbol,KEY.timeframe_ms,FIRST,LAST,LAST,MAX_ROWS).expected_bars()
    except BacktestError as exc:
        _require("approved job bar budget" in str(exc), "unexpected native gate")
    else:
        raise RuntimeError("shipped request maximum was altered")
    scope = BacktestScope("binance",KEY.symbol,KEY.timeframe_ms,FIRST,LAST,LAST,YEAR_ROWS)
    doc = _read_manifest(receipt,receipt_sha)
    snapshot = _pin(db,db_sha,DB_BYTES)
    start, cpu = monotonic(), process_time()
    def nonterminal(event):
        # The final data digest alone is not a completed qualification:
        # the persisted snapshot and execution receipt still need validation.
        if event["verified_rows"] < YEAR_ROWS:
            progress(event)

    with closing(_store(db)) as store:
        result = run_backtest(SOURCE,scope,_pages(store,doc,cancelled,nonterminal),cancelled=cancelled)
    replay_snapshot = _pin(db,db_sha,DB_BYTES)
    _require(os.path.samestat(snapshot,replay_snapshot) and snapshot.st_mtime_ns == replay_snapshot.st_mtime_ns,
             "database changed during qualification")
    _require((result.bars,result.closed_trades,result.fills) == (YEAR_ROWS,124,249),
             "wrong whole-run execution receipt")
    if cancelled():
        raise BacktestCancelled("offline resource deadline; nothing published")
    peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    _require(peak*1024 <= PROFILE.worker_rss_bytes, "host profile memory bound exceeded")
    receipt = {"status":"passed_linux_only_non_private_witness_strategy", "scope":"one Pine/Broker, fixed official 2025 BTCUSDT 1m fixture",
            "db_sha256":db_sha,"verified_archive_receipt_sha256":receipt_sha,
            "official_months":12,"venue_market_rows_sha256":doc["rows_sha256"],
            "request_max_rows_unchanged":MAX_ROWS,"host_fixture_rows":YEAR_ROWS,"page_rows":PAGE,
            "host_limits":{"max_address_space_and_rss_bytes":PROFILE.worker_rss_bytes,"cpu_seconds":PROFILE.cpu_seconds,
                           "wall_seconds":PROFILE.wall_seconds,"strategy_statement_budget_unchanged":10000,
                           "checkpoint_bytes_used":0},
            "wall_seconds":monotonic()-start,"cpu_seconds":process_time()-cpu,
            "peak_rss_kib":peak,"receipt":to_wire(asdict(result))}
    if cancelled():
        raise BacktestCancelled("offline resource deadline; nothing published")
    progress({"period":doc["verified_partitions"][-1]["period"],"verified_rows":YEAR_ROWS})
    return receipt


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("db","receipt"):
        p.add_argument("--"+name,type=Path,required=True)
        p.add_argument("--"+name+"-sha256",required=True)
    a=p.parse_args()
    if sys.platform != "linux" or hasattr(sys,"getandroidapilevel") or Path("/system/bin/getprop").is_file():
        p.exit(2,"owner-local Linux host required\n")
    # Do not increase any inherited soft or hard bounds.
    for kind, limit in ((resource.RLIMIT_AS,PROFILE.worker_rss_bytes),(resource.RLIMIT_CPU,PROFILE.cpu_seconds)):
        old=resource.getrlimit(kind)
        ceiling=min((limit, *(v for v in old if v != resource.RLIM_INFINITY)))
        resource.setrlimit(kind,(ceiling,ceiling))
    began=monotonic()
    def timeout(*_args):
        raise BacktestCancelled("offline wall deadline; nothing published")
    signal.signal(signal.SIGALRM,timeout)
    signal.alarm(PROFILE.wall_seconds)
    try:
        result=qualify(a.db,a.db_sha256,a.receipt,a.receipt_sha256,
                       cancelled=lambda: monotonic()-began >= PROFILE.wall_seconds,
                       progress=lambda stamp: print(json.dumps(stamp),file=sys.stderr,flush=True))
    finally:
        signal.alarm(0)
    print(json.dumps(result,sort_keys=True))


if __name__ == "__main__":
    main()
