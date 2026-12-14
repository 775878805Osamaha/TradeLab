from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from .ctrader_local import LocalCTraderHistory
from .schema import HistoryError
from .store import HistoryStore


def candle(t,cl=10):
    return dict(timestamp=t,open=10,high=12,low=9,close=cl,volume=0)


def page(rows, status, nxt=None):
    return dict(candles=rows, status=status, nextTo=nxt, uncertainGaps=[])


class CTraderHistoryTests(TestCase):
    def test_restart_conflict_and_account_isolation(self):
        with TemporaryDirectory() as folder:
            path=Path(folder)/"history.sqlite"
            def make(store,account=7):
                return LocalCTraderHistory(store,owner="fixture",account=account,symbol_id=42,period="M1")
            scope=dict(start=60000,cutoff=360000)
            with HistoryStore(path) as store:
                h=make(store)
                self.assertEqual(h.commit_page(page([candle(180000),candle(300000)],"continue",179999),
                                               **scope,requested_to=300000),179999)
            with HistoryStore(path) as store:
                h=make(store)
                self.assertEqual(h.resume(**scope),179999)
                self.assertEqual(h.commit_page(page([],"broker_empty_unverified"),**scope,
                                               requested_to=179999),179999)
                with self.assertRaisesRegex(HistoryError,"retired_cursor"):
                    h.commit_page(page([candle(60000)],"range_lower_edge_reached"),
                                  **scope,requested_to=300000)
                with self.assertRaisesRegex(HistoryError,"closed_boundary"):
                    h.commit_page(page([candle(240000)],"range_lower_edge_reached"),
                                  **scope,requested_to=179999)
                wider=dict(start=60000,cutoff=420000)
                with self.assertRaisesRegex(HistoryError,"conflicting_candle"):
                    h.commit_page(page([candle(300000,11)],"continue",299999),
                                  **wider,requested_to=360000)
                self.assertEqual(h.resume(**wider),360000)
                self.assertIsNone(h.commit_page(page([candle(60000)],"range_lower_edge_reached"),
                                                **scope,requested_to=179999))
                self.assertEqual([x.open_ms for x in store.read_page(h.key).rows],[60000,180000,300000])
                self.assertEqual(store.read_page(make(store,8).key).rows,())
