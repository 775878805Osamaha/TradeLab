"""Fail-closed observer for Binance Spot public depth; cannot submit orders.

A transport owner supplies snapshots and diff-depth events for one symbol.
Each reconnect invalidates the prior generation before any new snapshot.
"""
from collections import deque
from collections.abc import Mapping
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation
import math
import re

_SYMBOL = re.compile(r"[A-Z0-9]{5,20}\Z")
_NUMBER = re.compile(r"[0-9]{1,24}(?:\.[0-9]{1,24})?\Z")
_MAX_LEVELS = 10000


@dataclass(frozen=True)
class Quote:
    symbol: str
    sequence: int
    observed_at_ms: int
    event_at_ms: int
    bid: Decimal
    ask: Decimal


def validate_symbol(symbol):
    if not isinstance(symbol, str) or _SYMBOL.fullmatch(symbol) is None:
        raise ValueError("explicit Binance Spot symbol required")
    return symbol


def _integer(value):
    if type(value) is not int or not 0 <= value <= 2**63-1:
        raise ValueError("expected bounded integer")
    return value


def _levels(rows, *, zero_ok):
    if not isinstance(rows, (list, tuple)) or len(rows)>_MAX_LEVELS:
        raise ValueError("invalid level count")
    book = {}
    for item in rows:
        if (not isinstance(item, (list,tuple)) or len(item)!=2
                or any(not isinstance(x,str) or _NUMBER.fullmatch(x) is None for x in item)):
            raise ValueError("invalid Binance price or size")
        try:
            price, size = map(Decimal,item)
        except InvalidOperation as exc:
            raise ValueError("invalid decimal") from exc
        if price<=0 or (size==0 and not zero_ok) or price in book:
            raise ValueError("invalid level or duplicate price")
        book[price]=size
    return book


def _valid_book(bids, asks):
    return bool(bids and asks and len(bids)<=_MAX_LEVELS and len(asks)<=_MAX_LEVELS
                and max(bids)<min(asks))


def _apply_side(book, updates, best, extreme):
    """Update the price levels and recover the best only if it was removed."""
    candidate = best
    for price, size in updates.items():
        if size:
            book[price] = size
            candidate = price if candidate is None else extreme(price, candidate)
        else:
            book.pop(price, None)
    if candidate is not None and candidate in book:
        return candidate
    return extreme(book, default=None)


class SpotDepthGate:
    def __init__(self, symbol, *, max_age_ms=5000, max_future_ms=500):
        validate_symbol(symbol)
        if not 1<=_integer(max_age_ms)<=60000 or not 0<=_integer(max_future_ms)<=5000:
            raise ValueError("invalid timing bound")
        self.symbol=symbol
        self.max_age_ms=max_age_ms
        self.max_future_ms=max_future_ms
        self.generation=0
        # Keep the last published sequence across transport generations.
        self._published_sequence=None
        self.reason="disconnected"
        self._clear()

    def _clear(self):
        self._release_time = 0
        self._samples = deque(maxlen=120)
        self.reason_detail=None
        self._bids={}
        self._asks={}
        self._sequence=None
        self._received=None
        self._event=None
        self._snapshot_time=None
        self._accepted=None
        self._bid_floor=self._ask_ceiling=None
        self._best_bid=self._best_ask=None
        self._publication_blocked = False

    def disconnect(self, reason="disconnected"):
        self.generation+=1
        self.reason=reason
        self._clear()
        return self.generation

    @property
    def last_published_sequence(self):
        """Read-only watermark from finished generations; never a current quote."""
        return self._published_sequence

    def begin(self, *, hold_publication=False):
        generation = self.disconnect("snapshot_required")
        self._publication_blocked = hold_publication
        return generation

    def snapshot(self, generation, payload, *, received_at_ms):
        if generation!=self.generation or self.reason!="snapshot_required":
            return False
        try:
            seq=_integer(payload["lastUpdateId"])
            now=_integer(received_at_ms)
            bids=_levels(payload["bids"],zero_ok=False)
            asks=_levels(payload["asks"],zero_ok=False)
            if not _valid_book(bids,asks):
                raise ValueError("crossed or empty snapshot")
        except (KeyError,TypeError,ValueError):
            self.disconnect("invalid_snapshot")
            return False
        if self._published_sequence is not None and seq < self._published_sequence:
            self.disconnect("snapshot_sequence_regression")
            return False
        self._bids,self._asks=bids,asks
        # REST depth is truncated. Never promote a new quote outside the
        # range the snapshot actually covered after its known levels vanish.
        self._bid_floor,self._ask_ceiling=min(bids),max(asks)
        self._best_bid,self._best_ask=max(bids),min(asks)
        self._sequence=seq
        self._snapshot_time=now
        self.reason="diff_required"
        return True

    def update(self, generation, payload, *, received_at_ms, bootstrap_replay_age_ms=None):
        if generation!=self.generation or self.reason not in ("ready","diff_required"):
            return "snapshot_required"
        try:
            if payload["e"]!="depthUpdate" or payload["s"]!=self.symbol or "pu" in payload:
                raise ValueError("not requested Binance Spot diff depth")
            first,last,event,now=map(_integer,(payload["U"],payload["u"],payload["E"],received_at_ms))
            if first>last:
                raise ValueError("invalid update id interval")
            if last<self._sequence:
                return "old_update"
            sides=(_levels(payload["b"],zero_ok=True),_levels(payload["a"],zero_ok=True))
            fingerprint = (first,last,event,sides)
            if last==self._sequence:
                if self._accepted is not None and fingerprint!=self._accepted:
                    self.disconnect("conflicting_duplicate")
                    return "conflicting_duplicate"
                return "duplicate"
            # Binance bootstrap buffers WebSocket events *before* obtaining
            # REST depth. A bridging event may predate the snapshot receipt,
            # unlike events after the first accepted diff.
            source_age = self.max_age_ms
            if bootstrap_replay_age_ms is not None:
                # An opt-in consumer may apply contiguous, historically received
                # deltas privately during recovery. Never alter the age used
                # by quote(), the per-event staleness, or ongoing arrival gaps.
                if (not self._publication_blocked or self._received is not None
                        or type(bootstrap_replay_age_ms) is not int
                        or not self.max_age_ms <= bootstrap_replay_age_ms <= 30_000):
                    raise ValueError("invalid initial replay horizon")
                source_age = bootstrap_replay_age_ms
            delayed = (abs(now-self._snapshot_time)>source_age if self._received is None
                       else not 0<=now-self._received<=self.max_age_ms)
            if (delayed
                    or now-event>self.max_age_ms or event-now>self.max_future_ms
                    or (self._event is not None and event<self._event)):
                self.disconnect("stale_or_inconsistent_clock")
                return "stale_or_inconsistent_clock"
            if first>self._sequence+1:
                self.disconnect("sequence_gap")
                return "sequence_gap"
            bid = _apply_side(self._bids, sides[0], self._best_bid, max)
            ask = _apply_side(self._asks, sides[1], self._best_ask, min)
            problem = None
            if bid is None or ask is None:
                problem = "empty_book_side"
            elif bid >= ask:
                problem = "crossed_book"
            elif len(self._bids) > _MAX_LEVELS or len(self._asks) > _MAX_LEVELS:
                problem = "book_level_limit"
            elif bid < self._bid_floor or ask > self._ask_ceiling:
                problem = "outside_snapshot_coverage"
            if problem is not None:
                self.disconnect("invalid_or_exhausted_book")
                self.reason_detail = problem
                return "invalid_or_exhausted_book"
            self._sequence,self._event,self._received=last,event,now
            self._best_bid,self._best_ask=bid,ask
            self._accepted=fingerprint
            self.reason="ready"
            return "applied"
        except (KeyError,TypeError,ValueError):
            self.disconnect("invalid_diff")
            return "invalid_diff"

    def candidate_is_fresh(self, *, now_ms):
        """Non-mutating check; a private catch-up never moves the watermark."""
        now = _integer(now_ms)
        return (self.reason == "ready" and now >= self._received
                and max(now-self._received, now-self._event) <= self.max_age_ms)

    def release_bootstrap(self, generation, *, now_ms):
        if (generation != self.generation or not self._publication_blocked
                or not self.candidate_is_fresh(now_ms=now_ms)
                or now_ms < max(self._snapshot_time, self._event)):
            return False
        self._release_time = now_ms
        self._publication_blocked = False
        return True

    def depth(self, *, now_ms, levels=10):
        """Bounded immutable ladder of observed spot levels, never inferred trades."""
        from heapq import nlargest, nsmallest
        if type(levels) is not int or not 1 <= levels <= 100:
            raise ValueError("expected 1..100 levels")
        now = _integer(now_ms)
        quote = self.quote(now_ms=now)
        if quote is None:
            return None
        bids = tuple((p, self._bids[p]) for p in nlargest(levels, self._bids) if p >= self._bid_floor)
        asks = tuple((p, self._asks[p]) for p in nsmallest(levels, self._asks) if p <= self._ask_ceiling)
        buy = sum(q for _, q in bids)
        sell = sum(q for _, q in asks)
        return dict(quote=quote, bids=bids, asks=asks, spread=quote.ask - quote.bid,
                    bid_quantity=buy, ask_quantity=sell,
                    complete=len(bids) == len(asks) == levels,
                    visible_imbalance=(buy - sell) / (buy + sell),
                    source="binance_spot_diff_depth", requested_levels=levels)

    def sample_liquidity(self, *, now_ms):
        """Record only a public, observed DOM frame, at most once per sequence."""
        frame = self.depth(now_ms=now_ms, levels=20)
        if frame is None:
            return False
        if self._samples and self._samples[-1][1].sequence == frame["quote"].sequence:
            return False
        if self._samples and now_ms < self._samples[-1][0]:
            return False
        self._samples.append((now_ms, frame["quote"], frame["bids"], frame["asks"]))
        return True

    def liquidity_history(self, *, through_ms):
        """Sparse historical samples only, never interpolate unobserved liquidity."""
        cutoff = _integer(through_ms)
        return tuple(row for row in self._samples if row[0] <= cutoff)

    def quote(self, *, now_ms):
        now=_integer(now_ms)
        if self._publication_blocked or self.reason!="ready":
            return None
        # A historical read before publication neither exposes a buffered
        # diff nor invalidates the live generation or advances its watermark.
        if now < max(self._release_time, self._snapshot_time, self._event, self._received):
            return None
        if not self.candidate_is_fresh(now_ms=now):
            self.disconnect("heartbeat_expired")
            return None
        self._published_sequence=self._sequence
        return Quote(self.symbol,self._sequence,self._received,self._event,
                     self._best_bid,self._best_ask)


def cryptofeed_depth_callback(gate, generation):
    """Optional callback for a trusted public Binance Cryptofeed transport.

    The caller still has to bootstrap the gate from its own REST snapshot.
    No Cryptofeed dependency is imported, and an aggregated book without
    raw Binance Spot diff sequence information cannot unlock the gate.
    """
    async def callback(book, receipt_timestamp):
        if (getattr(book,"exchange",None)!="BINANCE"
                or not isinstance(getattr(book,"raw",None),Mapping)
                or type(receipt_timestamp) not in (int,float)
                or not math.isfinite(receipt_timestamp)
                or not 0<=receipt_timestamp<1e13
                or type(getattr(book,"sequence_number",None)) is not int
                or book.sequence_number!=book.raw.get("u")):
            if generation==gate.generation:
                gate.disconnect("untrusted_cryptofeed_callback")
            return "untrusted_cryptofeed_callback"
        return gate.update(generation,book.raw,received_at_ms=int(receipt_timestamp*1000))
    return callback
