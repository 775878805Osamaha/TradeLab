"""A quarantined monthly edition can only be replaced by complete exact dailies."""
from contextlib import contextmanager
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest import TestCase

from history_engine.binance_archive import BinanceArchiveError, BinanceArchiveKey
from history_engine.reconcile import audit_daily_replacement
from history_engine.schema import Candle, HistoryError, SeriesKey
from history_engine.store import HistoryStore


class DailyReplacementTest(TestCase):
    def setUp(self):
        tmp = self.enterContext(TemporaryDirectory())
        self.store = self.enterContext(HistoryStore(Path(tmp)/"test.sqlite"))
        self.series = SeriesKey("binance","BTCUSDT",86400000)
        self.month = BinanceArchiveKey("BTCUSDT","1d","monthly","2020-02")
        self.pins = {f"2020-02-{n:02}": f"{n:064x}" for n in range(1,30)}
        self.bad = None
        self.bad_pin = None

    @contextmanager
    def feed(self,key,*,expected_sha256,**_):
        n = key.start_date.day
        first = (key.start_date.toordinal()-719163)*86400000
        row = Candle(first,first+86400000,"10","11","9","10",None)
        actual = "f"*64 if self.bad_pin == n else expected_sha256
        candles = () if n == self.bad else (row,)
        yield SimpleNamespace(key=key,sha256=actual,row_count=len(candles),
                              iter_rows=lambda **_: iter(candles))

    def audit(self,publish=False):
        return audit_daily_replacement(self.store,self.series,self.month,rejected_month_sha256="a"*64,
                                       daily_pins=self.pins,downloader=self.feed,publish=publish)

    def test_audit_then_publish_and_recheck_exact_leap_month(self):
        verified = self.audit()
        self.assertEqual(verified.candles,29)
        self.assertFalse(verified.published)
        self.assertEqual(list(self.store.iter_rows(self.series)),[])
        result = self.audit(True)
        self.assertEqual(result.rows_sha256,verified.rows_sha256)
        self.assertTrue(result.published)
        self.assertEqual(len(list(self.store.iter_rows(self.series))),29)
        self.assertEqual(self.audit(True),result)

    def test_completed_replacement_must_match_newly_validated_daily_rows(self):
        original_feed = self.feed

        @contextmanager
        def alternate(key, **kwargs):
            with original_feed(key, **kwargs) as archive:
                if key.start_date.day == 1:
                    candle = next(archive.iter_rows())._replace(close="10.5")
                    archive.iter_rows = lambda **_: iter((candle,))
                yield archive

        # Model a legacy locally self-consistent edition with the same source
        # fingerprint but rows different from the revalidated daily stream.
        self.feed = alternate
        old = self.audit(True)
        self.feed = original_feed
        current = self.audit()
        self.assertNotEqual(current.rows_sha256, old.rows_sha256)
        with self.assertRaisesRegex(HistoryError, "history_part_changed"):
            self.audit(True)
        self.assertEqual(next(self.store.iter_rows(self.series)).close, "10.5")

    def test_omission_or_wrong_daily_hash_never_publishes(self):
        for wrong in ("missing","digest"):
            self.bad = 25 if wrong == "missing" else None
            self.bad_pin = 25 if wrong == "digest" else None
            with self.assertRaises(BinanceArchiveError):
                self.audit(True)
            self.assertEqual(list(self.store.iter_rows(self.series)),[])

    def test_existing_verified_conflict_is_rejected_before_new_writes(self):
        first = 1582156800000 # 2020-02-20, UTC
        self.store.ingest(self.series,[Candle(first,first+86400000,"12","15","11","12","1")],
                          provenance_id="old-trusted",sha256="f"*64)
        with self.assertRaisesRegex(BinanceArchiveError,"disagrees"):
            self.audit(True)
        self.assertEqual(len(list(self.store.iter_rows(self.series))),1)
