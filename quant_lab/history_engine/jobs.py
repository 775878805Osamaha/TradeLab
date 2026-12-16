"""Orchestrate bounded archive resume and exact-range local Pine evaluation."""
from __future__ import annotations

from contextlib import ExitStack
from dataclasses import dataclass
from datetime import datetime, timezone
from hashlib import sha256
from itertools import islice

from runtime_probe.contract import MAX_ROWS

from .backtest import (BacktestCancelled, BacktestError, BacktestScope, _owned_history_iterator,
                       bounded_history_pages, run_backtest)
from .binance_archive import BinanceArchiveKey, INTERVAL_MS, download_binance_archive
from .schema import SHA, Candle, SeriesKey, _row, update_row_digest

# Small transfer pages aren't an increase to the Preview or native limits.
WRITE_BATCH = 256


class HistoryJobCancelled(RuntimeError):
    pass


def _check(cancelled):
    if cancelled is not None and cancelled():
        raise HistoryJobCancelled("historical archive job was cancelled")


@dataclass(frozen=True, slots=True)
class ArchiveJobReceipt:
    published: tuple[str, ...]
    resumed: tuple[str, ...]
    newly_verified_rows: int


def sync_binance_archives(store, key, periods, *, bucket="monthly", pins=None,
                          cancelled=None, downloader=download_binance_archive):
    """Resume at immutable provider partition boundaries.

    The journal is the same verified store. Killing the worker mid-part never
    leaves that part visible. The next run re-verifies that part from the
    source; exact overlaps with already admitted editions stay idempotent.
    No Range-resuming unauthenticated temporary bytes or mixing providers.
    """
    if key.provider != "binance" or key.venue != "spot":
        raise ValueError("Binance archive cannot populate another source")
    interval = next((name for name, span in INTERVAL_MS.items()
                     if span == key.timeframe_ms), None)
    if interval is None:
        raise ValueError("series interval has no supported Binance archive")
    now = datetime.now(timezone.utc)
    # Admit the bounded plan before any provider access or SQLite work.
    # A malformed later period must not leave an earlier partition published.
    plan = []
    seen = set()
    for period in periods:
        _check(cancelled)
        archive_key = BinanceArchiveKey(key.symbol, interval, bucket, period)
        archive_key.require_closed(now)
        part_id = archive_key.provenance_id
        if part_id in seen or len(seen) >= 3660:
            raise ValueError("duplicate or oversized historical job plan")
        seen.add(part_id)
        expected = (pins or {}).get(period)
        if expected is not None and (not isinstance(expected,str) or not SHA.fullmatch(expected)):
            raise ValueError("invalid pinned archive SHA-256")
        plan.append((archive_key, part_id, expected))

    # Qualify all locally committed editions before opening any download.
    # An already knowable pin/coverage failure in a later part must not
    # publish an earlier missing part. Missing parts still commit separately.
    pending, resumed = [], []
    for archive_key, part_id, expected in plan:
        _check(cancelled)
        digest = store.part_digest(key, part_id, within=archive_key.period_bounds_ms,
                                   check_cancelled=lambda: _check(cancelled))
        if digest is not None:
            if expected is not None and expected != digest:
                raise ValueError("committed archive edition differs from expected SHA-256")
            resumed.append(part_id)
        else:
            pending.append((archive_key, part_id, expected))

    published, processed = [], 0
    for archive_key, part_id, expected in pending:
        _check(cancelled)
        period_start, period_end = archive_key.period_bounds_ms
        with ExitStack() as archive_scope:
            # Acquire/verify the download before taking the database write lock.
            archive = archive_scope.enter_context(downloader(
                archive_key, expected_sha256=expected, now=now,
                check_cancelled=lambda: _check(cancelled)))
            if archive.key != archive_key:
                raise ValueError("downloaded archive is not the requested source")
            if expected is not None and archive.sha256 != expected:
                raise ValueError("downloaded archive edition differs from expected SHA-256")
            with store.atomic_archive():
                cursor = iter(archive.iter_rows(check_cancelled=lambda: _check(cancelled)))

                def checked_rows():
                    while True:
                        _check(cancelled)
                        try:
                            row = next(cursor)
                        except StopIteration:
                            return
                        _check(cancelled)
                        yield row

                count = 0
                first = end = None
                checksum = sha256()
                stream = checked_rows()
                try:
                    while True:
                        _check(cancelled)
                        batch = tuple(Candle(*row) for row in islice(stream, WRITE_BATCH))
                        if not batch:
                            break
                        _check(cancelled)
                        if first is None:
                            first = batch[0].open_ms
                        end = batch[-1].end_ms
                        for row in batch:
                            if (type(row.open_ms) is not int or type(row.end_ms) is not int
                                    or not period_start <= row.open_ms < row.end_ms <= period_end):
                                raise ValueError("candle outside Binance UTC archive period")
                            update_row_digest(checksum, row)
                        store.ingest(key, batch, provenance_id=part_id,
                                     sha256=archive.sha256, allow_gaps=True)
                        count += len(batch)
                finally:
                    stream.close()
                    close = getattr(cursor, "close", None)
                    if close is not None:
                        close()
                if not count or archive.row_count != count:
                    raise ValueError("archive row receipt does not match persisted stream")
                # Finalize the source before marking this edition complete.
                # A late verification/release failure rolls back every batch.
                archive_sha = archive.sha256
                archive_scope.close()
                _check(cancelled)
                store.complete_part(key, part_id, archive_sha, first_open_ms=first,
                                    end_ms=end, row_count=count, row_sha256=checksum.hexdigest(),
                                    check_cancelled=lambda: _check(cancelled))
                # Keep the transaction provisional until its final cancellation fence.
                _check(cancelled)
            processed += count
            published.append(part_id)
    return ArchiveJobReceipt(tuple(published), tuple(resumed), processed)


@dataclass(frozen=True, slots=True)
class IndexedBacktestResult:
    series: SeriesKey
    receipt: object


@dataclass(frozen=True, slots=True)
class IndexedCoverageDiagnostic:
    requested_start_ms: int
    requested_end_ms: int
    missing_start_ms: int
    missing_end_ms: int
    missing_bars: int
    contiguous_prefix_bars: int


class IndexedCoverageError(BacktestError):
    """First missing interval in the local cursor, not an exchange diagnosis."""

    def __init__(self, diagnostic: IndexedCoverageDiagnostic):
        self.diagnostic = diagnostic
        super().__init__("local history lacks exact closed coverage")


def _indexed_rows(rows, scope, check):
    frame = scope.timeframe_ms
    expected = scope.start_ms

    def reject_missing(until):
        check()
        raise IndexedCoverageError(IndexedCoverageDiagnostic(
            scope.start_ms, scope.end_ms, expected, until,
            (until - expected) // frame, (expected - scope.start_ms) // frame,
        ))

    for row in rows:
        if (isinstance(row, tuple) and len(row) == 7 and type(row[0]) is int
                and expected < row[0] < scope.end_ms and row[0] % frame == 0):
            # Only a valid, in-range successor proves an interior gap.
            # Let ordinary parsing report overlapping/off-grid/malformed rows.
            _row(row, frame)
            reject_missing(row[0])
        yield row
        expected += frame
    if expected < scope.end_ms:
        reject_missing(scope.end_ms)


def backtest_indexed(store, key, source, *, start_ms, end_ms, closed_at_ms,
                     inputs=None, symbol_mintick=None, cancelled=None):
    """One Pine and broker state, one pinned input stream, no visible-chart dependency.

    The current native execution gate remains in place. Temporary storage
    can hold more candles than the strategy job is allowed to execute.
    """
    scope = BacktestScope(key.provider, key.symbol, key.timeframe_ms, start_ms,
                          end_ms, closed_at_ms, MAX_ROWS, symbol_mintick)
    scope.expected_bars()  # Reject before the history is opened or evaluated.
    if key.provider != "binance" or key.venue != "spot":
        raise ValueError("Deep Backtesting requires an audited market-session calendar")
    def check():
        if cancelled is not None and cancelled():
            raise BacktestCancelled("history backtest cancelled")

    check()
    bounds = dict(from_open_ms=start_ms, before_open_ms=end_ms, closed_at_ms=end_ms)
    checked = getattr(store, "iter_rows_checked", None)
    stream = (checked(key, **bounds, check_cancelled=check)
              if callable(checked) and cancelled is not None else store.iter_rows(key, **bounds))
    with _owned_history_iterator(iter(stream)) as rows:
        timeline = _indexed_rows(rows, scope, check)
        receipt = run_backtest(source, scope, bounded_history_pages(timeline, WRITE_BATCH),
                               inputs=inputs, cancelled=cancelled)
    return IndexedBacktestResult(key, receipt)
