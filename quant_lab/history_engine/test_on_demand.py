from contextlib import contextmanager
from datetime import datetime, timezone
from types import SimpleNamespace
from io import BytesIO
from unittest.mock import patch
from unittest import TestCase

from history_engine.binance_archive import (BinanceArchiveError, BinanceArchiveKey,
    VerifiedBinanceArchive, verify_binance_archive)
from history_engine.on_demand import ArchiveCatalog, ArchivePageCache, Review
from history_engine.schema import Candle, HistoryError, SeriesKey

from .test_binance_archive import checksum, package, row as csv_row
from hashlib import sha256

DAY = 86400000
PIN = "a" * 64
NOW = datetime(2025, 10, 1, tzinfo=timezone.utc)
SERIES = SeriesKey("binance", "BTCUSDT", DAY)


def month(p, n=0):
    return Review(BinanceArchiveKey("BTCUSDT", "1d", "monthly", p), PIN if n else None, n)


def row(t):
    return Candle(t,t+DAY,"10","12","9","11","1")


class ArchiveCatalogTest(TestCase):
    def test_window_reads_only_touched_pinned_parts_and_reports_three_distinct_gaps(self):
        july, august, september = month("2024-07",1),month("2024-08",2),month("2024-09")
        catalog = ArchiveCatalog(SERIES, [september,july,august])
        calls = []
        @contextmanager
        def downloader(key, **kwargs):
            calls.append((key.period,kwargs["expected_sha256"]))
            self.assertEqual(key, august.archive)
            yield SimpleNamespace(key=key,sha256=PIN,row_count=2,
                                  iter_rows=lambda **_: iter([row(august.start_ms+DAY),
                                                               row(august.start_ms+3*DAY)]))
        end = september.end_ms+2*DAY
        w = catalog.window(start_ms=august.start_ms,end_ms=end,
                           closed_at_ms=end,downloader=downloader,now=NOW)
        self.assertEqual(calls,[("2024-08",PIN)])
        self.assertEqual(w.rows,(row(august.start_ms+DAY),row(august.start_ms+3*DAY)))
        self.assertEqual(w.gaps,(
            (august.start_ms,august.start_ms+DAY,"absent_in_verified_archive"),
            (august.start_ms+2*DAY,august.start_ms+3*DAY,"absent_in_verified_archive"),
            (august.start_ms+4*DAY,august.end_ms,"absent_in_verified_archive"),
            (september.start_ms,september.end_ms,"quarantined_period"),
            (september.end_ms,end,"unreviewed_period"),
        ))

    def test_verified_partial_page_does_not_rescan_validated_zip_suffix(self):
        minute = 60_000
        key = BinanceArchiveKey("BTCUSDT", "1m", "daily", "2024-08-01")
        first = int(datetime(2024, 8, 1, tzinfo=timezone.utc).timestamp() * 1000)
        payload = package(key, [csv_row(first + i * minute, interval=minute)
                                for i in range(1440) if i != 7])
        pin = sha256(payload).hexdigest()
        catalog = ArchiveCatalog(SeriesKey("binance", "BTCUSDT", minute),
                                 [Review(key, pin, 1439)])
        seen, closed = [], []
        original = VerifiedBinanceArchive.iter_rows

        def track(source, **args):
            iterator = original(source, **args)
            try:
                for candle in iterator:
                    seen.append(candle[0])
                    yield candle
            finally:
                iterator.close()
                closed.append(True)

        with verify_binance_archive(key, BytesIO(payload), checksum(key, payload),
                                    expected_sha256=pin, now=NOW) as verified:
            @contextmanager
            def downloader(*args, **kwargs):
                self.assertEqual(verified.row_count, 1439)
                yield verified
            with patch.object(VerifiedBinanceArchive, "iter_rows", track):
                end = first + 8 * minute
                window = catalog.window(start_ms=first + 5 * minute, end_ms=end,
                                        closed_at_ms=end, downloader=downloader, now=NOW)
        self.assertEqual([r.open_ms for r in window.rows], [first + i * minute for i in (5, 6)])
        self.assertEqual(window.gaps, ((first + 7 * minute, end, "absent_in_verified_archive"),))
        self.assertEqual(len(seen), 8)  # 7 preceding rows and one exclusive-boundary witness.
        self.assertEqual(closed, [True])

    def test_rejects_future_oversized_overlapping_and_other_venue(self):
        a = month("2025-01",1)
        overlapping = Review(BinanceArchiveKey("BTCUSDT","1d","daily","2025-01-01"),PIN,1)
        with self.assertRaisesRegex(HistoryError,"overlap"):
            ArchiveCatalog(SERIES,[a,overlapping])
        with self.assertRaisesRegex(HistoryError,"membership"):
            ArchiveCatalog(SeriesKey("binance","ETHUSDT",DAY),[a])
        catalog = ArchiveCatalog(SERIES,[a])
        for length,cut in ((1,0),(129,130)):
            with self.assertRaisesRegex(HistoryError,"window"):
                catalog.window(start_ms=a.start_ms,end_ms=a.start_ms+length*DAY,
                               closed_at_ms=a.start_ms+cut*DAY,now=NOW)

    def test_unclosed_and_mismatching_source_produce_no_results(self):
        a = month("2025-10",1)
        catalog = ArchiveCatalog(SERIES,[a])
        with self.assertRaisesRegex(BinanceArchiveError,"not closed"):
            catalog.window(start_ms=a.start_ms,end_ms=a.end_ms,
                           closed_at_ms=a.end_ms,now=NOW)
        @contextmanager
        def downloader(key, **_):
            yield SimpleNamespace(key=key,sha256="b"*64,row_count=1)
        with self.assertRaisesRegex(BinanceArchiveError,"edition changed"):
            catalog.window(start_ms=a.start_ms,end_ms=a.end_ms,closed_at_ms=a.end_ms,
                           now=datetime(2025,11,1,tzinfo=timezone.utc),downloader=downloader)

    def test_cancellation_closes_spool_without_a_partial_window(self):
        a = month("2025-01",2)
        catalog = ArchiveCatalog(SERIES,[a])
        opened = []
        @contextmanager
        def downloader(key, **_):
            try:
                opened.append(True)
                yield SimpleNamespace(key=key,sha256=PIN,row_count=2,
                                      iter_rows=lambda **_: iter([row(a.start_ms),row(a.start_ms+DAY)]))
            finally:
                opened.append(False)
        def check():
            if opened:
                raise InterruptedError("cancel")
        with self.assertRaises(InterruptedError):
            catalog.window(start_ms=a.start_ms,end_ms=a.start_ms+2*DAY,
                           closed_at_ms=a.start_ms+2*DAY,now=NOW,downloader=downloader,
                           check_cancelled=check)
        self.assertEqual(opened,[True,False])

    def test_reviewed_public_catalog_covers_both_symbols_without_unquarantining(self):
        from history_engine.on_demand import reviewed_binance_1m

        for symbol in ("BTCUSDT","ETHUSDT"):
            catalog = reviewed_binance_1m(symbol)
            self.assertEqual(len(catalog._parts),124)
            self.assertEqual(sum(p.rows for p in catalog._parts),4290172)
            self.assertEqual(sum(p.sha256 is None for p in catalog._parts),14)
            withheld = next(p for p in catalog._parts if p.sha256 is None)
            def forbidden(*args, **kwargs):
                self.fail("quarantined archive must not be downloaded by this path")
            w = catalog.window(start_ms=withheld.start_ms,end_ms=withheld.start_ms+60000,
                               closed_at_ms=withheld.end_ms,downloader=forbidden)
            self.assertEqual(w.rows,())
            self.assertEqual(w.gaps,((w.start_ms,w.end_ms,"quarantined_period"),))

    def test_one_entry_cache_replaces_only_after_verified_success_and_rechecks_horizon(self):
        a,b = month("2025-01",1), month("2025-02",1)
        catalog = ArchiveCatalog(SERIES,[a,b])
        downloaded = []
        @contextmanager
        def downloader(key, **_):
            downloaded.append(key.period)
            part = a if key == a.archive else b
            volume = "2" if part is b else "1"
            pin = "d"*64 if part is b and downloaded.count("2025-02")==1 else PIN
            yield SimpleNamespace(key=key,sha256=pin,row_count=1,
                                  iter_rows=lambda **_: iter((row(part.start_ms)._replace(volume=volume),)))
        cache = ArchivePageCache(catalog,downloader=downloader,utc_now=lambda: NOW)
        def page(p, *, cut=None):
            return cache.window(start_ms=p.start_ms,end_ms=p.start_ms+DAY,
                                closed_at_ms=p.start_ms+DAY if cut is None else cut)
        first = page(a)
        self.assertIs(page(a),first)
        with self.assertRaisesRegex(BinanceArchiveError,"edition changed"):
            page(b)
        self.assertIs(page(a),first)
        with self.assertRaisesRegex(HistoryError,"window"):
            page(a,cut=a.start_ms)
        second = page(b)
        self.assertEqual(second.rows[0].volume,"2")
        self.assertEqual(page(a),first)
        self.assertEqual(downloaded,["2025-01","2025-02","2025-02","2025-01"])

    def test_one_entry_cache_rejects_overlap_without_opening_two_spools(self):
        a = month("2025-01",1)
        slots = dict(start_ms=a.start_ms,end_ms=a.start_ms+DAY,closed_at_ms=a.start_ms+DAY)
        opens = []
        @contextmanager
        def downloader(key, **_):
            opens.append(key)
            with self.assertRaisesRegex(HistoryError,"page_busy"):
                cache.window(**slots)
            yield SimpleNamespace(key=key,sha256=PIN,row_count=1,
                                  iter_rows=lambda **_: iter((row(a.start_ms),)))
        cache = ArchivePageCache(ArchiveCatalog(SERIES,[a]),downloader=downloader,utc_now=lambda: NOW)
        self.assertEqual(cache.window(**slots).rows,(row(a.start_ms),))
        self.assertEqual(opens,[a.archive])

    def test_cancelled_archive_cursor_is_not_advanced_and_close_error_is_secondary(self):
        review = month("2025-01", 1)
        catalog = ArchiveCatalog(SERIES, [review])
        counts = {"next": 0, "close": 0}
        cancelled = False

        class Cursor:
            def __iter__(self):
                return self
            def __next__(self):
                counts["next"] += 1
                return row(review.start_ms)
            def close(self):
                counts["close"] += 1
                raise RuntimeError("secondary close failure")

        @contextmanager
        def downloader(key, **kwargs):
            nonlocal cancelled
            cancelled = True
            yield SimpleNamespace(key=key, sha256=PIN, row_count=1,
                                  iter_rows=lambda **_: Cursor())

        def check():
            if cancelled:
                raise InterruptedError("cancelled archive page")

        end = review.start_ms + DAY
        with self.assertRaisesRegex(InterruptedError, "cancelled archive page"):
            catalog.window(start_ms=review.start_ms, end_ms=end, closed_at_ms=end,
                           downloader=downloader, check_cancelled=check, now=NOW)
        self.assertEqual(counts, {"next": 0, "close": 1})
