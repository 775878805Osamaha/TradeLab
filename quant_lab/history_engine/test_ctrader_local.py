from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from .ctrader_local import LocalCTraderHistory
from .schema import HistoryError
from .store import HistoryStore


def candle(t,cl=10):
    return dict(timestamp=t,open=10,high=12,low=9,close=cl,volume=0)


def page(rows, status, nxt=None):
    return dict(candles=rows, status=status, nextTo=nxt, uncertainGaps=[dict(after=a["timestamp"], before=b["timestamp"])
             for a,b in zip(rows,rows[1:]) if b["timestamp"]-a["timestamp"]>60000])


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

    def test_broker_gap_metadata_and_bounded_account_coverage(self):
        with TemporaryDirectory() as folder:
            path=Path(folder)/"history.sqlite"
            args=dict(owner="fixture",account=7,symbol_id=42,period="M1")
            scope=dict(start=60000,cutoff=360000)
            with HistoryStore(path) as store:
                history=LocalCTraderHistory(store,**args)
                rows=[candle(180000),candle(300000)]
                malformed=page(rows,"continue",179999)
                malformed["uncertainGaps"]=[]
                with self.assertRaisesRegex(HistoryError,"ctrader_gap_metadata"):
                    history.commit_page(malformed,**scope,requested_to=300000)
                self.assertEqual(history.resume(**scope),300000)
                history.commit_page(page(rows,"continue",179999),**scope,requested_to=300000)
            with HistoryStore(path) as store:
                result=LocalCTraderHistory(store,**args).coverage(**scope,gap_limit=1)
                self.assertEqual((result.stored_rows,result.gap_ranges,result.gap_preview),
                                 (2,2,((60000,180000),)))
                other=LocalCTraderHistory(store,**{**args,"account":8}).coverage(**scope)
                self.assertEqual(other.stored_rows,0)

    def test_closed_read_page_after_restart_bounds_both_ends_and_keeps_accounts_isolated(self):
        with TemporaryDirectory() as folder:
            path = Path(folder) / "history.sqlite"
            args = dict(owner="fixture", account=7, symbol_id=42, period="M1")
            with HistoryStore(path) as store:
                history = LocalCTraderHistory(store, **args)
                history.commit_page(page(list(map(candle, (60000, 120000, 180000, 240000))),
                                         "range_lower_edge_reached"),
                                    start=60000, cutoff=300000, requested_to=240000)
            with HistoryStore(path) as store:
                history = LocalCTraderHistory(store, **args)
                scope = dict(start=120000, cutoff=240000, limit=1)
                newest = history.read_closed_page(**scope)
                self.assertEqual([c.open_ms for c in newest.rows], [180000])
                self.assertEqual(newest.next_before_open_ms, 180000)
                oldest = history.read_closed_page(**scope, before=newest.next_before_open_ms)
                self.assertEqual([c.open_ms for c in oldest.rows], [120000])
                self.assertFalse(oldest.has_more)
                other = LocalCTraderHistory(store, **{**args, "account": 8})
                self.assertEqual(other.read_closed_page(**scope).rows, ())
                with self.assertRaisesRegex(HistoryError, "ctrader_read_cursor"):
                    history.read_closed_page(**scope, before=300000)

    def test_empty_countback_edge_retires_only_cursor_without_certifying_coverage(self):
        with TemporaryDirectory() as folder:
            path = Path(folder) / "history.sqlite"
            args = dict(owner="fixture", account=7, symbol_id=42, period="M1")
            scope = dict(start=60000, cutoff=360000)
            with HistoryStore(path) as store:
                h = LocalCTraderHistory(store, **args)
                for status in ("broker_empty_unverified", "broker_empty_truncated",
                               "range_has_no_closed_bars"):
                    self.assertEqual(h.commit_page(page([], status), **scope, requested_to=300000),
                                     300000)
                    with self.assertRaisesRegex(HistoryError, "ctrader_empty_page"):
                        h.commit_page(page([], status, 300000), **scope, requested_to=300000)
                with self.assertRaisesRegex(HistoryError, "ctrader_page_continuation"):
                    h.commit_page(page([], "calendar_confirmation_required", 300000),
                                  **scope, requested_to=300000)
                for volume in (False, -1, 0.25, 2**53):
                    with self.assertRaisesRegex(HistoryError, "ctrader_volume"):
                        h.commit_page(page([{**candle(300000), "volume": volume}],
                                           "continue", 299999),
                                      **scope, requested_to=300000)
                h.commit_page(page([candle(300000)], "continue", 299999),
                              **scope, requested_to=300000)
                self.assertIsNone(h.commit_page(page([], "range_lower_edge_reached"),
                                                **scope, requested_to=299999))
            with HistoryStore(path) as store:
                h = LocalCTraderHistory(store, **args)
                self.assertIsNone(h.resume(**scope))
                self.assertEqual(h.coverage(**scope).gap_preview, ((60000, 300000),))
                self.assertEqual([row.open_ms for row in h.read_closed_page(**scope).rows],
                                 [300000])
                other = LocalCTraderHistory(store, **{**args, "account": 8})
                self.assertEqual(other.resume(**scope), 300000)
                with self.assertRaisesRegex(HistoryError, "ctrader_retired_cursor"):
                    h.commit_page(page([], "range_lower_edge_reached"),
                                  **scope, requested_to=299999)
