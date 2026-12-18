import contextlib
from hashlib import sha256
from pathlib import Path
import subprocess
import sys
import sqlite3
from tempfile import TemporaryDirectory
from unittest import TestCase

from history_engine.store import (BUCKET_ROWS, DB_BYTES, PAGE_BYTES, Candle, HistoryError,
                                  HistoryStore, SeriesKey)


STEP = 60000
KEY = SeriesKey("binance","BTCUSDT",STEP)

def rows(start,stop):
    return (Candle(i*STEP,(i+1)*STEP,"0.0000000000012345","0.0000000000012347",
                   "0.0000000000012344","0.0000000000012346","0.123456789012345678901")
            for i in range(start,stop))

def pin(string):
    return sha256(string.encode()).hexdigest()


class HistoryStoreTests(TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name)/"history.db"
        self.store = HistoryStore(self.path)
        self.addCleanup(self.store.close)

    def add(self,start,stop,edition="sample",*,allow_gaps=False,key=KEY):
        return self.store.ingest(key,rows(start,stop),provenance_id=edition,
                                 sha256=pin(edition),allow_gaps=allow_gaps)

    def test_exact_precision_series_identity_and_causal_exclusive_paging(self):
        self.assertEqual(self.add(0,350).inserted,350)
        other = SeriesKey("ctrader","XAUUSD",STEP,"broker-one")
        self.add(0,20,key=other)
        self.assertFalse(self.store.read_page(SeriesKey("ctrader","XAUUSD",STEP,"broker-two")).rows)
        self.assertEqual(len(self.store.read_page(other).rows),20)
        page = self.store.read_page(KEY,limit=128,closed_at_ms=299*STEP+1)
        self.assertEqual(page.rows,tuple(rows(171,299)))
        self.assertEqual(page.next_before_open_ms,171*STEP)
        self.assertTrue(all(row.end_ms <= 299*STEP+1 for row in page.rows))
        older = self.store.read_page(KEY,before_open_ms=page.next_before_open_ms)
        self.assertEqual(older.rows,tuple(rows(43,171)))
        oldest = self.store.read_page(KEY,before_open_ms=older.next_before_open_ms)
        self.assertEqual(oldest.rows,tuple(rows(0,43)))
        self.assertIsNone(oldest.next_before_open_ms)
        self.assertFalse(oldest.has_more)
        with contextlib.closing(self.store.iter_rows(KEY,from_open_ms=153*STEP,
                                                    before_open_ms=155*STEP,
                                                    closed_at_ms=154*STEP)) as it:
            self.assertEqual(tuple(it),tuple(rows(153,154)))
        self.assertFalse(self.store.read_page(KEY,closed_at_ms=STEP-1).rows)

    def test_matching_overlap_is_idempotent_and_changed_editions_rejected(self):
        self.add(120,200,"monthly")
        self.assertEqual(self.add(100,140,"daily")[:2],(20,20))
        self.assertEqual(self.add(120,130,"monthly")[:2],(0,10))
        with self.assertRaisesRegex(HistoryError,"edition_changed"):
            self.store.ingest(KEY,rows(199,220),provenance_id="monthly",sha256=pin("modified"))
        with self.assertRaisesRegex(HistoryError,"conflicting_candle"):
            poisoned = tuple(rows(197,199))+(next(rows(199,200))._replace(volume="5"),)+tuple(rows(200,220))
            self.store.ingest(KEY,poisoned,provenance_id="new-day",sha256=pin("new-day"))
        self.assertEqual(tuple(self.store.iter_rows(KEY)),tuple(rows(100,200)))
        self.assertEqual(self.add(200,220,"new-day").inserted,20)

    def test_cross_partition_ingest_conflict_rolls_back_already_written_partitions(self):
        self.add(128,150,"seed")
        bad = (*rows(110,128),next(rows(128,129))._replace(volume="2"))
        with self.assertRaisesRegex(HistoryError,"conflicting_candle"):
            self.store.ingest(KEY,bad,provenance_id="conflict",sha256=pin("conflict"))
        self.assertEqual(tuple(self.store.iter_rows(KEY)),tuple(rows(128,150)))
        self.assertEqual(self.store.ingest(KEY,rows(110,129),provenance_id="conflict",
                                          sha256=pin("different")).inserted,18)

    def test_discontinuity_must_be_explicit_is_not_filled_and_can_later_close(self):
        self.add(0,4)
        with self.assertRaisesRegex(HistoryError,"gap_not_acknowledged"):
            self.add(6,9,"gap")
        self.assertEqual(tuple(self.store.iter_rows(KEY)),tuple(rows(0,4)))
        result = self.add(6,9,"gap",allow_gaps=True)
        self.assertEqual((result.gap_count,result.gaps),(1,((4*STEP,6*STEP),)))
        self.assertEqual(tuple(self.store.iter_rows(KEY)),(*rows(0,4),*rows(6,9)))
        self.assertEqual(self.add(4,6,"repair").gaps,())
        self.assertEqual(tuple(self.store.iter_rows(KEY)),tuple(rows(0,9)))

    def test_validation_limit_alignment_and_no_loss_to_rounding(self):
        for provider,symbol,frame,venue in (("Binance","BTCUSDT",STEP,"spot"),
                                             ("binance","btcUSDT",STEP,"spot"),
                                             ("ctrader","XAUUSD",STEP,"spot"),
                                             ("binance","BTCUSDT",STEP+1,"spot")):
            with self.assertRaises(HistoryError):
                SeriesKey(provider,symbol,frame,venue)
        original = next(rows(0,1))
        cases = [original._replace(open="01"),original._replace(open="1e-12"),
                 original._replace(open="1.0"),original._replace(high=original.low),
                 original._replace(volume="-1"),original._replace(volume=True),
                 original._replace(end_ms=STEP-1),original._replace(open_ms=True)]
        for bad in cases:
            with self.assertRaises(HistoryError):
                self.store.ingest(KEY,[bad],provenance_id="bad",sha256=pin("bad"))
        for bad in ([original,original],rows(0,1001)):
            with self.assertRaises(HistoryError):
                self.store.ingest(KEY,bad,provenance_id="bad",sha256=pin("bad"))
        with self.assertRaisesRegex(HistoryError,"page_limit"):
            self.store.read_page(KEY,limit=129)
        self.assertFalse(self.store.read_page(KEY).rows)
        self.assertEqual(self.store._conn.execute("PRAGMA max_page_count").fetchone()[0],
                         DB_BYTES//PAGE_BYTES)
        self.assertEqual(self.path.stat().st_mode & 0o777,0o600)

    def test_indexed_reads_do_not_touch_an_unrelated_corrupt_partition(self):
        self.add(0,BUCKET_ROWS*3)
        with sqlite3.connect(self.path) as db:
            db.execute("UPDATE partitions SET payload=X'00' WHERE bucket=0")
        self.assertEqual(self.store.read_page(KEY,limit=2).rows,tuple(rows(BUCKET_ROWS*3-2,BUCKET_ROWS*3)))
        with self.assertRaisesRegex(HistoryError,"partition_digest"):
            self.store.read_page(KEY,before_open_ms=BUCKET_ROWS*STEP,limit=1)

    def test_reopen_private_store_and_reject_external_symlink(self):
        self.add(0,9)
        with HistoryStore(self.path) as second:
            self.assertEqual(second.read_page(KEY).rows,tuple(rows(0,9)))
        link = self.path.with_name("redirect")
        link.symlink_to(self.path)
        with self.assertRaisesRegex(HistoryError,"permissions"):
            HistoryStore(link)

    def test_complete_edition_cannot_skip_partial_or_lost_coverage(self):
        from history_engine.store import update_row_digest
        self.add(0,128,"monthly")
        check = sha256()
        for row in rows(0,200):
            update_row_digest(check,row)
        options = dict(first_open_ms=0,end_ms=200*STEP,row_count=200,row_sha256=check.hexdigest())
        self.assertIsNone(self.store.part_digest(KEY,"monthly"))
        with self.assertRaisesRegex(HistoryError,"coverage_changed"):
            self.store.complete_part(KEY,"monthly",pin("monthly"),**options)
        self.assertIsNone(self.store.part_digest(KEY,"monthly"))
        self.add(128,200,"monthly")
        with self.assertRaisesRegex(HistoryError,"coverage_changed"):
            self.store.complete_part(KEY,"monthly",pin("monthly"),**dict(options,row_sha256=pin("edited")))
        self.store.complete_part(KEY,"monthly",pin("monthly"),**options)
        self.store.complete_part(KEY,"monthly",pin("monthly"),**options)
        self.assertEqual(self.store.part_digest(KEY,"monthly"),pin("monthly"))
        with sqlite3.connect(self.path) as db:
            db.execute("DELETE FROM partitions WHERE bucket=1")
        with self.assertRaisesRegex(HistoryError,"coverage_changed"):
            self.store.part_digest(KEY,"monthly")


    def test_coverage_has_exact_counts_and_bounded_preview_across_internal_and_edge_gaps(self):
        for i in (2,3,6,8):
            self.add(i,i+1,allow_gaps=True)
        r = self.store.coverage(KEY,start_ms=0,end_ms=10*STEP,gap_limit=2)
        self.assertEqual(r[:4],(10,4,6,4))
        self.assertEqual(r.gap_preview,((0,2*STEP),(4*STEP,6*STEP)))
        self.assertEqual(self.store.coverage(KEY,start_ms=3*STEP,end_ms=4*STEP)[:4],(1,1,0,0))
        self.assertEqual(self.store.coverage(KEY,start_ms=50*STEP,end_ms=70*STEP)[:4],(20,0,20,1))
        with self.assertRaisesRegex(HistoryError,"coverage_range"):
            self.store.coverage(KEY,start_ms=1,end_ms=10*STEP)
        with self.assertRaisesRegex(HistoryError,"page_limit"):
            self.store.coverage(KEY,start_ms=0,end_ms=10*STEP,gap_limit=129)

    def test_coverage_breakdown_classifies_only_locally_anchored_holes(self):
        for i in (2, 3, 6, 8, 128):
            self.add(i, i + 1, allow_gaps=True)
        other = SeriesKey("binance", "ETHUSDT", STEP)
        self.store.ingest(other, rows(0, 1), provenance_id="elsewhere", sha256=pin("elsewhere"))
        for key, first, end, expected in (
            (KEY, 0, 132, (2, 3, 122, 0, 5)),
            (KEY, 4, 6, (0, 0, 2, 0, 0)),
            (KEY, 0, 2, (2, 0, 0, 0, 0)),
            (KEY, 129, 132, (0, 3, 0, 0, 0)),
            (KEY, 2, 4, (0, 0, 0, 0, 2)),
            (other, 0, 2, (0, 1, 0, 0, 1)),
            (SeriesKey("binance", "SOLUSDT", STEP), 0, 132, (0, 0, 0, 132, 0)),
        ):
            with self.subTest(key=key, first=first, end=end):
                report = self.store.coverage_breakdown(key, start_ms=first*STEP,
                                                       end_ms=end*STEP, gap_limit=1)
                self.assertEqual((report.before_local_slots, report.after_local_slots,
                                  report.internal_missing_slots, report.unanchored_slots,
                                  report.coverage.stored_rows), expected)
                self.assertEqual(sum(expected), report.coverage.expected_slots)
                self.assertEqual(report.coverage, self.store.coverage(
                    key, start_ms=first*STEP, end_ms=end*STEP, gap_limit=1))
                if key == KEY:
                    self.assertEqual((report.first_stored_open_ms, report.last_stored_end_ms),
                                     (2*STEP, 129*STEP))
        self.assertIsNone(report.first_stored_open_ms)
        self.assertIsNone(report.last_stored_end_ms)
        self.assertFalse(self.store._conn.in_transaction)

    def test_coverage_breakdown_does_not_trust_corrupt_frontier_and_releases_snapshot(self):
        self.add(0, 4)
        self.add(128, 132, allow_gaps=True)
        with sqlite3.connect(self.path) as writer:
            writer.execute("UPDATE partitions SET sha='' WHERE bucket=1")
        self.assertEqual(self.store.coverage(KEY, start_ms=0, end_ms=4*STEP).stored_rows, 4)
        with self.assertRaisesRegex(HistoryError, "history_partition_digest"):
            self.store.coverage_breakdown(KEY, start_ms=0, end_ms=4*STEP)
        self.assertFalse(self.store._conn.in_transaction)

    def test_coverage_breakdown_preserves_caller_owned_archive_transaction(self):
        self.add(0, 2)
        with self.assertRaisesRegex(RuntimeError, "abort caller"):
            with self.store.atomic_archive():
                self.add(2, 4, edition="pending")
                got = self.store.coverage_breakdown(KEY, start_ms=0, end_ms=5*STEP)
                self.assertEqual((got.after_local_slots, got.coverage.stored_rows), (1, 4))
                self.assertTrue(self.store._conn.in_transaction)
                raise RuntimeError("abort caller")
        got = self.store.coverage_breakdown(KEY, start_ms=0, end_ms=5*STEP)
        self.assertEqual((got.after_local_slots, got.coverage.stored_rows), (3, 2))
        self.assertFalse(self.store._conn.in_transaction)

    def test_coverage_console_never_creates_or_rewrites_archive(self):
        self.add(2, 4)
        raw = self.path.read_bytes()
        before = self.path.stat().st_mtime_ns
        def run(path, interval):
            return subprocess.run([sys.executable, "-m", "history_engine",
                                   "--db", str(path), "--interval", interval,
                                   "coverage", "--first", "1970-01-01T00:00:00Z",
                                   "--end-exclusive", "1970-01-01T00:05:00Z"],
                                  cwd=Path(__file__).resolve().parents[1], timeout=10,
                                  capture_output=True, text=True)
        import json
        for interval, stored in (("1m", 2), ("5m", 0)):
            result = run(self.path, interval)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout)["stored_rows"], stored)
        self.assertEqual(self.path.read_bytes(), raw)
        self.assertEqual(self.path.stat().st_mtime_ns, before)
        missing = self.path.with_name("missing.db")
        result = run(missing, "1m")
        self.assertEqual(result.returncode, 1)
        self.assertIn("local archive not found", result.stderr)
        self.assertFalse(missing.exists())
        with HistoryStore.open_readonly(self.path) as audit:
            with self.assertRaisesRegex(sqlite3.OperationalError, "readonly"):
                audit._conn.execute("PRAGMA user_version=2")

    def test_readonly_coverage_receipt_pins_decoded_rows_and_scope(self):
        import json
        from history_engine.schema import update_row_digest
        self.add(2, 4)
        self.add(5, 6, "second", allow_gaps=True)
        before = self.path.read_bytes()

        def invoke(interval, add_receipt=True):
            raw = subprocess.check_output(
                [sys.executable, "-m", "history_engine", "--db", str(self.path),
                 "--interval", interval, "coverage", "--first", "1970-01-01T00:00:00Z",
                 "--end-exclusive", "1970-01-01T00:05:00Z",
                 *(["--receipt"] if add_receipt else [])],
                cwd=Path(__file__).resolve().parents[1], timeout=10)
            return json.loads(raw)

        got = invoke("1m")
        receipt = got.pop("local_row_receipt")
        self.assertEqual(got, invoke("1m", add_receipt=False))
        self.assertEqual(got["gap_preview"], [[0, 2*STEP], [4*STEP, 5*STEP]])
        digest = sha256()
        for row in rows(2, 4):
            update_row_digest(digest, row)
        self.assertEqual(receipt, {
            "schema": "tradelab.local-archive-coverage.v1",
            "series": {"provider": "binance", "venue": "spot",
                       "symbol": "BTCUSDT", "timeframe_ms": STEP},
            "row_sha256": digest.hexdigest(), "source_authenticated": False,
        })
        empty = invoke("5m")["local_row_receipt"]
        self.assertEqual(empty["series"]["timeframe_ms"], 5*STEP)
        self.assertEqual(empty["row_sha256"], sha256().hexdigest())
        self.assertEqual(self.path.read_bytes(), before)

    def test_coverage_breakdown_cli_keeps_legacy_counts_and_bounded_preview(self):
        import json
        import subprocess
        import sys

        for i in (2, 3, 6, 8):
            self.add(i, i+1, allow_gaps=True)
        child = subprocess.run([
            sys.executable, "-m", "history_engine", "--db", str(self.path),
            "coverage", "--first", "1970-01-01T00:00Z", "--end-exclusive", "1970-01-01T00:10Z",
        ], cwd=Path(__file__).resolve().parents[1], timeout=10,
           check=True, text=True, capture_output=True)
        doc = json.loads(child.stdout)
        self.assertEqual(doc["scope"], "local_store_only")
        self.assertEqual((doc["expected_slots"], doc["stored_rows"], doc["gap_ranges"]), (10, 4, 4))
        self.assertEqual(doc["local_breakdown"], {
            "first_stored_open_ms": 2*STEP, "last_stored_end_ms": 9*STEP,
            "before_local_slots": 2, "after_local_slots": 1,
            "internal_missing_slots": 3, "unanchored_slots": 0,
        })

    def test_archive_transaction_only_exposes_committed_history_to_other_readers(self):
        self.add(0,9)
        with HistoryStore(self.path) as reader:
            with self.store.atomic_archive():
                self.add(9,100)
                self.add(100,256)
                self.assertEqual(len(tuple(self.store.iter_rows(KEY))),256)
                self.assertEqual(tuple(reader.iter_rows(KEY)),tuple(rows(0,9)))
            self.assertEqual(len(tuple(reader.iter_rows(KEY))),256)

    def test_failed_inner_batch_does_not_poison_prior_archive_rows(self):
        self.add(128,150,"seed")
        with self.store.atomic_archive():
            self.add(110,120,"archive",allow_gaps=True)
            bad = (*rows(120,128),next(rows(128,129))._replace(volume="2"))
            with self.assertRaisesRegex(HistoryError,"conflicting_candle"):
                self.store.ingest(KEY,bad,provenance_id="conflict",sha256=pin("bad"))
        self.assertEqual(tuple(self.store.iter_rows(KEY)),(*rows(110,120),*rows(128,150)))


    def test_killed_writer_never_leaves_visible_archive_prefix(self):
        self.add(0,9)
        child = """
import os, sys
from history_engine.store import Candle, HistoryStore, SeriesKey
with HistoryStore(sys.argv[1]) as store:
    frame = 60000
    key = SeriesKey("binance", "BTCUSDT", frame)
    with store.atomic_archive():
        for lo, hi in ((9,128), (128,500)):
            rows = (Candle(i*frame,(i+1)*frame,"100","110","90","105","1")
                    for i in range(lo,hi))
            store.ingest(key,rows,provenance_id="interrupted",sha256="a"*64)
        os._exit(71)
"""
        # unittest discovery adjusts only the parent's import path. Launch
        # the isolated writer from the package root in CI and locally.
        result = subprocess.run([sys.executable, "-c", child, str(self.path)],
                                cwd=Path(__file__).resolve().parents[1],
                                capture_output=True, timeout=10, check=False)
        self.assertEqual(result.returncode,71,result.stderr.decode())
        self.assertEqual(tuple(self.store.iter_rows(KEY)),tuple(rows(0,9)))
        self.assertIsNone(self.store.part_digest(KEY,"interrupted"))
        self.add(9,10,"interrupted")
