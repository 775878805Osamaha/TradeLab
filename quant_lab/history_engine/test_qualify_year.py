"""Scope and verification checks for the separate owner-local fixture command."""
from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from history_engine.backtest import BacktestCancelled, BacktestError, BacktestScope
from history_engine.qualify_year import KEY, FIRST, LAST, YEAR_ROWS, _pages, _read_manifest, _store, utc
from history_engine.schema import update_row_digest
from history_engine.store import HistoryStore
from runtime_probe.contract import MAX_ROWS


class OfflineYearFixtureTest(unittest.TestCase):
    def test_only_approved_fixture_scope_extends_local_range(self):
        self.assertEqual((LAST-FIRST)//KEY.timeframe_ms, YEAR_ROWS)
        self.assertEqual(MAX_ROWS,100_000)
        with self.assertRaisesRegex(BacktestError,"approved job bar budget"):
            BacktestScope("binance",KEY.symbol,KEY.timeframe_ms,FIRST,LAST,LAST,MAX_ROWS).expected_bars()

    def test_manifest_requires_independent_pin_and_all_unchanged_editions(self):
        stamp="a"*64
        parts = [{"period":f"2025-{month:02}",
                   "rows":(utc(month+1)-utc(month))//KEY.timeframe_ms,
                   "expected":(utc(month+1)-utc(month))//KEY.timeframe_ms,
                   "archive_sha256":stamp,"rows_sha256":stamp} for month in range(1,13)]
        doc = dict(interval="1m",verified_rows=YEAR_ROWS,expected_rows=YEAR_ROWS,
                   provider_missing_rows=0,actual_archive_gaps=[],unacquired_partitions=[],
                   verified_partitions=parts,rows_sha256=stamp)
        with TemporaryDirectory() as work:
            p = Path(work)/"source.json"
            b = json.dumps(doc).encode()
            p.write_bytes(b)
            self.assertEqual(_read_manifest(p,sha256(b).hexdigest()),doc)
            with self.assertRaisesRegex(ValueError,"pin mismatch"):
                _read_manifest(p,"0"*64)
            parts[-1]["rows"] -= 1
            b = json.dumps(doc).encode()
            p.write_bytes(b)
            with self.assertRaisesRegex(ValueError,"month receipt differs"):
                _read_manifest(p,sha256(b).hexdigest())

    def test_cancellation_fences_the_first_cursor_pull(self):
        from types import SimpleNamespace
        part = dict(period="2025-01", rows=300,
                    rows_sha256="a"*64, archive_sha256="b"*64)
        pulled, closed, events = [], [], []
        def cursor(*_, **__):
            try:
                for i in range(300):
                    opened = utc(1) + i * KEY.timeframe_ms
                    pulled.append(i)
                    yield (opened, opened+KEY.timeframe_ms, "4", "5", "3", "4", "10")
            finally:
                closed.append(True)
        metadata = (utc(1), utc(2), 300, part["rows_sha256"], part["archive_sha256"])
        conn = SimpleNamespace(execute=lambda *_: SimpleNamespace(fetchone=lambda: metadata))
        store = SimpleNamespace(_conn=conn, iter_rows=cursor)
        with self.assertRaises(BacktestCancelled):
            for page in _pages(store, dict(verified_partitions=[part]),
                               lambda: bool(pulled), events.append):
                list(page)
        self.assertEqual(pulled, [0])
        self.assertEqual(closed, [True])
        self.assertEqual(events, [])
        expected = list(cursor())
        digest = sha256()
        for row in expected:
            update_row_digest(digest, row)
        part["rows_sha256"] = digest.hexdigest()
        metadata = (*metadata[:3], digest.hexdigest(), metadata[4])
        pulled.clear()
        closed.clear()
        with patch("history_engine.qualify_year.YEAR_ROWS", 300):
            pages = list(_pages(store, dict(verified_partitions=[part],
                                rows_sha256=digest.hexdigest()), lambda: False, events.append))
        self.assertEqual([len(page) for page in pages], [256, 44])
        self.assertEqual([row for page in pages for row in page], expected)
        self.assertEqual(closed, [True])
        self.assertEqual(events, [{"period": "2025-01", "verified_rows": 300}])

    def test_later_month_metadata_rejection_precedes_all_year_candle_reads(self):
        frame = KEY.timeframe_ms
        rows = [(i*frame, (i+1)*frame, "4", "5", "3", "4", "10") for i in range(600)]
        total = sha256()
        with TemporaryDirectory() as work:
            path = Path(work) / "months.sqlite"
            parts = []
            with HistoryStore(path) as db:
                for month, start in enumerate((0, 300), 1):
                    period = f"2025-{month:02d}"
                    label = f"binance-spot-klines/monthly/BTCUSDT-1m-{period}"
                    pin = str(month) * 64
                    digest = sha256()
                    band = rows[start:start+300]
                    for row in band:
                        update_row_digest(digest, row)
                        update_row_digest(total, row)
                    db.ingest(KEY, band, provenance_id=label, sha256=pin)
                    db.complete_part(KEY, label, pin, first_open_ms=start*frame,
                                     end_ms=(start+300)*frame, row_count=300,
                                     row_sha256=digest.hexdigest())
                    parts.append(dict(period=period, rows=300, rows_sha256=digest.hexdigest(),
                                      archive_sha256=pin))
            malformed = [parts[0], parts[1] | {"archive_sha256": "b"*64}]
            with patch("history_engine.qualify_year.utc",
                       side_effect=lambda month: (month-1)*300*frame), \
                 patch("history_engine.qualify_year.YEAR_ROWS", 600), _store(path) as mounted:
                cursor, progress = [], []
                original = mounted.iter_rows
                def observed(*args, **kwargs):
                    cursor.append(kwargs["from_open_ms"])
                    return original(*args, **kwargs)
                mounted.iter_rows = observed
                with self.assertRaisesRegex(ValueError, "stored month provenance"):
                    list(_pages(mounted, {"verified_partitions": malformed,
                                         "rows_sha256": total.hexdigest()},
                                lambda: False, progress.append))
                self.assertEqual((cursor, progress), ([], []))
                pages = list(_pages(mounted, {"verified_partitions": parts,
                                             "rows_sha256": total.hexdigest()},
                                    lambda: False, progress.append))
                self.assertEqual([len(page) for page in pages], [256, 44, 256, 44])
                self.assertEqual([row for page in pages for row in page], rows)
                self.assertEqual([event["verified_rows"] for event in progress], [300, 600])

    def test_whole_run_progress_waits_for_post_run_database_pin(self):
        from history_engine import qualify_year as year
        from contextlib import ExitStack
        frame = KEY.timeframe_ms
        source = """//@version=6
strategy("Scaled fixed witness", process_orders_on_close=true)
if bar_index <= 496 and bar_index % 4 == 0
    strategy.entry("L", strategy.long)
if bar_index < 496 and bar_index % 4 == 2
    strategy.close("L")
"""
        total = sha256()
        with TemporaryDirectory() as work:
            path = Path(work) / "months.sqlite"
            parts = []
            with HistoryStore(path) as db:
                for month, start in enumerate((0, 310), 1):
                    period = f"2025-{month:02d}"
                    label = f"binance-spot-klines/monthly/BTCUSDT-1m-{period}"
                    pin = str(month) * 64
                    digest = sha256()
                    band = [(i*frame, (i+1)*frame, "4", "5", "3", "4", "10")
                            for i in range(start, start+310)]
                    for row in band:
                        update_row_digest(digest, row)
                        update_row_digest(total, row)
                    db.ingest(KEY, band, provenance_id=label, sha256=pin)
                    db.complete_part(KEY, label, pin, first_open_ms=start*frame,
                                     end_ms=(start+310)*frame, row_count=310,
                                     row_sha256=digest.hexdigest())
                    parts.append(dict(period=period, rows=310, rows_sha256=digest.hexdigest(),
                                      archive_sha256=pin))
            db_pin = sha256(path.read_bytes()).hexdigest()
            manifest = {"verified_partitions": parts, "rows_sha256": total.hexdigest()}
            real_pin = year._pin
            with ExitStack() as fixtures:
                for name, value in {"FIRST": 0, "LAST": 620*frame, "YEAR_ROWS": 620,
                                    "MAX_ROWS": 256, "SOURCE": source}.items():
                    fixtures.enter_context(patch.object(year, name, value))
                fixtures.enter_context(patch.object(year, "utc", side_effect=lambda m: (m-1)*310*frame))
                fixtures.enter_context(patch.object(year, "_read_manifest", return_value=manifest))
                for fail_final in (True, False):
                    reads, events = [], []
                    def pin(*args):
                        reads.append(True)
                        if fail_final and len(reads) == 2:
                            raise ValueError("test final database pin failed")
                        return real_pin(*args)
                    with patch.object(year, "_pin", side_effect=pin):
                        def execute():
                            return year.qualify(path, db_pin, path, "a"*64,
                                                cancelled=lambda: False, progress=events.append)
                        if fail_final:
                            with self.assertRaisesRegex(ValueError, "test final database pin"):
                                execute()
                            self.assertEqual([e["verified_rows"] for e in events], [310])
                        else:
                            result = execute()
                            self.assertEqual(result["receipt"]["bars"], 620)
                            self.assertEqual(result["receipt"]["closed_trades"], 124)
                            self.assertEqual([e["verified_rows"] for e in events], [310, 620])
                    self.assertEqual(len(reads), 2)

    def test_real_sqlite_readonly_and_partition_digest_before_completion(self):
        with TemporaryDirectory() as work:
            path = Path(work)/"month.sqlite"
            frame = KEY.timeframe_ms
            row = (0,frame,"4","5","3","4","10")
            label = "binance-spot-klines/monthly/BTCUSDT-1m-2025-01"
            digest = sha256()
            update_row_digest(digest,row)
            archive_sha = "b"*64
            with HistoryStore(path) as original:
                original.ingest(KEY,[row],provenance_id=label,sha256=archive_sha)
                original.complete_part(KEY,label,archive_sha,first_open_ms=0,end_ms=frame,row_count=1,
                                       row_sha256=digest.hexdigest())
            unchanged = sha256(path.read_bytes()).hexdigest()
            part = dict(period="2025-01",rows=1,rows_sha256=digest.hexdigest(),archive_sha256=archive_sha)
            data = dict(verified_partitions=[part],rows_sha256=digest.hexdigest())
            with patch("history_engine.qualify_year.utc",side_effect=lambda month: (month-1)*frame),                  patch("history_engine.qualify_year.YEAR_ROWS",1):
                with _store(path) as snapshot:
                    events = []
                    self.assertEqual(list(_pages(snapshot, data, lambda: False, events.append)), [(row,)])
                    self.assertEqual(events, [{"period": "2025-01", "verified_rows": 1}])
                    events.clear()
                    data["rows_sha256"] = "f"*64
                    with self.assertRaisesRegex(ValueError, "consumed year"):
                        list(_pages(snapshot, data, lambda: False, events.append))
                    self.assertEqual(events, [])
                    data["rows_sha256"] = digest.hexdigest()
                    stop = False
                    it = _pages(snapshot, data, lambda: stop, events.append)
                    self.assertEqual(next(it), (row,))
                    stop = True
                    with self.assertRaises(BacktestCancelled):
                        next(it)
                    self.assertEqual(events, [])
                    with self.assertRaises(BacktestCancelled):
                        list(_pages(snapshot,data,lambda:True,lambda _:None))
                    with self.assertRaisesRegex(ValueError,"month provenance"):
                        part["archive_sha256"]="c"*64
                        list(_pages(snapshot,data,lambda:False,lambda _:None))
            self.assertEqual(sha256(path.read_bytes()).hexdigest(),unchanged)
