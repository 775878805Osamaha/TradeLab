"""Fail-closed observer for Binance Spot public depth; cannot submit orders.

A transport owner supplies snapshots and diff-depth events for one symbol.
Each reconnect invalidates the prior generation before any new snapshot.
"""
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


class SpotDepthGate:
    def __init__(self, symbol, *, max_age_ms=5000, max_future_ms=500):
        if not isinstance(symbol,str) or _SYMBOL.fullmatch(symbol) is None:
            raise ValueError("explicit Binance Spot symbol required")
        if not 1<=_integer(max_age_ms)<=60000 or not 0<=_integer(max_future_ms)<=5000:
            raise ValueError("invalid timing bound")
        self.symbol=symbol
        self.max_age_ms=max_age_ms
        self.max_future_ms=max_future_ms
        self.generation=0
        self.reason="disconnected"
        self._clear()

    def _clear(self):
        self._bids={}
        self._asks={}
        self._sequence=None
        self._received=None
        self._event=None
        self._snapshot_time=None
        self._accepted=None
        self._bid_floor=self._ask_ceiling=None

    def disconnect(self, reason="disconnected"):
        self.generation+=1
        self.reason=reason
        self._clear()
        return self.generation

    def begin(self):
        return self.disconnect("snapshot_required")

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
        self._bids,self._asks=bids,asks
        # REST depth is truncated. Never promote a new quote outside the
        # range the snapshot actually covered after its known levels vanish.
        self._bid_floor,self._ask_ceiling=min(bids),max(asks)
        self._sequence=seq
        self._snapshot_time=now
        self.reason="diff_required"
        return True

    def update(self, generation, payload, *, received_at_ms):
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
            delayed = (abs(now-self._snapshot_time)>self.max_age_ms if self._received is None
                       else not 0<=now-self._received<=self.max_age_ms)
            if (delayed
                    or now-event>self.max_age_ms or event-now>self.max_future_ms
                    or (self._event is not None and event<self._event)):
                self.disconnect("stale_or_inconsistent_clock")
                return "stale_or_inconsistent_clock"
            if first>self._sequence+1:
                self.disconnect("sequence_gap")
                return "sequence_gap"
            for book,updates in zip((self._bids,self._asks),sides):
                for price,size in updates.items():
                    if size:
                        book[price]=size
                    else:
                        book.pop(price,None)
            if (not _valid_book(self._bids,self._asks)
                    or max(self._bids)<self._bid_floor or min(self._asks)>self._ask_ceiling):
                self.disconnect("invalid_or_exhausted_book")
                return "invalid_or_exhausted_book"
            self._sequence,self._event,self._received=last,event,now
            self._accepted=fingerprint
            self.reason="ready"
            return "applied"
        except (KeyError,TypeError,ValueError):
            self.disconnect("invalid_diff")
            return "invalid_diff"

    def quote(self, *, now_ms):
        now=_integer(now_ms)
        if self.reason!="ready":
            return None
        if now<self._received or max(now-self._received,now-self._event)>self.max_age_ms:
            self.disconnect("heartbeat_expired")
            return None
        return Quote(self.symbol,self._sequence,self._received,self._event,
                     max(self._bids),min(self._asks))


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
