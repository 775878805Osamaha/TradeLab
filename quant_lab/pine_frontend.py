"""First fail-closed frontend for a bounded, model-independent Pine v6 subset."""
from __future__ import annotations

from dataclasses import dataclass, replace
import re

from pine_timezone import CALENDAR_PARTS, WEEKDAY_CONSTANTS
from pine_ta import TA_NAMES
from pine_ta_extended import TA_EXTENDED_NAMES
from pine_ta_stage12 import TA_STAGE12_NAMES
from pine_ta_statistics import TA_STATISTICS_NAMES
from pine_series_ops import SERIES_TA_NAMES, VOLUME_SERIES
from pine_alerts import ALERT_FREQUENCIES
from pine_table_point import TABLE_OPERATIONS, TABLE_POINT_CONSTANTS, POINT_OPERATIONS, POINT_DRAWING_OPERATIONS
from pine_tabular_collections import MAP_METHODS, MATRIX_METHODS
from pine_drawings import DRAWING_CONSTANTS, DRAWING_OPERATIONS
from pine_primitives import (COLOR_CONSTANTS, COLOR_NAMES, INPUT_NAMES, MATH_CONSTANTS, PRICE_AVERAGE_FIELDS,
                             REQUEST_BAR_FIELDS, SCALAR_FLOAT_MATH, STRING_NAMES, PineColor, bind_args)


class PineError(ValueError):
    """Source-positioned reject, never a successfully executed unknown construct."""


@dataclass(frozen=True, slots=True)
class Token:
    kind: str
    value: str
    line: int
    column: int

    def error(self, message):
        return PineError(f"{self.line}:{self.column}: {message}")


@dataclass(frozen=True, slots=True)
class Expr:
    token: Token
    tag: str
    value: object = None
    args: tuple[Expr, ...] = ()


@dataclass(frozen=True, slots=True)
class Stmt:
    token: Token
    expr: Expr
    name: str | None = None
    mode: str = ""
    dtype: str | None = None
    body: tuple[Stmt, ...] = ()
    alternative: tuple[Stmt, ...] = ()
    qualifier: str | None = None


@dataclass(frozen=True)
class Program:
    statements: tuple[Stmt, ...]
    indicator_options: tuple[tuple[str, str | bool | int], ...]
    types: tuple[Stmt, ...] = ()
    functions: tuple[Stmt, ...] = ()
    version: int = 6
    v5_constant_divisions: frozenset[tuple[int, int]] = frozenset()
    dynamic_pivot_sites: frozenset[tuple[int, int]] = frozenset()
    dynamic_momentum_sites: frozenset[tuple[int, int]] = frozenset()
    entry_risk_direction: str = "all"
    entry_risk_max_qty: str | None = None
    dynamic_sma_sites: frozenset[tuple[int, int]] = frozenset()
    remote_scalars: tuple[Stmt, ...] = ()


MAX_BYTES = 131072
TOKEN = re.compile(
    r'''(?P<space>[ \t]+)|(?P<comment>//.*)|(?P<str>"(?:\\["\\nrt]|[^"\\])*"|'(?:\\['\\nrt]|[^'\\])*')'''
    r'|(?P<color>\#[0-9a-fA-F]{8}(?![A-Za-z0-9_])|\#[0-9a-fA-F]{6}(?![A-Za-z0-9_]))'
    r'|(?P<num>(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?)'
    r'|(?P<id>[A-Za-z_][A-Za-z_0-9]*(?:\.[A-Za-z_][A-Za-z_0-9]*)*)'
    r'|(?P<op>=>|:=|\+=|-=|\*=|/=|%=|==|!=|<=|>=|[+\-*/%<>=?:,.()\[\]])'
)
PREC = {"or": 1, "and": 2, "==": 3, "!=": 3, "<": 4, "<=": 4, ">": 4, ">=": 4,
        "+": 5, "-": 5, "*": 6, "/": 6, "%": 6}
TYPES = {"int", "float", "bool", "string", "color","line","box","label","table","chart.point"}
# These metadata values follow timeframe.period in the active evaluator.
TIMEFRAME_UNIT_FLAGS = frozenset("timeframe." + name for name in (
    "isdaily", "isweekly", "ismonthly", "isminutes", "isseconds",
    "isintraday", "isdwm",
))

REMOTE_FIELDS = REQUEST_BAR_FIELDS
REMOTE_NAMES = {"request.security","request.security_lower_tf"}
# The verified subset of official named TA argument spellings. Omitted
# trailing options are handled by the same existing positional kernels.
TA_NAMED_SIGNATURES = {
    "ta.change": (("source", "length"), 1),
    "ta.bb": (("series", "length", "mult"), 3),
    "ta.bbw": (("series", "length", "mult"), 3),
    "ta.dmi": (("diLength", "adxSmoothing"), 2),
    "ta.supertrend": (("factor", "atrPeriod"), 2),
    "ta.tsi": (("source", "short_length", "long_length"), 3),
    "ta.kc": (("source", "length", "mult", "useTrueRange"), 3),
    "ta.kcw": (("source", "length", "mult", "useTrueRange"), 3),
    **{f"ta.{name}": (("source","length"),2)
       for name in ("rising","falling","sma","ema","rma","rsi","wma","cci","cmo","mfi","vwma","hma","mom","roc","range","cog")},
    **{f"ta.{name}": (("source1", "source2"), 2)
       for name in ("cross", "crossover", "crossunder")},
    "ta.min": (("source",), 1),
    "ta.max": (("source",), 1),
    "ta.barssince": (("condition",), 1),
    "ta.valuewhen": (("condition", "source", "occurrence"), 3),
    "ta.atr": (("length",),1),
    "ta.tr": (("handle_na",),1),
    "ta.wpr": (("length",),1),
    "ta.alma": (("source","length","offset","sigma","floor"),4),
    "ta.swma": (("source",),1),
    "ta.sar": (("start","inc","max"),3),
    "ta.stoch": (("source","peak","valley","period"),4),
    "ta.dev": (("source","length"),2),
    "ta.rci": (("source","length"),2),
    "ta.percentrank": (("source","length"),2),
    "ta.macd": (("source","fastlen","slowlen","siglen"),4),
    "ta.correlation": (("source1","source2","length"),3),
    "ta.linreg": (("source","length","offset"),3),
    "ta.stdev": (("source","length","biased"),2),
    "ta.percentile_nearest_rank": (("source", "length", "percentage"), 3),
    "ta.percentile_linear_interpolation": (("source", "length", "percentage"), 3),
    "ta.variance": (("source","length","biased"),2),
    "ta.mode": (("source", "length"), 2),
}
MODE_CONSTANTS = {**{f"position.{a}_{b}": f"position.{a}_{b}"
                    for a in ("top","middle","bottom") for b in ("left","center","right")},
                  "display.all":"display.all","display.none":"display.none","display.data_window":"display.data_window","display.status_line":"display.status_line",
                  "barmerge.gaps_on":"on","barmerge.gaps_off":"off",
                  "barmerge.lookahead_on":"on","barmerge.lookahead_off":"off",
                  "order.ascending":"order.ascending","order.descending":"order.descending"}
INDICATOR_OPTIONS = {"title": str, "shorttitle": str, "overlay": bool,
                     "max_boxes_count": int, "max_lines_count": int, "max_labels_count": int, "dynamic_requests": bool}
ENTRY_RISK_DIRECTIVE = "strategy.risk.allow_entry_in"
ENTRY_QTY_DIRECTIVE = "strategy.risk.max_position_size"
ENTRY_RISK_DIRECTIVES = frozenset({ENTRY_RISK_DIRECTIVE, ENTRY_QTY_DIRECTIVE})
ENTRY_RISK_NAMES = {f"strategy.direction.{v}": v for v in ("all", "long", "short")}
STRATEGY_COMMANDS={"strategy.entry","strategy.order","strategy.exit","strategy.close","strategy.close_all","strategy.cancel","strategy.cancel_all"} | ENTRY_RISK_DIRECTIVES
_TRADE_ENTRY_GETTERS={"entry_price":"float","size":"float","entry_bar_index":"int",
                      "commission":"float","entry_id":"string","profit":"float","profit_percent":"float"}
STRATEGY_GETTER_TYPES={
    **{f"strategy.opentrades.{name}": kind for name,kind in _TRADE_ENTRY_GETTERS.items()},
    **{f"strategy.closedtrades.{name}": kind for name,kind in (
        _TRADE_ENTRY_GETTERS | {"exit_price":"float","exit_bar_index":"int","exit_id":"string"}
    ).items()},
}
STRATEGY_GETTERS=set(STRATEGY_GETTER_TYPES)
STRATEGY_VALUES={"strategy.wintrades","strategy.losstrades","strategy.eventrades","strategy.position_size","strategy.position_avg_price","strategy.opentrades","strategy.closedtrades",
                 "strategy.netprofit","strategy.netprofit_percent","strategy.equity","strategy.openprofit","strategy.openprofit_percent","strategy.margin_liquidation_price"}
STRATEGY_CONSTANTS=ENTRY_RISK_NAMES | {"strategy.long":"long","strategy.short":"short","strategy.fixed":"fixed",
                    "strategy.commission.percent":"percent",
                    **{f"strategy.oca.{mode}":f"strategy.oca.{mode}" for mode in ("none","cancel","reduce")}}
STRATEGY_OPTIONS={"title","shorttitle","overlay","initial_capital","default_qty_type","default_qty_value",
                  "commission_type","commission_value","slippage","backtest_fill_limits_assumption","process_orders_on_close","pyramiding",
                  "calc_on_every_tick","calc_on_order_fills","use_bar_magnifier","margin_long","margin_short","dynamic_requests","close_entries_rule"}
OUTPUT_CALLS={"plotshape","plotchar","bgcolor","barcolor","fill"}
VISUAL_CONSTANTS={f"{kind}.{name}":f"{kind}.{name}" for kind,names in (
 ("shape","xcross cross diamond circle square triangleup triangledown labelup labeldown arrowup arrowdown flag"),
 ("location","absolute abovebar belowbar top bottom"),
 ("plot","style_line style_linebr style_stepline style_area style_histogram style_columns style_circles"),
 ("display","all none pane price_scale status_line data_window")) for name in names.split()}

LOG_CALLS = frozenset({"log.info", "log.warning", "log.error"})

NATIVE = {"runtime.error": (1, 1), "indicator": (1, len(INDICATOR_OPTIONS)), "strategy": (1,len(STRATEGY_OPTIONS)), "plot": (1, 10),
          "timestamp": (1, 7), "ticker.standard":(1,1), "ticker.heikinashi":(1,1), "max_bars_back":(2,2), "math.floor": (1,1), "math.round": (1,2), "math.sum": (2,2), "math.ceil": (1,1), "time": (0,3), "time_close": (0,3), "alert": (1, 2), "alertcondition": (1, 3), "na": (1, 1), "fixnan": (1, 1), "nz": (1, 2), "bool": (1, 1), "int": (1, 1), "float": (1, 1), "math.abs": (1, 1),
          "math.min": (2, 64), "math.max": (2, 64), "math.avg": (2, 64), "math.sign": (1, 1), "math.round_to_mintick": (1,1), "math.todegrees": (1,1), "math.toradians": (1,1), **{name: (arity, arity) for name, (_, arity) in SCALAR_FLOAT_MATH.items()}}
NATIVE.update({name: (1, 2) for name in CALENDAR_PARTS})
NATIVE.update({name: (1, 65) for name in LOG_CALLS})
BUILTINS = {"open", "high", "low", "close", "volume", "time", "time_close", "bar_index",
            "barstate.isfirst", "barstate.isnew", "barstate.isconfirmed",
            "barstate.ishistory", "barstate.isrealtime"} | PRICE_AVERAGE_FIELDS | VOLUME_SERIES | set(WEEKDAY_CONSTANTS)

BUILTINS = BUILTINS | set(MATH_CONSTANTS) | set(VISUAL_CONSTANTS) | {"barstate.islast","barstate.islastconfirmedhistory","chart.right_visible_bar_time"} | STRATEGY_VALUES | set(STRATEGY_CONSTANTS) | set(TABLE_POINT_CONSTANTS) | set(COLOR_CONSTANTS) | set(MODE_CONSTANTS) | set(ALERT_FREQUENCIES) | {"ta.tr","format.mintick"} | set(DRAWING_CONSTANTS) | {
    "line.all","box.all","label.all",
    "timeframe.period","timeframe.main_period","timeframe.isdaily","timeframe.isweekly","timeframe.ismonthly",
    "timeframe.isminutes","timeframe.isseconds","timeframe.isintraday","timeframe.isdwm","timeframe.multiplier",
    "syminfo.main_tickerid","syminfo.tickerid","syminfo.ticker","syminfo.prefix","syminfo.type","syminfo.timezone","syminfo.mintick","syminfo.pointvalue","chart.is_standard"}
INPUT_FORM_NAMES = frozenset({"input", "input.source"})
INPUT_SOURCE_FIELDS = frozenset({"open", "high", "low", "close", "hl2", "hlc3", "ohlc4", "hlcc4"})


def input_form_arguments(expr, version):
    """Bind the generic and built-in source forms without evaluating series."""
    names = ("defval", "title", "tooltip", "inline", "group", "display")
    if version >= 6:
        names += ("active",)
    pos, kwargs = [], {}
    for arg in expr.args:
        if arg.tag == "kw":
            if arg.value in kwargs:
                raise expr.token.error(f"duplicate input argument: {arg.value}")
            kwargs[arg.value] = arg.args[0]
        elif kwargs:
            raise expr.token.error("positional argument after named input argument")
        else:
            pos.append(arg)
    try:
        bound = bind_args(pos, kwargs, names, required=1)
    except ValueError as err:
        raise expr.token.error(str(err)) from err
    default = bound["defval"]
    field = default.value if default.tag == "name" and default.value in INPUT_SOURCE_FIELDS else None
    if expr.value == "input.source" and field is None:
        raise default.token.error("input.source requires a built-in price source in this profile")
    return bound, field


OPTIONAL_CALLS = ({"color."+n for n in COLOR_NAMES} | {"str."+n for n in STRING_NAMES}
                  | {"input."+n for n in INPUT_NAMES} | INPUT_FORM_NAMES | REMOTE_NAMES
                  | {"timeframe.change","timeframe.in_seconds","plot"} | TABLE_OPERATIONS | POINT_OPERATIONS | POINT_DRAWING_OPERATIONS | STRATEGY_COMMANDS | STRATEGY_GETTERS | OUTPUT_CALLS)


def _source_directive(source):
    if not isinstance(source, str) or len(source.encode("utf-8")) > MAX_BYTES:
        raise PineError("expected source text of at most 128 KiB")
    lines = source.splitlines()
    directives = [(i, s.strip()) for i, s in enumerate(lines, 1)
                  if re.match(r"^\s*//\s*@version\b", s)]
    if len(directives) != 1 or directives[0][1] not in {"//@version=5", "//@version=6"}:
        raise PineError("exactly one //@version=5 or //@version=6 directive is required")
    line, directive = directives[0]
    return lines, line, int(directive[-1])


def lex(source, *, _directive=None):
    lines, directive_line, _ = _source_directive(source) if _directive is None else _directive
    continuation=set()
    previous=None
    for n,line in enumerate(lines,1):
        stripped=line.lstrip()
        if not stripped or stripped.startswith("//"):
            continue
        prefix=line[:len(line)-len(stripped)]
        if previous is not None and len(prefix.expandtabs(4))%4 and "\t" not in prefix:
            continuation.add(previous)
        previous=n
    logical = []
    brackets = []
    initial = 0
    for i, line in enumerate(lines, 1):
        if not line.strip() or line.lstrip().startswith("//"):
            continue
        if i < directive_line:
            raise PineError(f"{i}:1: code before version directive")
        if not logical:
            prefix = re.match(r"^[ \t]*", line).group()
            if " " in prefix and "\t" in prefix:
                raise PineError(f"{i}:1: mixed block indentation")
            width = len(prefix.expandtabs(4))
            if width % 4:
                raise PineError(f"{i}:1: expected four-space indentation")
            initial = width // 4
            if initial > 16:
                raise PineError(f"{i}:1: block exceeds nesting limit")
        offset = 0
        while offset < len(line):
            match = TOKEN.match(line, offset)
            if not match:
                raise PineError(f"{i}:{offset + 1}: unsupported token")
            kind, value = match.lastgroup, match.group()
            if kind == "comment":
                break
            if kind != "space":
                token = Token(kind, value, i, offset + 1)
                if value in {"(", "["}:
                    brackets.append(value)
                elif value in {")", "]"}:
                    if not brackets or brackets.pop() != {")": "(", "]": "["}[value]:
                        raise token.error("unmatched closing delimiter")
                logical.append(token)
                if len(logical) > 256:
                    raise token.error("statement exceeds token limit")
            offset = match.end()
        if not brackets and i not in continuation:
            eof=Token("eof","",i,len(line)+1)
            split=[[]]
            depth=generic=0
            previous=None
            for token in logical:
                if token.value=="<" and (generic or previous in {"map","matrix","array","map.new","matrix.new","array.new"}):
                    generic+=1
                elif token.value==">" and generic:
                    generic-=1
                elif token.value in {"(","["}:
                    depth+=1
                elif token.value in {")","]"}:
                    depth-=1
                if token.value=="," and depth==generic==0:
                    split.append([])
                else:
                    split[-1].append(token)
                previous=token.value
            if any(not part for part in split):
                raise logical[0].error("empty statement in comma-separated line")
            for part in split:
                yield initial,part+[eof]
            logical=[]
    if logical:
        raise logical[-1].error("unclosed delimiter")


class Parser:
    def __init__(self, tokens):
        self.tokens, self.i = tokens, 0

    @property
    def cur(self):
        return self.tokens[self.i]

    def take(self, value=None):
        token = self.cur
        if token.kind == "eof" or (value is not None and token.value != value):
            raise token.error(f"expected {value or 'expression'}")
        self.i += 1
        return token

    def expr(self, minimum=0, depth=0):
        if depth > 32:
            raise self.cur.error("expression exceeds nesting limit")
        t = self.take()
        if t.value in {"-", "+", "not"}:
            x = Expr(t, "unary", t.value, (self.expr(7, depth + 1),))
        elif t.value == "(":
            x = self.expr(0, depth + 1)
            self.take(")")
        elif t.value=="if":
            return Expr(t,"if_value",None,(self.expr(0,depth+1),))
        elif t.value == "switch":
            selector=() if self.cur.kind=="eof" else (self.expr(0,depth+1),)
            return Expr(t,"switch",None,selector)
        elif t.kind == "color":
            x = Expr(t, "lit", PineColor.hex(t.value))
        elif t.value == "[":
            args = [self.expr(0,depth+1)]
            while self.cur.value == ",":
                self.take(",")
                args.append(self.expr(0,depth+1))
            self.take("]")
            x=Expr(t,"tuple",None,tuple(args))
        elif t.kind == "num":
            x = Expr(t, "number", t.value)
        elif t.kind == "str":
            value = re.sub(r"""\\(["'\\nrt])""",
                           lambda m: {"n": "\n", "r": "\r", "t": "\t"}.get(m[1], m[1]), t.value[1:-1])
            x = Expr(t, "lit", value)
        elif t.kind == "id":
            factory_type = None
            tabular_type = None
            if t.value in {"map.new","matrix.new"} and self.cur.value == "<":
                self.take("<")
                kinds=[self.parse_type()]
                if t.value=="map.new":
                    self.take(",")
                    kinds.append(self.parse_type())
                self.take(">")
                tabular_type=(t.value,*kinds)
            if t.value == "array.new" and self.cur.value == "<":
                self.take("<")
                factory_type = self.parse_type()
                self.take(">")
            if self.cur.value == "(":
                self.take("(")
                args = []
                if self.cur.value != ")":
                    while True:
                        if (self.cur.kind == "id" and self.tokens[self.i + 1].value == "="):
                            k = self.take()
                            self.take("=")
                            args.append(Expr(k, "kw", k.value, (self.expr(0, depth + 1),)))
                        else:
                            args.append(self.expr(0, depth + 1))
                        if self.cur.value != ",":
                            break
                        self.take(",")
                self.take(")")
                x = Expr(t, "tabular_ctor" if tabular_type else "array_ctor" if factory_type else "call",
                         tabular_type or factory_type or t.value, tuple(args))
            elif t.value in {"true", "false", "na"}:
                x = Expr(t, "lit", {"true": True, "false": False, "na": None}[t.value])
            else:
                x = Expr(t, "name", t.value)
        else:
            raise t.error("expected literal, identifier or parenthesized expression")
        while True:
            op = self.cur
            if op.value == ".":
                self.take(".")
                attr=self.take()
                if attr.kind!="id" or "." in attr.value:
                    raise attr.error("expected one field or method")
                if self.cur.value=="(":
                    self.take("(")
                    args=[]
                    while self.cur.value!=")":
                        if self.cur.kind=="id" and self.tokens[self.i+1].value=="=":
                            key=self.take()
                            self.take("=")
                            args.append(Expr(key,"kw",key.value,(self.expr(0,depth+1),)))
                        else:
                            args.append(self.expr(0,depth+1))
                        if self.cur.value!=",":
                            break
                        self.take(",")
                    self.take(")")
                    x=Expr(attr,"invoke",attr.value,(x,*args))
                else:
                    x=Expr(attr,"field",attr.value,(x,))
            elif op.value == "[":
                self.take("[")
                index = self.expr(0, depth + 1)
                self.take("]")
                if index.tag == "number" and re.fullmatch(r"[0-9]{1,4}", index.value):
                    n = int(index.value)
                    if n > 5000:
                        raise index.token.error("history exceeds 5000 bars")
                    x = Expr(op,"history",(x.value,n)) if x.tag=="name" else Expr(op,"expr_history",n,(x,))
                elif index.tag in {"number", "unary"}:
                    raise index.token.error("history requires a nonnegative integer offset")
                else:
                    x = Expr(op,"dynamic_history",x.value,(index,)) if x.tag=="name" else Expr(op,"expr_history",None,(x,index))
            elif minimum == 0 and op.value == "?":
                self.take("?")
                yes = self.expr(0, depth + 1)
                self.take(":")
                no = self.expr(0, depth + 1)
                x = Expr(op, "choice", None, (x, yes, no))
            elif op.value in PREC and PREC[op.value] >= minimum:
                self.take()
                x = Expr(op, "binary", op.value, (x, self.expr(PREC[op.value] + 1, depth + 1)))
            else:
                return x

    def parse_type(self, depth=0):
        t = self.take()
        if depth > 4:
            raise t.error("array type exceeds nesting limit")
        if t.value in {"array","map","matrix"}:
            self.take("<")
            child=self.parse_type(depth+1)
            if t.value=="map":
                self.take(",")
                child+=","+self.parse_type(depth+1)
            self.take(">")
            return f"{t.value}<{child}>"
        if t.kind != "id" or "." in t.value and t.value!="chart.point":
            raise t.error("expected a type name")
        if self.cur.value=="[" and self.tokens[self.i+1].value=="]":
            self.take("[");self.take("]")
            return f"array<{t.value}>"
        return t.value

    def statement(self):
        start = self.cur
        if start.value == "switch":
            return Stmt(start,self.expr())
        if start.value == "import":
            raise start.error(f"unsupported statement: {start.value}")
        if start.value == "method" or (start.kind=="id" and self.tokens[1].value=="("
                                       and any(t.value=="=>" for t in self.tokens)):
            method=start.value=="method"
            if method:
                self.take("method")
            name=self.take()
            if name.kind!="id" or "." in name.value:
                raise name.error("invalid function name")
            self.take("(")
            params=[]
            while self.cur.value!=")":
                if self.cur.kind!="id":
                    raise self.cur.error("expected formal parameter")
                dtype=None
                if self.tokens[self.i+1].kind=="id" or self.tokens[self.i+1].value in {"<","["}:
                    dtype=self.parse_type()
                f=self.take()
                if f.kind!="id" or "." in f.value:
                    raise f.error("invalid formal parameter")
                default=None
                if self.cur.value=="=":
                    self.take("=")
                    default=self.expr()
                params.append((f.value,dtype,default))
                if self.cur.value!=",":
                    break
                self.take(",")
            self.take(")")
            self.take("=>")
            body=Expr(start,"function_block") if self.cur.kind=="eof" else self.expr()
            if self.cur.kind!="eof":
                raise self.cur.error("unexpected function body suffix")
            return Stmt(start,body,mode="method" if method else "function",name=name.value,
                        body=tuple(params))
        if start.value == "type":
            self.take()
            name = self.take()
            if name.kind != "id" or "." in name.value or self.cur.kind != "eof":
                raise name.error("type requires an unqualified name")
            return Stmt(start, Expr(name,"lit",name.value), mode="type")
        if start.value in {"if", "while", "else", "for", "break", "continue"}:
            self.take()
            if start.value in {"else", "break", "continue"}:
                expr = Expr(start, "lit")
            elif start.value == "for":
                def loop_name():
                    name = self.take()
                    if name.kind != "id" or "." in name.value or name.value in {"true","false","na"}:
                        raise name.error("expected loop identifier")
                    return name.value
                if self.cur.value == "[":
                    self.take("[")
                    keys = [loop_name()]
                    self.take(",")
                    keys.append(loop_name())
                    self.take("]")
                else:
                    keys = [loop_name()]
                if self.cur.value == "in":
                    self.take("in")
                    expr = Expr(start,"for_in",tuple(keys),(self.expr(),))
                else:
                    if len(keys) != 1:
                        raise start.error("indexed loop requires for-in")
                    self.take("=")
                    lower = self.expr()
                    self.take("to")
                    upper = self.expr()
                    step = Expr(start, "number", "1")
                    if self.cur.value == "by":
                        self.take("by")
                        step = self.expr()
                    expr = Expr(start, "for", keys[0], (lower, upper, step))
            else:
                expr = self.expr()
            if self.cur.kind != "eof":
                raise self.cur.error("unsupported control-flow syntax")
            return Stmt(start, expr, mode=start.value)
        if start.value == "[" and not any(t.value=="=" for t in self.tokens):
            return Stmt(start,self.expr())
        if start.value == "[":
            self.take("[")
            names=[]
            while True:
                token=self.take()
                if token.kind!="id" or "." in token.value:
                    raise token.error("invalid tuple binding")
                names.append(token.value)
                if self.cur.value!=",":
                    break
                self.take(",")
            self.take("]")
            self.take("=")
            result=self.expr()
            if self.cur.kind!="eof":
                raise self.cur.error("unsupported tuple statement suffix")
            return Stmt(start,Expr(start,"bindings",tuple(names),(result,)),mode="destructure")
        mode = ""
        qualifier=None
        dtype = None
        if self.cur.value in {"var", "varip", "const"}:
            mode = self.take().value
        if self.cur.value in {"simple","series","const"}:
            qualifier=self.take().value
        if (self.cur.value in TYPES and (self.tokens[self.i+1].kind=="id" or self.tokens[self.i+1].value=="[") or self.cur.value in {"array","map","matrix"} and self.tokens[self.i+1].value == "<"
                or self.cur.kind == "id" and (self.tokens[self.i+1].kind == "id"
                    or self.tokens[self.i+1].value=="[" and len(self.tokens)>self.i+3
                    and self.tokens[self.i+2].value=="]" and self.tokens[self.i+3].kind=="id")):
            dtype = self.parse_type()
        if qualifier is not None and dtype is None:
            raise start.error("explicit qualifier requires a declared type")
        if mode == "const" and dtype is None:
            raise start.error("const requires an explicit scalar type")
        if mode or dtype or (self.cur.kind == "id" and self.tokens[self.i + 1].value in
                             {"=", ":=", "+=", "-=", "*=", "/=", "%="}):
            name = self.take()
            if name.kind != "id":
                raise name.error("expected an identifier")
            op = self.take()
            if op.value not in {"=", ":=", "+=", "-=", "*=", "/=", "%="}:
                raise op.error("expected assignment")
            if "." in name.value and (mode or dtype or op.value == "="):
                raise name.error("field updates require reassignment")
            if (mode or dtype) and op.value != "=":
                raise op.error("typed and persistent declarations require =")
            result = Stmt(start, self.expr(), name.value, mode or op.value, dtype,qualifier=qualifier)
        else:
            result = Stmt(start, self.expr())
        if self.cur.kind != "eof":
            raise self.cur.error("unsupported or trailing syntax")
        return result


def indicator_options(expr):
    """Read declaration metadata; drawing limits do not enable drawing support."""
    result = {}
    named = False
    for i, arg in enumerate(expr.args):
        if arg.tag == "kw":
            named = True
            name, literal = arg.value, arg.args[0]
        elif i < 3 and not named:
            name, literal = tuple(INDICATOR_OPTIONS)[i], arg
        else:
            raise arg.token.error("unexpected positional indicator argument")
        expected = INDICATOR_OPTIONS.get(name)
        if name in result or expected is None:
            raise arg.token.error(f"duplicate or unsupported indicator option: {name}")
        if expected is int:
            if (literal.tag != "number" or not literal.value.isdigit()
                    or not 1 <= int(literal.value) <= 500):
                raise arg.token.error(f"{name} requires an integer literal in [1, 500]")
            value = int(literal.value)
        elif literal.tag != "lit" or type(literal.value) is not expected:
            raise arg.token.error(f"{name} requires a {expected.__name__} literal")
        else:
            value = literal.value
        result[name] = value
    if "title" not in result or not result["title"]:
        raise expr.token.error("nonempty indicator title required")
    return tuple(result.items())


def compile_pine(source):
    """Reject unknown syntax, identifiers, and calls before any bar is run."""
    from dataclasses import replace
    from pine_collections import ARRAY_METHODS, ARRAY_FACTORIES
    directive = _source_directive(source)
    version = directive[2]
    lines = list(lex(source, _directive=directive))
    if len(lines) > 2048:
        raise lines[2048][1][0].error("program exceeds 2048 logical statements")
    def branch(statement,i,indent):
        if i==len(lines) or lines[i][0]!=indent+1:
            raise statement.token.error("expected indented body")
        nested,i=block(i,indent+1)
        alternate=()
        if (statement.mode=="if" and i<len(lines) and lines[i][0]==indent
                and lines[i][1][0].value=="else"):
            line=lines[i][1]
            i+=1
            if line[1].value=="if":
                child,i=branch(Parser(line[1:]).statement(),i,indent)
                alternate=(child,)
            else:
                Parser(line).statement()
                if i==len(lines) or lines[i][0]!=indent+1:
                    raise statement.token.error("expected indented else body")
                alternate,i=block(i,indent+1)
        return replace(statement,body=nested,alternative=alternate),i

    def tuple_arm_shape(statements, width, token):
        if not statements:
            raise token.error("conditional tuple binding requires an explicit else/default")
        tail = statements[-1]
        if tail.mode == "if":
            tuple_arm_shape(tail.body,width,tail.token)
            tuple_arm_shape(tail.alternative,width,tail.token)
        elif not tail.mode and tail.name is None and tail.expr.tag == "switch":
            tuple_switch_shape(tail,width)
        else:
            expr=tail.expr
            if tail.mode or tail.name is not None:
                arity=None
            elif expr.tag=="tuple":
                arity=len(expr.args)
            elif expr.tag=="call":
                arity=tuple_function_width.get(expr.value)
            else:
                arity=None
            if arity is None:
                raise tail.token.error("conditional tuple arm must end in an explicit tuple or an arity-known non-overloaded function")
            if arity != width:
                raise tail.token.error("conditional tuple arm arity does not match its binding")

    def tuple_switch_shape(statement, width):
        if statement.alternative[-1].expr.tag != "default":
            raise statement.token.error("conditional tuple binding requires an explicit else/default")
        for arm in statement.alternative:
            tuple_arm_shape(arm.body,width,arm.token)

    def block(i, indent):
        body = []
        while i < len(lines) and lines[i][0] >= indent:
            level, line = lines[i]
            if level != indent:
                raise line[0].error("unexpected indentation")
            statement = Parser(line).statement()
            i += 1
            if statement.mode == "else":
                raise statement.token.error("else requires a preceding if")
            if statement.mode == "type":
                fields = []
                while i < len(lines) and lines[i][0] == indent + 1:
                    parser = Parser(lines[i][1])
                    token = parser.cur
                    if token.value == "varip":
                        raise token.error("varip field persistence is not implemented")
                    dtype = parser.parse_type()
                    name = parser.take()
                    if name.kind != "id" or "." in name.value:
                        raise name.error("expected a field name")
                    default = Expr(token,"lit",False if version == 6 and dtype == "bool" else None)
                    if parser.cur.kind != "eof":
                        parser.take("=")
                        default = parser.expr()
                        if parser.cur.kind != "eof":
                            raise parser.cur.error("unsupported field suffix")
                    fields.append(Stmt(token,default,name.value,dtype=dtype))
                    i += 1
                if not fields:
                    raise statement.token.error("type requires indented fields")
                statement = replace(statement,body=tuple(fields))
            conditional_tuple = statement.mode == "destructure"
            rhs = statement.expr.args[0] if conditional_tuple else statement.expr
            if rhs.tag=="if_value":
                condition=rhs.args[0]
                proto,i=branch(Stmt(rhs.token,condition,mode="if"),i,indent)
                statement=replace(statement,body=proto.body,alternative=proto.alternative)
            if rhs.tag=="switch":
                arms=[]
                default=False
                while i<len(lines) and lines[i][0]==indent+1:
                    parser=Parser(lines[i][1]); token=parser.cur
                    if default:
                        raise token.error("switch default must be last")
                    if parser.cur.value=="=>":
                        default=True
                        key=Expr(token,"default")
                    else:
                        key=parser.expr()
                    parser.take("=>")
                    i+=1
                    if parser.cur.kind=="eof":
                        if i==len(lines) or lines[i][0]!=indent+2:
                            raise token.error("expected switch arm body")
                        arm,i=block(i,indent+2)
                    elif (parser.cur.value in {"break","continue"} and parser.cur.kind=="id" or
                          parser.cur.kind=="id" and parser.tokens[parser.i+1].value in
                          {":=", "+=", "-=", "*=", "/=", "%="}):
                        # A one-line arm can perform an ordinary reassignment
                        # or loop transfer. Use the same parser and lexical
                        # validation as an indented statement.
                        arm=(parser.statement(),)
                    else:
                        value=parser.expr()
                        if parser.cur.kind!="eof":
                            raise parser.cur.error("unexpected switch arm syntax")
                        arm=(Stmt(value.token,value),)
                    arms.append(Stmt(token,key,body=arm))
                if not arms:
                    raise statement.token.error("expected switch arms")
                statement=replace(statement,alternative=tuple(arms))
            if statement.mode in {"if","while","for"}:
                statement,i=branch(statement,i,indent)
            if statement.mode in {"function","method"} and statement.expr.tag=="function_block":
                if i==len(lines) or lines[i][0]!=indent+1:
                    raise statement.token.error("expected indented function body")
                child,i=block(i,indent+1)
                statement=replace(statement,alternative=child)
            body.append(statement)
        return tuple(body), i
    statements, _ = block(0, 0)
    declared = set(BUILTINS)
    constants = set()
    types = {}
    functions=[]
    # Evaluate no function to prove a tuple shape. Any overload defeats
    # this conservative proof, even if declared later in the source.
    tuple_function_width={}
    for declaration in statements:
        if declaration.mode != "function":
            continue
        name=declaration.name
        result=declaration.expr
        if result.tag=="function_block":
            tail=declaration.alternative[-1] if declaration.alternative else None
            result=(tail.expr if tail is not None and not tail.mode and tail.name is None else None)
        tuple_function_width[name]=(len(result.args)
            if name not in tuple_function_width and result is not None and result.tag=="tuple" else None)
    requesting_functions=set()
    current_function=None
    current_function_parameters=frozenset()
    qualified={name:3 for name in BUILTINS}
    global_udt_types = {}
    qualified.update({name:0 for name in set(COLOR_CONSTANTS)|set(MODE_CONSTANTS)|set(DRAWING_CONSTANTS)|set(MATH_CONSTANTS)|set(WEEKDAY_CONSTANTS)})
    qualified.update({name:2 for name in BUILTINS if name.startswith(("syminfo.","timeframe.","chart."))})
    def pure_scalar_math(expr):
        # A local receiver or user method named "math" must not inherit
        # constant qualification from the native namespace.
        return (expr.tag == "call" and (expr.value in SCALAR_FLOAT_MATH or expr.value=="math.avg")
                and "math" not in qualified and "math" not in may_shadow)

    def timestamp_date_constructor(expr):
        return (expr.tag == "call" and expr.value == "timestamp" and len(expr.args) == 1
                and (expr.args[0].tag != "kw" or expr.args[0].value == "dateString"))

    def strength(expr):
        if expr.tag in {"lit","number"}:
            return 0
        if expr.tag=="name":
            return qualified.get(expr.value,3)
        if expr.tag == "call" and expr.value in INPUT_FORM_NAMES:
            if any(f.mode == "function" and f.name == expr.value for f in functions):
                return 3
            _, field = input_form_arguments(expr, version)
            return 3 if field is not None else 1
        if expr.tag=="call" and expr.value.startswith("input.") and expr.value in OPTIONAL_CALLS:
            return 1
        if expr.tag=="call" and expr.value in {"str.format_time","color.from_gradient"}:
            return 3
        if expr.tag=="call" and expr.value=="timestamp":
            grade=max((strength(x) for x in expr.args),default=0)
            if timestamp_date_constructor(expr):
                return grade
            return max(2,grade)
        if (expr.tag in {"binary","unary","choice","tuple","kw"} or pure_scalar_math(expr)
                or expr.tag == "call" and expr.value.startswith(("color.","str."))):
            return max((strength(x) for x in expr.args),default=0)
        return 3
    def supported_type(dtype, allow_array=True):
        if dtype is None:
            return True
        if allow_array and dtype.startswith(("array<","matrix<")):
            return supported_type(dtype.split("<",1)[1][:-1], False)
        if allow_array and dtype.startswith("map<"):
            key,val=dtype[4:-1].split(",",1)
            return key in {"int","float","bool","string"} and supported_type(val,False)
        return dtype in TYPES or dtype in types
    if not statements or (statements[0].name is not None or statements[0].expr.tag != "call"
                          or statements[0].expr.value not in {"indicator","strategy"}):
        raise PineError("first executable statement must be indicator(...) or strategy(...)")
    is_strategy=statements[0].expr.value=="strategy"
    dynamic_arg = next((e.args[0] for e in statements[0].expr.args
                        if e.tag == "kw" and e.value == "dynamic_requests"), None)
    if dynamic_arg is not None and (dynamic_arg.tag != "lit" or type(dynamic_arg.value) is not bool):
        raise dynamic_arg.token.error("dynamic_requests requires a constant bool")
    dynamic_requests = version == 6 if dynamic_arg is None else dynamic_arg.value
    v5_constant_divisions = set()
    immutable_constants = set()
    # A name that is ever rebound is not promoted by this conservative
    # const-flow subset, even when that rebinding is in a shadowed scope.
    # Native v5 has further mutable qualifier quirks which we do not emulate.
    rebound, may_shadow = set(), set()
    request_aliases = {}
    expanded_alias_uses = {}
    remote_scalars = {}

    def remote_scalar_initializer(expr, *, allow_input=True):
        # This subset relocates only immutable scalar expressions into a
        # requested worker. Never capture a materialized chart value.
        if expr.tag in {"lit","number"}:
            return True
        if expr.tag == "name":
            return expr.value in remote_scalars or expr.value in MATH_CONSTANTS
        if expr.tag in {"binary","unary","choice","kw"}:
            return all(remote_scalar_initializer(arg, allow_input=False) for arg in expr.args)
        def input_argument(arg):
            value=arg.args[0] if arg.tag=="kw" else arg
            if value.tag=="tuple" and arg.tag=="kw" and arg.value=="options":
                return all(remote_scalar_initializer(item,allow_input=False) for item in value.args)
            return remote_scalar_initializer(value,allow_input=False)
        if allow_input and expr.tag=="call" and expr.value in {
                "input."+kind for kind in ("bool","int","float","string","symbol","timeframe","session")}:
            return ("input" not in may_shadow and "input" not in qualified and
                    all(input_argument(arg) for arg in expr.args))
        return False

    pending = [(item, False) for item in statements]
    while pending:
        item, nested = pending.pop()
        if item.name is not None and item.mode in {":=", "+=", "-=", "*=", "/=", "%="}:
            rebound.add(item.name.partition(".")[0])
        if nested and item.name is not None and item.mode in {"=", "var", "varip", "const"}:
            may_shadow.add(item.name)
        if nested and item.mode == "destructure":
            may_shadow.update(item.expr.value)
        if item.mode == "for":
            keys = (item.expr.value,) if item.expr.tag == "for" else item.expr.value
            may_shadow.update(keys)
        if item.mode in {"function", "method"}:
            may_shadow.update(name for name, _, _ in item.body)
        else:
            pending.extend((child, True) for child in item.body)
        pending.extend((child, True) for child in item.alternative)

    def array_call(name, visible):
        if name.startswith("array."):
            name = name[6:]
            return name in ARRAY_METHODS or name in ARRAY_FACTORIES
        if name in DRAWING_OPERATIONS | TABLE_OPERATIONS | POINT_DRAWING_OPERATIONS:
            return True
        if name.startswith("map."):
            return name[4:] in MAP_METHODS
        if name.startswith("matrix."):
            return name[7:] in MATRIX_METHODS
        if "." in name:
            receiver, method = name.rsplit(".", 1)
            return receiver.split(".",1)[0] in visible and method in (
                ARRAY_METHODS|MAP_METHODS|MATRIX_METHODS|{op.split(".")[-1] for op in DRAWING_OPERATIONS|TABLE_OPERATIONS|POINT_DRAWING_OPERATIONS|POINT_OPERATIONS})
        return False

    def user_call(name,visible):
        if "." not in name:
            return any(f.name==name and f.mode=="function" for f in functions)
        receiver,method=name.rsplit(".",1)
        return receiver.split(".",1)[0] in visible and any(
            f.name==method and f.mode=="method" for f in functions)

    def _constant_in_scope(expr, allow_shadowed_global=False):
        return (expr.tag in {"lit", "number"}
                or expr.tag == "name" and (expr.value in MATH_CONSTANTS or expr.value in WEEKDAY_CONSTANTS
                    or expr.value in immutable_constants and (allow_shadowed_global or expr.value not in may_shadow))
                or (expr.tag in {"binary", "unary", "choice", "kw"} or timestamp_date_constructor(expr))
                and all(_constant_in_scope(a, allow_shadowed_global) for a in expr.args))

    def non_dynamic_strength(expr):
        if expr.tag == "name" and expr.value in rebound:
            return 3
        return max(strength(expr), *(non_dynamic_strength(a) for a in expr.args)) if expr.args else strength(expr)

    dynamic_pivot_sites = set()
    dynamic_momentum_sites = set()
    dynamic_sma_sites = set()

    def context_dependent_pivot_strength(expr):
        # Local parameter/variable shadowing can hide a globally qualified
        # input. Do not misclassify unshadowed constant or input widths.
        return (expr.tag=="name" and expr.value in may_shadow or
                any(context_dependent_pivot_strength(a) for a in expr.args))

    # Locate the standalone risk declaration once, independent of execution
    # order. Only literal enum policies are admitted by this emulator profile.
    risk_rules = {}
    for stmt in statements:
        expr = stmt.expr
        if (stmt.name is not None or expr.tag != "call"
                or expr.value not in ENTRY_RISK_DIRECTIVES):
            continue
        if expr.value in risk_rules:
            raise expr.token.error("supply at most one global entry direction or size rule of each kind")
        risk_rules[expr.value] = expr
    entry_risk_direction = "all"
    entry_risk_max_qty = None
    for name, directive in risk_rules.items():
        args = directive.args
        parameter = "value" if name == ENTRY_RISK_DIRECTIVE else "contracts"
        if len(args) != 1 or (args[0].tag == "kw" and args[0].value != parameter):
            raise directive.token.error(f"entry risk rule requires one positional or named {parameter}")
        selected = args[0].args[0] if args[0].tag == "kw" else args[0]
        if name == ENTRY_RISK_DIRECTIVE:
            if selected.tag != "name" or selected.value not in ENTRY_RISK_NAMES:
                raise selected.token.error("entry direction rule requires strategy.direction.all, .long, or .short")
            entry_risk_direction = ENTRY_RISK_NAMES[selected.value]
        else:
            from decimal import Decimal, InvalidOperation
            raw = selected.value
            if selected.tag != "number" or len(raw) > 96:
                raise selected.token.error("entry size limit requires a positive numeric literal")
            try:
                cap = Decimal(raw)
            except InvalidOperation as exc:
                raise selected.token.error("entry size limit is outside the offline profile") from exc
            if not cap.is_finite() or cap <= 0 or abs(cap.adjusted()) > 18:
                raise selected.token.error("entry size limit is outside the offline profile")
            entry_risk_max_qty = raw

    def known_udt_receiver(path):
        # Uncertain function-local or shadowed receivers are checked by the
        # runtime against the actual reference, not guessed from field names.
        root, *parts = path.split(".")
        kind = global_udt_types.get(root) if root not in may_shadow else None
        for part in parts:
            if kind not in types:
                return False
            declaration = types[kind]
            kind = next((field.dtype for field in declaration.body if field.name == part), None)
        return kind in types

    def check(expr, visible, root=False, regular=True, in_function=False, local=False,
              nested_leg=0, requested_expression=False, statement_call=False):
        if (expr.tag=="call" and expr.value in {"ta.pivothigh","ta.pivotlow"} and len(expr.args) in (2,3)
                and all(leg.tag!="kw" for leg in expr.args)
                and any(non_dynamic_strength(leg)>2 or
                        ((in_function or local) and context_dependent_pivot_strength(leg))
                        for leg in expr.args[-2:])):
            dynamic_pivot_sites.add((expr.token.line,expr.token.column))
        if expr.tag == "call" and expr.value in {"ta.mom", "ta.roc", "ta.sma"} and len(expr.args) == 2:
            length = next((arg.args[0] for arg in expr.args
                           if arg.tag == "kw" and arg.value == "length"), None)
            if length is None and expr.args[1].tag != "kw":
                length = expr.args[1]
            if length is not None and (non_dynamic_strength(length) > 2 or
                    ((in_function or local) and context_dependent_pivot_strength(length))):
                sites = dynamic_sma_sites if expr.value == "ta.sma" else dynamic_momentum_sites
                sites.add((expr.token.line, expr.token.column))
        if (version == 5 and expr.tag == "binary" and expr.value == "/"
                and all(strength(a) == 0 for a in expr.args)
                and all(_constant_in_scope(a, not local and not in_function and not requested_expression)
                        for a in expr.args)):
            v5_constant_divisions.add((expr.token.line, expr.token.column))
        if (expr.tag=="binary" and expr.value in {"==","!=","<","<=",">",">="}
                and any(a.tag=="lit" and a.value is None for a in expr.args)):
            raise expr.token.error("use na() rather than comparing with the na literal")
        if expr.tag in {"call","invoke"}:
            receiver,sep,name=expr.value.rpartition(".")
            kind="method" if expr.tag=="invoke" or sep else "function"
            indirect=(kind,name) in requesting_functions and (
                not sep or receiver.split(".",1)[0] in visible)
            direct=expr.tag=="call" and expr.value in REMOTE_NAMES
            if requested_expression and (indirect or direct and not nested_leg):
                raise expr.token.error("requested expressions accept only a direct nested request chain")
            if current_function is not None and (direct or indirect):
                requesting_functions.add(current_function)
            if direct and in_function and not requested_expression and not dynamic_requests:
                raise expr.token.error("non-dynamic function-local requests are not implemented")
        if expr.tag in {"call","invoke"}:
            qualifier, dot, method=expr.value.rpartition(".")
            name=method if dot else expr.value
            local_method=any(f.mode=="method" and f.name==name for f in functions)
            if (name in {"sort","sort_indices"} and
                    (qualifier=="array" or (dot or expr.tag=="invoke") and not local_method)):
                field=next((a.args[0] for a in expr.args
                            if a.tag=="kw" and a.value=="sort_field"),None)
                pos=2 if qualifier=="array" or expr.tag=="invoke" else 1
                if field is None and len(expr.args)>pos and all(a.tag!="kw" for a in expr.args[:pos+1]):
                    field=expr.args[pos]
                def const_sort_field(expr):
                    if expr.tag in {"lit","number"}:
                        return True
                    if expr.tag=="name":
                        return (expr.value in visible and strength(expr)==0 and expr.value not in rebound
                                and (not local and not in_function or expr.value not in may_shadow))
                    return expr.tag in {"unary","binary","choice"} and all(map(const_sort_field,expr.args))
                if field is not None and (version!=6 or not const_sort_field(field)):
                    raise field.token.error("sort_field requires a const selector in Pine v6")
        if expr.tag=="invoke" and expr.value not in (
                ARRAY_METHODS|MAP_METHODS|MATRIX_METHODS|{d.split(".")[-1] for d in DRAWING_OPERATIONS|TABLE_OPERATIONS|POINT_DRAWING_OPERATIONS|POINT_OPERATIONS}
                |{f.name for f in functions if f.mode=="method"}):
            raise expr.token.error(f"unsupported postfix method: {expr.value}")
        if expr.tag == "call" and expr.value in REMOTE_NAMES:
            # Pure series projection is validated separately from chart-local bindings.
            argc = ("symbol","timeframe","expression","gaps","lookahead","ignore_invalid_symbol") if expr.value=="request.security" else ("symbol","timeframe","expression","ignore_invalid_symbol")
            # The fifth positional lower_tf argument is currency, not this named flag.
            named_only = ("ignore_invalid_timeframe",) if expr.value=="request.security_lower_tf" else ()
            positional=0; named=False; args={}
            for arg in expr.args:
                if arg.tag=="kw":
                    named=True; key,child=arg.value,arg.args[0]
                elif not named and positional<len(argc):
                    key,child=argc[positional],arg; positional+=1
                else:
                    raise expr.token.error("invalid request arguments")
                if (key not in argc and key not in named_only) or key in args:
                    raise expr.token.error(f"unknown or duplicate request argument: {key}")
                args[key]=child
            if not all(k in args for k in argc[:3]):
                raise expr.token.error("request requires symbol, timeframe and expression")
            selection=args.pop("expression")
            if selection.tag=="name" and selection.value in request_aliases:
                # Only a read-only global alias of a full scalar request can
                # be re-evaluated. Never inject the chart's materialized value
                # into an evaluator of another symbol/timeframe.
                if not dynamic_requests or selection.value in may_shadow:
                    raise selection.token.error("request aliases require an unshadowed dynamic context")
                expanded=request_aliases[selection.value]
                expanded_alias_uses[selection.token]=expanded
                selection=expanded
            nested=(selection.tag=="call" and selection.value in REMOTE_NAMES)
            if nested or nested_leg:
                if (not dynamic_requests or expr.value!="request.security"
                        or nested and selection.value!="request.security"):
                    raise expr.token.error("nested requests require scalar dynamic request.security calls")
                # This is an explicit engine limit, not a Pine language rule.
                if nested and nested_leg >= 3:
                    raise expr.token.error("nested request depth exceeds the supported four-leg profile")
                lookahead=args.get("lookahead")
                if lookahead is not None and (lookahead.tag!="name"
                                             or lookahead.value!="barmerge.lookahead_off"):
                    raise lookahead.token.error("nested requests require barmerge.lookahead_off on every leg")
            if nested_leg:
                for key, inherited in (("symbol","syminfo.tickerid"),
                                       ("timeframe","timeframe.period")):
                    part=args[key]
                    if not (part.tag=="lit" and isinstance(part.value,str)
                            or part.tag=="name" and (part.value==inherited or
                                part.value == {"symbol":"syminfo.main_tickerid", "timeframe":"timeframe.main_period"}[key])):
                        raise part.token.error("nested context identity must be a string literal or inherited")
                def pure_scalar(value):
                    if value.tag == "call" and value.value == "timeframe.in_seconds":
                        # Whitelist one stateless conversion of the active or
                        # main timeframe. Do not admit arbitrary calls, chart
                        # values, history or user functions into nested legs.
                        if not value.args:
                            return True
                        if len(value.args) != 1:
                            return False
                        arg = value.args[0]
                        if arg.tag == "kw" and arg.value == "timeframe":
                            arg = arg.args[0]
                        return (arg.tag == "lit" and type(arg.value) is str
                                or arg.tag == "name" and arg.value in {
                                    "timeframe.period", "timeframe.main_period"})
                    return (value.tag in {"lit","number"} or
                            value.tag in {"name","history"} or
                            value.tag in {"unary","binary","choice"} and all(map(pure_scalar,value.args)))
                if not nested and not pure_scalar(selection):
                    raise selection.token.error("nested request expression must be a pure scalar (only timeframe.in_seconds metadata conversion is allowed)")
            if not dynamic_requests and (local or any(non_dynamic_strength(args[k]) > 2 for k in argc[:2])):
                raise expr.token.error("non-dynamic requests require top-level simple symbol/timeframe")
            items=selection.args if selection.tag=="tuple" else (selection,)
            # Reuse general expression analysis, without inheriting chart-local values.
            remote_visible=set(REMOTE_FIELDS)|VOLUME_SERIES|TIMEFRAME_UNIT_FLAGS|set(WEEKDAY_CONSTANTS)|set(COLOR_CONSTANTS)|set(MATH_CONSTANTS)|{"ta.tr","syminfo.tickerid","syminfo.main_tickerid",
                            "syminfo.ticker","syminfo.prefix","timeframe.period","timeframe.main_period","timeframe.multiplier",
                            "barstate.isfirst","barstate.isnew","barstate.isconfirmed","barstate.ishistory"}
            remote_visible.update(name for name in remote_scalars if name in visible)
            remote_visible.difference_update(current_function_parameters)
            for item in items:
                check(item,remote_visible,regular=True,requested_expression=True,
                      nested_leg=nested_leg+1 if nested else 0)
            arg_visible=(visible|set(MODE_CONSTANTS)) if nested_leg else visible
            for child in args.values():
                check(child,arg_visible,regular=regular,local=local,in_function=in_function,
                      requested_expression=requested_expression)
            return
        if version == 6:
            direct_constant = (expr.tag == "expr_history" and expr.args[0].tag in ("lit", "number"))
            if expr.tag in ("history", "dynamic_history"):
                base = expr.value[0] if expr.tag == "history" else expr.value
                direct_constant = (base.split(".", 1)[0] not in visible and
                    (base in COLOR_CONSTANTS or base in MATH_CONSTANTS or base in WEEKDAY_CONSTANTS
                     or base in MODE_CONSTANTS or base in DRAWING_CONSTANTS or base in STRATEGY_CONSTANTS
                     or base in TABLE_POINT_CONSTANTS or base in VISUAL_CONSTANTS))
            if direct_constant:
                raise expr.token.error("Pine v6 cannot history-reference literals or built-in constants; assign to a variable first")
            if expr.tag == "expr_history" and expr.args[0].tag == "field":
                receiver = expr.args[0].args[0]
                if receiver.tag == "name" and known_udt_receiver(receiver.value):
                    raise expr.token.error("Pine v6 cannot history-reference UDT fields directly; assign the field to a variable first")
        if expr.tag in {"name", "history", "dynamic_history"}:
            name = expr.value[0] if expr.tag == "history" else expr.value
            field = "." in name and name.split(".",1)[0] in visible
            if requested_expression and name in remote_scalars and expr.tag!="name":
                raise expr.token.error("requested scalar captures support current values only")
            if (version == 6 and field and name not in visible and expr.tag != "name"
                    and known_udt_receiver(name.rsplit(".",1)[0])):
                raise expr.token.error("Pine v6 cannot history-reference UDT fields directly; assign the field to a variable first")
            if version == 5 and not field and name in {"timeframe.main_period","syminfo.main_tickerid"}:
                raise expr.token.error(f"{name} requires Pine v6")
            if name not in visible and not field and (requested_expression or name not in CALENDAR_PARTS):
                raise expr.token.error(f"unresolved identifier: {name}")
        if (expr.tag == "call" and expr.value == "runtime.error"
                and not user_call(expr.value, visible)):
            if not statement_call:
                raise expr.token.error("runtime.error must be a standalone statement")
            if len(expr.args) != 1:
                raise expr.token.error("unsupported arity for runtime.error")
            param = expr.args[0]
            if param.tag == "kw" and param.value != "message":
                raise param.token.error("runtime.error expects a message argument")
        if expr.tag == "call":
            bounds = NATIVE.get(expr.value)
            ctor = expr.value.endswith(".new") and expr.value[:-4] in types
            udt_copy = (expr.value.endswith(".copy") and expr.value[:-5] in types
                        and expr.value[:-5] not in visible)
            if udt_copy and (len(expr.args) != 1 or expr.args[0].tag == "kw"):
                raise expr.token.error("user-defined type copy requires one positional object")
            ta = expr.value.startswith("ta.") and expr.value[3:] in (TA_NAMES|TA_EXTENDED_NAMES|TA_STATISTICS_NAMES|SERIES_TA_NAMES|TA_STAGE12_NAMES)
            if (expr.value in STRATEGY_COMMANDS or expr.value in STRATEGY_GETTERS) and not is_strategy:
                raise expr.token.error("strategy command outside strategy")
            if expr.value in ENTRY_RISK_DIRECTIVES and expr is not risk_rules.get(expr.value):
                raise expr.token.error("entry risk rule must be a standalone global declaration")
            if expr.value=="alertcondition" and is_strategy:
                raise expr.token.error("alertcondition only exposed for indicators")
            if expr.value=="plot":
                title=next((a.args[0] for a in expr.args if a.tag=="kw" and a.value=="title"),
                           expr.args[1] if len(expr.args)>1 and expr.args[1].tag!="kw" else None)
                if title is not None and (title.tag!="lit" or type(title.value) is not str):
                    raise title.token.error("plot title must be a literal string")
            if expr.value=="max_bars_back":
                if not root or len(expr.args)!=2:
                    raise expr.token.error("max_bars_back requires global named series and literal length")
                series,length=expr.args
                if (series.tag!="name" or length.tag!="number" or not length.value.isdigit()
                        or len(length.value)>4 or not 1<=int(length.value)<=5000):
                    raise expr.token.error("invalid max_bars_back series or length")
            if expr.value=="alertcondition":
                if not root:
                    raise expr.token.error("alertcondition must be a top-level statement")
                for i,arg in enumerate(expr.args):
                    title_or_message=(arg.value in {"title","message"} if arg.tag=="kw" else i>0)
                    child=arg.args[0] if arg.tag=="kw" else arg
                    if title_or_message and (child.tag!="lit" or type(child.value) is not str):
                        raise child.token.error("alertcondition title/message must be literal strings")
            if expr.value[0:3]=="ta." and expr.value[3:] in TA_STAGE12_NAMES:
                accepted=(2,3) if expr.value=="ta.vwap" else (2,)
                if len(expr.args) not in accepted:
                    raise expr.token.error("unsupported weighted TA arity; VWAP needs an explicit anchor")
            user=user_call(expr.value,visible)
            if bounds is None and not user and not ctor and not udt_copy and not ta and expr.value not in OPTIONAL_CALLS and not array_call(expr.value, visible):
                raise expr.token.error(f"unsupported function: {expr.value}")
            if bounds is not None and not bounds[0] <= len(expr.args) <= bounds[1]:
                raise expr.token.error(f"unsupported arity for {expr.value}")
            if requested_expression and expr.value in CALENDAR_PARTS:
                # Secondary contexts must not quietly borrow chart metadata.
                # A literal, explicitly supplied timezone has no such dependency.
                zone = next((a.args[0] for a in expr.args
                             if a.tag == "kw" and a.value == "timezone"), None)
                if zone is None and len(expr.args) == 2 and expr.args[1].tag != "kw":
                    zone = expr.args[1]
                if zone is None or zone.tag != "lit" or type(zone.value) is not str:
                    raise expr.token.error(
                        "calendar access in request expressions requires remote exchange timezone support or a literal timezone")
            if expr.value not in {"indicator","strategy"} and not ctor and expr.value not in OPTIONAL_CALLS | CALENDAR_PARTS | ENTRY_RISK_DIRECTIVES | {"alert","alertcondition","time","time_close","timestamp","math.round","runtime.error"} and expr.value not in TA_NAMED_SIGNATURES and not array_call(expr.value,visible) and not user and any(a.tag == "kw" for a in expr.args):
                raise expr.token.error(f"named arguments unsupported for {expr.value}")
            if not root and expr.value in {"indicator","strategy", "plot","plotshape","plotchar","fill"}:
                raise expr.token.error(f"{expr.value} must be a top-level statement")
        if expr.tag == "call" and expr.value in INPUT_FORM_NAMES and not user_call(expr.value, visible):
            bound, field = input_form_arguments(expr, version)
            if field in current_function_parameters:
                raise bound["defval"].token.error("input price source cannot refer to a parameter")
            for key, child in bound.items():
                if key == "defval" and field is not None:
                    continue
                if strength(child) > (1 if key == "active" else 0):
                    raise child.token.error("input option must be const except input-qualified active")
        elif (expr.tag == "call" and expr.value.startswith("input.") and expr.value in OPTIONAL_CALLS
                and expr.value not in INPUT_FORM_NAMES):
            for arg in expr.args:
                child=arg.args[0] if arg.tag=="kw" else arg
                if arg.tag=="kw" and arg.value=="display" and child.tag=="name" and child.value in MODE_CONSTANTS:
                    continue
                if strength(child) > (1 if arg.tag=="kw" and arg.value=="active" else 0):
                    raise child.token.error("this input subset requires constant settings or input-qualified active flag")
        if expr.tag == "tabular_ctor":
            kind,*typespec=expr.value
            if not supported_type(kind.split(".")[0]+"<"+",".join(typespec)+">"):
                raise expr.token.error("unsupported tabular type")
        if expr.tag == "array_ctor" and not supported_type(expr.value, False):
            raise expr.token.error("unsupported array element type")
        for i, arg in enumerate(expr.args):
            lazy = expr.tag == "choice" and i > 0 or version == 6 and expr.tag == "binary" and expr.value in {"and","or"} and i == 1
            check(arg, visible, regular=regular and not lazy,in_function=in_function,local=local,
                  requested_expression=requested_expression)

    def constant(expr):
        return (expr.tag in {"lit", "number"}
                or expr.tag == "name" and (expr.value in constants or expr.value in COLOR_CONSTANTS
                                           or expr.value in MATH_CONSTANTS or expr.value in WEEKDAY_CONSTANTS)
                or (pure_scalar_math(expr) or timestamp_date_constructor(expr)
                    or expr.tag == "call" and expr.value in {"color.new","color.rgb"})
                and all(map(constant,expr.args))
                or expr.tag in {"tuple","kw"} and all(map(constant,expr.args))
                or expr.tag in {"unary", "binary", "choice"} and all(map(constant, expr.args)))

    def validate(body, visible, local=False, loop=False, read_only=frozenset(), in_function=False, values=False):
        nonlocal current_function,current_function_parameters
        local_declared=set()
        for i, stmt in enumerate(body):
            if stmt.mode in {"function","method"}:
                names=[name for name,_,_ in stmt.body]
                if (local or stmt.name in visible or stmt.name in NATIVE or len(names)!=len(set(names))
                        or any(n in {"true","false","na","if","while","for","var","varip"} for n in names)):
                    raise stmt.token.error("invalid function scope/name/parameters")
                if stmt.mode=="method" and (not names or stmt.body[0][1] is None or stmt.body[0][2] is not None):
                    raise stmt.token.error("method requires a typed receiver")
                signature=tuple(dtype for _,dtype,_ in stmt.body)
                if any(f.name==stmt.name and f.mode==stmt.mode and tuple(t for _,t,_ in f.body)==signature
                       for f in functions):
                    raise stmt.token.error("duplicate function signature")
                for _,dtype,default in stmt.body:
                    if not supported_type(dtype) or default is not None and not constant(default):
                        raise stmt.token.error("unsupported parameter type or nonconstant default")
                scope=visible|set(names)
                current_function=(stmt.mode,stmt.name)
                current_function_parameters=frozenset(names)
                try:
                    check(stmt.expr,scope,regular=False,in_function=True,
                          statement_call=stmt.expr.tag=="call" and stmt.expr.value=="runtime.error")
                    validate(stmt.alternative,set(scope),local=True,read_only=frozenset(scope),in_function=True)
                finally:
                    current_function=None
                    current_function_parameters=frozenset()
                functions.append(stmt)
                continue
            if stmt.mode == "type":
                name = stmt.expr.value
                if local or name in types or name in TYPES or name in visible:
                    raise stmt.token.error("type must be a distinct top-level declaration")
                types[name] = stmt
                names = set()
                for field in stmt.body:
                    if field.name in names or not supported_type(field.dtype):
                        raise field.token.error("duplicate or unsupported field type")
                    builtin_field = field.expr.tag == "name" and field.expr.value in REQUEST_BAR_FIELDS
                    if not constant(field.expr) and not builtin_field:
                        raise field.token.error("field default must be constant or an admitted built-in bar field")
                    names.add(field.name)
                continue
            if stmt.mode in {"break", "continue"}:
                if not loop:
                    raise stmt.token.error(f"{stmt.mode} outside loop")
                continue
            rhs = stmt.expr.args[0] if stmt.mode=="destructure" else stmt.expr
            if stmt.mode=="destructure":
                width=len(stmt.expr.value)
                if rhs.tag=="if_value":
                    tuple_arm_shape(stmt.body,width,rhs.token)
                    tuple_arm_shape(stmt.alternative,width,rhs.token)
                elif rhs.tag=="switch":
                    tuple_switch_shape(stmt,width)
            if rhs.tag=="if_value":
                validate(stmt.body,set(visible),True,loop,read_only,in_function,values=True)
                validate(stmt.alternative,set(visible),True,loop,read_only,in_function,values=True)
            if rhs.tag=="switch":
                for arm in stmt.alternative:
                    check(arm.expr,visible,regular=False,in_function=in_function,local=True)
                    validate(arm.body,set(visible),True,loop,read_only,in_function,values=True)
                if stmt.name is None and stmt.mode != "destructure":
                    check(rhs,visible,regular=not local,in_function=in_function,local=local)
                    continue
            if stmt.mode == "destructure":
                check(rhs,visible,regular=not local,in_function=in_function,local=local)
                seen=set()
                for name in stmt.expr.value:
                    if name=="_":
                        continue
                    if (name in (local_declared if local else visible) or name in BUILTINS or name in seen
                            or name in TYPES | {"true","false","na","if","for","var","varip"}):
                        raise stmt.token.error(f"invalid tuple binding: {name}")
                    seen.add(name)
                visible.update(seen)
                if local:
                    local_declared.update(seen)
                continue
            check(stmt.expr, visible, root=not local and (stmt.name is None or stmt.expr.tag=="call" and stmt.expr.value=="plot"),
                  regular=not local and stmt.mode not in {"while","for","var","varip","const"},in_function=in_function,local=local or stmt.mode in {"while","for"},
                  statement_call=stmt.name is None and stmt.mode=="")
            if stmt.mode in {"if", "while", "for"}:
                child = set(visible)
                readonly = read_only
                if stmt.mode == "for":
                    keys = (stmt.expr.value,) if stmt.expr.tag == "for" else stmt.expr.value
                    if len(set(keys)) != len(keys) or any(k in child for k in keys):
                        raise stmt.token.error("loop counter shadowing is not implemented")
                    child.update(keys)
                    readonly = read_only | set(keys)
                validate(stmt.body, child, True, loop or stmt.mode in {"while", "for"}, readonly,in_function,values)
                validate(stmt.alternative, set(visible), True, loop, read_only,in_function,values)
            elif stmt.name is None:
                if (not in_function and not values and stmt.expr.tag!="invoke" and (stmt.expr.tag != "call" or stmt.expr.value not in {"indicator","strategy", "plot","alert","alertcondition","max_bars_back"} | LOG_CALLS | STRATEGY_COMMANDS | OUTPUT_CALLS | {"runtime.error"}
                        and not array_call(stmt.expr.value, visible) and not user_call(stmt.expr.value,visible))):
                    raise stmt.token.error("expected an indicator, plot, log, collection call, or assignment")
                if i and stmt.expr.value in {"indicator","strategy"}:
                    raise stmt.token.error("duplicate indicator declaration")
            elif stmt.mode in {"=", "var", "varip", "const"}:
                if not supported_type(stmt.dtype):
                    raise stmt.token.error(f"unsupported type: {stmt.dtype}")
                if stmt.name in (local_declared if local else visible) or stmt.name in types or stmt.name in BUILTINS:
                    raise stmt.token.error(f"duplicate declaration or unsupported shadowing: {stmt.name}")
                if stmt.name in {"na", "true", "false", "var", "varip", "if", "for", "while", "else",
                                 "switch", "and", "or", "not", "type", "method", "import", "const",
                                 "break", "continue", "to", "by"} | TYPES:
                    raise stmt.token.error(f"reserved variable name: {stmt.name}")
                if local and (stmt.mode == "const" or stmt.qualifier is not None):
                    raise stmt.token.error("block-local explicit qualifiers are not implemented")
                grade=strength(stmt.expr)
                requested={"const":0,"simple":2,"series":3}
                want=requested.get(stmt.qualifier)
                if want is not None and grade>want:
                    raise stmt.token.error(f"{stmt.qualifier} declaration cannot consume a stronger qualifier")
                if not local:
                    qualified[stmt.name]=3 if stmt.mode in {"var","varip"} else want if want is not None else grade
                    if stmt.dtype in types:
                        global_udt_types[stmt.name] = stmt.dtype
                    elif (stmt.mode == "=" and stmt.name not in rebound and stmt.expr.tag == "call"
                            and stmt.expr.value.endswith(".new") and stmt.expr.value[:-4] in types):
                        global_udt_types[stmt.name] = stmt.expr.value[:-4]
                    if (version == 5 and stmt.mode in {"=", "const"}
                            and stmt.name not in rebound and qualified[stmt.name] == 0
                            and _constant_in_scope(stmt.expr, True)):
                        immutable_constants.add(stmt.name)
                if stmt.mode == "const" or stmt.qualifier == "const":
                    if not constant(stmt.expr):
                        raise stmt.token.error("const initializer cannot depend on runtime values")
                    constants.add(stmt.name)
                if not local and stmt.mode=="=" and stmt.name not in rebound:
                    source=stmt.expr
                    if source.tag=="call" and source.value=="request.security":
                        request_aliases[stmt.name]=source
                    elif source.tag=="name" and source.value in request_aliases:
                        request_aliases[stmt.name]=request_aliases[source.value]
                if (not local and stmt.mode in {"=", "const"} and
                        stmt.name not in rebound and stmt.name not in may_shadow and
                        stmt.dtype in {None,"int","float","bool","string"} and
                        qualified[stmt.name] <= 2 and
                        remote_scalar_initializer(stmt.expr)):
                    remote_scalars[stmt.name]=stmt
                visible.add(stmt.name)
                if local:
                    local_declared.add(stmt.name)
            elif "." in stmt.name:
                base = stmt.name.split(".",1)[0]
                if base not in visible or base in BUILTINS or base in constants:
                    raise stmt.token.error("invalid field receiver")
            elif stmt.name in constants or stmt.name in read_only:
                raise stmt.token.error(f"cannot reassign read-only variable: {stmt.name}")
            elif stmt.name not in visible or stmt.name in BUILTINS:
                raise stmt.token.error(f"cannot reassign undeclared or built-in variable: {stmt.name}")
            elif not local:
                qualified[stmt.name]=max(qualified.get(stmt.name,3),strength(stmt.expr))
    validate(statements, declared)
    header=statements[0].expr
    if not is_strategy:
        options=indicator_options(header)
    else:
        fields={}
        pos=iter(("title","shorttitle","overlay"))
        named=False
        for a in header.args:
            if a.tag=="kw":
                name,node=a.value,a.args[0];named=True
            elif not named:
                name,node=next(pos,None),a
            else:
                raise a.token.error("positional argument after named argument")
            if name not in STRATEGY_OPTIONS or name in fields:
                raise a.token.error("unknown or duplicate strategy option")
            if node.tag=="number":
                v=int(node.value) if node.value.isdigit() else float(node.value)
            elif node.tag=="lit":
                v=node.value
            elif node.tag=="name" and node.value in STRATEGY_CONSTANTS:
                v=STRATEGY_CONSTANTS[node.value]
            else:
                raise node.token.error("strategy settings must be supported constants")
            if name=="backtest_fill_limits_assumption" and (type(v) is not int or not 0<=v<=1_000_000):
                raise node.token.error("backtest_fill_limits_assumption must be bounded nonnegative integer ticks")
            if name=="close_entries_rule" and (type(v) is not str or v not in ("FIFO","ANY")):
                raise node.token.error('close_entries_rule must be "FIFO" or "ANY"')
            fields[name]=v
        if type(fields.get("title")) is not str or not fields["title"]:
            raise header.token.error("strategy title required")
        options=tuple(fields.items())
    if expanded_alias_uses:
        def lower_expr(expr):
            replacement=expanded_alias_uses.get(expr.token)
            if replacement is not None and expr.tag=="name":
                return lower_expr(replacement)
            if not expr.args:
                return expr
            args=tuple(map(lower_expr,expr.args))
            return replace(expr,args=args) if any(a is not b for a,b in zip(args,expr.args)) else expr

        def lower_stmt(stmt):
            body=stmt.body if stmt.mode in {"function","method"} else tuple(map(lower_stmt,stmt.body))
            return replace(stmt,expr=lower_expr(stmt.expr),body=body,
                           alternative=tuple(map(lower_stmt,stmt.alternative)))

        statements=tuple(map(lower_stmt,statements))
        functions=[s for s in statements if s.mode in {"function","method"}]
    return Program(tuple(statements),options,tuple(types.values()),tuple(functions),version,frozenset(v5_constant_divisions),frozenset(dynamic_pivot_sites),frozenset(dynamic_momentum_sites),entry_risk_direction,entry_risk_max_qty,
                   frozenset(dynamic_sma_sites),tuple(remote_scalars.values()))
