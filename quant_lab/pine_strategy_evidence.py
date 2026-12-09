"""Fail-closed comparison of private, independently captured Pine strategy tapes.

A window filters observations, never initializes the strategy. The state origin,
venue feeds, inputs and broker properties must agree before comparing outcomes.
No download, order routing, or mutation of reference files.
"""
from __future__ import annotations

from dataclasses import dataclass
from decimal import Decimal, InvalidOperation, localcontext
import re
from typing import Iterable, Mapping

_SHA = re.compile(r"[0-9a-f]{64}")
_PROPERTIES = frozenset({
    "initial_capital", "currency", "default_qty_type", "default_qty_value", "pyramiding",
    "commission_type", "commission_value", "slippage", "margin_long", "margin_short",
    "process_orders_on_close", "calc_on_every_tick", "calc_on_order_fills",
    "use_bar_magnifier", "backtest_fill_limits_assumption", "fill_orders_on_standard_ohlc",
})
_CLOSED = frozenset({"entry_time", "exit_time", "entry_id", "exit_id", "size", "entry_price", "exit_price",
                     "commission", "profit"})
_OPEN = frozenset({"entry_time", "entry_id", "size", "entry_price", "commission", "profit"})
_STATE = frozenset({"time_close", "closed_count", "open_count", "position_size", "position_avg_price",
                    "netprofit", "openprofit", "equity"})
_ALLOWED = {"bar": _STATE, "closed": _CLOSED, "open": _OPEN}
_OPTIONAL = {
    "bar": frozenset({"buy", "sell", "entry_condition", "exit_condition", "requested_entry",
                      "raw_stop", "effective_stop", "target", "drawdown"}),
    "closed": frozenset({"exit_reason", "stop_fill"}), "open": frozenset(),
}
_NUMERIC = frozenset({
    "position_size", "position_avg_price", "netprofit", "openprofit", "equity", "requested_entry",
    "raw_stop", "effective_stop", "target", "drawdown", "size", "entry_price", "exit_price",
    "commission", "profit", "stop_fill",
})
_INT = frozenset({"time_close", "entry_time", "exit_time", "closed_count", "open_count"})
_FLAG = frozenset({"buy", "sell", "entry_condition", "exit_condition"})
_UNKNOWN = {"", "unknown", "unverified"}


def _timestamp(value):
    return type(value) is int and value >= 0


def _numeric(value):
    if type(value) not in (str, float, int, Decimal) or len(str(value)) > 96:
        raise ValueError("non-decimal evidence value")
    try:
        out = Decimal(str(value))
    except InvalidOperation as exc:
        raise ValueError("non-decimal evidence value") from exc
    if not out.is_finite() or (out and abs(out.adjusted()) > 30):
        raise ValueError("non-finite or unbounded evidence value")
    return out


def _identified(value):
    return value is not None and not (isinstance(value, str) and value.strip().lower() in _UNKNOWN)


@dataclass(frozen=True)
class RunIdentity:
    """Inputs/properties are effective settings, not guesses from source defaults.

    The feed hashes identify the same normalized tapes in both independent runs.
    A raw native export hash belongs in provenance, not in these equality keys.
    """
    source_sha256: str
    chart_symbol: str
    chart_timeframe: str
    chart_type: str
    session: str
    exchange_timezone: str
    chart_timezone: str
    tick_size: str
    point_value: str
    inputs: Mapping[str, object]
    properties: Mapping[str, object]
    feeds: Mapping[str, str]
    state_origin_ms: int
    execution_mode: str
    bar_evaluation_phase: str

    def __post_init__(self):
        from types import MappingProxyType
        for name in ("inputs", "properties", "feeds"):
            mapping = dict(getattr(self, name))
            if any(not isinstance(k, str) or not k for k in mapping):
                raise ValueError(f"invalid {name} key")
            object.__setattr__(self, name, MappingProxyType(mapping))

    def missing(self):
        required = ("chart_symbol", "chart_timeframe", "chart_type", "session", "exchange_timezone", "chart_timezone")
        result = [k for k in required if not _identified(getattr(self, k))]
        if not isinstance(self.source_sha256, str) or not _SHA.fullmatch(self.source_sha256):
            result.append("source_sha256")
        for k in ("tick_size", "point_value"):
            try:
                if _numeric(getattr(self, k)) <= 0:
                    result.append(k)
            except ValueError:
                result.append(k)
        if not _timestamp(self.state_origin_ms):
            result.append("state_origin_ms")
        if self.execution_mode not in {"historical", "replay", "realtime"}:
            result.append("execution_mode")
        if self.bar_evaluation_phase not in {"script_evaluation", "post_fill"}:
            result.append("bar_evaluation_phase")
        if not self.feeds or any(not isinstance(v, str) or not _SHA.fullmatch(v) for v in self.feeds.values()):
            result.append("feeds")
        result.extend(f"properties.{key}" for key in sorted(_PROPERTIES)
                      if not _identified(self.properties.get(key)))
        result.extend(f"inputs.{k}" for k, v in sorted(self.inputs.items()) if v is None)
        return tuple(result)


@dataclass(frozen=True)
class Observation:
    """timestamp_ms is the chart bar open when the observation was logged.

    Use a stable ordinal within the same bar/kind; two closes in one bar are
    separate observations. Pine entry_time/exit_time stay as emitted, not
    synthesized from the log's own timestamp or from nominal bar duration.
    """
    timestamp_ms: int
    kind: str
    ordinal: int
    fields: Mapping[str, object]

    def __post_init__(self):
        from types import MappingProxyType
        if (not _timestamp(self.timestamp_ms) or self.kind not in _ALLOWED
                or not _timestamp(self.ordinal) or (self.kind == "bar" and self.ordinal)):
            raise ValueError("invalid observation key")
        fs = dict(self.fields)
        if not _ALLOWED[self.kind] <= fs.keys() <= _ALLOWED[self.kind] | _OPTIONAL[self.kind]:
            raise ValueError(f"invalid observation schema: {self.kind}")
        for name, value in fs.items():
            if name in _INT and not _timestamp(value):
                raise ValueError(f"invalid {name}")
            if name in _FLAG and type(value) is not bool:
                raise ValueError(f"invalid {name}")
            if name in _NUMERIC and value is not None:
                fs[name] = _numeric(value)
            if name not in _NUMERIC | _INT | _FLAG and (not isinstance(value, str) or not value):
                raise ValueError(f"invalid {name}")
            if value is None and name not in {"position_avg_price", "requested_entry", "raw_stop",
                                              "effective_stop", "target", "stop_fill"}:
                raise ValueError(f"missing required field: {name}")
        if self.kind == "bar" and fs["time_close"] <= self.timestamp_ms:
            raise ValueError("bar close must follow open")
        if self.kind in ("closed", "open") and not fs["size"]:
            raise ValueError("trade size cannot be zero")
        if self.kind == "closed" and fs["exit_time"] < fs["entry_time"]:
            raise ValueError("trade exit precedes entry")
        object.__setattr__(self, "fields", MappingProxyType(fs))

    @property
    def key(self):
        return self.timestamp_ms, ("bar", "closed", "open").index(self.kind), self.ordinal


@dataclass(frozen=True)
class Difference:
    key: tuple[int, int, int] | None
    field: str
    expected: object
    actual: object


@dataclass(frozen=True)
class Comparison:
    status: str
    compared_records: int
    compared_fields: int
    first_difference: Difference | None = None


def _index(rows):
    result = {}
    for record in rows:
        if record.key in result:
            raise ValueError(f"duplicate observation {record.key}")
        result[record.key] = record
    return result


def compare(expected_identity: RunIdentity, actual_identity: RunIdentity,
            expected: Iterable[Observation], actual: Iterable[Observation], *,
            expected_chart_opens: Iterable[int], prior_closed_count: int, tolerances: Mapping[str, object] | None = None):
    for label, ident in (("reference", expected_identity), ("candidate", actual_identity)):
        missing = ident.missing()
        if missing:
            return Comparison("invalid_context", 0, 0, Difference(None, label, "verified settings", missing))
    for field in RunIdentity.__dataclass_fields__:
        left, right = getattr(expected_identity, field), getattr(actual_identity, field)
        if field in {"tick_size", "point_value"}:
            left, right = _numeric(left), _numeric(right)
        if left != right:
            return Comparison("incompatible_context", 0, 0, Difference(None, field, left, right))
    opens = tuple(expected_chart_opens)
    if (not opens or not all(_timestamp(t) for t in opens) or tuple(sorted(set(opens))) != opens
            or opens[0] < expected_identity.state_origin_ms):
        raise ValueError("expected chart opens must be a nonempty ordered independent timeline")
    if not _timestamp(prior_closed_count):
        raise ValueError("prior closed count must be independently known")
    timeline = set(opens)
    refs, runs = _index(expected), _index(actual)
    for label, tape in (("reference", refs), ("candidate", runs)):
        observed = {key[0] for key in tape if key[1] == 0}
        unexpected = {key[0] for key in tape} - timeline
        if observed != timeline or unexpected:
            wrong = min((observed ^ timeline) | unexpected)
            return Comparison("incomplete_tape", 0, 0,
                              Difference((wrong, 0, 0), label, wrong in timeline, wrong in (observed | unexpected)))
        totals = {}
        for t, kind, ordinal in tape:
            if kind:
                totals.setdefault((t, kind), set()).add(ordinal)
        prior = prior_closed_count
        for t in opens:
            state = tape[(t, 0, 0)].fields
            closed, opened = state["closed_count"], state["open_count"]
            for kind, required in ((1, closed-prior), (2, opened)):
                found = totals.get((t, kind), set())
                if required < 0 or len(found) != required or (found and max(found) != required-1):
                    return Comparison("incomplete_tape", 0, 0, Difference((t, kind, 0), label, required, len(found)))
            prior = closed
        if any(tape[(a, 0, 0)].fields["time_close"] > b for a, b in zip(opens, opens[1:])):
            raise ValueError(f"{label} contains overlapping bars")
    tol = {}
    for field, val in (tolerances or {}).items():
        if field not in _NUMERIC:
            raise ValueError("only numeric fields admit tolerances")
        tol[field] = _numeric(val)
        if tol[field] < 0:
            raise ValueError("negative tolerance")
    rows, count = 0, 0
    for key in sorted(refs.keys() | runs.keys()):
        lhs, rhs = refs.get(key), runs.get(key)
        if lhs is None or rhs is None:
            return Comparison("different", rows, count, Difference(key, "record", lhs is not None, rhs is not None))
        for field in sorted(lhs.fields.keys() | rhs.fields.keys()):
            lv, rv = lhs.fields.get(field), rhs.fields.get(field)
            equivalent = lv == rv
            if isinstance(lv, Decimal) and isinstance(rv, Decimal) and field in tol:
                with localcontext() as ctx:
                    ctx.prec = 160
                    equivalent = abs(lv - rv) <= tol[field]
            if field not in lhs.fields or field not in rhs.fields or not equivalent:
                return Comparison("different", rows, count, Difference(key, field, lv, rv))
            count += 1
        rows += 1
    return Comparison("matched_observed_fields", rows, count)


def local_observations(receipt, chart_open_by_index: Mapping[int, int], *,
                       phase="script_evaluation", extra_fields: Mapping[str, object] | None = None,
                       include_exit_reason=False):
    """Project one committed local receipt to the comparable tape schema."""
    if phase not in {"script_evaluation", "post_fill"}:
        raise ValueError("unknown observation phase")
    snapshot = receipt.evaluation if phase == "script_evaluation" else receipt.post_fill
    p = snapshot.position
    fields = dict(time_close=receipt.time_close, closed_count=snapshot.closed_count, open_count=int(p is not None),
                  position_size=p.quantity_signed if p else 0, position_avg_price=p.entry_price if p else None,
                  netprofit=snapshot.netprofit, openprofit=snapshot.openprofit, equity=snapshot.equity)
    if extra_fields:
        if fields.keys() & extra_fields.keys():
            raise ValueError("extra fields cannot override broker observations")
        fields.update(extra_fields)
    rows = [Observation(receipt.time, "bar", 0, fields)]
    for i, t in enumerate(snapshot.new_closed):
        rows.append(Observation(receipt.time, "closed", i,
                                dict(entry_time=chart_open_by_index[t.entry_bar],
                                     exit_time=chart_open_by_index[t.exit_bar],
                                     entry_id=t.entry_id, exit_id=t.exit_id,
                                     size=t.quantity if t.direction == "long" else -t.quantity,
                                     entry_price=t.entry_price, exit_price=t.exit_price,
                                     commission=t.entry_fee+t.exit_fee, profit=t.net_profit) |
                                ({"exit_reason":t.exit_reason} if include_exit_reason else {})))
    if p is not None:
        rows.append(Observation(receipt.time, "open", 0,
                                dict(entry_time=chart_open_by_index[p.entry_bar], entry_id=p.entry_id,
                                     size=p.quantity_signed, entry_price=p.entry_price,
                                     commission=p.commission, profit=p.openprofit)))
    return tuple(rows)
