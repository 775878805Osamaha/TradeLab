"""Deterministic scalar Pine v6 execution subset; no chart or broker side effects."""
from __future__ import annotations

from collections import deque
from copy import deepcopy
from dataclasses import dataclass
import math
import operator

from pine_frontend import PineError, compile_pine
from pine_ta import TACall
from pine_collections import PineArray, PineCollectionError, ARRAY_FACTORIES, construct_array, dispatch_array



@dataclass(frozen=True)
class Bar:
    time: int
    time_close: int
    open: float
    high: float
    low: float
    close: float
    volume: float

@dataclass(eq=False)
class PineObject:
    kind: str
    fields: dict


def ref_type(value):
    return value.kind if isinstance(value, PineObject) else None


def object_ids(values):
    seen = set()
    todo = [(v,0) for v in values]
    cells = 0
    while todo:
        value, depth = todo.pop()
        if not isinstance(value,(PineObject,PineArray)) or id(value) in seen:
            continue
        if depth > 32:
            raise PineError("persistent object graph exceeds depth 32")
        seen.add(id(value))
        children = value.fields.values() if isinstance(value,PineObject) else value.values
        cells += len(children)
        if cells > 100_000:
            raise PineError("persistent object graph exceeds 100000 cells")
        todo.extend((v,depth+1) for v in children)
    return seen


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
        self.ta = {}
        self.schema = {stmt.expr.value: stmt.body for stmt in self.program.types}
        self.pending = None
        self.last_close = None
        self.count = 0
        self._depth = {}
        def collect(e):
            if e.tag == "history":
                name, offset = e.value
                self._depth[name] = max(self._depth.get(name, 0), offset)
            elif e.tag == "dynamic_history":
                self._depth[e.value] = 5000
            for arg in e.args:
                collect(arg)
        def scan(statements):
            for s in statements:
                collect(s.expr)
                scan(s.body)
                scan(s.alternative)
        scan(self.program.statements)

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
        # Local copy-on-step keeps failed updates atomic and preserves aliases
        # within each rollback bank. Mixed persistence aliases are rejected.
        persistent = deepcopy(self.persistent)
        intrabar = deepcopy(self.intrabar)
        types = self.types.copy()
        ta = deepcopy(self.ta)
        plots, logs = [], []

        def typed(value,dtype,t):
            if dtype.startswith("array<"):
                okay = value is None or isinstance(value,PineArray) and dtype == f"array<{value.element_type}>"
            elif dtype in self.schema:
                okay = value is None or ref_type(value) == dtype
            else:
                okay = (dtype == "float" and number(value)
                        or type(value) is {"int": int, "float": float, "bool": bool, "string": str}[dtype]
                        or value is None and dtype != "bool")
            if not okay:
                raise t.error(f"value does not match supported type {dtype}")
            return float(value) if value is not None and dtype == "float" else value

        def field_value(path,t):
            bits = path.split(".")
            obj = current[bits[0]]
            for part in bits[1:]:
                if not isinstance(obj,PineObject) or part not in obj.fields:
                    raise t.error(f"unknown field or invalid receiver: {path}")
                obj = obj.fields[part]
            return obj

        def instantiate(kind,args,t):
            fields=self.schema[kind]
            names=[f.name for f in fields]
            result={}
            named=False
            for i,arg in enumerate(args):
                if arg.tag=="kw":
                    named=True
                    name,expr=arg.value,arg.args[0]
                elif i<len(names) and not named:
                    name,expr=names[i],arg
                else:
                    raise t.error("invalid positional object constructor argument")
                if name not in names or name in result:
                    raise t.error(f"unknown or duplicate constructor field: {name}")
                result[name]=evaluate(expr)
            return PineObject(kind,{f.name:typed(result[f.name] if f.name in result else evaluate(f.expr),
                                                  f.dtype,f.token) for f in fields})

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
                return current[e.value] if e.value in current else field_value(e.value,t)
            if e.tag in {"history", "dynamic_history"}:
                if e.tag == "history":
                    name, offset = e.value
                else:
                    name, offset = e.value, evaluate(e.args[0])
                    if type(offset) is not int or not 0 <= offset <= 5000:
                        raise t.error("history offset must be an int in [0, 5000]")
                if isinstance(current[name], (PineArray,PineObject)) or types.get(name,"").startswith("array<") or types.get(name) in self.schema:
                    raise t.error("history of collection IDs is not implemented")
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
            if e.tag == "call" and e.value.endswith(".new") and e.value[:-4] in self.schema:
                return instantiate(e.value[:-4],e.args,t)
            if e.tag == "array_ctor":
                options = {}
                positions = ("size","initial_value")
                for i,arg in enumerate(e.args):
                    if arg.tag == "kw":
                        key, expression = arg.value, arg.args[0]
                    elif i < 2 and not any(a.tag == "kw" for a in e.args[:i]):
                        key, expression = positions[i],arg
                    else:
                        raise t.error("unexpected positional array constructor argument")
                    if key not in positions or key in options:
                        raise t.error(f"invalid or duplicate array constructor argument: {key}")
                    options[key] = evaluate(expression)
                v = (() if not options else
                    (options.get("size",0), options["initial_value"]) if "initial_value" in options
                    else (options["size"],))
            else:
                v = tuple(map(evaluate, e.args))
            name = e.value
            if e.tag == "call" and name.startswith("ta."):
                fn = name[3:]
                key = (t.line,t.column)
                if key not in ta:
                    ta[key] = TACall(fn)
                if fn == "atr" and len(v) == 1:
                    v = (bar.high,bar.low,bar.close,*v)
                elif fn in {"highest","highestbars","lowest","lowestbars"} and len(v) == 1:
                    v = (bar.high if fn.startswith("highest") else bar.low,*v)
                elif fn in {"pivothigh","pivotlow"} and len(v) == 2:
                    v = (bar.high if fn == "pivothigh" else bar.low,*v)
                try:
                    return ta[key].update(*v)
                except (ValueError, OverflowError) as error:
                    raise t.error(str(error)) from error
            try:
                if e.tag == "array_ctor":
                    if v and type(v[0]) is int and v[0] > 10000:
                        raise t.error("runtime array allocation exceeds 10000 elements")
                    return construct_array("new", name, *v, reference_type=ref_type)
                if name.startswith("array."):
                    method = name[6:]
                    if method in ARRAY_FACTORIES:
                        if method != "from" and v and type(v[0]) is int and v[0] > 10000:
                            raise t.error("runtime array allocation exceeds 10000 elements")
                        return construct_array(method, None, *v, reference_type=ref_type)
                    if not v:
                        raise t.error("array call needs its receiver")
                    return dispatch_array(method, v[0], *v[1:])
                if "." in name:
                    receiver, method = name.rsplit(".",1)
                    if receiver.split(".",1)[0] in current:
                        obj=field_value(receiver,t)
                        if isinstance(obj,PineObject) and method=="copy" and not v:
                            return PineObject(obj.kind,dict(obj.fields))
                        return dispatch_array(method, obj, *v)
            except PineCollectionError as error:
                raise t.error(str(error)) from error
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
        remaining = 10000
        def spend(stmt):
            nonlocal remaining
            remaining -= 1
            if remaining < 0:
                raise stmt.token.error("execution exceeds per-update statement budget")

        def assignment(s):
            key = s.name
            if "." in key:
                base,field=key.rsplit(".",1)
                obj=field_value(base,s.token)
                if not isinstance(obj,PineObject) or field not in obj.fields:
                    raise s.token.error("invalid field update")
                value=evaluate(s.expr)
                if s.mode!=":=":
                    value=binary(s.mode[0],obj.fields[field],value,s.token)
                spec=next(f for f in self.schema[obj.kind] if f.name==field)
                obj.fields[field]=typed(value,spec.dtype,s.token)
                return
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
                if value is None and s.expr.tag == "call" and s.expr.value.startswith("ta."):
                    target = s.expr.value
                    if target != "ta.change":
                        dtype = "int" if target.endswith("bars") else "float"
                if value is None and dtype is None:
                    raise s.token.error("declaration starts with na; specify a scalar or array type")
                if isinstance(value,PineArray):
                    dtype = f"array<{value.element_type}>"
                elif isinstance(value,PineObject):
                    dtype = value.kind
                elif dtype is None:
                    dtype = {int: "int", float: "float", bool: "bool", str: "string"}[type(value)]
            if modes[key] == "const" and (dtype.startswith("array<") or dtype in self.schema):
                raise s.token.error("const reference bindings are not implemented")
            if modes[key] == "varip" and dtype in self.schema:
                raise s.token.error("varip object fields are not implemented")
            value = typed(value,dtype,s.token)
            current[key], types[key] = value, dtype
            if modes[key] == "var":
                persistent[key] = value
            if modes[key] == "varip":
                intrabar[key] = value

        def block(statements, local=False):
            names = set(current) if local else None
            try:
                for stmt in statements:
                    spend(stmt)
                    if stmt.mode == "type":
                        continue
                    if stmt.mode in {"break", "continue"}:
                        return stmt.mode
                    if stmt.mode == "if":
                        branch = stmt.body if boolean(evaluate(stmt.expr),stmt.token) else stmt.alternative
                        signal = block(branch, True)
                        if signal:
                            return signal
                    elif stmt.mode == "while":
                        while boolean(evaluate(stmt.expr),stmt.token):
                            spend(stmt)
                            if block(stmt.body, True) == "break":
                                break
                    elif stmt.mode == "for" and stmt.expr.tag == "for_in":
                        source = evaluate(stmt.expr.args[0])
                        if not isinstance(source,PineArray):
                            raise stmt.token.error("for-in expects an array ID")
                        keys = stmt.expr.value
                        size = len(source)
                        try:
                            for i in range(size):
                                spend(stmt)
                                current[keys[-1]] = source[i]
                                if len(keys) == 2:
                                    current[keys[0]] = i
                                signal = block(stmt.body, True)
                                if len(source) != size:
                                    raise stmt.token.error("resizing during for-in is not implemented")
                                if signal == "break":
                                    break
                        finally:
                            for key in keys:
                                current.pop(key,None)
                    elif stmt.mode == "for":
                        start, end, step = map(evaluate,stmt.expr.args)
                        if not all(type(n) is int for n in (start,end,step)) or step <= 0:
                            raise stmt.token.error("for requires integer bounds and a positive step")
                        direction = 1 if start <= end else -1
                        key = stmt.expr.value
                        current[key] = start
                        try:
                            while direction * (current[key]-end) <= 0:
                                spend(stmt)
                                if block(stmt.body, True) == "break":
                                    break
                                candidate = current[key] + direction * step
                                if not number(candidate):
                                    raise stmt.token.error("loop index out of supported range")
                                current[key] = candidate
                                end = evaluate(stmt.expr.args[1])
                                if type(end) is not int:
                                    raise stmt.token.error("for bound must remain integer")
                        finally:
                            current.pop(key,None)
                    elif stmt.name is not None:
                        assignment(stmt)
                    elif stmt.expr.value != "indicator":
                        evaluate(stmt.expr)
            finally:
                if names is not None:
                    for key in current.keys()-names:
                        current.pop(key)
                        types.pop(key,None)
                        modes.pop(key,None)
        block(self.program.statements)
        if object_ids(persistent.values()) & object_ids(intrabar.values()):
            raise PineError("sharing a reference across var and varip is not implemented")
        if any(isinstance(item,PineObject) for value in intrabar.values()
               if isinstance(value,PineArray) for item in value.values):
            raise PineError("varip arrays of objects are not implemented")
        if confirmed:
            for name, incoming in current.items():
                depth = self._depth.get(name, 0)
                if depth and not isinstance(incoming,(PineArray,PineObject)):
                    self.history.setdefault(name, deque(maxlen=depth)).append(incoming)
            self.persistent, self.last_close, self.pending = persistent, bar.time_close, None
            self.ta = ta
            self.count += 1
        else:
            self.pending = bar
        self.intrabar, self.types = intrabar, types
        return TickOutput(self.count - int(confirmed), confirmed, tuple(plots), tuple(logs))
