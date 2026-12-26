from dataclasses import dataclass
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest

from history_engine.deep_replay import (
    DeepReplayCancelled, DeepReplayError, DeepReplayTimeline,
)
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from pine_replay_session import PineReplaySession, ReplayCancelled, ReplayScript
from pine_runtime import Bar


_MS = 60_000
_ORIGIN = 946_684_800_000  # 2000-01-01 UTC.


@dataclass(frozen=True)
class _Row:
    open_ms: int
    end_ms: int


class _VirtualHistory:
    """Arbitrary-size deterministic source; allocate only the requested page."""
    def __init__(self, count, stride=1):
        self.count = count
        self.step = stride * _MS
        self.max_page = 0
        self.next_rows = 0
        self.close_count = 0
        self.calls = []

    def read_page(self, key, *, before_open_ms, limit, closed_at_ms):
        self.calls.append((key, before_open_ms, closed_at_ms))
        maximum = max(0, min(self.count, (closed_at_ms - _ORIGIN - _MS) // self.step + 1))
        if before_open_ms is not None:
            maximum = min(maximum, max(0, (before_open_ms - _ORIGIN + self.step - 1) // self.step))
        minimum = max(0, maximum - limit)
        rows = tuple(self._row(n) for n in range(minimum, maximum))
        self.max_page = max(self.max_page, len(rows))
        return SimpleNamespace(rows=rows, has_more=minimum > 0,
                               next_before_open_ms=rows[0].open_ms if minimum else None)

    def _row(self, n):
        start = _ORIGIN + n * self.step
        return _Row(start, start + _MS)

    def iter_rows(self, key, *, from_open_ms, before_open_ms, closed_at_ms):
        try:
            minimum = max(0, (from_open_ms - _ORIGIN + self.step - 1) // self.step)
            for n in range(minimum, self.count):
                row = self._row(n)
                if row.end_ms > closed_at_ms:
                    break
                self.next_rows += 1
                yield row
        finally:
            self.close_count += 1


class DeepReplayTest(unittest.TestCase):
    def test_decades_of_history_seek_and_page_keep_only_128_rows(self):
        source = _VirtualHistory(50_000_000)
        key = ("binance", "BTCUSDT", 60_000, "spot")
        ceiling = _ORIGIN + 49_000_000 * _MS
        timeline = DeepReplayTimeline(source, key, covered_through_ms=ceiling)
        # A date far earlier than the newest 256 retains its exact UTC close.
        old = _ORIGIN + 30_000_000 * _MS
        frame = timeline.seek(old)
        self.assertTrue(frame.exact_close)
        self.assertEqual(frame.last_confirmed_close_ms, old)
        self.assertEqual(len(frame.rows), 128)
        self.assertEqual(source.calls, [(key, None, old)])
        prior = timeline.seek(old, before_open_ms=frame.next_before_open_ms)
        self.assertEqual(prior.rows[-1].end_ms, frame.rows[0].open_ms)
        self.assertEqual(source.max_page, 128)
        bounded = timeline.seek(ceiling + 99 * _MS)
        self.assertTrue(bounded.outside_sealed_coverage)
        self.assertEqual(bounded.rows[-1].end_ms, ceiling)
        self.assertFalse(bounded.exact_close)
        self.assertTrue(all(row.end_ms <= old for row in frame.rows + prior.rows))

    def test_rewind_and_advance_use_actual_bars_across_gaps(self):
        source = _VirtualHistory(100, stride=3)
        timeline = DeepReplayTimeline(source, "BTC", covered_through_ms=_ORIGIN + 8 * _MS)
        first = timeline.seek(_ORIGIN + 3 * _MS)  # Before the second candle closes.
        self.assertFalse(first.exact_close)
        self.assertEqual(first.last_confirmed_close_ms, _ORIGIN + _MS)
        second = timeline.next(first)
        self.assertEqual(second.last_confirmed_close_ms, _ORIGIN + 4 * _MS)
        self.assertTrue(second.exact_close)
        self.assertEqual((source.next_rows, source.close_count), (1, 1))
        self.assertEqual(timeline.previous(second).rows, first.rows)
        self.assertIsNone(timeline.next(timeline.seek(_ORIGIN + 7 * _MS)))
        foreign = DeepReplayTimeline(source, "ETH", covered_through_ms=_ORIGIN + 8 * _MS)
        with self.assertRaisesRegex(DeepReplayError, "another session"):
            foreign.next(first)

    def test_no_future_no_empty_placeholder_and_fails_closed_on_bad_page(self):
        source = _VirtualHistory(4)
        timeline = DeepReplayTimeline(source, "BTC", covered_through_ms=_ORIGIN + 4 * _MS)
        empty = timeline.seek(_ORIGIN)
        self.assertEqual(empty.rows, ())
        self.assertIsNone(empty.last_confirmed_close_ms)
        with self.assertRaises(DeepReplayCancelled):
            timeline.seek(_ORIGIN + _MS, cancelled=lambda: True)
        for bad in (True, -1, 1.5, 253_402_300_800_000):
            with self.subTest(bad), self.assertRaises(DeepReplayError):
                timeline.seek(bad)
        with self.assertRaises(DeepReplayError):
            timeline.seek(_ORIGIN + _MS, limit=129)
        source.read_page = lambda *args, **kwargs: SimpleNamespace(
            rows=(_Row(_ORIGIN, _ORIGIN + 2 * _MS),),
            has_more=False, next_before_open_ms=None,
        )
        with self.assertRaisesRegex(DeepReplayError, "closed-prefix"):
            timeline.seek(_ORIGIN + _MS)
        source.read_page = lambda *args, **kwargs: SimpleNamespace(
            rows=(_Row(_ORIGIN, _ORIGIN + _MS),),
            has_more=True, next_before_open_ms=_ORIGIN + 1,
        )
        with self.assertRaisesRegex(DeepReplayError, "paging cursor"):
            # Fill one requested slot to isolate the bad cursor from the short-page check.
            timeline.seek(_ORIGIN + _MS, limit=1)

    def test_releases_lazy_page_iterator_on_cancel_and_oversize(self):
        source = _VirtualHistory(200)
        ceiling = _ORIGIN + 200 * _MS
        timeline = DeepReplayTimeline(source, "BTC", covered_through_ms=ceiling)
        cursors = []
        closed = []
        reads = []
        def bad_store(*args, **kwargs):
            def rows():
                try:
                    for n in range(200):
                        reads.append(n)
                        yield source._row(n)
                finally:
                    closed.append(True)
            cursor = rows()
            cursors.append(cursor)  # Eliminate implicit GC cleanup from the test.
            return SimpleNamespace(rows=cursor, has_more=False, next_before_open_ms=None)
        source.read_page = bad_store
        with self.assertRaises(DeepReplayCancelled):
            timeline.seek(ceiling, cancelled=lambda: len(reads) == 1)
        self.assertEqual((len(reads), len(closed)), (1, 1))
        reads.clear()
        with self.assertRaisesRegex(DeepReplayError, "page bounds"):
            timeline.seek(ceiling)
        self.assertEqual((len(reads), len(closed)), (129, 2))

    def test_pine_real_authenticated_checkpoint_at_earlier_utc_and_reject_tamper(self):
        bars = tuple(
            Bar(_ORIGIN + i * 3 * _MS, _ORIGIN + (i * 3 + 1) * _MS,
                1 + i, 2 + i, i, 1 + i, 1)
            for i in range(48)
        )
        scripts = [ReplayScript("history", '//@version=6\nindicator("history")\nplot(ta.ema(close, 7))')]
        def open_session(store=None, symbol="BINANCE:BTCUSDT"):
            return PineReplaySession(bars, scripts, symbol=symbol, timeframe="1",
                                     max_checkpoints=0, checkpoint_store=store)
        with TemporaryDirectory() as root, ReplayCheckpointSegmentStore(
            root, segment_span=16, binary_payload=True,
        ) as store:
            old = open_session(store)
            old.prepare_index([8, 16, 24, 32], authorized_through=len(bars))
            seek = bars[23].time_close
            baseline = open_session().seek(24)
            restored = open_session(store)
            frame = restored.seek_at_closed_utc(seek)
            self.assertEqual((frame.cursor, frame.time_close, frame.checkpoint_cursor), (24, seek, 24))
            self.assertEqual(frame.scripts, baseline.scripts)
            self.assertEqual(restored.checkpoint_restore_status, ("disk", 0))
            self.assertEqual(restored.cursor_at_closed_utc(seek - 1), 23)
            self.assertEqual(restored.cursor_at_closed_utc(_ORIGIN), 0)
            with self.assertRaises(ReplayCancelled):
                restored.seek_at_closed_utc(bars[7].time_close, cancelled=lambda: True)
            self.assertEqual(restored.cursor, 24)
            different = open_session(store, symbol="BINANCE:ETHUSDT")
            other = different.seek_at_closed_utc(seek)
            self.assertIsNone(other.checkpoint_cursor)
            self.assertEqual(different.checkpoint_restore_status, ("active", 0))
            # Separate segment buckets let us corrupt every candidate in
            # the closest pack without damaging the previous sealed one.
            latest = sorted(Path(root).glob("*.tlp"))[-1]
            original = latest.read_bytes()
            latest.write_bytes(original[:-1] + bytes([original[-1] ^ 1]))
            safe = open_session(store)
            recovered = safe.seek_at_closed_utc(bars[31].time_close)
            self.assertEqual(recovered.checkpoint_cursor, 24)
            self.assertEqual(safe.checkpoint_restore_status, ("disk", 1))
            self.assertEqual(recovered.scripts, open_session().seek(32).scripts)


if __name__ == "__main__":
    unittest.main()
