from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from history_engine import store as history_store

from history_engine.backtest import BacktestCancelled, BacktestError, run_backtest
from history_engine.jobs import HistoryJobCancelled, backtest_indexed, sync_binance_archives
from history_engine.store import Candle, HistoryStore, SeriesKey
from runtime_probe.contract import MAX_ROWS


START = int(datetime(2025, 1, 1, tzinfo=timezone.utc).timestamp() * 1000)
FRAME = 60000
PIN = "a" * 64
TEST = """//@version=6
strategy("Continuity witness", initial_capital=10000, process_orders_on_close=true)
var int count = 0
count += 1
if count == 255
    strategy.entry("L", strategy.long)
if count == 300
    strategy.close("L")
plot(count)
"""


class HistoryJobsTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.store = HistoryStore(Path(temp.name) / "history.sqlite")
        self.addCleanup(self.store.close)
        self.key = SeriesKey("binance", "BTCUSDT", FRAME)
        self.rows = tuple(
            Candle(START+i*FRAME, START+(i+1)*FRAME, "100", "104", "98",
                   str(100+i%4), "1.00000000001")
            for i in range(600))
        self.network = []

    @contextmanager
    def download(self, key, **_):
        self.network.append(key.provenance_id)
        yield SimpleNamespace(key=key, sha256=PIN, row_count=len(self.rows),
                              iter_rows=lambda **_: iter(self.rows))

    def test_invalid_whole_plan_rejected_before_provider_or_sqlite_access(self):
        from io import BytesIO
        from history_engine.binance_archive import verify_binance_archive
        from history_engine.test_binance_archive import checksum, package, row

        downloaded = []
        @contextmanager
        def verified_download(key, *, now, check_cancelled, **_):
            downloaded.append(key.provenance_id)
            blob = package(key, (row(c.open_ms, FRAME, unit=1000) for c in self.rows))
            with verify_binance_archive(key, BytesIO(blob), checksum(key, blob),
                                        now=now, check_cancelled=check_cancelled) as archive:
                yield archive

        for invalid, error, pins in (
                ("2025-01", "duplicate", None),
                ("not-a-month", "period", None),
                ("2025-02", "pinned archive SHA", {"2025-02": "invalid-digest"}),
                ("2025-02", "pinned archive SHA", {"2025-02": 123}),
        ):
            with self.subTest(invalid=invalid, pins=pins):
                statements = []
                self.store._conn.set_trace_callback(statements.append)
                try:
                    with self.assertRaisesRegex(ValueError, error):
                        sync_binance_archives(self.store, self.key, iter(("2025-01", invalid)),
                                              pins=pins, downloader=verified_download)
                finally:
                    self.store._conn.set_trace_callback(None)
                self.assertEqual(downloaded, [])
                self.assertEqual(statements, [])
                self.assertEqual(tuple(self.store.iter_rows(self.key)), ())

        accepted = sync_binance_archives(self.store, self.key, iter(("2025-01",)),
                                         downloader=verified_download)
        self.assertEqual(accepted.newly_verified_rows, 600)
        self.assertEqual(tuple(downloaded), accepted.published)
        resumed = sync_binance_archives(self.store, self.key, ("2025-01",),
                                        downloader=verified_download)
        self.assertEqual(resumed.resumed, accepted.published)
        self.assertEqual(len(downloaded), 1)

    def test_later_committed_pin_mismatch_stops_before_downloading_earlier_period(self):
        from io import BytesIO
        from history_engine.binance_archive import verify_binance_archive
        from history_engine.test_binance_archive import checksum, package, row, start

        downloads = []
        @contextmanager
        def verified(key, *, now, check_cancelled, expected_sha256, **_):
            downloads.append(key.provenance_id)
            opened = start(key)
            blob = package(key, (row(opened+i*FRAME, FRAME, unit=1000) for i in range(600)))
            with verify_binance_archive(key, BytesIO(blob), checksum(key, blob),
                    now=now, expected_sha256=expected_sha256, check_cancelled=check_cancelled) as archive:
                yield archive

        first, later = "2025-01-01", "2025-01-02"
        initial = sync_binance_archives(self.store, self.key, (later,),
                                        bucket="daily", downloader=verified)
        pin = self.store.part_digest(self.key, initial.published[0])
        known = tuple(self.store.iter_rows(self.key))
        self.assertEqual(len(known), 600)
        downloads.clear()
        with self.assertRaisesRegex(ValueError, "committed archive edition"):
            sync_binance_archives(self.store, self.key, (first, later), bucket="daily",
                                  pins={later: "b"*64}, downloader=verified)
        self.assertEqual(downloads, [])
        self.assertEqual(tuple(self.store.iter_rows(self.key)), known)

        retried = sync_binance_archives(self.store, self.key, (first, later), bucket="daily",
                                        pins={later: pin}, downloader=verified)
        self.assertEqual(retried.newly_verified_rows, 600)
        self.assertEqual(retried.resumed, initial.published)
        self.assertEqual(tuple(downloads), retried.published)
        self.assertEqual(tuple(self.store.iter_rows(self.key))[-600:], known)

    def test_late_outside_utc_partition_rolls_back_all_rows_and_resume_marker(self):
        day_end = START + 1440*FRAME
        good = self.rows
        # The first transfer batch is valid. Only the final sorted candle is
        # from the next day, despite the adapter naming the correct edition.
        self.rows = good[:-1] + (good[-1]._replace(open_ms=day_end, end_ms=day_end+FRAME),)
        with self.assertRaisesRegex(ValueError, "outside Binance UTC archive period"):
            sync_binance_archives(self.store, self.key, ("2025-01-01",),
                                  bucket="daily", downloader=self.download)
        self.assertEqual(tuple(self.store.iter_rows(self.key)), ())
        self.assertIsNone(self.store.part_digest(self.key, self.network[0]))
        self.rows = good
        retry = sync_binance_archives(self.store, self.key, ("2025-01-01",),
                                    bucket="daily", downloader=self.download)
        self.assertEqual(retry.newly_verified_rows, 600)
        self.assertEqual(tuple(self.store.iter_rows(self.key)), good)

    def test_existing_edition_outside_its_named_period_cannot_resume(self):
        from hashlib import sha256
        from history_engine.schema import update_row_digest

        # A self-consistent old local receipt, populated through the normal
        # generic store API, legitimately passes the store's row digest check.
        logical = "binance-spot-klines/daily/BTCUSDT-1m-2025-01-02"
        self.store.ingest(self.key, self.rows, provenance_id=logical, sha256=PIN)
        digest = sha256()
        for row in self.rows:
            update_row_digest(digest, row)
        self.store.complete_part(self.key, logical, PIN, first_open_ms=self.rows[0].open_ms,
                                 end_ms=self.rows[-1].end_ms, row_count=len(self.rows),
                                 row_sha256=digest.hexdigest())
        self.assertEqual(self.store.part_digest(self.key, logical), PIN)
        with self.assertRaisesRegex(ValueError, "history_part_window"):
            sync_binance_archives(self.store, self.key, ("2025-01-01", "2025-01-02"),
                                  bucket="daily", downloader=self.download)
        self.assertEqual(self.network, [])
        self.assertEqual(tuple(self.store.iter_rows(self.key)), self.rows)

    def test_cancel_rolls_back_partial_then_reverifies_before_resuming(self):
        original = self.store.ingest
        ingested = 0
        def record(*args, **kwargs):
            nonlocal ingested
            receipt = original(*args, **kwargs)
            ingested += receipt.inserted
            return receipt
        self.store.ingest = record
        with self.assertRaises(HistoryJobCancelled):
            sync_binance_archives(self.store, self.key, ["2025-01"],
                                  downloader=self.download, cancelled=lambda: ingested >= 256)
        self.assertEqual(ingested, 256)
        self.assertIsNone(self.store.part_digest(self.key, self.network[0]))
        self.assertEqual(tuple(self.store.iter_rows(self.key)), ())
        receipt = sync_binance_archives(self.store, self.key, ["2025-01"], downloader=self.download)
        self.assertEqual(receipt.newly_verified_rows, 600)
        self.assertEqual(ingested, 856)  # File verification restarted; failed prefix was invisible.
        resumed = sync_binance_archives(self.store, self.key, ["2025-01"], downloader=self.download)
        self.assertEqual(resumed.resumed, receipt.published)
        self.assertEqual(len(self.network), 2)
        with self.assertRaisesRegex(ValueError, "edition"):
            sync_binance_archives(self.store, self.key, ["2025-01"], downloader=self.download,
                                  pins={"2025-01": "b" * 64})

    def test_cancel_after_completion_marker_rolls_back_rows_and_reverifies(self):
        from io import BytesIO
        from history_engine.binance_archive import verify_binance_archive
        from history_engine.test_binance_archive import checksum, package, row

        attempts = []

        @contextmanager
        def verified_download(key, *, now, check_cancelled, **_):
            attempts.append(key.provenance_id)
            blob = package(key, (row(c.open_ms, FRAME, unit=1000) for c in self.rows))
            with verify_binance_archive(key, BytesIO(blob), checksum(key, blob),
                                        now=now, check_cancelled=check_cancelled) as archive:
                yield archive

        marker_started = []
        def trace(statement):
            if statement.startswith("INSERT INTO completed_parts"):
                marker_started.append(True)

        # Signal cancellation during the real completion-marker SQL statement,
        # after all 600 stored rows have been read back and verified.
        self.store._conn.set_trace_callback(trace)
        try:
            with self.assertRaises(HistoryJobCancelled):
                sync_binance_archives(self.store, self.key, ["2025-01"],
                                      downloader=verified_download,
                                      cancelled=lambda: bool(marker_started))
        finally:
            self.store._conn.set_trace_callback(None)
        self.assertEqual(marker_started, [True])
        self.assertEqual(tuple(self.store.iter_rows(self.key)), ())
        self.assertIsNone(self.store.part_digest(self.key, attempts[0]))
        committed = sync_binance_archives(self.store, self.key, ["2025-01"],
                                          downloader=verified_download)
        self.assertEqual(committed.newly_verified_rows, 600)
        self.assertEqual(len(tuple(self.store.iter_rows(self.key))), 600)
        resumed = sync_binance_archives(self.store, self.key, ["2025-01"],
                                        downloader=verified_download)
        self.assertEqual(resumed.resumed, committed.published)
        self.assertEqual(len(attempts), 2)

    def test_cancel_during_a_batch_stops_the_source_and_closes_before_exit(self):
        seen = []
        closed = []
        closed_on_archive_exit = []

        def rows(**_):
            try:
                for row in self.rows:
                    seen.append(row.open_ms)
                    yield row
            finally:
                closed.append(True)

        @contextmanager
        def downloader(key, **_):
            try:
                yield SimpleNamespace(key=key, sha256=PIN, row_count=len(self.rows),
                                      iter_rows=rows)
            finally:
                closed_on_archive_exit.append(bool(closed))

        with self.assertRaises(HistoryJobCancelled):
            sync_binance_archives(self.store, self.key, ["2025-01"],
                                  downloader=downloader, cancelled=lambda: len(seen) >= 257)
        self.assertEqual((len(seen), closed_on_archive_exit), (257, [True]))
        self.assertEqual(tuple(self.store.iter_rows(self.key)), ())
        self.assertIsNone(self.store.part_digest(
            self.key, "binance-spot-klines/monthly/BTCUSDT-1m-2025-01"))

    def test_archive_context_failure_cannot_publish_or_create_a_resume_receipt(self):
        used = []

        @contextmanager
        def fails_finalization(key, **_):
            used.append(key.provenance_id)
            yield SimpleNamespace(key=key, sha256=PIN, row_count=len(self.rows),
                                  iter_rows=lambda **__: iter(self.rows))
            raise ValueError("archive verification failed at finalization")

        with self.assertRaisesRegex(ValueError, "finalization"):
            sync_binance_archives(self.store, self.key, ["2025-01"],
                                  downloader=fails_finalization)
        self.assertEqual(self.store.part_digest(self.key, used[0]), None)
        self.assertEqual(tuple(self.store.iter_rows(self.key)), ())
        receipt = sync_binance_archives(self.store, self.key, ["2025-01"],
                                       downloader=self.download)
        self.assertEqual(receipt.published, tuple(used))
        self.assertEqual(receipt.resumed, ())
        self.assertEqual(receipt.newly_verified_rows, len(self.rows))

    def test_cancellation_interrupts_edition_verification_before_publish_or_resume(self):
        original = history_store.update_row_digest
        checked = []
        def inspect(digest, row):
            checked.append(row.open_ms)
            return original(digest, row)

        def run(cancelled=None):
            return sync_binance_archives(self.store, self.key, ["2025-01"],
                                        downloader=self.download, cancelled=cancelled)

        with patch.object(history_store, "update_row_digest", inspect):
            with self.assertRaises(HistoryJobCancelled):
                run(cancelled=lambda: bool(checked))
        self.assertEqual(len(checked), 1)
        self.assertEqual(tuple(self.store.iter_rows(self.key)), ())
        edition = run()

        checked.clear()
        with patch.object(history_store, "update_row_digest", inspect):
            with self.assertRaises(HistoryJobCancelled):
                run(cancelled=lambda: bool(checked))
        self.assertEqual(len(checked), 1)
        self.assertEqual(run().resumed, edition.published)
        self.assertEqual(len(self.network), 2)

    def test_altered_receipt_cannot_publish_any_uncommitted_rows(self):
        @contextmanager
        def damaged(key, **_):
            yield SimpleNamespace(key=key, sha256=PIN, row_count=len(self.rows)+1,
                                  iter_rows=lambda **_: iter(self.rows))
        with self.assertRaisesRegex(ValueError, "archive row receipt"):
            sync_binance_archives(self.store, self.key, ["2025-01"], downloader=damaged)
        self.assertEqual(tuple(self.store.iter_rows(self.key)), ())

    def test_runs_verified_range_and_keeps_broker_across_paged_rows(self):
        sync_binance_archives(self.store, self.key, ["2025-01"], downloader=self.download)
        end = START + 600 * FRAME
        report = backtest_indexed(self.store, self.key, TEST, start_ms=START, end_ms=end,
                                  closed_at_ms=end)
        self.assertEqual(report.series, self.key)
        self.assertEqual(report.receipt.bars, 600)
        self.assertEqual(report.receipt.closed_trades, 1)
        self.assertEqual(report.receipt.fills, 2)
        self.assertEqual(report.receipt, run_backtest(TEST, report.receipt.scope, (self.rows,)))

    def test_indexed_backtest_exposes_first_local_gap_without_partial_receipt(self):
        from history_engine.jobs import IndexedCoverageError

        kept = self.rows[4:260] + self.rows[263:596]
        self.store.ingest(self.key, kept, provenance_id="local-witness", sha256=PIN, allow_gaps=True)
        cases = (
            (0, 600, 0, 4, 0),
            (4, 600, 260, 263, 256),
            (263, 600, 596, 600, 333),
            (596, 600, 596, 600, 0),
        )
        for start, end, first, stop, prefix in cases:
            with self.subTest(start=start, end=end):
                with self.assertRaises(IndexedCoverageError) as failure:
                    backtest_indexed(self.store, self.key, TEST,
                                     start_ms=START+start*FRAME, end_ms=START+end*FRAME,
                                     closed_at_ms=START+end*FRAME)
                report = failure.exception.diagnostic
                self.assertEqual((report.requested_start_ms, report.requested_end_ms),
                                 (START+start*FRAME, START+end*FRAME))
                self.assertEqual((report.missing_start_ms, report.missing_end_ms,
                                  report.missing_bars, report.contiguous_prefix_bars),
                                 (START+first*FRAME, START+stop*FRAME, stop-first, prefix))

    def test_invalid_index_cursor_row_is_not_mislabeled_as_missing_history(self):
        from history_engine.jobs import IndexedCoverageError

        for malformed in (
            self.rows[2]._replace(open_ms=self.rows[2].open_ms+1),
            self.rows[2]._replace(high="1"),
            self.rows[0],
        ):
            with self.subTest(row=malformed):
                cursor = SimpleNamespace(iter_rows=lambda *_args, **_kwargs:
                                         iter((self.rows[0], malformed)))
                with self.assertRaises(ValueError) as failure:
                    backtest_indexed(cursor, self.key, TEST,
                                     start_ms=START, end_ms=START+600*FRAME,
                                     closed_at_ms=START+600*FRAME)
                self.assertNotIsInstance(failure.exception, IndexedCoverageError)

    def test_indexed_backtest_cli_emits_local_coverage_blocker_on_stderr(self):
        import json
        import subprocess
        import sys

        directory = Path(self.store._conn.execute("PRAGMA database_list").fetchone()[2]).parent
        source = directory / "strategy.pine"
        source.write_text(TEST, encoding="utf-8")
        self.store.ingest(self.key, self.rows[:2], provenance_id="local", sha256=PIN)
        # Parent unittest discovery only adds quant_lab to its own sys.path.
        # Launch the real CLI from its package root without relying on inherited PYTHONPATH.
        child = subprocess.run([
            sys.executable, "-m", "history_engine", "--db", str(directory / "history.sqlite"),
            "backtest", "--first", "2025-01-01T00:00Z", "--end-exclusive", "2025-01-01T00:03Z",
            "--script", str(source),
        ], cwd=Path(__file__).resolve().parent, capture_output=True, text=True,
           timeout=10, check=False)
        self.assertEqual(child.returncode, 1, child.stderr)
        self.assertEqual(child.stdout, "")
        error = json.loads(child.stderr)
        self.assertEqual(error, {
            "error": "indexed_backtest_coverage", "scope": "local_store_only",
            "requested_start_ms": START, "requested_end_ms": START+3*FRAME,
            "missing_start_ms": START+2*FRAME, "missing_end_ms": START+3*FRAME,
            "missing_bars": 1, "contiguous_prefix_bars": 2,
        })

    def test_indexed_backtest_never_pulls_past_cancel_or_first_missing_slot(self):
        end = START + 600 * FRAME
        for cancelled in (False, True):
            with self.subTest(cancelled=cancelled):
                pulls, closes = [], []
                def rows(*_args, **_kwargs):
                    try:
                        for row in self.rows[int(not cancelled):]:
                            pulls.append(row.open_ms)
                            yield row
                    finally:
                        closes.append(True)
                error = BacktestCancelled if cancelled else BacktestError
                with self.assertRaises(error):
                    backtest_indexed(SimpleNamespace(iter_rows=rows), self.key, TEST,
                                     start_ms=START, end_ms=end, closed_at_ms=end,
                                     cancelled=lambda: cancelled and bool(pulls))
                self.assertEqual(len(pulls), 1)
                self.assertEqual(closes, [True])

    def test_indexed_backtest_cancels_inside_sqlite_before_partition_decode(self):
        sync_binance_archives(self.store, self.key, ["2025-01"], downloader=self.download)
        end = START + 600 * FRAME
        cancelled, decoded = [], []
        real_decode = self.store._decode
        def decode(key, record):
            decoded.append(True)
            return real_decode(key, record)

        def trace(statement):
            if "FROM partitions" in statement:
                cancelled.append(True)

        self.store._conn.set_trace_callback(trace)
        self.store._decode = decode
        try:
            with self.assertRaises(BacktestCancelled):
                backtest_indexed(self.store, self.key, TEST, start_ms=START,
                                 end_ms=end, closed_at_ms=end,
                                 cancelled=lambda: bool(cancelled))
        finally:
            self.store._conn.set_trace_callback(None)
            self.store._decode = real_decode
        self.assertEqual(cancelled, [True])
        self.assertEqual(decoded, [])

        restarted = backtest_indexed(self.store, self.key, TEST, start_ms=START,
                                     end_ms=end, closed_at_ms=end)
        self.assertEqual(restarted.receipt,
                         run_backtest(TEST, restarted.receipt.scope, (self.rows,)))
        self.assertEqual(restarted.receipt.closed_trades, 1)

    def test_existing_native_limit_rejected_before_read(self):
        class NoRead:
            def iter_rows(self, *_a, **_kw):
                raise AssertionError("must not pull candles beyond the gate")
        end = START + (MAX_ROWS+1) * FRAME
        with self.assertRaisesRegex(BacktestError, "approved job bar budget"):
            backtest_indexed(NoRead(), self.key, TEST, start_ms=START, end_ms=end,
                             closed_at_ms=end)


if __name__ == "__main__":
    unittest.main()
