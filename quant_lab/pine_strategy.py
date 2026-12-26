"""Offline Pine strategy broker, fixed-quantity historical order subset.

The default profile opens one entry at a time and accepts at most one
uncancelled market order per script evaluation. Bar-close evaluations only.
One flat price entry may be pending in the no-margin profile. A standalone
limit can be modified without reusing earlier price movement.
A historical pyramid can place one resting bracket on a unique filled lot.
An independent resting-order profile supports bounded OCA groups.
No routing or intrabar script recalculation. Margin is an opt-in research profile.
Semantics: https://www.tradingview.com/pine-script-docs/concepts/strategies/
"""
from __future__ import annotations

from copy import copy
from dataclasses import dataclass, replace
from decimal import Decimal, InvalidOperation
from fractions import Fraction
from math import ulp

from pine_equity_sizing import EquityPercentSizing
from pine_margin import MarginError, MarginEvent, MarginPolicy, MarginState, liquidation, state
from pine_price_orders import HistoricalBar, PriceOrder, PriceOrderError, PricePolicy, match_price_order, triggered_stop_fill_price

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
    verified_protective_stop_grid: bool = False
    diagnostic_equity_sizing: EquityPercentSizing | None = None
    verified_bracket_limit_float_noise: bool = False
    margin: MarginPolicy | None = None
    limit_verification_ticks: int = 0
    pyramiding: int = 1
    close_entries_rule: str = "FIFO"
    instrument_tick_bound: bool = False

    def __post_init__(self):
        for name in ("initial_capital", "default_qty", "tick_size", "point_value", "commission_percent"):
            object.__setattr__(self, name, _number(getattr(self, name), name, zero=name=="commission_percent"))
        if type(self.slippage_ticks) is not int or not 0 <= self.slippage_ticks <= 1_000_000:
            raise PineBrokerError("slippage_ticks must be a bounded nonnegative integer")
        if type(self.process_orders_on_close) is not bool:
            raise PineBrokerError("process_orders_on_close must be bool")
        if (type(self.limit_verification_ticks) is not int
                or not 0 <= self.limit_verification_ticks <= 1_000_000):
            raise PineBrokerError("limit verification must be bounded nonnegative ticks")
        if (self.limit_verification_ticks and
                (self.process_orders_on_close or self.margin is not None or self.diagnostic_equity_sizing is not None)):
            raise PineBrokerError("limit verification requires the fixed-quantity, no-margin next-bar profile")
        if type(self.instrument_tick_bound) is not bool:
            raise PineBrokerError("instrument tick binding must be boolean")
        if type(self.verified_protective_stop_grid) is not bool:
            raise PineBrokerError("verified_protective_stop_grid must be boolean")
        if (type(self.verified_bracket_limit_float_noise) is not bool
                or self.verified_bracket_limit_float_noise and
                (not self.process_orders_on_close or self.commission_percent or self.slippage_ticks)):
            raise PineBrokerError("verified bracket float cleanup requires on-close, zero-cost orders")
        if self.diagnostic_equity_sizing is not None:
            if not isinstance(self.diagnostic_equity_sizing, EquityPercentSizing):
                raise PineBrokerError("invalid diagnostic equity sizing")
            if not self.process_orders_on_close or self.commission_percent or self.slippage_ticks:
                raise PineBrokerError("diagnostic equity sizing requires on-close, zero-cost orders")
        if self.margin is not None and (type(self.margin) is not MarginPolicy
                or self.commission_percent or self.slippage_ticks):
            raise PineBrokerError("experimental margin requires a policy and zero execution costs")
        if type(self.pyramiding) is not int or not 0 <= self.pyramiding <= 8:
            raise PineBrokerError("strategy pyramiding must be an integer in 0..8")
        if type(self.close_entries_rule) is not str or self.close_entries_rule not in ("FIFO","ANY"):
            raise PineBrokerError('close_entries_rule must be "FIFO" or "ANY"')
        if self.close_entries_rule == "ANY" and self.pyramiding <= 1:
            raise PineBrokerError("ANY requires the historical pyramid profile")
        if self.pyramiding > 1 and (
                self.margin is not None or self.diagnostic_equity_sizing is not None or
                self.limit_verification_ticks or self.verified_protective_stop_grid or
                self.verified_bracket_limit_float_noise):
            raise PineBrokerError("pyramiding requires the historical fixed-quantity profile")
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
    exit_id: str | None = None
    exit_reason: str | None = None


@dataclass(frozen=True)
class OpenTradeState:
    entry_id: str
    entry_bar: int
    quantity_signed: Decimal
    entry_price: Decimal
    commission: Decimal
    openprofit: Decimal


@dataclass(frozen=True)
class BrokerSnapshot:
    closed_count: int
    position: OpenTradeState | None
    netprofit: Decimal
    openprofit: Decimal
    equity: Decimal
    new_closed: tuple[ClosedTrade, ...]
    fills: tuple[Fill, ...]
    pending: tuple[MarketOrder | ExitBracket | PriceOrder | OcaPriceOrder | TrailingExit, ...]
    margin_state: MarginState | None = None
    margin_events: tuple[MarginEvent, ...] = ()


@dataclass
class _Position:
    id: str
    direction: int
    quantity: Decimal
    price: Decimal
    bar: int
    entry_fee: Decimal


@dataclass(frozen=True)
class ExitBracket:
    id: str
    from_entry: str
    side: str
    quantity: Decimal
    submitted_bar: int
    stop: Decimal | None = None
    limit: Decimal | None = None
    requested_stop: Decimal | None = None
    requested_limit: Decimal | None = None


@dataclass(frozen=True)
class OcaPriceOrder:
    """Resting strategy.order leg. Group identity is (name, type)."""

    order: PriceOrder
    group: str
    oca_type: str


@dataclass(frozen=True)
class TrailingExit:
    id: str
    from_entry: str
    quantity: Decimal
    submitted_bar: int
    activation: Decimal
    offset: Decimal
    best: Decimal | None = None


class PineBroker:
    """Explicit bar lifecycle; request methods run once per bar, at evaluation."""

    def __init__(self, config: StrategyConfig | None = None):
        self.config = config or StrategyConfig()
        if not isinstance(self.config, StrategyConfig):
            raise PineBrokerError("expected StrategyConfig")
        self._index: int | None = None
        self._active = False
        self._pending: MarketOrder | None = None
        self._price_entry: PriceOrder | None = None
        self._oca_orders: dict[str, OcaPriceOrder] = {}
        self._bracket: ExitBracket | None = None
        self._trailing: TrailingExit | None = None
        # Optional second same-evaluation exit reservation and its raw
        # requested quantity, needed if the first reservation is canceled.
        self._secondary_bracket: tuple[ExitBracket, Decimal] | None = None
        self._position: _Position | None = None
        # Legacy strategies retain the single-position ledger. Only explicit
        # pyramiding uses this chronological lot list and its aggregate view.
        self._lots: tuple[_Position, ...] = ()
        self._fills: list[Fill] = []
        self._closed: list[ClosedTrade] = []
        self._paid_fees = self._net = D(0)
        self._mark: Decimal | None = None
        self._bar_margin_events: tuple[MarginEvent, ...] = ()

    @property
    def position_size(self):
        return self._position.direction * self._position.quantity if self._position else D(0)

    @property
    def position_avg_price(self):
        return self._position.price if self._position else None

    @property
    def open_trade_count(self):
        return len(self._lots) if self.config.pyramiding > 1 else int(self._position is not None)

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
    def closed_trade_count(self):
        return len(self._closed)

    def count_closed_by_profit(self, *, winning):
        # Use the private ledger directly; the public tuple is for callers
        # who need an immutable snapshot of all rows.
        ledger = self._closed if type(self) is PineBroker else self.closed_trades
        if winning:
            return sum(trade.net_profit > 0 for trade in ledger)
        return sum(trade.net_profit < 0 for trade in ledger)

    def count_even_closed_trades(self):
        """Count zero-net-profit closes without copying the ledger."""
        return sum(trade.net_profit == 0 for trade in self._closed)

    def open_trade_at(self, index):
        """Immutable per-entry observation; never expose the mutable lot."""
        if type(index) is not int or not 0 <= index < self.open_trade_count:
            return None
        lot = self._lots[index] if self.config.pyramiding > 1 else self._position
        mark = self._mark if self._mark is not None else lot.price
        pnl = (mark - lot.price) * lot.direction * lot.quantity * self.config.point_value - lot.entry_fee
        return OpenTradeState(lot.id, lot.bar, lot.direction * lot.quantity, lot.price, lot.entry_fee, pnl)

    def closed_trade_at(self, index):
        """Get an immutable ledger row without rebuilding the entire ledger tuple."""
        return self._closed[index] if type(index) is int and 0 <= index < len(self._closed) else None

    @property
    def pending_orders(self):
        second = self._secondary_bracket[0] if self._secondary_bracket else None
        return tuple(x for x in (self._pending,self._bracket,second,self._price_entry,self._trailing) if x is not None) + tuple(self._oca_orders.values())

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
        if self.config.pyramiding > 1:
            return sum(((self._mark-lot.price)*lot.direction*lot.quantity*self.config.point_value
                        - lot.entry_fee for lot in self._lots), D(0))
        return ((self._mark - p.price) * p.direction * p.quantity * self.config.point_value
                - p.entry_fee)

    def trade_profit_percent(self, trade: OpenTradeState | ClosedTrade):
        """Net P&L per lot, normalized by the corresponding entry notional."""
        if isinstance(trade, OpenTradeState):
            pnl, quantity = trade.openprofit, abs(trade.quantity_signed)
        else:
            pnl, quantity = trade.net_profit, trade.quantity
        entry_value = trade.entry_price * quantity * self.config.point_value
        return self._percent(pnl, entry_value)

    @staticmethod
    def _percent(amount, denominator):
        return amount * 100 / denominator if denominator else None

    @property
    def netprofit_percent(self):
        return self._percent(self.netprofit, self.config.initial_capital)

    @property
    def openprofit_percent(self):
        return self._percent(self.openprofit, self.config.initial_capital + self.netprofit)

    @property
    def equity(self):
        return self.config.initial_capital + self.netprofit + self.openprofit

    def snapshot(self, closed_from: int, fills_from: int) -> BrokerSnapshot:
        if (type(closed_from) is not int or not 0 <= closed_from <= len(self._closed)
                or type(fills_from) is not int or not 0 <= fills_from <= len(self._fills)):
            raise PineBrokerError("invalid strategy snapshot cursor")
        p = self._position
        # One Decimal valuation for the whole receipt. Keep custom broker
        # overrides on the original observation path.
        pnl = self.openprofit if type(self) is PineBroker else None
        state = None if p is None else OpenTradeState(
            p.id, p.bar, p.direction*p.quantity, p.price, p.entry_fee,
            self.openprofit if pnl is None else pnl)
        return BrokerSnapshot(
            len(self._closed), state, self.netprofit,
            self.openprofit if pnl is None else pnl,
            self.equity if pnl is None else self.config.initial_capital + self.netprofit + pnl,
            tuple(self._closed[closed_from:]), tuple(self._fills[fills_from:]),
            self.pending_orders,self.margin_state,self._bar_margin_events)

    def _margin_state(self, mark):
        p=self._position
        if p is None or self.config.margin is None:
            return None
        return state(self.config.margin,side=p.direction,quantity=p.quantity,entry=p.price,
                     point_value=self.config.point_value,tick=self.config.tick_size,mark=mark,
                     cash=self.config.initial_capital+self.netprofit,entry_fee=p.entry_fee)

    @property
    def margin_state(self):
        return self._margin_state(self._mark) if self._mark is not None else None

    @property
    def margin_liquidation_price(self):
        current=self.margin_state
        return current.liquidation_price if current is not None else None

    def _at_margin_node(self,index,mark,node):
        before=self._margin_state(mark)
        if before is None:
            return None
        try:
            qty,reason=liquidation(self.config.margin,before)
        except MarginError as exc:
            raise PineBrokerError(str(exc)) from exc
        if not qty:
            return None
        p=self._position
        order=MarketOrder("Close position order","margin_call",-p.direction,qty,index)
        fill=self._apply_fill(order,index,mark,"open" if node=="open" else "intrabar")
        if self._bracket is not None:
            self._bracket=(None if self._position is None else
                           replace(self._bracket,quantity=min(self._bracket.quantity,self._position.quantity)))
        after=self._margin_state(mark)
        if after is None:
            after=MarginState(mark,self.equity,D(0),self.equity,D(0),D(0),None,before.percent,before.point_value)
        self._bar_margin_events += (MarginEvent(index,node,before,after,qty,reason),)
        return fill

    def _match_margin_bar(self,index,opening,high,low,closing):
        # Separate paper research path. Candidate order priority is refused by
        # default when an observed margin node and resting leg coincide.
        from pine_price_orders import HistoricalBar
        try:
            b=HistoricalBar(index,opening,high,low,closing)
        except ValueError as err:
            raise PineBrokerError(str(err)) from err
        points=tuple(self._price(x) for x in (b.open,b.high,b.low,b.close))
        opening,hi,lo,closing=points
        up,down=hi-opening,opening-lo
        # An equidistant bar can only change the outcome with competing legs
        # or a margin/leg race; refuse that rare case below when applicable.
        extremes=(("high",hi),("low",lo)) if up<=down else (("low",lo),("high",hi))
        last=None
        previous=None
        for node,price in (("open",opening), *extremes, ("close",closing)):
            if not self._position:
                break
            if price==previous:
                continue
            previous=price
            pos,br=self._position,self._bracket
            crossed=[]
            if br and index>br.submitted_bar and br.from_entry==pos.id:
                for kind,x in (("stop",br.stop),("limit",br.limit)):
                    if x is None:
                        continue
                    below=(pos.direction==1)==(kind=="stop")
                    if (price<=x if below else price>=x):
                        crossed.append((kind,x))
            before=self._margin_state(price)
            margin_deficit=before is not None and before.percent and before.available<0
            if len(crossed)>1:
                raise PineBrokerError("same-tick OCA priority is unresolved")
            if up==down and br and br.stop is not None and br.limit is not None:
                both=(lo<=br.stop and hi>=br.limit if pos.direction==1 else
                      hi>=br.stop and lo<=br.limit)
                if both:
                    raise PineBrokerError("equidistant path gives different exit legs")
            if crossed:
                if margin_deficit and self.config.margin.same_node_exit_priority=="reject":
                    raise PineBrokerError("margin and bracket touched the same OHLC node; priority unresolved")
                kind,trigger=crossed[0]
                order=MarketOrder(br.id,"exit_"+kind,-pos.direction,min(pos.quantity,br.quantity),br.submitted_bar)
                self._bracket=None
                last=self._apply_fill(order,index,price if node=="open" else trigger,
                                      "open" if node=="open" else "intrabar")
            if self._position:
                margin=self._at_margin_node(index,price,node)
                last=margin or last
        return last

    def _price(self, price):
        value = _number(price, "market price")
        if value % self.config.tick_size:
            raise PineBrokerError("market price outside instrument ticks")
        return value

    def on_bar_open(self, index, open_price, *, high=None, low=None, close=None):
        if self._active:
            raise PineBrokerError("close the current bar first")
        if type(index) is not int or index < 0 or (self._index is not None and index != self._index + 1):
            raise PineBrokerError("bar index must be nonnegative and contiguous")
        price = self._price(open_price)
        bracket=self._bracket
        market=self._pending
        if bracket is not None and market is not None and not (
                market.action=="entry" and self._position is None and market.id==bracket.from_entry):
            raise PineBrokerError("competing market and bracket before bar open are unsupported")
        use_margin=self.config.margin is not None and (self._position is not None or market is not None)
        price_entry=self._price_entry
        if (bracket is not None or use_margin) and None in (high,low,close):
            raise PineBrokerError("a pending price bracket requires closed OHLC data")
        if price_entry is not None and None in (high,low,close):
            raise PineBrokerError("a pending price entry requires closed OHLC data")
        if self._oca_orders and None in (high,low,close):
            raise PineBrokerError("pending strategy.order legs require closed OHLC data")
        trailing=self._trailing
        if trailing is not None and None in (high,low,close):
            raise PineBrokerError("a trailing exit requires closed OHLC data")
        rollback=(self._index,self._active,self._mark,self._pending,self._bracket,self._secondary_bracket,self._price_entry,
                  copy(self._position),len(self._fills),len(self._closed),self._paid_fees,self._net,
                  self._bar_margin_events,self._oca_orders,self._trailing,self._lots) if (bracket is not None or use_margin or price_entry is not None or self._oca_orders or trailing is not None) else None
        try:
            self._bar_margin_events=()
            fill = self._execute_pending(index, price, "open")
            self._index, self._active, self._mark = index, True, price
            price_fill = None
            if use_margin:
                price_fill = self._match_margin_bar(index,open_price,high,low,close)
            elif self._secondary_bracket is not None:
                price_fill = self._match_reserved_exits(index,open_price,high,low,close)
            elif bracket is not None:
                price_fill = self._match_bracket(index,open_price,high,low,close)
            elif price_entry is not None:
                price_fill = self._match_price_entry(index,open_price,high,low,close)
            elif self._oca_orders:
                price_fill = self._match_oca_orders(index,open_price,high,low,close)
            elif trailing is not None:
                price_fill = self._match_trailing(index,open_price,high,low,close)
        except PineBrokerError:
            if rollback is not None:
                (self._index,self._active,self._mark,self._pending,self._bracket,self._secondary_bracket,self._price_entry,self._position,
                 fills,closed,self._paid_fees,self._net,self._bar_margin_events,self._oca_orders,self._trailing,self._lots)=rollback
                del self._fills[fills:]
                del self._closed[closed:]
            raise
        return price_fill or fill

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
        if self._price_entry is not None:
            entry = self._price_entry
            if (entry.kind == "stop" and entry.submitted_bar == index
                    and (self._mark - entry.stop) * (1 if entry.side == "buy" else -1) > 0):
                fill = self._activate_standalone_stop(entry, index, price) or fill
            else:
                just_activated = (entry.kind == "stop_limit" and entry.submitted_bar == index
                                  and entry.activated_bar is None
                                  and self._activate_passive_limit(entry, index, price))
                if self.config.process_orders_on_close and not just_activated:
                    fill = self._match_close_price_entry(index, price) or fill
        self._mark, self._active = price, False
        return fill

    def _require_eval(self):
        if not self._active:
            raise PineBrokerError("orders require a currently open evaluation bar")

    def _stage(self, order):
        self._require_no_oca()
        self._require_no_trailing()
        if self.config.pyramiding > 1 and self._bracket is not None:
            raise PineBrokerError("cancel the pyramid price exit before staging a market order")
        if self._secondary_bracket is not None:
            raise PineBrokerError("cancel both limit reservations before staging a market order")
        if self._pending is not None:
            raise PineBrokerError("only one uncancelled market order per evaluation is supported")
        self._pending = order
        return True

    def entry_in_direction(self, allowed, id, direction, qty=None, *, limit=None, stop=None, max_quantity=None):
        if allowed == "all" or allowed == direction:
            return self.entry(id, direction, qty, limit=limit, stop=stop,
                              _risk_max_quantity=max_quantity)
        self._require_eval()
        name = _order_id(id)
        if allowed not in ("long", "short") or direction not in ("long", "short"):
            raise PineBrokerError("entry direction must be long or short")
        if limit is not None or stop is not None:
            raise PineBrokerError("restricted opposite-direction price entries are unsupported")
        if qty is not None:
            _number(qty, "entry qty")
        sign = 1 if direction == "long" else -1
        pos = self._position
        if pos is None or pos.direction == sign:
            return False
        if self._price_entry is not None:
            raise PineBrokerError("cancel the pending price entry before closing a restricted direction")
        return self._stage(MarketOrder(name, "close_all", sign, pos.quantity, self._index))

    def entry(self, id, direction, qty=None, *, limit=None, stop=None, _risk_max_quantity=None):
        self._require_eval()
        self._require_no_oca()
        self._require_no_trailing()
        name = _order_id(id)
        if direction not in ("long", "short"):
            raise PineBrokerError("entry direction must be long or short")
        sign = 1 if direction == "long" else -1
        sizing = self.config.diagnostic_equity_sizing
        explicit = None if qty is None else _number(qty, "entry qty")
        room = None
        if _risk_max_quantity is not None:
            room = _number(_risk_max_quantity, "entry size cap")
            if self._position is not None and self._position.direction == sign:
                room -= self._position.quantity
            if room <= 0:
                return False
        def capped(quantity):
            return quantity if room is None else min(room, quantity)
        if self.config.pyramiding > 1:
            if limit is not None or stop is not None:
                raise PineBrokerError("pyramiding only supports market entries")
            if self._position is not None and self._position.direction != sign:
                raise PineBrokerError("pyramiding reversal is unsupported")
            if len(self._lots) >= self.config.pyramiding:
                return False
            quantity = self.config.default_qty if explicit is None else explicit
            return self._stage(MarketOrder(name, "entry", sign, capped(quantity), self._index))
        previous = self._price_entry
        if previous is not None and not (
                previous.id == name and previous.side == ("buy" if sign > 0 else "sell")
                and ((previous.kind == "limit" and limit is not None and stop is None)
                     or (self.config.process_orders_on_close and stop is not None
                         and ((previous.kind == "stop" and limit is None)
                              or (previous.kind == "stop_limit" and limit is not None
                                  and previous.activated_bar is None))))):
            raise PineBrokerError("cancel the pending price entry before staging another entry")
        if limit is not None or stop is not None:
            if (self.config.margin is not None or sizing is not None or self._pending is not None
                    or self._bracket is not None or self._position is not None):
                raise PineBrokerError("price entry requires a flat fixed-quantity broker without margin or competing orders")
            if self.config.process_orders_on_close and self.config.limit_verification_ticks:
                raise PineBrokerError("on-close price entries do not support verification ticks")
            quantity = self.config.default_qty if explicit is None else explicit
            return self._stage_price_entry(name, sign, capped(quantity), limit, stop, previous)
        if self._position and self._position.direction == sign:
            return False
        if qty is None and sizing is not None:
            if self._position is not None:
                raise PineBrokerError("diagnostic equity sizing does not model a reversal")
            quantity = sizing.quantity(equity=self.equity, exchange_price=self._mark, point_value=self.config.point_value)
            if not quantity:
                return False
        else:
            quantity = self.config.default_qty if explicit is None else explicit
        return self._stage(MarketOrder(name, "entry", sign, capped(quantity), self._index))

    def _stage_price_entry(self, name, sign, qty, limit, stop, previous):
        s = self._price(stop) if stop is not None else None
        l = self._price(limit) if limit is not None else None
        if s is not None and (self._mark-s)*sign >= 0:
            if (previous is not None or (self._mark-s)*sign == 0
                    or (l is not None and (self._mark-l)*sign <= 0)):
                raise PineBrokerError("marketable stop requires a new strictly better stop and, when supplied, a passive limit")
        if s is None and not self.config.process_orders_on_close and (l >= self._mark if sign > 0 else l <= self._mark):
            raise PineBrokerError("marketable limit at submission is unsupported")
        kind = "stop_limit" if s is not None and l is not None else "stop" if s is not None else "limit"
        verify = self.config.limit_verification_ticks
        if verify and kind == "stop_limit":
            raise PineBrokerError("limit verification for stop-limit orders is unsupported")
        if verify and kind == "limit":
            distance = self.config.tick_size * verify
            _number(l - distance if sign > 0 else l + distance, "limit verification threshold")
        try:
            # Retain the existing order's identity and original submission bar.
            # This stage is after the current bar's matching and therefore
            # cannot match an amended price against prior intrabar extremes.
            submitted = previous.submitted_bar if previous is not None else self._index
            order = PriceOrder(name, "buy" if sign > 0 else "sell", kind, qty,
                               submitted, limit=l, stop=s)
        except PriceOrderError as err:
            raise PineBrokerError(str(err)) from err
        self._price_entry = order
        return True

    def _activate_standalone_stop(self, order, index, price):
        """Once triggered, a standalone stop cannot revert to a resting stop."""
        if price != self._mark:
            raise PineBrokerError("marketable stop on the close tick needs the confirmed close mark")
        if not self.config.process_orders_on_close:
            self._price_entry = replace(order, activated_bar=index)
            return None
        try:
            adjusted = triggered_stop_fill_price(order, price, PricePolicy(
                self.config.tick_size, self.config.slippage_ticks))
        except PriceOrderError as err:
            raise PineBrokerError(str(err)) from err
        sign = 1 if order.side == "buy" else -1
        fill = self._apply_fill(MarketOrder(order.id, "entry", sign, order.quantity, order.submitted_bar),
                                index, adjusted, "close")
        self._price_entry = None
        return fill

    def _activate_passive_limit(self, order, index, price):
        """A better-priced stop activates its passive limit at evaluation close."""
        sign = 1 if order.side == "buy" else -1
        stop_at_mark = (price-order.stop)*sign
        if stop_at_mark < 0:
            return False
        if price != self._mark:
            raise PineBrokerError("marketable stop on the close tick needs the confirmed close mark")
        if stop_at_mark == 0 or (price-order.limit)*sign <= 0:
            raise PineBrokerError("stop-limit activation requires a strictly better stop and a passive limit")
        self._price_entry = replace(order, activated_bar=index)
        return True

    def _match_close_price_entry(self, index, price):
        # The extra processing tick sees only the actual current close, not
        # any highs/lows which occurred before the order existed.
        order = self._price_entry
        if self.config.limit_verification_ticks:
            raise PineBrokerError("on-close price entries do not support verification ticks")
        sign = 1 if order.side == "buy" else -1
        if order.kind == "stop_limit" and order.activated_bar is not None:
            # The OHLC matcher has already reached this exact confirmed close.
            # A still-pending active leg was not eligible there. Do not infer
            # a fill on an inconsistent second close price from direct callers.
            if (price - order.limit) * sign <= 0:
                raise PineBrokerError("eligible activated limit at a different close is unsupported")
            return None
        if order.kind in ("stop", "stop_limit"):
            # Only still-unmarketable stops are covered on the close tick.
            # A direct caller must supply the actual close mark before staging.
            # Historical OHLC on the next bar activates a pending stop as usual.
            if (price - order.stop) * sign >= 0:
                raise PineBrokerError("marketable stop on the close tick is unsupported")
            return None
        if (price - order.limit) * sign > 0:
            return None
        result = self._apply_fill(MarketOrder(order.id, "entry", sign, order.quantity, order.submitted_bar),
                                  index, price, "close")
        self._price_entry = None
        return result

    def _match_price_entry(self, index, opening, high, low, closing):
        o = self._price_entry
        try:
            result = match_price_order(o, HistoricalBar(index, opening, high, low, closing),
                                       PricePolicy(self.config.tick_size, self.config.slippage_ticks,
                                                   self.config.limit_verification_ticks))
        except PriceOrderError as err:
            raise PineBrokerError(str(err)) from err
        event = next((event for event in result.events if event.action == "fill"), None)
        fill = None
        if event is not None:
            sign = 1 if o.side == "buy" else -1
            fill = self._apply_fill(MarketOrder(o.id, "entry", sign, o.quantity, o.submitted_bar),
                                    index, event.price, event.phase)
        self._price_entry = result.pending
        return fill

    def _require_no_oca(self):
        if self._oca_orders:
            raise PineBrokerError("cancel pending strategy.order legs before using other order profiles")

    def order(self, id, direction, qty=None, *, limit=None, stop=None,
              oca_name=None, oca_type="strategy.oca.none"):
        """Fixed-size resting stop or limit, independent of legacy brackets.

        An order can open a single flat position or reduce that position without
        increasing/flipping it. Unsupported fills fail the entire bar. This does
        not model exchange partial fills, stop-limits, native same-tick priority,
        margin, or command-level pyramiding. Amendments only change the
        resting price and explicit quantity of a same-side, same-kind order
        without reassigning its OCA group or type.
        """
        self._require_eval()
        name = _order_id(id)
        if direction not in ("long", "short"):
            raise PineBrokerError("order direction must be long or short")
        if (self.config.pyramiding > 1 or self.config.margin is not None
                or self.config.diagnostic_equity_sizing is not None
                or self.config.limit_verification_ticks or self._price_entry is not None
                or self._pending is not None or self._bracket is not None or self._trailing is not None):
            raise PineBrokerError("strategy.order requires an isolated fixed-quantity profile")
        if (limit is None) == (stop is None):
            raise PineBrokerError("strategy.order models one resting limit or stop leg")
        if oca_type not in ("strategy.oca.none", "strategy.oca.cancel", "strategy.oca.reduce"):
            raise PineBrokerError("unknown strategy.order OCA type")
        if oca_type != "strategy.oca.none":
            oca_name = _order_id(oca_name)
        elif oca_name is not None:
            _order_id(oca_name)
        previous = self._oca_orders.get(name)
        kind = "limit" if limit is not None else "stop"
        side = "buy" if direction == "long" else "sell"
        group = oca_name or ""
        if previous is not None:
            if (qty is None or (side, kind, group, oca_type) !=
                    (previous.order.side, previous.order.kind, previous.group, previous.oca_type)):
                raise PineBrokerError("strategy.order amendment requires explicit quantity and unchanged side, kind and OCA group")
        elif len(self._oca_orders) >= 32:
            raise PineBrokerError("resting strategy.order profile supports up to 32 live legs")
        q = self.config.default_qty if qty is None else _number(qty, "order qty")
        barrier = self._price(limit if kind == "limit" else stop)
        if self._oca_eligible(kind, side, self._mark, barrier):
            raise PineBrokerError("marketable strategy.order at submission is unsupported")
        try:
            prices = {"limit": barrier} if kind == "limit" else {"stop": barrier}
            # This runs after the bar's OHLC matching. Preserve submission
            # provenance without allowing the new price to match earlier ticks.
            submitted = self._index if previous is None else previous.order.submitted_bar
            price_order = PriceOrder(name, side, kind, q, submitted, **prices)
        except PriceOrderError as err:
            raise PineBrokerError(str(err)) from err
        self._oca_orders[name] = OcaPriceOrder(price_order, group, oca_type)
        return True

    @staticmethod
    def _oca_eligible(kind, side, point, barrier):
        below = (kind == "limit") == (side == "buy")
        return point <= barrier if below else point >= barrier

    def _oca_path(self, index, points):
        pending = self._oca_orders.copy()
        planned = []
        position = self.position_size
        previous = None
        for point in points:
            if point == previous:
                continue
            touched = []
            for order_id, wrapper in pending.items():
                order = wrapper.order
                barrier = order.limit if order.kind == "limit" else order.stop
                if index > order.submitted_bar and self._oca_eligible(order.kind, order.side, point, barrier):
                    distance = D(0) if previous is None else abs(barrier-previous)
                    touched.append((distance, order_id, barrier))
            touched.sort()
            for i, (distance, order_id, barrier) in enumerate(touched):
                if order_id not in pending:
                    continue
                # Different intrabar thresholds occur sequentially. Multiple
                # fills eligible on the same modeled tick require a receipt
                # defining priority and whether peer cancellation precedes it.
                if any(other in pending and d == distance for d, other, _ in touched[i+1:]):
                    raise PineBrokerError("same-tick or opening-gap strategy.order priority is unsupported")
                wrapper = pending.pop(order_id)
                order = wrapper.order
                sign = 1 if order.side == "buy" else -1
                signed_qty = sign * order.quantity
                if position and (position * signed_qty > 0 or abs(position) < order.quantity):
                    raise PineBrokerError("strategy.order addition or position reversal is unsupported")
                action = "order_exit" if position else "order_entry"
                position += signed_qty
                fill = point if previous is None else barrier
                if order.kind == "stop":
                    fill += sign * self.config.tick_size * self.config.slippage_ticks
                    if fill <= 0:
                        raise PineBrokerError("slippage makes fill price nonpositive")
                phase = "open" if previous is None else "intrabar"
                planned.append((MarketOrder(order.id, action, sign, order.quantity, order.submitted_bar),
                                fill, phase))
                if wrapper.oca_type == "strategy.oca.none":
                    continue
                for peer_id, peer in tuple(pending.items()):
                    if (peer.group, peer.oca_type) != (wrapper.group, wrapper.oca_type):
                        continue
                    left = peer.order.quantity - order.quantity
                    if wrapper.oca_type == "strategy.oca.cancel" or left <= 0:
                        del pending[peer_id]
                    else:
                        pending[peer_id] = replace(peer, order=replace(peer.order, quantity=left))
            previous = point
        return tuple(planned), pending

    def _match_oca_orders(self,index,opening,high,low,closing):
        try:
            bar = HistoricalBar(index,opening,high,low,closing)
        except PriceOrderError as err:
            raise PineBrokerError(str(err)) from err
        o,h,l,c = map(self._price, (bar.open,bar.high,bar.low,bar.close))
        up,down = h-o,o-l
        points = (o,h,l,c) if up <= down else (o,l,h,c)
        planned, pending = self._oca_path(index, points)
        if up == down and h != l and (planned, pending) != self._oca_path(index, (o,l,h,c)):
            raise PineBrokerError("equidistant OHLC extremes imply different strategy.order outcomes")
        last = None
        for order, fill, phase in planned:
            last = self._apply_fill(order,index,fill,phase)
        self._oca_orders = pending
        return last

    def close(self, id, qty=None, *, immediately=False, qty_percent=None):
        self._require_eval()
        name = _order_id(id)
        rate = None
        if qty is not None:
            qty = _number(qty, "close qty")
        elif qty_percent is not None:
            rate = self._exit_percentage(qty_percent, "close qty_percent")
        if type(immediately) is not bool:
            raise PineBrokerError("immediately must be bool")
        p = self._position
        if p is None:
            return False
        linked=(sum((lot.quantity for lot in self._lots if lot.id == name), D(0))
                if self.config.pyramiding > 1 else p.quantity if p.id == name else D(0))
        if not linked:
            return False
        # A market close sizes against the currently open linked lots. The
        # price-exit command has separate initial-entry sizing semantics.
        quantity = linked if qty is None else min(qty, linked)
        if rate is not None:
            quantity = _number(linked * rate / D(100), "resolved close qty_percent")
        # ANY scopes the fill to this ID. Do not infer native attribution
        # between multiple same-ID lots for an ambiguous partial close.
        if (self.config.close_entries_rule=="ANY" and quantity<linked
                and sum(lot.id==name for lot in self._lots)>1):
            raise PineBrokerError("partial ANY close against multiple lots with the same ID is unsupported")
        return self._stage(MarketOrder(name,"close",-p.direction,quantity,self._index,immediately))

    def close_all(self, *, immediately=False):
        self._require_eval()
        if type(immediately) is not bool:
            raise PineBrokerError("immediately must be bool")
        p = self._position
        if p is None:
            return False
        return self._stage(MarketOrder(p.id, "close_all", -p.direction, p.quantity, self._index, immediately))

    def exit(self,id,from_entry="",qty=None,*,stop=None,limit=None,
             trail_price=None,trail_points=None,trail_offset=None,
             profit=None,loss=None,qty_percent=None,pine_version=6):
        """Historical price exits with at most two same-entry reservations.

        Both reservations must be fixed-size resting exits on one filled
        entry, submitted at the same close without margin. Each bracket's
        first hit cancels its own opposite leg, not the other reservation.
        """

        self._require_eval()
        self._require_no_oca()
        name=_order_id(id)
        if from_entry == "":
            if self.config.pyramiding > 1:
                raise PineBrokerError("unscoped price exits require the single-entry profile")
            pending=self._pending
            market_entry=pending if pending is not None and pending.action=="entry" else None
            if self._position is not None:
                if market_entry is not None or self._price_entry is not None:
                    raise PineBrokerError("unscoped price exits across a pending entry transition are unsupported")
                source=self._position.id
            elif market_entry is not None:
                source=market_entry.id
            elif self._price_entry is not None:
                source=self._price_entry.id
            else:
                return False
        else:
            source=_order_id(from_entry)
        if self.config.pyramiding > 1:
            if any(value is not None for value in (trail_price,trail_points,trail_offset,profit,loss)):
                raise PineBrokerError("pyramid price exits require absolute stop/limit")
            return self._pyramid_exit(name, source, qty, qty_percent, stop, limit)
        if qty is None and qty_percent is not None:
            qty=self._percentage_exit_quantity(source,qty_percent)
        if pine_version == 5:
            profit = None if limit is not None else profit
            loss = None if stop is not None else loss
        if any(value is not None for value in (trail_price,trail_points,trail_offset)):
            if any(value is not None for value in (stop,limit,profit,loss)):
                raise PineBrokerError("mixing trailing exits with absolute or relative stop/limit is unsupported")
            return self._stage_trailing(name,source,qty,trail_price,trail_points,trail_offset,
                                        version=pine_version)
        self._require_no_trailing()
        p=self._position
        order=self._pending
        if self._price_entry is not None and self._price_entry.id == source:
            raise PineBrokerError("a bracket linked to an unfilled price entry is unsupported")
        if p is not None and p.id==source:
            direction,available=p.direction,p.quantity
        elif p is None and order is not None and order.action=="entry" and order.id==source:
            direction,available=order.direction,order.quantity
        else:
            return False
        relative = profit is not None or loss is not None
        if relative:
            if (p is None or order is not None or self.config.margin is not None
                    or self.config.diagnostic_equity_sizing is not None
                    or self.config.limit_verification_ticks):
                raise PineBrokerError("relative exit requires a filled single entry without pending orders or margin")
            limit = self._relative_exit_level(p, limit, profit, target=True, version=pine_version)
            stop = self._relative_exit_level(p, stop, loss, target=False, version=pine_version)
        first = self._bracket
        concurrent = first is not None and (first.id != name or first.from_entry != source)
        if concurrent and relative:
            raise PineBrokerError("competing relative exit reservations are unsupported")
        if self._secondary_bracket is not None:
            raise PineBrokerError("modifying or adding to two exit reservations is unsupported")
        if concurrent and (p is None or order is not None or first.from_entry != source
                           or first.submitted_bar != self._index
                           or qty is None
                           or self.config.margin is not None or self.config.diagnostic_equity_sizing is not None
                           or self.config.limit_verification_ticks):
            raise PineBrokerError("competing price reservations are unsupported")
        requested_qty=available if qty is None else _number(qty,"exit qty")
        q=min(available,requested_qty)
        raw_stop=None if stop is None else _number(stop,"stop price")
        raw_limit=None if limit is None else _number(limit,"limit price")
        # Treat an order's requested trigger/target separately from an observed
        # market price. The latter always goes through the exact _price gate.
        # A standard chart's bound grid defines trigger eligibility, regardless
        # of fees and slippage. Cost is applied after matching by the broker.
        # Keep next-bar, competing, relative and margin profiles out of scope.
        production_bracket = (
            self.config.instrument_tick_bound and self.config.pyramiding <= 1
            and self.config.process_orders_on_close and self.config.margin is None
            and self.config.diagnostic_equity_sizing is None
            and not self.config.limit_verification_ticks and not concurrent and not relative
        )
        s=raw_stop
        if raw_stop is not None and raw_stop % self.config.tick_size:
            away_from_mark=raw_stop<self._mark if direction>0 else raw_stop>self._mark
            if not (away_from_mark and (production_bracket or (
                    self.config.verified_protective_stop_grid and self.config.process_orders_on_close
                    and not self.config.slippage_ticks and not self.config.commission_percent))):
                raise PineBrokerError("market price outside instrument ticks (protective stop)")
            # Directional normalization preserves the exact set of eligible
            # grid prices: sell <= raw maps to floor; buy >= raw maps to ceil.
            # Never round a stop to a nearest tick that could trigger early.
            tick=self.config.tick_size
            ratio=Fraction(raw_stop)/Fraction(tick)
            units=ratio//1 if direction>0 else -((-ratio)//1)
            s=tick*units
            if s<=0:
                raise PineBrokerError("effective stop is outside the positive grid")
        l=raw_limit
        if l is not None and l % self.config.tick_size:
            if (not (production_bracket or self.config.verified_bracket_limit_float_noise)
                    or type(limit) is not float
                    or not (l > self._mark if direction > 0 else l < self._mark)):
                raise PineBrokerError("market price outside instrument ticks (limit)")
            tick=self.config.tick_size
            grid=tick*round(Fraction(l)/Fraction(tick))
            # Correct binary noise only (one ULP AND one millionth of a tick).
            # Decimal/string orders are explicit, not noisy binary inputs.
            # The effective target itself must still be resting.
            if (grid<=0 or (grid-self._mark)*direction<=0
                    or abs(limit-float(grid))>ulp(limit)
                    or abs(l-grid)>tick/1_000_000):
                raise PineBrokerError("market price outside instrument ticks (limit)")
            l=grid
        verification_ticks = self.config.limit_verification_ticks
        if l is not None and verification_ticks:
            if p is None or order is not None or concurrent:
                raise PineBrokerError("verified bracket limit requires one filled entry without competing orders")
            if (l - self._mark) * direction <= 0:
                raise PineBrokerError("verified bracket limit must be resting at submission")
            if s is not None and (self._mark - s) * direction <= 0:
                raise PineBrokerError("protective stop of verified bracket must be resting at submission")
            _number(l + direction * verification_ticks * self.config.tick_size, "limit verification threshold")
        if s is None and l is None:
            raise PineBrokerError("strategy.exit requires an absolute stop or limit")
        if s is not None and l is not None and not (s<l if direction>0 else s>l):
            raise PineBrokerError("exit protective and target price ordering is invalid")
        side = "sell" if direction > 0 else "buy"
        if concurrent:
            if ((s is not None and s == first.stop) or (l is not None and l == first.limit)
                    or any(level is not None and (level-self._mark)*direction*orientation <= 0
                           for level,orientation in ((s,-1),(first.stop,-1),(l,1),(first.limit,1)))):
                raise PineBrokerError("two exit reservations require distinct resting prices on each side")
            q = min(requested_qty, available-first.quantity)
            if q <= 0:
                return False
            candidate = ExitBracket(name,source,side,q,self._index,s,l,raw_stop,raw_limit)
            self._secondary_bracket = candidate, requested_qty
        else:
            self._bracket = ExitBracket(name,source,side,q,self._index,s,l,raw_stop,raw_limit)
        return True

    def _pyramid_exit(self, name, source, qty, qty_percent, stop, limit):
        """Bounded absolute bracket for one distinct, already-filled lot ID.

        Without native evidence for FIFO reassignment, the named lot must
        be oldest under FIFO. ANY can address a different unique lot.
        """
        if self._pending is not None or self._price_entry is not None or self._trailing is not None:
            raise PineBrokerError("pyramid price exits require an isolated filled lot")
        if self._bracket is not None and (name, source) != (self._bracket.id, self._bracket.from_entry):
            raise PineBrokerError("competing pyramid exit reservations are unsupported")
        amount = None if qty is None else _number(qty, "exit qty")
        rate = (self._exit_percentage(qty_percent, "exit qty_percent")
                if amount is None and qty_percent is not None else None)
        linked = [lot for lot in self._lots if lot.id == source]
        if not linked:
            return False
        if len(linked) != 1:
            raise PineBrokerError("pyramid price exit requires a unique live entry ID")
        lot = linked[0]
        if self.config.close_entries_rule == "FIFO" and lot is not self._lots[0]:
            raise PineBrokerError("pyramid price exit under FIFO requires the oldest lot")
        if rate is not None:
            amount = _number(self._initial_exit_quantity(lot) * rate / D(100),
                             "resolved exit qty_percent")
        quantity = min(amount, lot.quantity) if amount is not None else lot.quantity
        s = self._price(stop) if stop is not None else None
        l = self._price(limit) if limit is not None else None
        if s is None and l is None:
            raise PineBrokerError("strategy.exit requires an absolute stop or limit")
        if ((s is not None and (self._mark - s) * lot.direction <= 0)
                or (l is not None and (l - self._mark) * lot.direction <= 0)):
            raise PineBrokerError("pyramid price exit requires resting prices")
        self._bracket = ExitBracket(name, source, "sell" if lot.direction > 0 else "buy",
                                    quantity, self._index, s, l, s, l)
        return True

    @staticmethod
    def _exit_percentage(value, argument):
        rate = _number(value, argument)
        if rate > 100:
            raise PineBrokerError(f"{argument} must not exceed 100")
        return rate

    def _percentage_exit_quantity(self, source, value):
        rate = self._exit_percentage(value, "exit qty_percent")
        if self.config.margin is not None or self.config.diagnostic_equity_sizing is not None:
            raise PineBrokerError("percent exits require a fixed-quantity profile without margin")
        position = self._position
        pending = self._pending
        if position is None:
            if pending is not None and pending.action == "entry" and pending.id == source:
                return pending.quantity * rate / D(100)
            return None  # The ordinary exit path handles the absent entry.
        if position.id != source:
            return None
        return self._initial_exit_quantity(position) * rate / D(100)

    def _initial_exit_quantity(self, position):
        initial = position.quantity
        # Recover the size using authenticated entry-bar and entry-ID ledger
        # keys. The bounded pyramid admits at most one entry per bar.
        for closed in reversed(self._closed):
            if closed.exit_bar < position.bar:
                break
            if closed.entry_bar != position.bar or closed.entry_id != position.id:
                continue
            if closed.exit_bar == position.bar:
                # Historical same-bar identity is not explicit in this ledger.
                raise PineBrokerError("percent exit after a same-bar close of its entry is unsupported")
            initial += closed.quantity
        return initial

    def _relative_exit_level(self, position, absolute, ticks, *, target, version):
        """Resolve unambiguous resting alternatives without consulting future bars."""
        if ticks is None:
            return absolute
        if version not in (5, 6):
            raise PineBrokerError("relative exit requires Pine version 5 or 6")
        distance = _number(ticks, "profit/loss ticks")
        if distance % 1 or distance > 1_000_000:
            raise PineBrokerError("profit/loss must use positive whole ticks in the offline profile")
        orientation = position.direction if target else -position.direction
        barrier = self._price(position.price + distance * self.config.tick_size * orientation)
        if (barrier - self._mark) * orientation <= 0:
            raise PineBrokerError("relative exit must rest on the correct side of the mark")
        if absolute is None:
            return barrier
        a = self._price(absolute)
        if (a - self._mark) * orientation <= 0:
            raise PineBrokerError("competing absolute and relative exits must both rest")
        return min(a, barrier) if orientation > 0 else max(a, barrier)

    def _require_no_trailing(self):
        if self._trailing is not None:
            raise PineBrokerError("cancel the trailing exit before staging another order")

    def _stage_trailing(self,name,source,qty,price,points,offset,*,version):
        self._require_no_trailing()
        if (price is None and points is None) or offset is None:
            raise PineBrokerError("trailing exit requires an activation argument and trail_offset")
        p=self._position
        if (self.config.margin is not None or self.config.diagnostic_equity_sizing is not None
                or self.config.limit_verification_ticks or self._pending is not None
                or self._price_entry is not None or self._bracket is not None):
            raise PineBrokerError("trailing exit requires an isolated fixed-quantity profile")
        if p is None or p.id != source:
            raise PineBrokerError("trailing exit requires the referenced position already open")
        q=p.quantity if qty is None else min(_number(qty,"exit qty"),p.quantity)
        ticks=self.config.tick_size
        delta=_number(offset,"trailing offset ticks")
        if delta % 1:
            raise PineBrokerError("trailing offset must use whole ticks")
        # Pine v5 ignores the relative argument when an absolute one is
        # specified. Pine v6 chooses the activation first encountered in
        # the favorable direction. Limit that comparison to two resting
        # barriers; marketable trailing submission is not modeled here.
        activation = self._price(price) if price is not None else None
        if points is not None and (activation is None or version != 5):
            n=_number(points,"trailing activation ticks",zero=True)
            if n % 1:
                raise PineBrokerError("trailing activation must use whole ticks")
            relative = self._price(p.price+p.direction*n*ticks)
            if activation is None:
                activation = relative
            elif (relative-activation)*p.direction < 0:
                activation = relative
        if (activation-self._mark)*p.direction<=0:
            raise PineBrokerError("marketable trailing activation is unsupported")
        delta*=ticks
        if activation-p.direction*delta<=0:
            raise PineBrokerError("trailing stop is outside the positive price grid")
        self._trailing=TrailingExit(name,source,q,self._index,activation,delta)
        return True

    @staticmethod
    def _trail_path(trail,direction,points):
        best=trail.best
        previous=None
        for point in points:
            if point == previous:
                continue
            if best is None:
                if (point-trail.activation)*direction>=0:
                    best=point
            elif (point-(best-direction*trail.offset))*direction<=0:
                if previous is None:
                    return None, (point, "open")
                return None, (best-direction*trail.offset, "intrabar")
            elif (point-best)*direction>0:
                best=point
            previous=point
        return trail if best == trail.best else replace(trail,best=best), None

    def _match_trailing(self,index,opening,high,low,closing):
        trail,p=self._trailing,self._position
        if p is None or p.id!=trail.from_entry or p.quantity<trail.quantity:
            raise PineBrokerError("trailing exit lost its reserved position")
        if index<=trail.submitted_bar:
            return None
        try:
            bar=HistoricalBar(index,opening,high,low,closing)
        except PriceOrderError as err:
            raise PineBrokerError(str(err)) from err
        o,h,l,c=map(self._price,(bar.open,bar.high,bar.low,bar.close))
        up,down=h-o,o-l
        path=(o,h,l,c) if up<=down else (o,l,h,c)
        next_trail,fill=self._trail_path(trail,p.direction,path)
        if up==down and h!=l and (next_trail,fill)!=self._trail_path(trail,p.direction,(o,l,h,c)):
            raise PineBrokerError("equidistant OHLC extremes imply different trailing exit outcomes")
        self._trailing=next_trail
        if fill is None:
            return None
        price,phase=fill
        price-=p.direction*self.config.slippage_ticks*self.config.tick_size
        if price<=0:
            raise PineBrokerError("slippage makes trailing fill price nonpositive")
        order=MarketOrder(trail.id,"exit_trailing",-p.direction,trail.quantity,trail.submitted_bar)
        return self._apply_fill(order,index,price,phase)

    def _match_reserved_exits(self,index,opening,high,low,closing):
        first = self._bracket
        second = self._secondary_bracket[0]
        p = self._position
        if (p is None or first is None or first.from_entry != p.id or second.from_entry != p.id
                or first.quantity + second.quantity > p.quantity):
            raise PineBrokerError("invalid reserved exit state")
        if index <= first.submitted_bar:
            return None
        try:
            b = HistoricalBar(index,opening,high,low,closing)
        except PriceOrderError as err:
            raise PineBrokerError(str(err)) from err
        o,h,l,c = (self._price(v) for v in (b.open,b.high,b.low,b.close))
        direction = p.direction
        # Compute the complete ordered plan before touching the ledger.
        # There is deliberately no guessed opening-gap or same-tick policy.
        legs = tuple((order,kind,level,direction*orientation)
                     for order in (first,second)
                     for kind,level,orientation in (("stop",order.stop,-1),("limit",order.limit,1))
                     if level is not None)
        if any((o-level)*orientation >= 0 for _,_,level,orientation in legs):
            raise PineBrokerError("opening-price eligibility for paired exit reservations is unsupported")

        def plan(points):
            settled = set()
            result = []
            for start,end in zip(points, points[1:]):
                if end == start:
                    continue
                move = 1 if end > start else -1
                crossed = sorted(
                    (leg for leg in legs if leg[0].id not in settled and leg[3] == move
                     and (leg[2]-start)*move > 0 and (end-leg[2])*move >= 0),
                    key=lambda leg: leg[2]*move,
                )
                for order,kind,level,_ in crossed:
                    if order.id not in settled:
                        result.append((order,kind,level))
                        settled.add(order.id)
            return result

        if h-o < o-l:
            execution = plan((o,h,l,c))
        elif h-o > o-l:
            execution = plan((o,l,h,c))
        else:
            execution = plan((o,h,l,c))
            if execution != plan((o,l,h,c)):
                raise PineBrokerError("equidistant path gives different reserved exit outcomes")
        settled = set()
        last = None
        for order,kind,level in execution:
            price = level - direction*self.config.slippage_ticks*self.config.tick_size if kind == "stop" else level
            if price <= 0:
                raise PineBrokerError("slippage makes reserved stop fill price nonpositive")
            market = MarketOrder(order.id,"exit_"+kind,-direction,order.quantity,order.submitted_bar)
            last = self._apply_fill(market,index,price,"intrabar")
            settled.add(order.id)
        if settled:
            self._bracket = next((order for order in (first,second) if order.id not in settled),None)
            self._secondary_bracket = None
        return last

    def _match_bracket(self,index,opening,high,low,closing):
        from pine_price_orders import HistoricalBar, PricePolicy, PriceOrder, PriceOrderError, match_price_order
        b=self._bracket
        pyramid = self.config.pyramiding > 1
        p = (next((lot for lot in self._lots if lot.id == b.from_entry), None)
             if pyramid else self._position)
        if p is None or p.id!=b.from_entry:
            self._bracket=None
            return None
        if index<=b.submitted_bar:
            return None
        try:
            bar=HistoricalBar(index,opening,high,low,closing)
            policy=PricePolicy(self.config.tick_size,self.config.slippage_ticks,
                               self.config.limit_verification_ticks)
            matched=[]
            for kind,level in (("stop",b.stop),("limit",b.limit)):
                if level is None:
                    continue
                o=PriceOrder(b.id,b.side,kind,min(p.quantity,b.quantity),b.submitted_bar,**{kind:level})
                result=match_price_order(o,bar,policy)
                if result.events:
                    matched.append((kind,result.events[0]))
        except PriceOrderError as err:
            raise PineBrokerError(str(err)) from err
        if not matched:
            return None
        if len(matched)>1:
            opened=[x for x in matched if x[1].phase=="open"]
            if len(opened)>1:
                raise PineBrokerError("two bracket legs at the same opening tick are ambiguous")
            if opened:
                matched=opened
            else:
                up,down=bar.high-bar.open,bar.open-bar.low
                if up==down:
                    raise PineBrokerError("equidistant path gives different exit legs")
                first=("limit" if up<down else "stop") if b.side=="sell" else ("stop" if up<down else "limit")
                matched=[x for x in matched if x[0]==first]
        kind,event=matched[0]
        order=MarketOrder(b.id,"exit_"+kind,-p.direction,event.quantity,b.submitted_bar)
        self._bracket=None
        if pyramid:
            return self._apply_lot_fill(order,index,event.price,event.phase,target_id=b.from_entry)
        return self._apply_fill(order,index,event.price,event.phase)

    def cancel(self, id):
        self._require_eval()
        name = _order_id(id)
        changed = self._oca_orders.pop(name, None) is not None
        if self._trailing is not None and self._trailing.id == name:
            self._trailing = None
            changed = True
        if self._pending is not None and name == self._pending.id:
            self._pending = None
            changed=True
        if self._price_entry is not None and name == self._price_entry.id:
            self._price_entry = None
            changed = True
        if self._secondary_bracket is not None:
            second,requested = self._secondary_bracket
            if name in (self._bracket.id,second.id):
                if self._index != self._bracket.submitted_bar:
                    raise PineBrokerError("later-bar cancellation for paired exit reservations is unsupported")
                if name == self._bracket.id:
                    # Canceling the earlier order before submission settles
                    # releases capacity for the second order's original size.
                    self._bracket = replace(second,quantity=min(requested,self._position.quantity))
                self._secondary_bracket = None
                return True
        if self._bracket is not None and name == self._bracket.id:
            self._bracket=None
            changed=True
        return changed

    def cancel_all(self):
        self._require_eval()
        had_pending = bool(self.pending_orders)
        self._oca_orders.clear()
        self._trailing=None
        self._pending = None
        self._bracket=None
        self._secondary_bracket=None
        self._price_entry=None
        return had_pending

    def _execute_pending(self, index, price, phase):
        order = self._pending
        if order is None:
            return None
        slipped = price + self.config.tick_size * self.config.slippage_ticks * order.direction
        if slipped <= 0:
            raise PineBrokerError("slippage makes fill price nonpositive")
        if order.action=="entry" and self.config.margin is not None:
            current=self.config.margin
            if self._position is not None:
                raise PineBrokerError("margin-funded reversal is not modeled")
            if Fraction(order.quantity)%Fraction(current.minimum_contract):
                raise PineBrokerError("entry quantity is not on the contract grid")
            assess=state(current,side=order.direction,quantity=order.quantity,entry=slipped,
                         point_value=self.config.point_value,tick=self.config.tick_size,mark=slipped,
                         cash=self.config.initial_capital+self.netprofit)
            if assess.percent and assess.available < 0:
                self._pending=None
                if self._bracket is not None and self._bracket.from_entry==order.id:
                    self._bracket=None
                return None
        result=(self._apply_lot_fill(order,index,slipped,phase) if self.config.pyramiding > 1
                else self._apply_fill(order,index,slipped,phase))
        self._pending=None
        if self._bracket is not None and (self._position is None or self._position.id!=self._bracket.from_entry):
            self._bracket=None
        return result

    def _apply_lot_fill(self,order,index,price,phase,*,target_id=None):
        lots,closed=list(self._lots),[]
        fee_per_unit=price*self.config.point_value*self.config.commission_percent/D(100)
        fee=order.quantity*fee_per_unit
        if order.action == "entry":
            if (len(lots) >= self.config.pyramiding or
                    lots and order.direction != lots[0].direction):
                raise PineBrokerError("invalid pyramid admission at fill")
            lots.append(_Position(order.id,order.direction,order.quantity,price,index,fee))
        elif order.action in ("close","close_all") or (target_id is not None and
                                                         order.action in ("exit_stop","exit_limit")):
            remaining=order.quantity
            only_id=(target_id if target_id is not None else
                     order.id if self.config.close_entries_rule=="ANY" and order.action=="close"
                     else None)
            available=sum(lot.quantity for lot in lots if only_id is None or lot.id==only_id)
            if not lots or order.direction==lots[0].direction or remaining>available:
                raise PineBrokerError("invalid pyramid close size")
            while remaining:
                slot=0 if only_id is None else next(i for i,lot in enumerate(lots) if lot.id==only_id)
                lot=lots[slot]
                quantity=min(lot.quantity,remaining)
                complete=quantity == lot.quantity
                entry_fee=lot.entry_fee if complete else lot.entry_fee*quantity/lot.quantity
                exit_fee=fee_per_unit*quantity
                gross=(price-lot.price)*lot.direction*quantity*self.config.point_value
                net=gross-entry_fee-exit_fee
                closed.append(ClosedTrade(lot.id,"long" if lot.direction>0 else "short",
                                           quantity,lot.bar,index,lot.price,price,gross,
                                           entry_fee,exit_fee,net,order.id,order.action))
                if complete:
                    lots.pop(slot)
                else:
                    lots[slot]=replace(lot,quantity=lot.quantity-quantity,entry_fee=lot.entry_fee-entry_fee)
                remaining-=quantity
        else:
            raise PineBrokerError("unknown market-only pyramid order")
        aggregate=None
        if lots:
            size=sum(lot.quantity for lot in lots)
            average=sum(lot.quantity*lot.price for lot in lots)/size
            aggregate=_Position(lots[0].id,lots[0].direction,size,average,lots[0].bar,
                                sum(lot.entry_fee for lot in lots))
        fill=Fill(order.id,order.action,order.submitted_bar,index,phase,
                  "buy" if order.direction>0 else "sell",order.quantity,price,fee)
        self._position,self._lots=aggregate,tuple(lots)
        self._closed.extend(closed)
        self._net+=sum((trade.net_profit for trade in closed),D(0))
        self._fills.append(fill)
        self._paid_fees+=fee
        return fill

    def _apply_fill(self,order,index,slipped,phase):
        p=self._position
        if order.action in ("entry", "order_entry"):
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
                                old_qty, p.bar, index, p.price, slipped, gross, entry_alloc, close_fee, net,
                                order.id, order.action))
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
        return result
