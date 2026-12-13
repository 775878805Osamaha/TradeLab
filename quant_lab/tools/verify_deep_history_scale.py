"""Synthetic storage-scale witness, not archive origin or Android qualification."""
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import resource
import tempfile
import time

from history_engine.deep_replay import DeepReplayTimeline
from history_engine.store import Candle, HistoryStore, SeriesKey, update_row_digest


def utc(year):
    return int(datetime(year, 1, 1, tzinfo=timezone.utc).timestamp() * 1000)


def witness(first_year, last_year, minutes):
    start, end, frame = utc(first_year), utc(last_year), minutes * 60000
    expected = (end - start) // frame
    key = SeriesKey("binance", "BTCUSDT", frame)
    reference = hashlib.sha256()
    with tempfile.TemporaryDirectory(prefix="tl-synthetic-history-") as path:
        db = Path(path) / "history.sqlite"
        start_wall = time.perf_counter()
        with HistoryStore(db) as store:
            for ordinal in range(0, expected, 1000):
                batch = tuple(
                    Candle(start + i * frame, start + (i+1) * frame,
                           "100", "105", "98", str(100+i%5), "0.00000000001")
                    for i in range(ordinal, min(ordinal + 1000, expected))
                )
                for candle in batch:
                    update_row_digest(reference, candle)
                receipt = store.ingest(key, iter(batch), provenance_id="synthetic-storage-scale",
                                       sha256="a"*64)
                assert receipt.inserted == len(batch) and receipt.gap_count == 0
            ingested_seconds = time.perf_counter() - start_wall
            walk_start = time.perf_counter()
            counted = 0
            result = hashlib.sha256()
            for row in store.iter_rows(key, from_open_ms=start, before_open_ms=end,
                                       closed_at_ms=end):
                assert row.open_ms == start + counted * frame
                update_row_digest(result, row)
                counted += 1
            streamed_seconds = time.perf_counter() - walk_start
            assert counted == expected and result.hexdigest() == reference.hexdigest()
            timeline = DeepReplayTimeline(store, key, covered_through_ms=end)
            cut = start + 864 * frame
            seek_start = time.perf_counter()
            prefix = timeline.seek(cut)
            seek_ms = (time.perf_counter() - seek_start) * 1000
            assert prefix.exact_close and len(prefix.rows) == 128
            assert all(row.end_ms <= cut for row in prefix.rows)
        return {"interval_minutes": minutes, "first_year": first_year, "end_year_exclusive": last_year,
                "rows": counted, "db_bytes": db.stat().st_size, "ingest_seconds": ingested_seconds,
                "stream_seconds": streamed_seconds, "first_month_seek_ms": seek_ms,
                "sha256": result.hexdigest()}


if __name__ == "__main__":
    for job in ((2025, 2026, 1), (2020, 2025, 5)):
        print(json.dumps({"fixture":"synthetic", "host":"linux",
                          **witness(*job),
                          "peak_rss_kib":resource.getrusage(resource.RUSAGE_SELF).ru_maxrss}),
              flush=True)
