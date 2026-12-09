"""Offline Pine strategy broker, fixed-quantity market-order subset.

One open entry at a time (pyramiding=1); deliberately accepts at most one
uncancelled market order per script evaluation. Bar-close evaluations only.
No routing, margin enforcement, price orders, or intrabar recalculation.
Semantics: https://www.tradingview.com/pine-script-docs/concepts/strategies/
"""
from __future__ import annotations

from dataclasses import dataclass
from decimal import Decimal, InvalidOperation

D = Decimal


class PineBrokerError(ValueError):
    """Invalid request or unsupported semantics for this broker profile."""


def _number(value, name, *, zero=False):
    if isinstance(value, bool) or not isinstance(value, (str, int, float, Decimal)):
        raise PineBrokerError(f"{name} must be decimal-compatible")
    try:
        if len(str(value)) > 96:
            raise PineBrokerError(f"{name} is too long")
        out = D(str(value))
    except InvalidOperation as exc:
        raise PineBrokerError(f"{name} must be a finite decimal") from exc
    if not out.is_finite() or out < 0 or (not zero and out == 0) or (out and abs(out.adjusted()) > 18):
        raise PineBrokerError(f"{name} is outside the offline profile limits")
    return out


def _order_id(value):
    if not isinstance(value, str) or not 1 <= len(value) <= 512:
        raise PineBrokerError("expected nonempty order ID")
    return value


@dataclass(frozen=True)
class StrategyConfig:
    initial_capital: Decimal = D(100_000)
    default_qty: Decimal = D(1)
    tick_size: Decimal = D(".01")
    point_value: Decimal = D(1)
    commission_percent: Decimal = D(0)
    slippage_ticks: int = 0
    process_orders_on_close: bool = False

    def __post_init__(self):
        for name in ("initial_capital", "default_qty", "tick_size", "point_value", "commission_percent"):
            object.__setattr__(self, name, _number(getattr(self, name), name, zero=name=="commission_percent"))
        if type(self.slippage_ticks) is not int or not 0 <= self.slippage_ticks <= 1_000_000:
            raise PineBrokerError("slippage_ticks must be a bounded nonnegative integer")
        if type(self.process_orders_on_close) is not bool:
            raise PineBrokerError("process_orders_on_close must be bool")
        if self.commission_percent > 100:
            raise PineBrokerError("commission_percent above 100% is unsupported")


@dataclass(frozen=True)
class MarketOrder:
    id: str
    action: str
    direction: int
    quantity: Decimal
    submitted_bar: int
    immediately: bool = False


@dataclass(frozen=True)
class Fill:
    order_id: str
    action: str
    submitted_bar: int
    filled_bar: int
    phase: str
    side: str
    quantity: Decimal
    price: Decimal
    fee: Decimal


@dataclass(frozen=True)
class ClosedTrade:
    entry_id: str
    direction: str
    quantity: Decimal
    entry_bar: int
    exit_bar: int
    entry_price: Decimal
    exit_price: Decimal
    gross_profit: Decimal
    entry_fee: Decimal
    exit_fee: Decimal
    net_profit: Decimal


@dataclass
class _Position:
    id: str
    direction: int
    quantity: Decimal
    price: Decimal
    bar: int
    entry_fee: Decimal


class PineBroker:
    """Explicit bar lifecycle; request methods run once per bar, at evaluation."""

    def __init__(self, config: StrategyConfig | None = None):
        self.config = config or StrategyConfig()
        if not isinstance(self.config, StrategyConfig):
            raise PineBrokerError("expected StrategyConfig")
        self._index: int | None = None
        self._active = False
        self._pending: MarketOrder | None = None
        self._position: _Position | None = None
        self._fills: list[Fill] = []
        self._closed: list[ClosedTrade] = []
        self._paid_fees = self._net = D(0)
        self._mark: Decimal | None = None

    @property
    def position_size(self):
        return self._position.direction * self._position.quantity if self._position else D(0)

    @property
    def position_avg_price(self):
        return self._position.price if self._position else None

    @property
    def position_entry_id(self):
        return self._position.id if self._position else None

    @property
    def fills(self):
        return tuple(self._fills)

    @property
    def closed_trades(self):
        return tuple(self._closed)

    @property
    def pending_orders(self):
        return (self._pending,) if self._pending is not None else ()

    @property
    def netprofit(self):
        """Realized P&L net of the closed amount's entry and exit fees."""
        return self._net

    @property
    def paid_fees(self):
        return self._paid_fees

    @property
    def openprofit(self):
        """Mark-to-market P&L after the open position’s paid entry fee."""
        p = self._position
        if p is None or self._mark is None:
            return D(0)
        return ((self._mark - p.price) * p.direction * p.quantity * self.config.point_value
                - p.entry_fee)

    @property
    def equity(self):
        return self.config.initial_capital + self.netprofit + self.openprofit

    def _price(self, price):
        value = _number(price, "market price")
        if value % self.config.tick_size:
            raise PineBrokerError("market price outside instrument ticks")
        return value

    def on_bar_open(self, index, open_price):
        if self._active:
            raise PineBrokerError("close the current bar first")
        if type(index) is not int or index < 0 or (self._index is not None and index != self._index + 1):
            raise PineBrokerError("bar index must be nonnegative and contiguous")
        price = self._price(open_price)
        fill = self._execute_pending(index, price, "open")
        self._index, self._active, self._mark = index, True, price
        return fill

    def mark_close(self, index, close_price):
        """Mark at the evaluation close without processing orders yet."""
        self._require_eval()
        if type(index) is not int or index != self._index:
            raise PineBrokerError("mark does not match the current bar")
        self._mark = self._price(close_price)

    def on_bar_close(self, index, close_price):
        self._require_eval()
        if type(index) is not int or index != self._index:
            raise PineBrokerError("close does not match the current bar")
        price = self._price(close_price)
        fill = None
        if self._pending and (self.config.process_orders_on_close or self._pending.immediately):
            fill = self._execute_pending(index, price, "close")
        self._mark, self._active = price, False
        return fill

    def _require_eval(self):
        if not self._active:
            raise PineBrokerError("orders require a currently open evaluation bar")

    def _stage(self, order):
        if self._pending is not None:
            raise PineBrokerError("only one uncancelled market order per evaluation is supported")
        self._pending = order
        return True

    def entry(self, id, direction, qty=None):
        self._require_eval()
        name = _order_id(id)
        if direction not in ("long", "short"):
            raise PineBrokerError("entry direction must be long or short")
        sign = 1 if direction == "long" else -1
        quantity = self.config.default_qty if qty is None else _number(qty, "entry qty")
        if self._position and self._position.direction == sign:
            return False
        return self._stage(MarketOrder(name, "entry", sign, quantity, self._index))

    def close(self, id, qty=None, *, immediately=False):
        self._require_eval()
        name = _order_id(id)
        if qty is not None:
            qty = _number(qty, "close qty")
        if type(immediately) is not bool:
            raise PineBrokerError("immediately must be bool")
        p = self._position
        if p is None or name != p.id:
            return False
        return self._stage(MarketOrder(name, "close", -p.direction, p.quantity if qty is None
                         else min(qty,p.quantity), self._index, immediately))

    def close_all(self, *, immediately=False):
        self._require_eval()
        if type(immediately) is not bool:
            raise PineBrokerError("immediately must be bool")
        p = self._position
        if p is None:
            return False
        return self._stage(MarketOrder(p.id, "close_all", -p.direction, p.quantity, self._index, immediately))

    def cancel(self, id):
        self._require_eval()
        name = _order_id(id)
        if self._pending is not None and name == self._pending.id:
            self._pending = None
            return True
        return False

    def cancel_all(self):
        self._require_eval()
        had_pending = self._pending is not None
        self._pending = None
        return had_pending

    def _execute_pending(self, index, price, phase):
        order = self._pending
        if order is None:
            return None
        p = self._position
        slipped = price + self.config.tick_size * self.config.slippage_ticks * order.direction
        if slipped <= 0:
            raise PineBrokerError("slippage makes fill price nonpositive")
        if order.action == "entry":
            old_qty = p.quantity if p else D(0)
            new_qty = order.quantity
        else:
            if p is None:
                raise PineBrokerError("close order lost associated position")
            old_qty, new_qty = order.quantity, D(0)
        total = old_qty + new_qty
        per_unit_fee = slipped * self.config.point_value * self.config.commission_percent / D(100)
        close_fee, open_fee = old_qty * per_unit_fee, new_qty * per_unit_fee
        if p is not None:
            entry_alloc = p.entry_fee if old_qty == p.quantity else p.entry_fee * old_qty / p.quantity
            gross = (slipped - p.price) * old_qty * p.direction * self.config.point_value
            net = gross - entry_alloc - close_fee
            self._closed.append(ClosedTrade(p.id, "long" if p.direction > 0 else "short",
                                old_qty, p.bar, index, p.price, slipped, gross, entry_alloc, close_fee, net))
            self._net += net
            if old_qty == p.quantity:
                self._position = None
            else:
                p.quantity -= old_qty
                p.entry_fee -= entry_alloc
        if new_qty:
            self._position = _Position(order.id, order.direction, new_qty, slipped, index, open_fee)
        fee = close_fee + open_fee
        result = Fill(order.id, order.action, order.submitted_bar, index, phase,
                      "buy" if order.direction > 0 else "sell", total, slipped, fee)
        self._fills.append(result)
        self._paid_fees += fee
        self._pending = None
        return result
