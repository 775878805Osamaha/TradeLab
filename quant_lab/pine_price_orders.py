"""Isolated historical Pine price-order matcher; no API or live execution.

Model based on https://www.tradingview.com/pine-script-docs/concepts/strategies/
The documented OHLC heuristic picks the closest extreme first. If both
extremes are equidistant, compute both paths and refuse divergent outcomes.
No competing orders/OCA, position ledger, Bar Magnifier, or pyramiding.
Nonzero verification is scoped to intrabar penetration of standalone limits. Stop-limit support is for pullbacks after activation,
not a limit executable on the same trigger tick.
"""
from __future__ import annotations

from dataclasses import dataclass, replace
from decimal import Decimal, InvalidOperation

D = Decimal


class PriceOrderError(ValueError):
    """Invalid or unsupported historical price-order behavior."""


def _positive(value, label):
    if isinstance(value, bool) or not isinstance(value, (str, int, float, D)):
        raise PriceOrderError(f"{label} must be a positive decimal")
    try:
        raw = str(value)
        if len(raw) > 96:
            raise PriceOrderError(f"{label} is too long")
        out = D(raw)
    except InvalidOperation as exc:
        raise PriceOrderError(f"{label} must be a positive decimal") from exc
    if not out.is_finite() or out <= 0 or abs(out.adjusted()) > 18 or out.as_tuple().exponent < -18:
        raise PriceOrderError(f"{label} outside historical execution limits")
    return out


def _index(index):
    if type(index) is not int or index < 0:
        raise PriceOrderError("expected nonnegative bar index")
    return index


@dataclass(frozen=True)
class HistoricalBar:
    index: int
    open: D
    high: D
    low: D
    close: D

    def __post_init__(self):
        _index(self.index)
        for name in ("open", "high", "low", "close"):
            object.__setattr__(self, name, _positive(getattr(self, name), name))
        if not (self.low <= min(self.open, self.close) <= max(self.open, self.close) <= self.high):
            raise PriceOrderError("invalid OHLC bounds")


@dataclass(frozen=True)
class PriceOrder:
    id: str
    side: str
    kind: str
    quantity: D
    submitted_bar: int
    limit: D | None = None
    stop: D | None = None
    activated_bar: int | None = None

    def __post_init__(self):
        if not isinstance(self.id, str) or not 1 <= len(self.id) <= 512:
            raise PriceOrderError("invalid order ID")
        _index(self.submitted_bar)
        if self.kind not in ("limit", "stop", "stop_limit") or self.side not in ("buy", "sell"):
            raise PriceOrderError("invalid order kind or side")
        object.__setattr__(self, "quantity", _positive(self.quantity, "quantity"))
        if (self.limit is not None) != (self.kind in ("limit", "stop_limit")):
            raise PriceOrderError("limit level does not match order kind")
        if (self.stop is not None) != (self.kind in ("stop", "stop_limit")):
            raise PriceOrderError("stop level does not match order kind")
        if self.limit is not None:
            object.__setattr__(self, "limit", _positive(self.limit, "limit"))
        if self.stop is not None:
            object.__setattr__(self, "stop", _positive(self.stop, "stop"))
        if self.kind == "stop_limit":
            if (self.side == "buy" and self.limit >= self.stop) or (self.side == "sell" and self.limit <= self.stop):
                raise PriceOrderError("same-tick marketable stop-limit inspection is unsupported")
        if self.activated_bar is not None:
            _index(self.activated_bar)
            if ((self.kind == "stop" and self.activated_bar != self.submitted_bar)
                    or self.kind == "limit" or self.activated_bar < self.submitted_bar):
                raise PriceOrderError("invalid stop-limit activation state")


@dataclass(frozen=True)
class PricePolicy:
    tick_size: D = D(".01")
    stop_slippage_ticks: int = 0
    limit_verification_ticks: int = 0

    def __post_init__(self):
        object.__setattr__(self, "tick_size", _positive(self.tick_size, "tick size"))
        if type(self.stop_slippage_ticks) is not int or not 0 <= self.stop_slippage_ticks <= 1_000_000:
            raise PriceOrderError("invalid stop slippage ticks")
        if (type(self.limit_verification_ticks) is not int
                or not 0 <= self.limit_verification_ticks <= 1_000_000):
            raise PriceOrderError("invalid limit verification ticks")


@dataclass(frozen=True)
class PriceEvent:
    order_id: str
    bar: int
    action: str
    phase: str
    side: str
    price: D
    quantity: D


@dataclass(frozen=True)
class PriceMatch:
    pending: PriceOrder | None
    events: tuple[PriceEvent, ...] = ()


def _eligible(side, kind, point, level):
    at_or_below = (side == "buy") == (kind == "limit")
    return point <= level if at_or_below else point >= level


def _check_ticks(policy, *prices):
    for price in prices:
        if price is not None and price % policy.tick_size:
            raise PriceOrderError("price not on declared tick grid")


def _standalone_limit_threshold(order, policy):
    """Validate the bounded opt-in verification scope before consuming a bar."""
    ticks = policy.limit_verification_ticks
    if not ticks:
        return None
    if order.kind == "stop":
        return None  # Stop-market fills do not use verification.
    if order.kind != "limit":
        raise PriceOrderError("limit verification for stop-limit orders is unsupported")
    distance = policy.tick_size * ticks
    return _positive(order.limit - distance if order.side == "buy" else order.limit + distance,
                     "limit verification threshold")


def triggered_stop_fill_price(order, tick_price, policy):
    """Apply adverse tick slippage to a standalone stop's actual fill tick."""
    sign = 1 if order.side == "buy" else -1
    price = tick_price + sign * policy.stop_slippage_ticks * policy.tick_size
    if price <= 0:
        raise PriceOrderError("slippage produced nonpositive stop fill")
    return price


def _model_path(order, bar, extremes, policy, verification_threshold):
    pending = order
    events = []
    previous = None
    for point in (bar.open, *extremes, bar.close):
        if previous == point:
            continue
        is_limit = pending.kind == "limit" or pending.activated_bar is not None
        level = pending.limit if is_limit else pending.stop
        trigger = verification_threshold if verification_threshold is not None else level
        if _eligible(pending.side, "limit" if is_limit else "stop", point, trigger):
            crossed = point if previous is None else level
            phase = "open" if previous is None else "intrabar"
            if pending.kind == "stop_limit" and not is_limit:
                events.append(PriceEvent(order.id, bar.index, "activate", phase, order.side,
                                         crossed, order.quantity))
                pending = replace(pending, activated_bar=bar.index)
                # The allowed pullback limit cannot match at activation or
                # during the rest of this monotonic move through the stop.
            else:
                if not is_limit:
                    crossed = triggered_stop_fill_price(order, crossed, policy)
                events.append(PriceEvent(order.id, bar.index, "fill", phase, order.side,
                                         crossed, order.quantity))
                return PriceMatch(None, tuple(events))
        previous = point
    return PriceMatch(pending, tuple(events))


def match_price_order(order, bar, policy=PricePolicy()):
    """Return next order state and ordered modeled events on one later bar.

    At the open, a marketable limit uses open (including favorable gaps).
    A stop triggered at the open uses open, not its barrier, then configured
    adverse tick slippage. Within an intrabar leg a newly crossed threshold
    uses the exact level; no intrabar timestamp is inferred. For an opted-in
    verified standalone limit, crossing the more favorable threshold creates
    a fill at the original limit price, not the more favorable trigger.
    """
    if not isinstance(order, PriceOrder) or not isinstance(bar, HistoricalBar) or not isinstance(policy, PricePolicy):
        raise PriceOrderError("expected PriceOrder, HistoricalBar and PricePolicy")
    if bar.index <= order.submitted_bar:
        raise PriceOrderError("cannot use order submission bar intrabar data")
    if order.activated_bar is not None and bar.index <= order.activated_bar:
        raise PriceOrderError("cannot replay already-simulated trigger bar")
    _check_ticks(policy, bar.open, bar.high, bar.low, bar.close, order.stop, order.limit)
    if order.kind == "stop" and order.activated_bar is not None:
        # Already triggered at the confirmed submission close. The order is
        # a market instruction now, even if the next open gaps back.
        price = triggered_stop_fill_price(order, bar.open, policy)
        return PriceMatch(None, (PriceEvent(order.id, bar.index, "fill", "open",
                                            order.side, price, order.quantity),))
    threshold = _standalone_limit_threshold(order, policy)
    if threshold is not None and _eligible(order.side, "limit", bar.open, threshold):
        # The intrabar rule is documented; opening prints already through the
        # verification threshold need a separate native order-price receipt.
        raise PriceOrderError("verified limit eligible at the opening print is unsupported")
    distance_high = bar.high - bar.open
    distance_low = bar.open - bar.low
    if distance_high < distance_low:
        return _model_path(order, bar, (bar.high, bar.low), policy, threshold)
    if distance_low < distance_high:
        return _model_path(order, bar, (bar.low, bar.high), policy, threshold)
    high_first = _model_path(order, bar, (bar.high, bar.low), policy, threshold)
    low_first = _model_path(order, bar, (bar.low, bar.high), policy, threshold)
    if high_first != low_first:
        raise PriceOrderError("equidistant OHLC extremes imply different order outcomes")
    return high_first


class PriceOrderBook:
    """One pending order evaluated over contiguous closed OHLC bars."""

    def __init__(self, policy=PricePolicy()):
        if not isinstance(policy, PricePolicy):
            raise PriceOrderError("expected PricePolicy")
        self.policy = policy
        self._pending = None
        self._last = None

    @property
    def pending(self):
        return self._pending

    def submit(self, order, *, process_on_close=False):
        if type(process_on_close) is not bool:
            raise PriceOrderError("process_on_close must be boolean")
        if self._pending is not None:
            raise PriceOrderError("only one pending order is supported; cancel first")
        if self._last is None or not isinstance(order, PriceOrder) or order.submitted_bar != self._last.index:
            raise PriceOrderError("submit only after processing the submission bar")
        if order.activated_bar is not None:
            raise PriceOrderError("cannot submit an already activated order")
        _check_ticks(self.policy, order.limit, order.stop)
        threshold = _standalone_limit_threshold(order, self.policy)
        if threshold is not None:
            if process_on_close:
                raise PriceOrderError("limit verification with on-close placement is unsupported")
            if _eligible(order.side, "limit", self._last.close, order.limit):
                raise PriceOrderError("limit verification for marketable submission is unsupported")
        if order.stop is not None and _eligible(order.side, "stop", self._last.close, order.stop):
            raise PriceOrderError("already marketable stops on submission are outside the frozen profile")
        if (process_on_close and order.kind == "limit"
                and _eligible(order.side, "limit", self._last.close, order.limit)):
            return PriceMatch(None, (PriceEvent(order.id, self._last.index, "fill", "close",
                                                order.side, self._last.close, order.quantity),))
        self._pending = order
        return PriceMatch(order)

    def cancel(self, id):
        if self._pending is not None and self._pending.id == id:
            self._pending = None
            return True
        return False

    def process(self, bar):
        if not isinstance(bar, HistoricalBar):
            raise PriceOrderError("expected HistoricalBar")
        if self._last is not None and bar.index != self._last.index + 1:
            raise PriceOrderError("historical bar index must be contiguous")
        _check_ticks(self.policy, bar.open, bar.high, bar.low, bar.close)
        result = PriceMatch(None) if self._pending is None else match_price_order(self._pending, bar, self.policy)
        self._last, self._pending = bar, result.pending
        return result
