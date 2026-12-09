"""Deterministic scalar Pine v6 execution subset; no chart or broker side effects."""
from __future__ import annotations

from collections import deque
from copy import deepcopy
from dataclasses import dataclass
import math
import operator

from pine_frontend import MODE_CONSTANTS, REMOTE_NAMES, PineError, compile_pine
from pine_primitives import (COLOR_CONSTANTS, INPUT_NAMES, MISSING, PineColor,
                             bind_args, call_color, call_input, call_string,
                             timeframe_seconds, parse_timestamp)
from pine_mtf import FixedTimeframeFeed, TimedValue
from pine_ta import TACall
from pine_tabular_collections import PineMap, PineMatrix, construct_map, construct_matrix, dispatch_map, dispatch_matrix
from pine_drawings import DRAWING_CONSTANTS, DRAWING_OPERATIONS, PineDrawingRef, PineDrawingError, PineDrawingStore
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
    return value.kind if isinstance(value, (PineObject,PineDrawingRef)) else "color" if isinstance(value,PineColor) else None


def object_ids(values):
    seen = set()
    todo = [(v,0) for v in values]
    cells = 0
    while todo:
        value, depth = todo.pop()
        if not isinstance(value,(PineObject,PineArray,PineMap,PineMatrix,PineDrawingRef)) or id(value) in seen:
            continue
        if depth > 32:
            raise PineError("persistent object graph exceeds depth 32")
        seen.add(id(value))
        if isinstance(value,PineObject):
            children=value.fields.values()
        elif isinstance(value,PineMap):
            children=tuple(v for _,v in value.entries)
        elif isinstance(value,PineMatrix):
            children=tuple(v for row in value.row_arrays() for v in row.values)
        elif isinstance(value,PineDrawingRef):
            children=()
        else:
            children=value.values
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
        if not (number(a) and number(b) or type(a) is type(b) and type(a) in (bool, str, PineColor) and op in {"==", "!="}):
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


def valid_bar(bar):
    return isinstance(bar,Bar) and (
        type(bar.time) is type(bar.time_close) is int and 0 <= bar.time < bar.time_close < 2**63
        and all(number(x) for x in (bar.open,bar.high,bar.low,bar.close,bar.volume))
        and bar.low <= min(bar.open,bar.close) <= max(bar.open,bar.close) <= bar.high and bar.volume>=0
    )


class PineRuntime:
    """Coordinates historical bars and caller supplied realtime updates.

    An open realtime bar is provisional, one close commits per timestamp. A
    failed evaluation never changes the runtime. Values are scalar, so shallow
    snapshots suffice; object semantics are deliberately not implemented.
    """
    def __init__(self, source, *, inputs=None, feeds=None, chart_symbol=None, chart_timeframe=None,
                 allow_future=False, chart_standard=None):
        self.program = compile_pine(source)
        self.inputs=dict(inputs or {})
        if not all(isinstance(k,str) and k for k in self.inputs):
            raise PineError("input overrides use nonempty titles or line:column keys")
        if type(allow_future) is not bool:
            raise PineError("allow_future must be bool")
        self.allow_future=allow_future
        self.chart_symbol=chart_symbol
        self.chart_timeframe=chart_timeframe
        if chart_standard is not None and type(chart_standard) is not bool:
            raise PineError("chart_standard requires bool when known")
        self.chart_meta={}
        if chart_standard is not None:
            self.chart_meta["chart.is_standard"]=chart_standard
        if chart_timeframe:
            if not isinstance(chart_timeframe,str):
                raise PineError("chart timeframe requires a Pine string")
            suffix=chart_timeframe[-1] if not chart_timeframe.isdigit() else ""
            if suffix not in ("","S","D","W","M"):
                raise PineError("unsupported chart timeframe")
            number_text=chart_timeframe[:-1] if suffix else chart_timeframe
            if number_text and not number_text.isdigit():
                raise PineError("invalid chart timeframe multiplier")
            self.chart_meta.update({"timeframe.period":chart_timeframe,
                "timeframe.isdaily":suffix=="D","timeframe.isweekly":suffix=="W",
                "timeframe.ismonthly":suffix=="M","timeframe.isminutes":suffix=="",
                "timeframe.isseconds":suffix=="S","timeframe.isintraday":suffix in ("","S"),
                "timeframe.isdwm":suffix in ("D","W","M"),
                "timeframe.multiplier":int(number_text or "1")})
        if chart_symbol:
            if not isinstance(chart_symbol,str):
                raise PineError("chart symbol requires a string")
            prefix,sep,ticker=chart_symbol.partition(":")
            self.chart_meta.update({"syminfo.tickerid":chart_symbol,"syminfo.prefix":prefix if sep else "",
                                    "syminfo.ticker":ticker if sep else prefix})
        self.feeds={}
        self.remote_series={}
        for key,bars in (feeds or {}).items():
            if (not isinstance(key,tuple) or len(key)!=2 or not isinstance(key[0],str)
                    or not key[0] or len(key[0])>128):
                raise PineError("feeds keyed by (symbol, timeframe)")
            try:
                period=timeframe_seconds(key[1])*1000
                rows=tuple(bars)
                if not rows or len(rows)>1_000_000:
                    raise ValueError("feed requires 1..1000000 closed bars")
                if any(not valid_bar(b) or b.time_close-b.time!=period for b in rows):
                    raise ValueError("feed contains malformed or wrong-interval bars")
                self.feeds[(key[0],period)] = FixedTimeframeFeed(period,tuple(TimedValue(b.time,b) for b in rows))
            except (ValueError,TypeError) as err:
                raise PineError(str(err)) from err
        self.history = {}
        self.expression_history={}
        self.persistent = {}
        self.intrabar = {}
        self.types = {}
        self.ta = {}
        self.drawings=None
        self.committed_drawings=None
        self.drawing_limits={k:v for k,v in self.program.indicator_options if k.endswith("_count")}
        self.functions={}
        for f in self.program.functions:
            self.functions.setdefault((f.mode,f.name),[]).append(f)
        self.schema = {stmt.expr.value: stmt.body for stmt in self.program.types}
        self.pending = None
        self.last_close = None
        self.last_open_width = None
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
                if s.mode not in {"function","method"}:
                    scan(s.body)
                scan(s.alternative)
        scan(self.program.statements)

    def step(self, bar, *, mode="historical", confirmed=True):
        if mode not in {"historical", "replay", "realtime"} or type(confirmed) is not bool:
            raise PineError("invalid execution mode or confirmed flag")
        if mode != "realtime" and not confirmed:
            raise PineError("historical/replay inputs must be closed")
        if not valid_bar(bar):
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
        current.update(self.chart_meta)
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
        expression_samples={}

        def typed(value,dtype,t):
            if dtype.startswith("array<"):
                okay = value is None or isinstance(value,PineArray) and dtype == f"array<{value.element_type}>"
            elif dtype.startswith(("map<","matrix<")):
                okay=value is None or infer(value)==dtype
            elif dtype in self.schema or dtype in {"line","box","label"}:
                okay = value is None or ref_type(value) == dtype
            else:
                okay = (dtype == "float" and number(value)
                        or type(value) is {"int": int, "float": float, "bool": bool, "string": str,"color":PineColor}[dtype]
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

        def request(e):
            t=e.token
            security=e.value=="request.security"
            names=("symbol","timeframe","expression","gaps","lookahead") if security else ("symbol","timeframe","expression")
            args={}
            for i,arg in enumerate(e.args):
                key,expr=(arg.value,arg.args[0]) if arg.tag=="kw" else (names[i],arg)
                args[key]=expr if key=="expression" else evaluate(expr)
            if live:
                raise t.error("realtime request merging is not implemented")
            symbol=args["symbol"] or self.chart_symbol
            frame=args["timeframe"] or self.chart_timeframe
            if not isinstance(symbol,str) or not symbol:
                raise t.error("request requires a bound symbol")
            try:
                context=(symbol,timeframe_seconds(frame)*1000)
                feed=self.feeds.get(context)
                if feed is None:
                    raise ValueError("requested feed unavailable; no fallback")
                selection=args["expression"]
                items=selection.args if selection.tag=="tuple" else (selection,)
                values=[]
                for item in items:
                    name,offset=item.value if item.tag=="history" else (item.value,0)
                    key=(*context,name)
                    if key not in self.remote_series:
                        self.remote_series[key]=FixedTimeframeFeed(feed.interval_ms,tuple(
                            TimedValue(sample.open_ms,i if name=="bar_index" else getattr(sample.value,name))
                            for i,sample in enumerate(feed.samples)))
                    series=self.remote_series[key]
                    if security:
                        v=series.security(bar.time,bar.time_close-bar.time,gaps=args.get("gaps","off"),
                                          lookahead=args.get("lookahead","off"),offset=offset,
                                          allow_future=self.allow_future)
                    elif offset:
                        key=(*context,name,offset)
                        if key not in self.remote_series:
                            self.remote_series[key]=FixedTimeframeFeed(feed.interval_ms,tuple(
                                TimedValue(sample.open_ms,None if i<offset else series.samples[i-offset].value)
                                for i,sample in enumerate(series.samples)))
                        v=self.remote_series[key].lower_tf(bar.time,bar.time_close-bar.time)
                    else:
                        v=series.lower_tf(bar.time,bar.time_close-bar.time)
                    values.append(v if security else PineArray("int" if name in {"time","time_close","bar_index"} else "float",v))
                return tuple(values) if selection.tag=="tuple" else values[0]
            except (ValueError,OverflowError) as err:
                raise t.error(str(err)) from err

        def args_values(args,t):
            pos=[]; kws={}
            for arg in args:
                if arg.tag=="kw":
                    if arg.value in kws:
                        raise t.error(f"duplicate named argument: {arg.value}")
                    kws[arg.value]=evaluate(arg.args[0])
                elif kws:
                    raise t.error("positional argument after named argument")
                else:
                    pos.append(evaluate(arg))
            return tuple(pos),kws

        drawing_previous=None
        def drawing_store():
            nonlocal drawing_previous
            if self.drawings is None:
                self.drawings=PineDrawingStore(**self.drawing_limits)
                self.committed_drawings=self.drawings.snapshot()
            if drawing_previous is None:
                drawing_previous=self.drawings.snapshot()
                self.drawings.restore(self.committed_drawings)
            return self.drawings

        def invoke_drawing(name,pos,kwargs,t):
            def normalize(x):
                return "#{:02X}{:02X}{:02X}{:02X}".format(x.r,x.g,x.b,x.a) if isinstance(x,PineColor) else x
            try:
                return drawing_store().call(name,tuple(map(normalize,pos)),
                    {k:normalize(v) for k,v in kwargs.items()},bar_index=self.count)
            except PineDrawingError as error:
                raise t.error(str(error)) from error

        function_depth=0
        callsites=[]
        def user_invoke(candidates,pos,kws,t):
            nonlocal function_depth
            selected=[]
            for f in candidates:
                names=[n for n,_,_ in f.body]
                try:
                    given=bind_args(pos,kws,names)
                    bound={}
                    quality=0
                    for name,kind,default in f.body:
                        if name not in given and default is None:
                            raise ValueError("missing argument")
                        v=given[name] if name in given else evaluate(default)
                        if kind is None:
                            quality+=2
                            bound[name]=v
                        else:
                            quality+=infer(v)!=kind
                            bound[name]=typed(v,kind,t)
                    selected.append((quality,f,bound))
                except (ValueError,OverflowError):
                    continue
            selected.sort(key=lambda r:r[0])
            if not selected or len(selected)>1 and selected[0][0]==selected[1][0]:
                raise t.error("no unique matching user overload")
            _,f,binding=selected[0]
            if function_depth>=16:
                raise t.error("user function exceeds call depth")
            saved={n:current.get(n,MISSING) for n in binding}
            current.update(binding)
            function_depth+=1
            callsites.append((t.line,t.column))
            try:
                if f.expr.tag=="function_block":
                    result=[None]
                    if block(f.alternative,True,result):
                        raise t.error("unexpected flow leaving a function")
                    return result[0]
                return evaluate(f.expr)
            finally:
                function_depth-=1
                callsites.pop()
                for name,val in saved.items():
                    if val is MISSING:
                        current.pop(name)
                    else:
                        current[name]=val

        def invoke_postfix(obj,method,pos,kws,t):
            if ("method",method) in self.functions:
                return user_invoke(self.functions[("method",method)],(obj,*pos),kws,t)
            if isinstance(obj,PineDrawingRef):
                return invoke_drawing(obj.kind+"."+method,(obj,*pos),kws,t)
            if kws:
                raise t.error("named built-in collection method arguments are not implemented")
            try:
                if isinstance(obj,PineObject) and method=="copy" and not pos:
                    return PineObject(obj.kind,dict(obj.fields))
                if isinstance(obj,PineMap):
                    return dispatch_map(method,obj,*pos)
                if isinstance(obj,PineMatrix):
                    return dispatch_matrix(method,obj,*pos)
                return dispatch_array(method,obj,*pos)
            except PineCollectionError as error:
                raise t.error(str(error)) from error

        def evaluate(e):
            t = e.token
            if e.tag == "lit":
                return e.value
            if e.tag=="field":
                receiver=evaluate(e.args[0])
                if not isinstance(receiver,PineObject) or e.value not in receiver.fields:
                    raise t.error(f"unknown field: {e.value}")
                return receiver.fields[e.value]
            if e.tag=="invoke":
                obj=evaluate(e.args[0])
                pos,kws=args_values(e.args[1:],t)
                return invoke_postfix(obj,e.value,pos,kws,t)
            if e.tag=="expr_history":
                value=evaluate(e.args[0])
                if value is not None and infer(value) not in {"int","float","bool","string","color"}:
                    raise t.error("only scalar expression history is implemented")
                offset=e.value if e.value is not None else evaluate(e.args[1])
                if type(offset) is not int or not 0<=offset<=5000:
                    raise t.error("history offset must be an int in [0, 5000]")
                key=(t.line,t.column)
                expression_samples[key]=(value,5000 if e.value is None else offset)
                history=self.expression_history.get(key,())
                return value if offset==0 else history[-offset] if len(history)>=offset else False if type(value) is bool else None
            if e.tag == "number":
                try:
                    value = int(e.value) if e.value.isdigit() else float(e.value)
                except ValueError as ex:
                    raise t.error("invalid number") from ex
                if not number(value):
                    raise t.error("numeric literal is outside supported range")
                return value
            if e.tag == "name":
                if e.value in COLOR_CONSTANTS:
                    return COLOR_CONSTANTS[e.value]
                if e.value in MODE_CONSTANTS:
                    return MODE_CONSTANTS[e.value]
                if e.value in DRAWING_CONSTANTS:
                    return DRAWING_CONSTANTS[e.value]
                if e.value in current:
                    return current[e.value]
                if e.value in {"line.all","box.all","label.all"}:
                    kind=e.value.split(".")[0]
                    return PineArray(kind,drawing_store().all(kind),reference_type=ref_type)
                if "." in e.value and e.value.split(".",1)[0] in current:
                    return field_value(e.value,t)
                raise t.error(f"context value unavailable: {e.value}")
            if e.tag=="call" and ("function",e.value) in self.functions:
                pos,kws=args_values(e.args,t)
                return user_invoke(self.functions[("function",e.value)],pos,kws,t)
            if e.tag=="tabular_ctor":
                name,*typespec=e.value
                pos,kws=args_values(e.args,t)
                try:
                    if name=="map.new":
                        if kws:
                            raise PineCollectionError("map.new does not take named arguments")
                        return construct_map(name,*typespec,*pos,reference_type=ref_type)
                    if kws:
                        params=bind_args(pos,kws,("rows","columns","initial_value"))
                        pos=(params.get("rows",0),params.get("columns",0),params["initial_value"]) if "initial_value" in params else (params.get("rows",0),params.get("columns",0))
                    if len(pos)>=2 and all(type(n) is int for n in pos[:2]) and pos[0]*pos[1]>10000:
                        raise PineCollectionError("runtime matrix allocation exceeds 10000 elements")
                    return construct_matrix(name,*typespec,*pos,reference_type=ref_type)
                except (ValueError,TypeError) as error:
                    raise t.error(str(error)) from error
            if e.tag=="call" and e.value in DRAWING_OPERATIONS:
                pos,kws=args_values(e.args,t)
                return invoke_drawing(e.value,pos,kws,t)
            if e.tag=="call" and e.value.startswith(("map.","matrix.")):
                name,op=e.value.split(".",1)
                pos,kws=args_values(e.args,t)
                if kws or not pos:
                    raise t.error("requires positional tabular receiver and arguments")
                try:
                    return (dispatch_map if name=="map" else dispatch_matrix)(op,pos[0],*pos[1:])
                except PineCollectionError as error:
                    raise t.error(str(error)) from error
            if e.tag == "tuple":
                return tuple(map(evaluate,e.args))
            if e.tag == "call" and e.value in REMOTE_NAMES:
                return request(e)
            if e.tag=="call" and e.value.startswith(("str.","color.","input.","timeframe.")):
                prefix,name=e.value.split(".",1)
                try:
                    args,kws=args_values(e.args,t)
                    if prefix=="color":
                        return call_color(name,args,kws)
                    if prefix=="str":
                        if name=="tonumber" and args==(None,):
                            return None
                        return call_string(name,args,kws)
                    if prefix=="input" and name in INPUT_NAMES:
                        title=kws.get("title",args[1] if len(args)>1 else "")
                        override=self.inputs.get(f"{t.line}:{t.column}",self.inputs.get(title,MISSING) if isinstance(title,str) else MISSING)
                        return call_input(name,args,kws,override)
                    if prefix=="timeframe":
                        p=bind_args(args,kws,("timeframe",),required=(name=="change"))
                        seconds=timeframe_seconds(p.get("timeframe") or self.chart_timeframe)
                        width=seconds*1000
                        if name=="in_seconds":
                            return seconds
                        if width < bar.time_close-bar.time or width % (bar.time_close-bar.time):
                            raise ValueError("timeframe.change only supports aligned higher/equal intervals")
                        prev=self.last_close
                        if prev is None:
                            return False
                        previous_open=prev-(self.last_open_width or bar.time_close-bar.time)
                        return previous_open//width != bar.time//width
                except (ValueError,OverflowError,ArithmeticError) as err:
                    raise t.error(str(err)) from err
            if e.tag in {"history", "dynamic_history"}:
                if e.tag == "history":
                    name, offset = e.value
                else:
                    name, offset = e.value, evaluate(e.args[0])
                    if type(offset) is not int or not 0 <= offset <= 5000:
                        raise t.error("history offset must be an int in [0, 5000]")
                constants=COLOR_CONSTANTS if name in COLOR_CONSTANTS else MODE_CONSTANTS if name in MODE_CONSTANTS else DRAWING_CONSTANTS
                if name in constants:
                    return constants[name] if offset<=self.count else None
                if name not in current:
                    raise t.error(f"context history unavailable: {name}")
                if isinstance(current[name], (PineArray,PineObject,PineMap,PineMatrix,PineDrawingRef)) or types.get(name,"").startswith("array<") or types.get(name) in self.schema:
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
            if e.tag=="call" and "." in e.value:
                receiver,method=e.value.rsplit(".",1)
                if receiver.split(".",1)[0] in current:
                    obj=field_value(receiver,t)
                    if ("method",method) in self.functions:
                        pos,kws=args_values(e.args,t)
                        return user_invoke(self.functions[("method",method)],(obj,*pos),kws,t)
                    if isinstance(obj,PineDrawingRef):
                        pos,kws=args_values(e.args,t)
                        return invoke_drawing(obj.kind+"."+method,(obj,*pos),kws,t)
                    if isinstance(obj,(PineMap,PineMatrix)):
                        pos,kws=args_values(e.args,t)
                        if kws:
                            raise t.error("named tabular method arguments are not implemented")
                        try:
                            return (dispatch_map if isinstance(obj,PineMap) else dispatch_matrix)(method,obj,*pos)
                        except PineCollectionError as error:
                            raise t.error(str(error)) from error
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
            elif name in {"bool","int","float"}:
                a=v[0]
                if a is None:
                    return False if name=="bool" else None
                if not number(a) and not (name=="bool" and type(a) is bool):
                    raise t.error(f"{name} cast requires a numeric operand")
                return {"bool":bool,"int":int,"float":float}[name](a)
            elif name=="timestamp":
                try:
                    return parse_timestamp(v[0])
                except (ValueError,OverflowError) as err:
                    raise t.error(str(err)) from err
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
        bank_keys={}
        remaining = 10000
        def spend(stmt):
            nonlocal remaining
            remaining -= 1
            if remaining < 0:
                raise stmt.token.error("execution exceeds per-update statement budget")

        def infer(value):
            if isinstance(value,PineArray):
                return f"array<{value.element_type}>"
            if isinstance(value,(PineObject,PineDrawingRef)):
                return value.kind
            if isinstance(value,PineMap):
                return f"map<{value.key_type},{value.value_type}>"
            if isinstance(value,PineMatrix):
                return f"matrix<{value.element_type}>"
            return {int:"int",float:"float",bool:"bool",str:"string",PineColor:"color"}.get(type(value))

        def switch_value(s):
            key=evaluate(s.expr.args[0]) if s.expr.args else MISSING
            for arm in s.alternative:
                if arm.expr.tag=="default":
                    matches=True
                else:
                    case=evaluate(arm.expr)
                    if key is MISSING:
                        matches=boolean(case,arm.token)
                    else:
                        matches=(case is not None and key is not None and binary("==",case,key,arm.token))
                if matches:
                    result=[None]
                    if block(arm.body,True,result):
                        raise arm.token.error("loop control in switch arm is not implemented")
                    return result[0]
            return None

        def right(s):
            if s.expr.tag=="switch":
                return switch_value(s)
            if s.expr.tag=="if_value":
                result=[None]
                branch=s.body if boolean(evaluate(s.expr.args[0]),s.token) else s.alternative
                if block(branch,True,result):
                    raise s.token.error("loop control in if value is not implemented")
                return result[0]
            return evaluate(s.expr)

        def assignment(s, local=False):
            key = s.name
            if "." in key:
                base,field=key.rsplit(".",1)
                obj=field_value(base,s.token)
                if not isinstance(obj,PineObject) or field not in obj.fields:
                    raise s.token.error("invalid field update")
                value=right(s)
                if s.mode!=":=":
                    value=binary(s.mode[0],obj.fields[field],value,s.token)
                spec=next(f for f in self.schema[obj.kind] if f.name==field)
                obj.fields[field]=typed(value,spec.dtype,s.token)
                return
            if s.mode in {"=", "var", "varip", "const"}:
                modes[key] = s.mode
                bank_keys[key]=("local",tuple(callsites),s.token.line,s.token.column) if local else key
                bank = persistent if s.mode == "var" else intrabar
                cache=bank_keys[key]
                value = bank[cache] if s.mode in {"var", "varip"} and cache in bank else right(s)
            else:
                value = right(s)
                if s.mode != ":=":
                    value = binary(s.mode[0], current[key], value, s.token)
            dtype = types.get(key) or s.dtype
            if dtype is None:
                dtype = infer(value)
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
                    raise s.token.error("scalar or reference value required; use destructuring for tuples")
            if modes[key] == "const" and (dtype.startswith(("array<","map<","matrix<")) or dtype in self.schema or dtype in {"line","box","label"}):
                raise s.token.error("const reference bindings are not implemented")
            if modes[key] == "varip" and (dtype in self.schema or dtype in {"line","box","label"} or dtype.startswith(("map<","matrix<"))):
                raise s.token.error("varip object fields are not implemented")
            value = typed(value,dtype,s.token)
            current[key], types[key] = value, dtype
            if modes[key] == "var":
                persistent[bank_keys[key]] = value
            if modes[key] == "varip":
                intrabar[bank_keys[key]] = value

        def block(statements, local=False, result=None):
            names = set(current) if local else None
            try:
                for ix,stmt in enumerate(statements):
                    spend(stmt)
                    capture=result if ix==len(statements)-1 else None
                    if stmt.mode == "destructure":
                        values=evaluate(stmt.expr.args[0])
                        keys=stmt.expr.value
                        # A requested tuple has na per component when gaps_on.
                        if not isinstance(values,tuple) or len(values)!=len(keys):
                            raise stmt.token.error("tuple arity mismatch")
                        for key,value in zip(keys,values):
                            if key=="_":
                                continue
                            k=types.get(key) or infer(value)
                            if k is not None:
                                value=typed(value,k,stmt.token)
                                types[key]=k
                            modes[key]="="
                            current[key]=value
                        continue
                    if stmt.mode in {"type","function","method"}:
                        continue
                    if stmt.mode in {"break", "continue"}:
                        return stmt.mode
                    if stmt.mode == "if":
                        branch = stmt.body if boolean(evaluate(stmt.expr),stmt.token) else stmt.alternative
                        signal = block(branch, True, capture)
                        if signal:
                            return signal
                    elif stmt.mode == "while":
                        while boolean(evaluate(stmt.expr),stmt.token):
                            spend(stmt)
                            if block(stmt.body, True) == "break":
                                break
                    elif stmt.mode == "for" and stmt.expr.tag == "for_in":
                        source = evaluate(stmt.expr.args[0])
                        keys=stmt.expr.value
                        if isinstance(source,PineArray):
                            size=len(source)
                            iterable=((i,source[i]) for i in range(size))
                        elif isinstance(source,PineMap):
                            if len(keys)!=2 or len(source)>1024:
                                raise stmt.token.error("map for-in requires a key/value pair and at most 1024 entries")
                            original=tuple(k for k,_ in source.entries)
                            size=len(original)
                            iterable=((k,dispatch_map("get",source,k)) for k in original)
                        elif isinstance(source,PineMatrix):
                            size=source.row_count
                            iterable=enumerate(source.row_arrays())
                        else:
                            raise stmt.token.error("for-in expects an array, map, or matrix ID")
                        try:
                            for index,item in iterable:
                                spend(stmt)
                                current[keys[-1]] = item
                                if len(keys) == 2:
                                    current[keys[0]] = index
                                signal = block(stmt.body, True)
                                if (isinstance(source,PineArray) and len(source)!=size
                                        or isinstance(source,PineMap) and tuple(k for k,_ in source.entries)!=original):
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
                        assignment(stmt,local)
                    elif not (stmt.expr.tag=="call" and stmt.expr.value=="indicator"):
                        v=right(stmt)
                        if capture is not None:
                            capture[0]=v
            finally:
                if names is not None:
                    for key in current.keys()-names:
                        current.pop(key)
                        types.pop(key,None)
                        modes.pop(key,None)
                        bank_keys.pop(key,None)
        if self.drawings is not None:
            drawing_store()
        try:
            block(self.program.statements)
            if object_ids(persistent.values()) & object_ids(intrabar.values()):
                raise PineError("sharing a reference across var and varip is not implemented")
            if any(isinstance(item,PineObject) for value in intrabar.values()
                   if isinstance(value,PineArray) for item in value.values):
                raise PineError("varip arrays of objects are not implemented")
            if any(isinstance(item,PineDrawingRef) for value in intrabar.values()
                   if isinstance(value,PineArray) for item in value.values):
                raise PineError("varip arrays of drawing references are not implemented")
        except Exception:
            if drawing_previous is not None:
                self.drawings.restore(drawing_previous)
            raise
        if confirmed:
            if drawing_previous is not None:
                self.committed_drawings=self.drawings.snapshot()
            for key,(sample,depth) in expression_samples.items():
                if depth:
                    self.expression_history.setdefault(key,deque(maxlen=depth)).append(sample)
            for name, incoming in current.items():
                depth = self._depth.get(name, 0)
                if depth and not isinstance(incoming,(PineArray,PineObject,PineMap,PineMatrix,PineDrawingRef)):
                    self.history.setdefault(name, deque(maxlen=depth)).append(incoming)
            self.persistent, self.last_close, self.pending = persistent, bar.time_close, None
            self.ta = ta
            self.last_open_width = bar.time_close-bar.time
            self.count += 1
        else:
            self.pending = bar
        self.intrabar, self.types = intrabar, types
        return TickOutput(self.count - int(confirmed), confirmed, tuple(plots), tuple(logs))
