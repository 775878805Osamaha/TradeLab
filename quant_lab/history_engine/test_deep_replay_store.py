"""Production SQLite paging seam with entirely synthetic fixture data."""
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from types import SimpleNamespace

from history_engine.deep_replay import DeepReplayCancelled, DeepReplayError, DeepReplayTimeline
from history_engine.store import BUCKET_ROWS, Candle, HistoryStore, SeriesKey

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

    def test_forward_cancellation_before_candidate_partition_decode(self):
        key = SeriesKey("binance", "BTCUSDT", _STEP)
        origin = BUCKET_ROWS * _STEP
        rows = [Candle(origin + i * _STEP, origin + (i + 1) * _STEP, "1", "2", "1", "1.25", "3")
                for i in range(2 * BUCKET_ROWS)]
        with TemporaryDirectory() as tmp, HistoryStore(Path(tmp) / "history.db") as store:
            store.ingest(key, iter(rows), provenance_id="forward-fixture",
                         sha256=sha256(b"forward-fixture").hexdigest())
            timeline = DeepReplayTimeline(store, key, covered_through_ms=rows[-1].end_ms)
            anchor = timeline.seek(rows[BUCKET_ROWS - 1].end_ms)
            db, decode = store._conn, store._decode
            decoded, retired = [], []
            flags = {"armed": True, "cancel": False}

            class Cursor:
                def __init__(self, inner):
                    self.inner = inner

                def __iter__(self):
                    return iter(self.inner)

                def close(self):
                    retired.append(True)
                    self.inner.close()

            class Query:
                def execute(self, *args):
                    flags["cancel"] = flags["armed"]
                    return Cursor(db.execute(*args))

            def observe(series, record):
                decoded.append(True)
                return decode(series, record)

            store._conn = Query()
            store._decode = observe
            try:
                with self.assertRaises(DeepReplayCancelled):
                    timeline.next(anchor, cancelled=lambda: flags["cancel"])
                self.assertEqual(retired, [True])
                self.assertEqual(decoded, [])
                flags.update(armed=False, cancel=False)
                advanced = timeline.next(anchor, limit=1, cancelled=lambda: flags["cancel"])
                self.assertEqual(advanced.rows, (rows[BUCKET_ROWS],))
                self.assertTrue(advanced.exact_close)
            finally:
                store._conn = db

    def test_sqlite_seek_cancellation_does_not_decode_an_older_partition(self):
        key = SeriesKey("binance", "BTCUSDT", _STEP)
        origin = BUCKET_ROWS * _STEP
        through = origin + 2 * BUCKET_ROWS * _STEP
        with TemporaryDirectory() as tmp, HistoryStore(Path(tmp) / "history.db") as store:
            store.ingest(key, (
                Candle(at, at + _STEP, "1", "1", "1", "1", "1")
                for at in range(origin, through, _STEP)
            ), provenance_id="synthetic-partitions", sha256=sha256(b"parts").hexdigest())
            decoded = []
            original = store._decode
            def decode(key, row):
                decoded.append(True)
                return original(key, row)
            store._decode = decode
            timeline = DeepReplayTimeline(store, key, covered_through_ms=through)
            with self.assertRaises(DeepReplayCancelled):
                timeline.seek(through, cancelled=lambda: bool(decoded))
            self.assertEqual(len(decoded), 1)
            # The following fresh seek still sees both partitions as necessary
            # for its full page and exact exclusive continuation.
            recovered = timeline.seek(through)
            self.assertEqual(len(decoded), 3)
            self.assertEqual(len(recovered.rows), BUCKET_ROWS)
            older = timeline.seek(through, before_open_ms=recovered.next_before_open_ms)
            self.assertEqual(older.last_confirmed_close_ms, recovered.rows[0].open_ms)

    def test_malformed_first_stream_row_does_not_pull_rest_of_replay_page(self):
        reads, closed = [], []
        def stream():
            try:
                for i in range(128):
                    start = _START + i * _STEP
                    reads.append(i)
                    yield Candle(start, start + _STEP, "1",
                                 "0.5" if i == 0 else "2", "1", "1", "1")
            finally:
                closed.append(True)
        store = SimpleNamespace(read_page=lambda *a, **k: SimpleNamespace(
            rows=stream(), has_more=False, next_before_open_ms=None))
        timeline = DeepReplayTimeline(store, SeriesKey("binance", "BTCUSDT", _STEP),
                                      covered_through_ms=_START + 128 * _STEP)
        with self.assertRaisesRegex(DeepReplayError, "invalid Replay series candle"):
            timeline.seek(_START + 128 * _STEP)
        self.assertEqual(len(reads), 1)
        self.assertEqual(closed, [True])

    def test_rejecting_oversized_streamed_page_closes_iterator(self):
        closed = []
        reads = []

        def rows():
            try:
                for i in range(3):
                    reads.append(i)
                    yield Candle(_START + i * _STEP, _START + (i+1) * _STEP, "1", "1", "1", "1", "1")
            finally:
                closed.append(True)

        store = SimpleNamespace(read_page=lambda *a, **k: SimpleNamespace(
            rows=rows(), has_more=False, next_before_open_ms=None))
        timeline = DeepReplayTimeline(store, SeriesKey("binance", "BTCUSDT", _STEP),
                                      covered_through_ms=_START + 3 * _STEP)
        with self.assertRaisesRegex(DeepReplayError, "page bounds"):
            timeline.seek(_START + 3 * _STEP, limit=1)
        self.assertEqual(reads, [0, 1])
        self.assertEqual(closed, [True])

    def test_invalid_next_page_size_does_not_touch_archive(self):
        row = Candle(_START, _START + _STEP, "1", "1", "1", "1", "1")
        store = SimpleNamespace(read_page=lambda *a, **k: SimpleNamespace(
            rows=(row,), has_more=False, next_before_open_ms=None))
        timeline = DeepReplayTimeline(store, SeriesKey("binance", "BTCUSDT", _STEP),
                                      covered_through_ms=_START + 2 * _STEP)
        current = timeline.seek(_START + _STEP)
        for invalid in (0, -1, 129, True, 1.0):
            with self.subTest(limit=invalid), self.assertRaisesRegex(DeepReplayError, "page size"):
                timeline.next(current, limit=invalid)

    def test_fixed_series_rejects_noncanonical_candle_before_display_or_step(self):
        key = SeriesKey("binance", "BTCUSDT", _STEP)
        anchor = Candle(_START, _START + _STEP, "1", "2", "1", "1", "1")
        valid = Candle(anchor.end_ms, anchor.end_ms + _STEP, "1", "2", "1", "1", None)
        rows = [anchor]
        called = []
        def page(*_a, **kw):
            called.append(kw["closed_at_ms"])
            eligible = tuple(r for r in rows if r.end_ms <= kw["closed_at_ms"])
            return SimpleNamespace(rows=eligible, has_more=False, next_before_open_ms=None)
        def stream(*_a, **kw):
            return (r for r in rows if r.open_ms >= kw["from_open_ms"])
        timeline = DeepReplayTimeline(SimpleNamespace(read_page=page, iter_rows=stream),
                                      key, covered_through_ms=valid.end_ms + _STEP)
        previous = timeline.seek(anchor.end_ms)
        for bad in (
            valid._replace(end_ms=valid.end_ms - 1),
            valid._replace(open_ms=valid.open_ms + 1, end_ms=valid.end_ms + 1),
            valid._replace(high="0.5"),
            valid._replace(volume="1e2"),
        ):
            with self.subTest(bad=bad):
                rows[:] = [anchor, bad]
                with self.assertRaisesRegex(DeepReplayError, "invalid Replay series candle"):
                    timeline.seek(bad.end_ms)
                count = len(called)
                with self.assertRaisesRegex(DeepReplayError, "invalid Replay series candle"):
                    timeline.next(previous)
                self.assertEqual(len(called), count)
        rows[:] = [anchor, valid]
        self.assertEqual(timeline.next(previous).rows[-1], valid)

    def test_reject_short_page_claiming_continuation(self):
        row = Candle(_START, _START + _STEP, "1", "1", "1", "1", "1")
        store = SimpleNamespace(read_page=lambda *a, **k: SimpleNamespace(
            rows=(row,), has_more=True, next_before_open_ms=_START))
        timeline = DeepReplayTimeline(store, SeriesKey("binance", "BTCUSDT", _STEP),
                                      covered_through_ms=_START + _STEP)
        with self.assertRaisesRegex(DeepReplayError, "page bounds"):
            timeline.seek(_START + _STEP, limit=2)

    def test_advance_rejects_changed_overlap_and_preserves_single_row_cursor(self):
        key = SeriesKey("binance", "BTCUSDT", _STEP)
        bars = [Candle(_START + i * _STEP, _START + (i + 1) * _STEP,
                       "1", "2", "1", "1", "1") for i in range(6)]
        current_rows = bars[:2] + bars[3:]  # a genuine missing open
        def read_page(_key, *, before_open_ms, limit, closed_at_ms):
            available = [r for r in current_rows if r.end_ms <= closed_at_ms and
                         (before_open_ms is None or r.open_ms < before_open_ms)]
            visible = tuple(available[-limit:])
            more = len(available) > limit
            return SimpleNamespace(rows=visible, has_more=more,
                                   next_before_open_ms=visible[0].open_ms if more else None)
        def iter_rows(_key, *, from_open_ms, before_open_ms, closed_at_ms):
            return (r for r in current_rows if r.open_ms >= from_open_ms and r.end_ms <= closed_at_ms)
        timeline = DeepReplayTimeline(SimpleNamespace(read_page=read_page, iter_rows=iter_rows),
                                      key, covered_through_ms=bars[-1].end_ms)
        current = timeline.seek(bars[3].end_ms)
        for limit in (1, 128):
            with self.subTest(limit=limit):
                current_rows[2] = bars[3]._replace(close="2")
                with self.assertRaisesRegex(DeepReplayError, "history changed"):
                    timeline.next(current, limit=limit)
                current_rows[2] = bars[3]
        current_rows.insert(2, bars[2])
        with self.assertRaisesRegex(DeepReplayError, "history changed"):
            timeline.next(current)
        current_rows.pop(2)
        advanced = timeline.next(current, limit=1)
        self.assertEqual(advanced.rows, (bars[4],))
        self.assertTrue(advanced.has_more_before)
        self.assertEqual(advanced.next_before_open_ms, bars[4].open_ms)

    def test_rewind_does_not_reveal_changed_rows_in_previously_observed_history(self):
        key = SeriesKey("binance", "BTCUSDT", _STEP)
        rows = [Candle(_START + i * _STEP, _START + (i + 1) * _STEP,
                       "1", "2", "1", "1", "1") for i in (0, 1, 3, 4)]
        known = tuple(rows)
        def read_page(_key, *, before_open_ms, limit, closed_at_ms):
            eligible = [r for r in rows if r.end_ms <= closed_at_ms and
                        (before_open_ms is None or r.open_ms < before_open_ms)]
            more = len(eligible) > limit
            return SimpleNamespace(rows=tuple(eligible[-limit:]), has_more=more,
                                   next_before_open_ms=eligible[-limit].open_ms if more else None)
        timeline = DeepReplayTimeline(SimpleNamespace(read_page=read_page),
                                      key, covered_through_ms=known[-1].end_ms)
        current = timeline.seek(known[-1].end_ms)
        for revision in (
                [known[0], known[1], known[2]._replace(volume="2"), known[3]],
                [known[0], known[1], known[3]],
                [known[0], known[1], Candle(_START + 2 * _STEP, _START + 3 * _STEP,
                                           "1", "2", "1", "1", "1"), *known[2:]]):
            rows[:] = revision
            with self.subTest(revision=revision), self.assertRaisesRegex(DeepReplayError, "history changed"):
                timeline.previous(current)
        rows[:] = known
        prior = timeline.previous(current, limit=1)
        self.assertEqual(prior.rows, (known[2],))
        self.assertTrue(prior.has_more_before)
        self.assertEqual(timeline.previous(current, before_open_ms=known[2].open_ms).rows, known[:2])

    def test_resuming_closed_prefix_by_exclusive_cursor_after_reopening_sqlite(self):
        key = SeriesKey("binance", "BTCUSDT", _STEP)
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "history.db"
            cut = _START + 8 * _STEP
            with HistoryStore(path) as store:
                store.ingest(key, (
                    Candle(_START + i * _STEP, _START + (i + 1) * _STEP, "1", "2", "1", "1", "1")
                    for i in range(12)
                ), provenance_id="synthetic-restart", sha256=sha256(b"restart").hexdigest())
                page = DeepReplayTimeline(store, key, covered_through_ms=cut).seek(cut, limit=3)
            self.assertTrue(page.has_more_before)
            with HistoryStore(path) as reopened:
                restored = DeepReplayTimeline(reopened, key, covered_through_ms=cut)
                older = restored.seek(cut, limit=3, before_open_ms=page.next_before_open_ms)
                self.assertEqual(older.rows[-1].end_ms, page.rows[0].open_ms)
                self.assertEqual(len({r.open_ms for r in older.rows + page.rows}), 6)
                self.assertTrue(all(r.end_ms <= cut for r in older.rows + page.rows))
                with self.assertRaisesRegex(DeepReplayError, "another session"):
                    restored.next(page)
