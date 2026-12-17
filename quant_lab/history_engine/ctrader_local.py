"""Bounded, authenticated-caller cTrader pages in the existing local HistoryStore.

Never pass unauthenticated wire data or accept a database path from a request.
This is not a sealed Pine archive or a broker authorization mechanism.
"""
from decimal import Decimal
from hashlib import sha256
import json
import math

from .schema import PAGE_ROWS, MAX_MS, SeriesKey, _row, require

_FRAMES = {"M1":1,"M2":2,"M3":3,"M4":4,"M5":5,"M10":10,"M15":15,
           "M30":30,"H1":60,"H4":240,"H12":720}
_RETRY = {"broker_empty_unverified", "broker_empty_truncated",
          "range_has_no_closed_bars"}


def _number(value):
    require(type(value) in (int,float) and (type(value) is int or math.isfinite(value)),
            "ctrader_price_number")
    require(type(value) is not int or value.bit_length() <= 212, "ctrader_price_number")
    d = Decimal(str(value))
    require(not d.is_signed() and -62 <= d.adjusted() <= 62,"ctrader_price_number")
    s = format(d,"f")
    return s.rstrip("0").rstrip(".") if "." in s else s


class LocalCTraderHistory:
    """Persist each verified page and its continuation atomically."""
    def __init__(self, store, *, owner, account, symbol_id, period):
        require(type(owner) is str and 0 < len(owner) <= 100 and owner.isascii()
                and type(account) is int and 0 < account <= 2**53-1
                and type(symbol_id) is int and 0 < symbol_id <= 2**53-1
                and type(period) is str and period in _FRAMES, "ctrader_series")
        scope = sha256(json.dumps([owner,account],separators=(",",":")).encode()).hexdigest()[:32]
        self.key = SeriesKey("ctrader", f"S{symbol_id}", _FRAMES[period]*60000, "demo-"+scope)
        self._store = store
        self._db = store._conn
        with store.atomic_archive():
            self._db.execute("""CREATE TABLE IF NOT EXISTS ctrader_cursor(
              venue TEXT NOT NULL, symbol TEXT NOT NULL, frame INTEGER NOT NULL,
              start INTEGER NOT NULL, cutoff INTEGER NOT NULL, next_to INTEGER,
              PRIMARY KEY(venue,symbol,frame,start,cutoff)) WITHOUT ROWID""")

    def _scope(self,start,cutoff):
        require(type(start) is int and type(cutoff) is int and 0 < start < cutoff <= MAX_MS,
                "ctrader_history_range")
        return (self.key.venue,self.key.symbol,self.key.timeframe_ms,start,cutoff)

    def _cursor(self, scope):
        return self._db.execute("""SELECT next_to FROM ctrader_cursor WHERE
          venue=? AND symbol=? AND frame=? AND start=? AND cutoff=?""", scope).fetchone()

    def resume(self, *, start, cutoff):
        row = self._cursor(self._scope(start,cutoff))
        return cutoff-self.key.timeframe_ms if row is None else row[0]

    def coverage(self, *, start, cutoff, gap_limit=PAGE_ROWS):
        """Query account-scoped absent slots in the admitted closed interval.

        Ranges are derived from persisted bars, not an exchange closure label.
        """
        self._scope(start, cutoff)
        return self._store.coverage(self.key, start_ms=start, end_ms=cutoff,
                                    gap_limit=gap_limit)

    def read_closed_page(self, *, start, cutoff, before=None, limit=PAGE_ROWS):
        """Read a bounded account-scoped window without crossing either end."""
        self._scope(start, cutoff)
        require(before is None or (type(before) is int and start <= before <= cutoff),
                "ctrader_read_cursor")
        return self._store.read_page(
            self.key, from_open_ms=start, before_open_ms=before,
            closed_at_ms=cutoff, limit=limit,
        )

    def commit_page(self, page, *, start, cutoff, requested_to):
        scope = self._scope(start,cutoff)
        frame = self.key.timeframe_ms
        require(type(requested_to) is int and start <= requested_to <= cutoff-frame,
                "ctrader_cursor")
        require(type(page) is dict and set(page)=={"candles","nextTo","status","uncertainGaps"}
                and type(page["candles"]) is list and len(page["candles"])<=PAGE_ROWS
                and type(page["status"]) is str and type(page["uncertainGaps"]) is list
                and len(page["uncertainGaps"]) < PAGE_ROWS, "ctrader_page")
        status,nxt=page["status"],page["nextTo"]
        rows=[]
        for bar in page["candles"]:
            require(type(bar) is dict and set(bar)=={"timestamp","open","high","low","close","volume"},
                    "ctrader_candle")
            ts=bar["timestamp"]
            require(type(ts) is int and start <= ts <= requested_to, "ctrader_closed_boundary")
            require(type(bar["volume"]) is int and 0 <= bar["volume"] <= 2**53-1,
                    "ctrader_volume")
            rows.append(_row([ts,ts+frame,*(_number(bar[k]) for k in
                            ("open","high","low","close","volume"))],frame))
        expected_gaps = [(a.open_ms, b.open_ms) for a, b in zip(rows, rows[1:])
                         if b.open_ms - a.open_ms > frame]
        observed_gaps = []
        for gap in page["uncertainGaps"]:
            require(type(gap) is dict and set(gap) == {"after", "before"}
                    and type(gap["after"]) is int and type(gap["before"]) is int,
                    "ctrader_gap_metadata")
            observed_gaps.append((gap["after"], gap["before"]))
        require(observed_gaps == expected_gaps, "ctrader_gap_metadata")
        if status in _RETRY:
            require(not rows and nxt is None,
                    "ctrader_empty_page")
            # Empty or uncertain broker responses do not prove completeness.
            require(self.resume(start=start,cutoff=cutoff)==requested_to, "ctrader_retired_cursor")
            return requested_to
        # A count-back page can contain only rows below the requested
        # lower edge. Retire the cursor but leave absent slots unproven.
        require((rows and status=="continue" and type(nxt) is int
                 and start <= nxt < requested_to and nxt==rows[0].open_ms-1)
                or (status=="range_lower_edge_reached" and nxt is None),
            "ctrader_page_continuation")
        provenance=f"ctrader-page-{start}-{cutoff}-{requested_to}"
        digest=sha256(json.dumps(rows,separators=(",",":")).encode()).hexdigest()
        with self._store.atomic_archive():
            require(self.resume(start=start,cutoff=cutoff)==requested_to, "ctrader_retired_cursor")
            if rows:
                self._store.ingest(self.key,rows,provenance_id=provenance,sha256=digest,allow_gaps=True)
            self._db.execute("INSERT OR REPLACE INTO ctrader_cursor VALUES(?,?,?,?,?,?)",(*scope,nxt))
        return nxt
