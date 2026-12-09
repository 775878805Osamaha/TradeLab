"""Deterministic scalar Pine v6 execution subset; no chart or broker side effects."""
from __future__ import annotations

from collections import deque
from dataclasses import dataclass
import math
import operator

from pine_frontend import PineError, compile_pine


@dataclass(frozen=True)
class Bar:
    time: int
    time_close: int
    open: float
    high: float
    low: float
    close: float
    volume: float


@dataclass(frozen=True)
class TickOutput:
    bar_index: int
    confirmed: bool
    plots: tuple[tuple[str, int | float | None], ...]
    logs: tuple[str, ...]


def number(value):
    if type(value) not in (int, float):
        return False
    if type(value) is int:
        return -(2**63) <= value < 2**63
    return math.isfinite(value)


def boolean(value, t):
    if type(value) is not bool:
        raise t.error("expected bool; v6 does not coerce numbers to conditions")
    return value


ARITHMETIC = {"+": operator.add, "-": operator.sub, "*": operator.mul, "/": operator.truediv,
              "%": lambda a, b: a % b if type(a) is int and type(b) is int else math.fmod(a, b)}
COMPARE = {"==": operator.eq, "!=": operator.ne, "<": operator.lt, "<=": operator.le,
           ">": operator.gt, ">=": operator.ge}


def binary(op, a, b, t):
    if op in COMPARE:
        # This subset intentionally accepts comparisons involving na only via na().
        if a is None or b is None:
            raise t.error("compare missing values using na()")
        if not (number(a) and number(b) or type(a) is type(b) and type(a) in (bool, str) and op in {"==", "!="}):
            raise t.error("unsupported comparison operand types")
        return COMPARE[op](a, b)
    if a is None or b is None:
        if all(x is None or number(x) for x in (a, b)):
            return None
        raise t.error("unsupported arithmetic operand types")
    if op == "+" and type(a) is type(b) is str:
        if len(a) + len(b) > 4096:
            raise t.error("string exceeds 4096 characters")
        return a + b
    if not number(a) or not number(b):
        raise t.error("expected numeric operands")
    if op in {"/", "%"} and b == 0:
        return None
    result = ARITHMETIC[op](a, b)
    if not number(result):
        raise t.error("numeric result is outside supported range")
    return result


class PineRuntime:
    """Coordinates historical bars and caller supplied realtime updates.

    An open realtime bar is provisional, one close commits per timestamp. A
    failed evaluation never changes the runtime. Values are scalar, so shallow
    snapshots suffice; object semantics are deliberately not implemented.
    """
    def __init__(self, source):
        self.program = compile_pine(source)
        self.history = {}
        self.persistent = {}
        self.intrabar = {}
        self.types = {}
        self.pending = None
        self.last_close = None
        self.count = 0
        self._depth = {}
        def collect(e):
            if e.tag == "history":
                name, offset = e.value
                self._depth[name] = max(self._depth.get(name, 0), offset)
            for arg in e.args:
                collect(arg)
        for s in self.program.statements:
            collect(s.expr)

    def step(self, bar, *, mode="historical", confirmed=True):
        if mode not in {"historical", "replay", "realtime"} or type(confirmed) is not bool:
            raise PineError("invalid execution mode or confirmed flag")
        if mode != "realtime" and not confirmed:
            raise PineError("historical/replay inputs must be closed")
        if not isinstance(bar, Bar) or not (type(bar.time) is type(bar.time_close) is int
                and 0 <= bar.time < bar.time_close < 2**63
                and all(number(x) for x in (bar.open, bar.high, bar.low, bar.close, bar.volume))
                and bar.low <= min(bar.open, bar.close) <= max(bar.open, bar.close) <= bar.high
                and bar.volume >= 0):
            raise PineError("invalid OHLCV or timestamp")
        if self.last_close is not None and bar.time < self.last_close:
            raise PineError("overlapping or already committed bar")
        if self.pending is not None:
            prior = self.pending
            if (mode != "realtime" or bar.time != prior.time or bar.time_close != prior.time_close
                    or bar.open != prior.open or bar.high < prior.high or bar.low > prior.low
                    or bar.volume < prior.volume):
                raise PineError("invalid update of the still-open realtime bar")
        live = mode == "realtime"
        current = dict(open=bar.open, high=bar.high, low=bar.low, close=bar.close,
                       volume=bar.volume, time=bar.time, time_close=bar.time_close, bar_index=self.count)
        current.update({"barstate.isfirst": self.count == 0,
                        "barstate.isnew": not live or self.pending is None,
                        "barstate.isconfirmed": confirmed, "barstate.ishistory": not live,
                        "barstate.isrealtime": live})
        persistent = self.persistent.copy()
        intrabar = self.intrabar.copy()
        types = self.types.copy()
        plots, logs = [], []

        def evaluate(e):
            t = e.token
            if e.tag == "lit":
                return e.value
            if e.tag == "number":
                try:
                    value = int(e.value) if e.value.isdigit() else float(e.value)
                except ValueError as ex:
                    raise t.error("invalid number") from ex
                if not number(value):
                    raise t.error("numeric literal is outside supported range")
                return value
            if e.tag == "name":
                return current[e.value]
            if e.tag == "history":
                name, offset = e.value
                if offset == 0:
                    return current[name]
                series = self.history.get(name, ())
                if len(series) >= offset:
                    return series[-offset]
                return False if type(current[name]) is bool else None
            if e.tag == "choice":
                test, yes, no = e.args
                return evaluate(yes if boolean(evaluate(test), t) else no)
            if e.tag == "unary":
                v = evaluate(e.args[0])
                if e.value == "not":
                    return not boolean(v, t)
                if v is None or number(v):
                    return binary(e.value, 0, v, t)
                raise t.error("expected numeric operand")
            if e.tag == "binary":
                a = evaluate(e.args[0])
                if e.value == "and":
                    return boolean(a, t) and boolean(evaluate(e.args[1]), t)
                if e.value == "or":
                    return boolean(a, t) or boolean(evaluate(e.args[1]), t)
                return binary(e.value, a, evaluate(e.args[1]), t)
            v = tuple(map(evaluate, e.args))
            name = e.value
            if name == "plot":
                if ((v[0] is not None and not number(v[0]))
                        or len(v) == 2 and type(v[1]) is not str):
                    raise t.error("plot accepts a numeric series and an optional string title")
                plots.append((v[1] if len(v) == 2 else "Plot", v[0]))
            elif name == "log.info":
                if type(v[0]) is not str:
                    raise t.error("log.info accepts one string")
                logs.append(v[0])
            elif name == "na":
                return v[0] is None
            elif name == "nz":
                if not all(x is None or number(x) for x in v):
                    raise t.error("nz accepts numeric values only in this subset")
                return v[0] if v[0] is not None else (0 if len(v) == 1 else v[1])
            elif name in {"math.abs", "math.min", "math.max"}:
                if not all(x is None or number(x) for x in v):
                    raise t.error("math functions accept numeric values in this subset")
                if None in v:
                    return None
                result = {"math.abs": abs, "math.min": min, "math.max": max}[name](*v)
                if not number(result):
                    raise t.error("math result is outside supported range")
                return result
            else:
                raise t.error("unreachable unsupported call")

        modes = {}
        for s in self.program.statements:
            if s.name is None:
                if s.expr.value != "indicator":
                    evaluate(s.expr)
                continue
            key = s.name
            if s.mode in {"=", "var", "varip", "const"}:
                modes[key] = s.mode
                bank = persistent if s.mode == "var" else intrabar
                value = bank[key] if s.mode in {"var", "varip"} and key in bank else evaluate(s.expr)
            else:
                value = evaluate(s.expr)
                if s.mode != ":=":
                    value = binary(s.mode[0], current[key], value, s.token)
            dtype = types.get(key) or s.dtype
            if dtype is None:
                if value is None:
                    raise s.token.error("declaration starts with na; specify a scalar type")
                dtype = {int: "int", float: "float", bool: "bool", str: "string"}[type(value)]
            okay = (dtype == "float" and number(value)
                    or type(value) is {"int": int, "float": float, "bool": bool, "string": str}[dtype]
                    or value is None and dtype != "bool")
            if not okay:
                raise s.token.error(f"value does not match scalar type {dtype}")
            if value is not None and dtype == "float":
                value = float(value)
            current[key], types[key] = value, dtype
            if modes[key] == "var":
                persistent[key] = value
            if modes[key] == "varip":
                intrabar[key] = value
        if confirmed:
            for name, incoming in current.items():
                depth = self._depth.get(name, 0)
                if depth:
                    self.history.setdefault(name, deque(maxlen=depth)).append(incoming)
            self.persistent, self.last_close, self.pending = persistent, bar.time_close, None
            self.count += 1
        else:
            self.pending = bar
        self.intrabar, self.types = intrabar, types
        return TickOutput(self.count - int(confirmed), confirmed, tuple(plots), tuple(logs))
