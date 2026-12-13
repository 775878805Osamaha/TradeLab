"""Production SQLite paging seam with entirely synthetic fixture data."""
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from history_engine.deep_replay import DeepReplayTimeline
from history_engine.store import Candle, HistoryStore, SeriesKey

_STEP = 300_000
_START = 1_700_000_100_000


class DeepReplayStoreTest(TestCase):
    def test_sixty_hundred_sqlite_candles_exact_historical_selection(self):
        key = SeriesKey("binance", "BTCUSDT", _STEP)
        total = 6000
        with TemporaryDirectory() as tmp, HistoryStore(Path(tmp) / "history.db") as store:
            for start in range(0, total, 1000):
                rows = (
                    Candle(_START + i * _STEP, _START + (i + 1) * _STEP, "1", "2", "1",
                           "1.25", "0.000000000000000001")
                    for i in range(start, start + 1000)
                )
                edition = f"synthetic-{start}"
                store.ingest(key, rows, provenance_id=edition,
                             sha256=sha256(edition.encode("ascii")).hexdigest())
            chosen = _START + 900 * _STEP
            covered = _START + total * _STEP
            timeline = DeepReplayTimeline(store, key, covered_through_ms=covered)
            old = timeline.seek(chosen)
            self.assertTrue(old.exact_close)
            self.assertEqual(old.last_confirmed_close_ms, chosen)
            self.assertEqual(len(old.rows), 128)
            self.assertEqual(old.rows[-1].volume, "0.000000000000000001")
            self.assertTrue(all(bar.end_ms <= chosen for bar in old.rows))
            previous = timeline.seek(chosen, before_open_ms=old.next_before_open_ms)
            self.assertEqual(previous.rows[-1].end_ms, old.rows[0].open_ms)
            self.assertTrue(all(bar.end_ms <= chosen for bar in previous.rows))
            self.assertEqual(timeline.previous(old).last_confirmed_close_ms, chosen - _STEP)
            self.assertEqual(timeline.next(old).last_confirmed_close_ms, chosen + _STEP)
            self.assertFalse(timeline.seek(_START + _STEP - 1).rows)
            self.assertEqual(timeline.seek(covered + _STEP).last_confirmed_close_ms, covered)
            self.assertFalse(DeepReplayTimeline(
                store, SeriesKey("ctrader", "XAUUSD", _STEP, "test-broker"),
                covered_through_ms=covered,
            ).seek(chosen).rows)
