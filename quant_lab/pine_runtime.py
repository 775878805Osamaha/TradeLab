"""Deterministic Pine v5/v6 subsets; no chart or broker side effects."""
from __future__ import annotations

from collections import deque
from fractions import Fraction
from copy import deepcopy
from dataclasses import dataclass, replace
import math
import operator

from pine_timezone import CALENDAR_PARTS, WEEKDAY_CONSTANTS, calendar_part
from pine_frontend import (MODE_CONSTANTS, VOLUME_SERIES, TIMEFRAME_UNIT_FLAGS, REMOTE_FIELDS, REMOTE_NAMES, STRATEGY_COMMANDS, STRATEGY_VALUES, STRATEGY_GETTERS, STRATEGY_GETTER_TYPES,
                           STRATEGY_CONSTANTS, OUTPUT_CALLS, LOG_CALLS, VISUAL_CONSTANTS, TA_NAMED_SIGNATURES, ENTRY_RISK_DIRECTIVES,
                           INPUT_FORM_NAMES, INPUT_SOURCE_FIELDS, input_form_arguments, PineError, compile_pine)
from pine_table_point import (TABLE_OPERATIONS, POINT_OPERATIONS, POINT_DRAWING_OPERATIONS,
                              TABLE_POINT_CONSTANTS, PineTableStore, PineChartPoint,
                              call_chart_point, dispatch_point_drawing)
from pine_margin import MarginPolicy
from pine_broker_snapshot import snapshot_broker_for_bar
from pine_ta_snapshot import snapshot_ta
from pine_strategy import BrokerSnapshot, PineBroker, PineBrokerError, StrategyConfig
from pine_primitives import (COLOR_CONSTANTS, COLOR_CONSTANTS_V5, INPUT_NAMES, MATH_CONSTANTS, MISSING,
                             PRICE_AVERAGE_FIELDS, SCALAR_FLOAT_MATH, PineColor,
                             bind_args, call_color, call_input, call_string,
                             timeframe_seconds, call_timestamp)
from pine_mtf import FixedTimeframeFeed, IncrementalFixedFeed, TimedValue
from pine_session_feed import ObservedTimeframeFeed, ObservedValue
from pine_session_clock import session_clock_bar
from pine_compact_fields import CompactFields
from pine_graph import (DEFAULT_PERSISTENT_CELLS, PineObject, check_cell_budget,
                        object_ids, persistence_root_ids)
from pine_graph_index import indexed_object_graph
from pine_object_journal import ObjectMutationJournal
from pine_request_receipt import RequestReceipt, capture as capture_request
from pine_feed_context import FeedIdentity, RequestContext, RequestObservation, closed_intrabars, raw_observation
from pine_ta import TA_NAMES
from pine_ta_extended import DYNAMIC_EXTREMA, DYNAMIC_MOMENTUM, DYNAMIC_PIVOTS, TA_EXTENDED_NAMES, make_ta_call
from pine_ta_statistics import TA_DISPERSION_ARITIES, TA_STATISTICS_NAMES
from pine_ta_stage12 import TA_STAGE12_NAMES, TAStage12Call
from pine_series_ops import SERIES_TA_NAMES, SeriesCall, lagged_expression
from pine_alerts import ALERT_FREQUENCIES, AlertIteration
from pine_tabular_collections import (
    MAP_NAMED_PARAMETERS, MATRIX_AGGREGATES, MATRIX_NAMED_PARAMETERS, MATRIX_READ_SCANS, PineMap, PineMatrix,
    matrix_inspection_work,
    construct_map, construct_matrix, dispatch_map, dispatch_matrix, matrix_product_work, matrix_rank_work,
)
from pine_drawings import DRAWING_CONSTANTS, DRAWING_OPERATIONS, PineDrawingRef, PineDrawingError, PineDrawingStore
from pine_collections import (
    PineArray, PineCollectionError, ARRAY_FACTORIES, ARRAY_OPTION_SIGNATURES,
    ARRAY_ORDER_METHODS, ARRAY_VALUE_ARITIES, construct_array, dispatch_array,
)
from pine_array_udt_order import sort_udt_array



_TA_DIRECT_NAMESPACE = dict.fromkeys(
    ("ta." + name for name in TA_NAMES | TA_EXTENDED_NAMES | TA_STATISTICS_NAMES |
     TA_STAGE12_NAMES | SERIES_TA_NAMES), "ta")
_TA_DIRECT_NAMESPACE["math.sum"] = "math"
_DRAWING_DISPATCH = DRAWING_OPERATIONS | TABLE_OPERATIONS | POINT_OPERATIONS | POINT_DRAWING_OPERATIONS
_ASSIGNMENT_MODES = frozenset(("=", "var", "varip", "const", ":=", "+=", "-=", "*=", "/=", "%="))
_HISTORY_TAGS = frozenset(("history", "dynamic_history"))
_SCALAR_FIELD_TYPES = {"int": int, "float": float, "bool": bool, "string": str, "color": PineColor}
_REFERENCE_FIELD_TYPES = frozenset(("line", "box", "label", "table", "chart.point"))
_INPUT_CACHE_TYPES = frozenset((int, float, str, bool, PineColor))
_SCALAR_TYPE_NAMES = {int: "int", float: "float", bool: "bool", str: "string", PineColor: "color"}
_NAME_STRATEGY = object()
_STRATEGY_COUNT_VALUES = frozenset({
    "strategy.opentrades", "strategy.closedtrades", "strategy.eventrades",
    "strategy.wintrades", "strategy.losstrades",
})
_NAME_TRUE_RANGE = object()
_native_scalar = None  # Isolated opt-in diagnostic only.
_native_scalar_batch = None

# deepcopy returns these exact atomic types unchanged. Do not admit subclasses
# or copy reference roots separately: one full memo preserves aliases/cycles
# across the entire bank when any root is not atomic.
_ATOMIC_ROLLBACK_TYPES = frozenset((type(None), bool, int, float, str))


def _snapshot_rollback_bank(bank):
    if type(bank) is dict and all(
            type(key) is str and type(value) in _ATOMIC_ROLLBACK_TYPES
            for key, value in bank.items()):
        return bank.copy()
    return deepcopy(bank)


def _expression_names(palette):
    # Right-hand entries win: the existing constant/dynamic namespace
    # precedence is preserved, including precedence over script bindings.
    return (DRAWING_CONSTANTS | MODE_CONSTANTS | palette | ALERT_FREQUENCIES |
            {"ta.tr": _NAME_TRUE_RANGE, "format.mintick": "format.mintick"} |
            TABLE_POINT_CONSTANTS | dict.fromkeys(STRATEGY_VALUES, _NAME_STRATEGY) |
            VISUAL_CONSTANTS | STRATEGY_CONSTANTS | MATH_CONSTANTS | WEEKDAY_CONSTANTS)


_EXPRESSION_NAMES_V5 = _expression_names(COLOR_CONSTANTS_V5)
_EXPRESSION_NAMES_V6 = _expression_names(COLOR_CONSTANTS)



def _input_dependencies(args, expression_names):
    """A small pure input-expression plan; every free local is guarded.

    No calls, history, field/accessor evaluation or mutable input argument
    can reach the cache. Binding values are sampled on the executing bar.
    """
    ordered = {}
    def safe(expr):
        if expr.tag in ("lit", "number"):
            return True
        if expr.tag == "name":
            name = expr.value
            if "." not in name and name not in expression_names:
                ordered[name] = None
                return True
        if expr.tag in ("kw", "tuple") or expr.tag == "unary" and expr.value in ("+", "-"):
            return all(map(safe, expr.args))
        return False
    # Preserve the dynamic active-flag validation path.
    if any(arg.tag == "kw" and arg.value == "active" and arg.args[0].tag == "name" for arg in args):
        return None
    return tuple(ordered) if all(map(safe, args)) else None


@dataclass(frozen=True)
class Bar:
    time: int
    time_close: int
    open: float
    high: float
    low: float
    close: float
    volume: float

    # Read-only projections of this admitted candle, not separately supplied
    # series. Remote merge code selects the candle before reading any field.
    @property
    def hl2(self):
        return (self.high + self.low) / 2

    @property
    def hlc3(self):
        return (self.high + self.low + self.close) / 3

    @property
    def ohlc4(self):
        return (self.open + self.high + self.low + self.close) / 4

    @property
    def hlcc4(self):
        return (self.high + self.low + self.close + self.close) / 4


@dataclass(frozen=True)
class PineTicker:
    symbol: str
    modifier: str


@dataclass(frozen=True)
class PinePlotRef:
    site: tuple[int,int]
    owner: object
    def __deepcopy__(self,memo):
        return self


def ref_type(value):
    return value.kind if isinstance(value, (PineObject,PineDrawingRef,PineChartPoint)) else "color" if isinstance(value,PineColor) else None


@dataclass(frozen=True)
class StrategyStepReceipt:
    time: int
    time_close: int
    evaluation: BrokerSnapshot
    post_fill: BrokerSnapshot


@dataclass(frozen=True)
class TickOutput:
    bar_index: int
    confirmed: bool
    plots: tuple[tuple[str, int | float | None], ...]
    logs: tuple[str, ...]
    alerts: tuple = ()
    visuals: tuple = ()


def number(value):
    kind = type(value)
    if kind is float:
        return math.isfinite(value)
    return kind is int and -9223372036854775808 <= value < 9223372036854775808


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
        # Comparison expressions are bool in v6 even when their inputs have
        # no data. A literal na operand is rejected by the frontend.
        if a is None or b is None:
            return False
        # Classify operands once. Preserve exact i64 range checks, nine
        # decimal comparison rounding for floats, and bool/non-numeric rules.
        at, bt = type(a), type(b)
        if at is int and bt is int:
            if not (-9223372036854775808 <= a < 9223372036854775808
                    and -9223372036854775808 <= b < 9223372036854775808):
                raise t.error("unsupported comparison operand types")
        elif at is float and bt is float and math.isfinite(a) and math.isfinite(b):
            a,b=round(a,9),round(b,9)
        elif number(a) and number(b):
            a,b=round(float(a),9),round(float(b),9)
        elif not (at is bt and at in (bool, str, PineColor) and op in {"==", "!="}):
            raise t.error("unsupported comparison operand types")
        return COMPARE[op](a, b)
    if a is None or b is None:
        other = b if a is None else a
        if other is None or number(other):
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
    result = a//b if op=="/" and type(a) is type(b) is int and a%b==0 else ARITHMETIC[op](a,b)
    if not number(result):
        raise t.error("numeric result is outside supported range")
    return result


def valid_bar(bar):
    return isinstance(bar,Bar) and (
        type(bar.time) is type(bar.time_close) is int and 0 <= bar.time < bar.time_close < 2**63
        and all(number(x) for x in (bar.open,bar.high,bar.low,bar.close,bar.volume))
        and bar.low <= min(bar.open,bar.close) <= max(bar.open,bar.close) <= bar.high and bar.volume>=0
    )



def requested_worker_program(program,item):
    """Rebuild precisely the immutable dependencies, with original input tokens."""
    scalars={stmt.name:stmt for stmt in program.remote_scalars}
    names=set()
    pending=[item]
    while pending:
        expr=pending.pop()
        if expr.tag=="name" and expr.value in scalars and expr.value not in names:
            names.add(expr.value)
            pending.append(scalars[expr.value].expr)
        pending.extend(expr.args)
    declarations=tuple(x for x in program.statements
                       if x.mode in {"type","function","method"} or
                       (x.name in names and x.mode in {"=", "const"}))
    return replace(program,statements=declarations)

def requested_tuple_arity(expr, functions):
    """Only uniquely resolved UDFs with a direct literal tuple result."""
    if expr.tag!="call":
        return 0
    matches=functions.get(("function",expr.value),())
    if len(matches)!=1:
        return 0
    function=matches[0]
    result=function.expr
    if result.tag=="function_block":
        statement=function.alternative[-1] if function.alternative else None
        if statement is None or statement.name is not None or statement.mode:
            return 0
        result=statement.expr
    return len(result.args) if result.tag=="tuple" else 0


def valid_requested_tuple(value, arity):
    # Reference values, nested tuples and boolean NA qualifiers are outside
    # this first profile. In particular, do not pretend v6 bool can be na.
    return type(value) is tuple and len(value)==arity and all(
        item is None or type(item) in (int,float,str,PineColor) for item in value)


class PineRuntime:
    """Coordinates historical bars and caller supplied realtime updates.

    An open realtime bar is provisional, one close commits per timestamp. A
    failed evaluation does not commit chart state. Pine reference graphs use
    alias-preserving snapshots.
    """
    def __init__(self, source, *, inputs=None, feeds=None, chart_symbol=None, chart_timeframe=None,
                 allow_future=False, chart_standard=None, symbol_mintick=None, symbol_pointvalue=None, exchange_timezone=None, symbol_type=None, right_visible_bar_time=None,
                 statement_budget=10000, observed_feeds=None, observed_chart=False, audit_requests=False,
                 verified_protective_stop_grid=False, audit_strategy=False, diagnostic_equity_sizing=None, verified_bracket_limit_float_noise=False, margin_policy=None,
                 persistent_cell_budget=DEFAULT_PERSISTENT_CELLS, object_mutation_journal=False, compact_object_storage=False, incremental_graph_validation=False, compact_graph_leaf_packets=False, _program=None, _probe=None, _main_timeframe=None, _main_tickerid=None):
        self.program = compile_pine(source) if _program is None else _program
        self._v5 = self.program.version == 5
        self._numeric_literals = {}
        self._function_parameters = {}
        # Pointer-keyed like the compiled source; never part of checkpoint data.
        # Store only exact immutable scalar dependencies, overrides and results.
        self._input_dependency_plans = {}
        self._literal_input_cache = {}
        self.measure_operations=False
        self.last_operation_counts=None
        self._plot_sites = {}
        self._plot_owner = object()
        if type(statement_budget) is not int or not 1000<=statement_budget<=100000:
            raise PineError("statement_budget must be in [1000,100000]")
        self.statement_budget=statement_budget
        self._persistent_cell_budget=check_cell_budget(persistent_cell_budget)
        if type(object_mutation_journal) is not bool or (object_mutation_journal and _probe is not None):
            raise PineError("object_mutation_journal requires a standalone runtime and bool")
        self._object_mutation_journal=object_mutation_journal
        if (type(incremental_graph_validation) is not bool
                or incremental_graph_validation and not object_mutation_journal):
            raise PineError("incremental_graph_validation requires the object mutation journal and bool")
        self._incremental_graph_validation=incremental_graph_validation
        if (type(compact_graph_leaf_packets) is not bool
                or compact_graph_leaf_packets and not incremental_graph_validation):
            raise PineError("compact_graph_leaf_packets requires incremental graph validation and bool")
        self._compact_graph_leaf_packets=compact_graph_leaf_packets
        self._committed_graph_index=None
        if type(compact_object_storage) is not bool:
            raise PineError("compact_object_storage must be bool")
        self._compact_object_storage=compact_object_storage
        self._committed_reference_ids=set()
        self._committed_graph_stats=None
        self._committed_graph_roots=None
        self._probe=_probe
        self._remote_scalar_names=frozenset(x.name for x in self.program.remote_scalars)
        self.probe_value=None
        if type(audit_requests) is not bool:
            raise PineError("audit_requests must be bool")
        self.audit_requests=audit_requests
        self.last_request_receipts=()
        self.last_unavailable_requests=()
        self.last_request_receipts_truncated=False
        self.remote_contexts={}
        self.inputs=dict(inputs or {})
        if not all(isinstance(k,str) and k for k in self.inputs):
            raise PineError("input overrides use nonempty titles or line:column keys")
        if type(allow_future) is not bool:
            raise PineError("allow_future must be bool")
        self.allow_future=allow_future
        self.chart_symbol=chart_symbol
        self.chart_timeframe=chart_timeframe
        self._main_timeframe=_main_timeframe
        if type(observed_chart) is not bool or (observed_chart and not chart_timeframe):
            raise PineError("observed chart requires an explicit chart resolution")
        self.observed_chart=observed_chart
        self.nominal_chart_ms=timeframe_seconds(chart_timeframe)*1000 if (observed_chart or observed_feeds) and chart_timeframe else None
        if chart_standard is not None and type(chart_standard) is not bool:
            raise PineError("chart_standard requires bool when known")
        self.chart_meta={}
        if right_visible_bar_time is not None:
            if type(right_visible_bar_time) is not int or right_visible_bar_time<0:
                raise PineError("right_visible_bar_time requires explicit epoch milliseconds")
            self.chart_meta["chart.right_visible_bar_time"]=right_visible_bar_time
        if symbol_type is not None:
            if type(symbol_type) is not str or not symbol_type:
                raise PineError("symbol_type requires explicit nonempty metadata")
            self.chart_meta["syminfo.type"]=symbol_type
        if exchange_timezone is not None:
            if type(exchange_timezone) is not str or not exchange_timezone:
                raise PineError("exchange_timezone requires explicit nonempty metadata")
            self.chart_meta["syminfo.timezone"]=exchange_timezone
        for k,v in (("syminfo.mintick",symbol_mintick),("syminfo.pointvalue",symbol_pointvalue)):
            if v is not None:
                if not number(v) or v<=0:
                    raise PineError(f"{k} requires positive finite metadata")
                self.chart_meta[k]=v
        self.broker=None
        # Derived, owner-local acceleration; durable checkpoints encode the
        # original ledger and rebuild this prefix only when first needed.
        self._strategy_count_prefix = None
        if type(audit_strategy) is not bool:
            raise PineError("audit_strategy must be bool")
        self.audit_strategy=audit_strategy
        self.last_strategy_receipt: StrategyStepReceipt | None = None
        self._strategy_evaluation_cursor=(0,0)
        self._strategy_post_fill_cursor=(0,0)
        if type(verified_protective_stop_grid) is not bool or (verified_protective_stop_grid and symbol_mintick is None):
            raise PineError("verified protective-stop grid profile requires an explicit mintick")
        if diagnostic_equity_sizing is not None and (symbol_mintick is None or symbol_pointvalue is None):
            raise PineError("diagnostic equity sizing requires explicit tick size and point value")
        if type(verified_bracket_limit_float_noise) is not bool or (verified_bracket_limit_float_noise and symbol_mintick is None):
            raise PineError("verified bracket float cleanup requires explicit tick size")
        options=dict(self.program.indicator_options)
        if margin_policy is not None and (type(margin_policy) is not MarginPolicy
                or symbol_mintick is None or symbol_pointvalue is None):
            raise PineError("margin research requires explicit policy, tick and point value")
        if self.program.statements and self.program.statements[0].expr.value=="strategy":
            for key, value in (("margin_long","long_percent"),("margin_short","short_percent")):
                if key in options and (margin_policy is None or isinstance(options[key],bool)
                        or float(getattr(margin_policy,value))!=options[key]):
                    raise PineError("declared margin requires a matching explicit offline profile")
            if (options.get("commission_type","percent")!="percent"
                    or options.get("default_qty_type","fixed")!="fixed"
                    or any(options.get(k,False) is not False for k in
                           ("calc_on_every_tick","calc_on_order_fills","use_bar_magnifier"))):
                raise PineError("strategy requires fixed sizing, percent fees and bar-close evaluation")
            if options.get("slippage",0) and symbol_mintick is None:
                raise PineError("nonzero slippage requires explicit symbol_mintick")
            limit_verification=options.get("backtest_fill_limits_assumption",0)
            if limit_verification and symbol_mintick is None:
                raise PineError("limit verification requires explicit symbol_mintick")
            try:
                cfg=StrategyConfig(initial_capital=options.get("initial_capital",100000),
                    default_qty=options.get("default_qty_value",1),tick_size=symbol_mintick or 0.01,
                    point_value=symbol_pointvalue or 1,commission_percent=options.get("commission_value",0),
                    verified_protective_stop_grid=verified_protective_stop_grid,
                    diagnostic_equity_sizing=diagnostic_equity_sizing,margin=margin_policy,
                    verified_bracket_limit_float_noise=verified_bracket_limit_float_noise,
                    limit_verification_ticks=limit_verification,slippage_ticks=options.get("slippage",0),
                    process_orders_on_close=options.get("process_orders_on_close",False),
                    pyramiding=options.get("pyramiding",1),
                    close_entries_rule=options.get("close_entries_rule","FIFO"),
                    instrument_tick_bound=symbol_mintick is not None and chart_standard is True)
                self.broker=PineBroker(cfg)
            except PineBrokerError as err:
                raise PineError(str(err)) from err
        if (diagnostic_equity_sizing is not None or verified_bracket_limit_float_noise or margin_policy is not None) and self.broker is None:
            raise PineError("diagnostic broker profile requires a strategy")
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
            # Pine v6 returns an explicit multiplier. Keep the original
            # argument for market identity and feed lookup, not presentation.
            timeframe_label = chart_timeframe
            if suffix and (not number_text or number_text == "1"):
                if self._v5 and suffix in ("D", "W", "M"):
                    timeframe_label = suffix
                elif not self._v5:
                    timeframe_label = "1" + suffix
            if not self._v5 and self._probe is None:
                self._main_timeframe = timeframe_label
            self.chart_meta.update({"timeframe.period":timeframe_label,
                "timeframe.isdaily":suffix=="D","timeframe.isweekly":suffix=="W",
                "timeframe.ismonthly":suffix=="M","timeframe.isminutes":suffix=="",
                "timeframe.isseconds":suffix=="S","timeframe.isintraday":suffix in ("","S"),
                "timeframe.isdwm":suffix in ("D","W","M"),
                "timeframe.multiplier":int(number_text or "1")})
        if not self._v5 and self._main_timeframe is not None:
            self.chart_meta["timeframe.main_period"] = self._main_timeframe
        if chart_symbol:
            if not isinstance(chart_symbol,str):
                raise PineError("chart symbol requires a string")
            prefix,sep,ticker=chart_symbol.partition(":")
            self.chart_meta.update({"syminfo.tickerid":chart_symbol,"syminfo.prefix":prefix if sep else "",
                                    "syminfo.ticker":ticker if sep else prefix})
        self._main_tickerid = chart_symbol if self._probe is None else _main_tickerid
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
        for key,bars in (observed_feeds or {}).items():
            if (not isinstance(key,tuple) or len(key)!=2 or not isinstance(key[0],str)
                    or not key[0] or len(key[0])>128):
                raise PineError("observed feeds keyed by (symbol, timeframe)")
            try:
                period=timeframe_seconds(key[1])*1000
                ctx=(key[0],period)
                rows=tuple(bars)
                if ctx in self.feeds:
                    raise ValueError("duplicate fixed and observed feed")
                if not 0<len(rows)<=1_000_000 or any(not valid_bar(b) for b in rows):
                    raise ValueError("observed feed requires 1..1000000 valid OHLCV bars")
                self.feeds[ctx]=ObservedTimeframeFeed(period,
                    (ObservedValue(b.time,b.time_close,b) for b in rows))
                if chart_symbol==key[0] and period==self.nominal_chart_ms:
                    self.observed_chart=True
            except (ValueError,TypeError) as err:
                raise PineError(str(err)) from err
        self.history = {}
        self.expression_history={}
        self.local_history={}
        self.alert_once_bar=None
        self.persistent = {}
        self.intrabar = {}
        self.types = {}
        self.ta = {}
        self.tables=None
        self.committed_tables=None
        self.drawings=None
        self.committed_drawings=None
        self.drawing_limits={k:v for k,v in self.program.indicator_options if k.endswith("_count")}
        self.functions={}
        for f in self.program.functions:
            parameters = tuple(n for n, _, _ in f.body)
            direct = len(set(parameters)) == len(parameters) and all(kind is None for _, kind, _ in f.body)
            self._function_parameters[(f.token.line, f.token.column)] = (parameters, direct)
            self.functions.setdefault((f.mode,f.name),[]).append(f)
        self.schema = {stmt.expr.value: stmt.body for stmt in self.program.types}
        scalar_dtypes = frozenset(("int", "float", "bool", "string"))
        self._compact_scalar_names = {
            kind: frozenset(f.name for f in fields if f.dtype in scalar_dtypes)
            for kind, fields in self.schema.items()
        } if compact_object_storage else {}
        self.pending = None
        self.last_close = None
        self._prior_chart_close = None
        self.last_open_width = None
        self._committed_replay_route = None
        self._last_request_asof = None
        self._daily_open_witness = None
        self._observes_daily_open = False
        self.count = 0
        self._depth = {}
        price_inputs = set()
        volume_inputs = set()

        def collect(e):
            if e.tag == "call" and e.value == "request.security":
                selection=next((a.args[0] for a in e.args
                                if a.tag=="kw" and a.value=="expression"),
                               e.args[2] if len(e.args)>2 and e.args[2].tag!="kw" else None)
                if selection is not None:
                    items=selection.args if selection.tag=="tuple" else (selection,)
                    if any((i.tag=="name" and i.value=="open") or
                           (i.tag=="history" and i.value==("open",0)) for i in items):
                        self._observes_daily_open=True
            series = e.value[0] if e.tag == "history" else (
                e.value if e.tag in {"name", "dynamic_history"} else None)
            if series in VOLUME_SERIES:
                volume_inputs.add(series)
            if e.tag == "name" and e.value in PRICE_AVERAGE_FIELDS:
                price_inputs.add(e.value)
            if e.tag=="call" and e.value=="max_bars_back":
                series,length=e.args
                name = series.value
                self._depth[name] = max(self._depth.get(name, 0), int(length.value))
                if name in CALENDAR_PARTS:
                    self._depth["time"] = max(self._depth.get("time", 0), int(length.value))
            if e.tag == "history":
                name, offset = e.value
                if name in CALENDAR_PARTS:
                    self._depth["time"] = max(self._depth.get("time", 0), offset)
                if name in PRICE_AVERAGE_FIELDS:
                    price_inputs.add(name)
                self._depth[name] = max(self._depth.get(name, 0), offset)
            elif e.tag == "dynamic_history":
                if e.value in PRICE_AVERAGE_FIELDS:
                    price_inputs.add(e.value)
                self._depth[e.value] = 5000
                if e.value in CALENDAR_PARTS:
                    self._depth["time"] = 5000
            for arg in e.args:
                collect(arg)

        def scan(statements):
            for s in statements:
                collect(s.expr)
                if s.mode not in {"function","method"}:
                    scan(s.body)
                scan(s.alternative)
        try:
            scan(self.program.statements)
            if _probe is not None:
                collect(_probe)
        finally:
            # Each traversal callback is self-recursive; collect also holds
            # the runtime. Construction must not leave this ownership cycle.
            scan = collect = None
        self._volume_inputs = tuple(sorted(volume_inputs))
        self._price_inputs = tuple(sorted(price_inputs))
        self._strategy_history_names = tuple(
            sorted(name for name in STRATEGY_VALUES if self._depth.get(name))
        )

    def step(self, bar, *, mode="historical", confirmed=True, dataset_last=None, last_confirmed_history=None,
             request_context=None, request_observation=None, _collect_output=True):
        # Private Replay-only call. Transient per-bar receipts can be skipped
        # when the owner guarantees this bar is neither returned nor saved.
        # Every expression, validation and persistent mutation still executes.
        if type(_collect_output) is not bool or not _collect_output and mode != "replay":
            raise PineError("only Replay may omit transient output")
        if mode not in {"historical", "replay", "realtime"} or type(confirmed) is not bool:
            raise PineError("invalid execution mode or confirmed flag")
        if request_context is not None and (type(request_context) is not RequestContext
                or request_context.mode != mode):
            raise PineError("request context must match execution mode")
        route=(request_context.session_id,request_context.panel_id) if mode=="replay" and request_context else None
        if self._committed_replay_route is not None and route!=self._committed_replay_route:
            raise PineError("a new Replay route requires a new runtime")
        if request_context and request_context.chart_ticker_id and not self.chart_symbol:
            raise PineError("qualified chart ticker requires canonical chart symbol")
        if mode != "realtime" and not confirmed:
            raise PineError("historical/replay inputs must be closed")
        if not valid_bar(bar):
            raise PineError("invalid OHLCV or timestamp")
        if self.observed_chart and bar.time_close-bar.time>self.nominal_chart_ms:
            raise PineError("observed chart bar exceeds its nominal resolution")
        if self.last_close is not None and bar.time < self.last_close:
            raise PineError("overlapping or already committed bar")
        if request_observation is not None:
            if (type(request_observation) is not RequestObservation or mode!="realtime"
                    or request_context is None
                    or not bar.time <= request_observation.asof_ms <= bar.time_close
                    or confirmed!=(request_observation.asof_ms==bar.time_close)):
                raise PineError("live request observation must match the provisional or confirmed chart revision")
            if self.pending is not None and self._last_request_asof is not None and request_observation.asof_ms<self._last_request_asof:
                raise PineError("live request observations must not move backwards")
            for identity, preview in request_observation.developing.items():
                if (not valid_bar(preview) or preview.time_close-preview.time>identity.period_ms
                        or not preview.time <= request_observation.asof_ms < preview.time_close):
                    raise PineError("developing feed observation is out of scope")
        if self.pending is not None:
            prior = self.pending
            if (mode != "realtime" or bar.time != prior.time or bar.time_close != prior.time_close
                    or bar.open != prior.open or bar.high < prior.high or bar.low > prior.low
                    or bar.volume < prior.volume):
                raise PineError("invalid update of the still-open realtime bar")
        live = mode == "realtime"
        day_ms = 86_400_000
        day_open_ms = bar.time // day_ms * day_ms
        chart_width = bar.time_close - bar.time
        fixed_standard = (
            self._observes_daily_open and self._probe is None and not self.observed_chart and
            self.chart_meta.get("chart.is_standard") is True and
            self.chart_meta.get("syminfo.timezone") == "UTC" and
            self.chart_timeframe is not None and
            0 < chart_width < day_ms and day_ms % chart_width == 0 and
            bar.time % chart_width == 0 and timeframe_seconds(self.chart_timeframe)*1000 == chart_width
        )
        daily_witness = self._daily_open_witness if fixed_standard else None
        if daily_witness is not None and daily_witness[0] != day_open_ms:
            daily_witness = None
        if fixed_standard and bar.time == day_open_ms:
            # Admitted chart-bar open is immutable, even on live revisions.
            # Never inspect the requested daily archive's active row.
            daily_witness = (day_open_ms, bar.open)
        v5 = self._v5
        palette = COLOR_CONSTANTS_V5 if v5 else COLOR_CONSTANTS
        expression_names = _EXPRESSION_NAMES_V5 if v5 else _EXPRESSION_NAMES_V6
        resolve_name = expression_names.get
        if v5:
            def condition(value, token):
                if value is None:
                    return False
                if number(value):
                    return value != 0
                return boolean(value, token)
        else:
            condition = boolean
        request_receipts=[] if self.audit_requests else None
        requests_truncated=False
        unavailable_requests=[]
        current = dict(open=bar.open, high=bar.high, low=bar.low, close=bar.close,
                       volume=bar.volume, time=bar.time, time_close=bar.time_close, bar_index=self.count)
        for name in self._price_inputs:
            current[name] = getattr(bar, name)
        current.update(self.chart_meta)
        def chart_true_range():
            prior = self._prior_chart_close
            return None if prior is None else max(bar.high-bar.low, abs(bar.high-prior), abs(bar.low-prior))
        if self._depth.get("ta.tr"):
            current["ta.tr"]=chart_true_range()
        qualified_ticker=request_context.chart_ticker_id if request_context else None
        if qualified_ticker is not None:
            current["syminfo.tickerid"]=qualified_ticker
        if not v5:
            main_id = (qualified_ticker if self._probe is None else None) or self._main_tickerid
            if main_id is not None:
                current["syminfo.main_tickerid"] = main_id
        current.update({"barstate.isfirst": self.count == 0,
                        "barstate.isnew": not live or self.pending is None,
                        "barstate.isconfirmed": confirmed, "barstate.ishistory": not live,
                        "barstate.isrealtime": live})
        # Local copy-on-step keeps failed updates atomic and preserves aliases
        # within each rollback bank. Mixed persistence aliases are rejected.
        measured={} if self.measure_operations else None
        if measured is not None:
            from time import perf_counter
            snapshot_started=perf_counter()
        journal = None
        if self._object_mutation_journal:
            # A trusted host can deepcopy the VM for an in-memory Replay
            # checkpoint. Python objects are newly allocated in that clone,
            # so integer identity metadata must be re-derived before writes.
            roots=persistence_root_ids(self.persistent.values())
            if roots != self._committed_graph_roots:
                stats={}
                rebuilt=(indexed_object_graph(
                    self.persistent.values(), cell_budget=self._persistent_cell_budget,
                    pack_leaves=self._compact_graph_leaf_packets)
                    if self._incremental_graph_validation else None)
                if rebuilt is None:
                    self._committed_graph_index=None
                    self._committed_reference_ids=object_ids(
                        self.persistent.values(), cell_budget=self._persistent_cell_budget, stats=stats)
                else:
                    self._committed_graph_index, self._committed_reference_ids, stats=rebuilt
                self._committed_graph_roots, self._committed_graph_stats=roots, stats
            journal=ObjectMutationJournal(self._committed_reference_ids)
        persistent = _snapshot_rollback_bank(self.persistent) if journal is None else self.persistent.copy()
        intrabar = _snapshot_rollback_bank(self.intrabar)
        if measured is not None:
            measured["root_snapshot_seconds"]=perf_counter()-snapshot_started
            measured["persistent_roots"]=len(persistent)+len(intrabar)
        types = self.types.copy()
        ta_updates={}
        local_samples={}
        local_keys={}
        alert_eval=None

        if dataset_last is not None:
            if type(dataset_last) is not bool:
                raise PineError("dataset_last must be boolean")
            current["barstate.islast"]=dataset_last
        if live:
            current["barstate.islast"]=True
        if last_confirmed_history is not None:
            if type(last_confirmed_history) is not bool:
                raise PineError("last_confirmed_history must be boolean")
            current["barstate.islastconfirmedhistory"]=last_confirmed_history

        def ta_call(t, fn,args, *, dynamic=False):
            nonlocal tuple_hint
            if measured is not None:
                measured["ta_calls"]=measured.get("ta_calls",0)+1
            site=(tuple(callsites),t.line,t.column)
            # Only the closing execution is persisted; repeated evaluations of
            # a lexical site in this same bar start from its prior committed state.
            old=self.ta.get(site)
            call=snapshot_ta(old) if old is not None else (
                SeriesCall(fn) if fn in SERIES_TA_NAMES or fn in {"sum", "fixnan", "dynamic_sma"} else
                TAStage12Call(fn) if fn in TA_STAGE12_NAMES else make_ta_call(fn,dynamic=dynamic))
            try:
                out=call.update(*args)
            except (ValueError,OverflowError) as err:
                raise t.error(str(err)) from err
            ta_updates[site]=call
            # These documented TA overloads return tuples of series float.
            # Preserve that type on a missing component without substituting
            # a value or carrying hints between nested destructures.
            if (tuple_hint is not None and type(out) is tuple and len(out)==3
                    and (fn in {"bb", "kc", "dmi", "macd"}
                         or fn=="vwap" and len(args)==4)
                    and any(value is None for value in out)):
                tuple_hint = out, ("float",)*3
            return out

        for name in self._volume_inputs:
            if name in {"ta.wvad", "ta.iii"}:
                # These are signed per-bar flow, not accumulators.
                spread = bar.high - bar.low
                numerator = (bar.close - bar.open if name == "ta.wvad" else
                             (bar.close - bar.low) - (bar.high - bar.close))
                value = numerator / spread * bar.volume if spread else None
                current[name] = value if value is not None and math.isfinite(value) else None
                continue
            old = self.ta.get((name,))
            is_volume_index = name in {"ta.nvi", "ta.pvi"}
            call = snapshot_ta(old) if old is not None else SeriesCall(name[3:] if is_volume_index else "cum")
            prior = self._prior_chart_close
            value = None
            if is_volume_index:
                try:
                    current[name] = call.update(bar.close, prior, bar.volume)
                except (ValueError, OverflowError) as err:
                    raise PineError(str(err)) from err
                ta_updates[(name,)] = call
                continue
            if name == "ta.wad":
                # Uses actual prior committed close and true high/low, not the
                # last time a lexical branch happened to read the series.
                value = (bar.close - min(bar.low, prior)
                         if prior is not None and bar.close > prior else
                         bar.close - max(bar.high, prior)
                         if prior is not None and bar.close < prior else 0.0)
            elif prior is not None:
                if name == "ta.obv":
                    value = ((bar.close > prior) - (bar.close < prior)) * float(bar.volume)
                elif prior != 0:
                    value = ((bar.close - prior) / prior) * bar.volume
            try:
                current[name] = call.update(value)
            except (ValueError, OverflowError) as err:
                raise PineError(str(err)) from err
            ta_updates[(name,)] = call

        def observe_binding(name):
            key=local_keys.get(name)
            depth=self._depth.get(name,0)
            if key is None or not depth:
                return
            v=current[name]
            if v is not None and type(v) not in (int,float,str,bool,PineColor):
                return
            local_samples[key]=(v,depth)

        def alert_call(e):
            nonlocal alert_eval
            t=e.token
            args,kws=args_values(e.args,t)
            if alert_eval is None:
                alert_eval=AlertIteration(bar,live,confirmed,self.alert_once_bar==bar.time)
            try:
                if e.value=="alert":
                    p=bind_args(args,kws,("message","freq"),required=1)
                    alert_eval.emit(p["message"],p.get("freq","once_per_bar"),(t.line,t.column))
                else:
                    p=bind_args(args,kws,("condition","title","message"),required=1)
                    alert_eval.condition(p["condition"],p.get("title",""),p.get("message",""),(t.line,t.column))
            except ValueError as err:
                raise t.error(str(err)) from err
            return None
        if _collect_output:
            plots, logs, visuals = [], [], []
        else:
            plots = logs = visuals = None
        visual_count = 0
        broker=None
        if self.broker is not None:
            if live:
                raise PineError("strategy realtime intrabar execution is not modeled")
            broker=snapshot_broker_for_bar(self.broker)
            try:
                broker.on_bar_open(self.count,bar.open,high=bar.high,low=bar.low,close=bar.close)
                broker.mark_close(self.count,bar.close)
            except PineBrokerError as err:
                raise PineError(str(err)) from err
        expression_samples={}

        # A UDT name takes precedence in the existing type checker. Exact
        # built-in scalar fast matches are safe only when no schema shadows it.
        builtin_scalars = (_SCALAR_FIELD_TYPES if not self.schema else
                           {k: v for k, v in _SCALAR_FIELD_TYPES.items() if k not in self.schema})
        exact_scalar = builtin_scalars.get

        def typed(value,dtype,t):
            if type(value) is exact_scalar(dtype):
                return value
            if dtype.startswith("array<"):
                okay = value is None or isinstance(value,PineArray) and dtype == f"array<{value.element_type}>"
            elif dtype.startswith(("map<","matrix<")):
                okay=value is None or infer(value)==dtype
            elif dtype=="plot":
                okay=isinstance(value,PinePlotRef) and value.owner is self._plot_owner
            elif dtype=="string" and isinstance(value,PineTicker):
                okay=True
            elif dtype in self.schema or dtype in _REFERENCE_FIELD_TYPES:
                okay = value is None or ref_type(value) == dtype
            else:
                okay = (dtype == "float" and number(value)
                        or type(value) is _SCALAR_FIELD_TYPES[dtype]
                        or value is None and (v5 or dtype != "bool"))
            if not okay:
                raise t.error(f"value does not match supported type {dtype}")
            return float(value) if value is not None and dtype == "float" else value

        def field_value(path,t, *, history=False):
            bits = path.split(".")
            obj = current[bits[0]]
            for index, part in enumerate(bits[1:], 1):
                if not isinstance(obj,(PineObject,PineChartPoint)):
                    raise t.error(f"unknown field or invalid receiver: {path}")
                if history and not v5 and index == len(bits)-1 and isinstance(obj, PineObject):
                    raise t.error("Pine v6 cannot history-reference UDT fields directly; assign the field to a variable first")
                obj = obj.fields.get(part, MISSING)
                if obj is MISSING:
                    raise t.error(f"unknown field or invalid receiver: {path}")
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
            def field_default(expr):
                if expr.tag == "name" and expr.value in REMOTE_FIELDS:
                    # A declaration's default belongs to the bar context.
                    # A caller-local parameter named close must not replace it.
                    return self.count if expr.value == "bar_index" else getattr(bar, expr.value)
                return evaluate(expr)

            values={f.name:typed(result[f.name] if f.name in result else field_default(f.expr),
                                 f.dtype,f.token) for f in fields}
            return PineObject(kind, CompactFields(
                values, scalar_names=self._compact_scalar_names[kind]
            ) if self._compact_object_storage else values)

        def copy_udt(obj):
            # Keep nested UDT/collection identities, copy only the field map.
            return PineObject(obj.kind, obj.fields.copy())

        def calculated_series(key,feed,symbol,frame,item,gaps,lookahead,security,*,
                              live_fixed_interval=None,live_lower_asof=None,tuple_arity=0):
            offset=0
            if item.tag=="expr_history" and isinstance(item.value,int):
                offset=item.value
                item=item.args[0]
            if not offset and security and lookahead=="on":
                offset,item=lagged_expression(item,self._remote_scalar_names)
            observed=isinstance(feed,ObservedTimeframeFeed)
            nominal=(self.nominal_chart_ms if observed else None) or bar.time_close-bar.time
            if (security and lookahead=="on" and feed.interval_ms>nominal
                    and not offset and not self.allow_future):
                raise ValueError("unoffset higher-timeframe lookahead would expose future data")
            if live_fixed_interval is not None and not offset:
                raise ValueError("live calculated HTF expressions require a positive confirmed offset")
            key=(*key,item.token.line,item.token.column,offset)
            if key not in self.remote_contexts:
                if len(self.remote_contexts)>=40:
                    raise ValueError("requested context budget exhausted")
                # The child shares grammar/symbol definitions, not chart
                # variables, intrabar state, broker, alerts, or drawing state.
                program=requested_worker_program(self.program,item)
                child=PineRuntime("",inputs=self.inputs,chart_symbol=symbol,chart_timeframe=frame,
                                  compact_object_storage=self._compact_object_storage,
                                  chart_standard=self.chart_meta.get("chart.is_standard"),
                                  observed_chart=observed,_program=program,_probe=item,
                                  _main_timeframe=self._main_timeframe,
                                  _main_tickerid=current.get("syminfo.main_tickerid"))
                if item.tag == "call" and item.value == "request.security":
                    # Nested selection is compiler-fenced to a bounded scalar chain.
                    # Share read-only input registries and raw projections, never chart
                    # variables, order/drawing state, or evaluated child series.
                    child.feeds=self.feeds
                    child.remote_series=self.remote_series
                self.remote_contexts[key]=(child,feed.calculated([]) if observed else IncrementalFixedFeed(feed.interval_ms))
            child,series=self.remote_contexts[key]
            cutoff=bar.time_close if live_lower_asof is None else live_lower_asof
            # Do not evaluate the active higher bucket for a lagged
            # request, even when it closes on the same chart close. An
            # observed feed must use the selected prior candle's actual close.
            if (security and lookahead=="on" and offset and
                    feed.interval_ms>(live_fixed_interval or nominal)):
                if observed:
                    cutoff=feed.confirmed_lookahead_cutoff(bar.time,offset)
                    if cutoff is None:
                        return series,offset
                else:
                    cutoff=bar.time//feed.interval_ms*feed.interval_ms
            if security and lookahead=="on" and feed.interval_ms>nominal and not offset:
                cutoff=feed.diagnostic_cutoff(bar.time,cutoff) if observed else (bar.time//feed.interval_ms+1)*feed.interval_ms
            for i in range(child.count,len(feed.samples)):
                item_bar=feed.samples[i].value
                if item_bar.time_close>cutoff:
                    break
                child.step(item_bar)
                result=child.probe_value
                if tuple_arity:
                    if not valid_requested_tuple(result,tuple_arity):
                        raise ValueError("requested tuple must return its declared non-boolean scalar components")
                elif result is not None and type(result) not in (int,float,str,bool,PineColor):
                    raise ValueError("requested expressions must return scalar components in this subset")
                if observed:
                    series._value_prefix.append(result)
                else:
                    series.append(TimedValue(item_bar.time,result))
            return series,offset

        def calculated_array(item,values):
            dtype=inferred_expression(item,requested=True)
            if dtype not in ("int","float","bool","string","color"):
                dtype=infer(next((value for value in values if value is not None),None)) or "float"
            return PineArray(dtype,values,reference_type=ref_type)

        # A destructuring evaluation owns at most one result hint. Hints
        # are not script values, cannot leak across a nested destructure,
        # and never enter Replay/checkpoint state.
        tuple_hint = None

        def tuple_result(values, items, *, requested=False):
            nonlocal tuple_hint
            values = tuple(values)
            if tuple_hint is not None and any(value is None for value in values):
                hints = []
                for value, item in zip(values, items):
                    dtype = None
                    if value is None:
                        raw_name = (item.value[0] if item.tag == "history" else
                                    item.value if item.tag == "name" else None)
                        # Remote UDFs/calculated expressions have an
                        # independent type scope; only use exact raw fields
                        # here unless ordinary chart-scope inference applies.
                        if not requested or raw_name in REMOTE_FIELDS:
                            dtype = inferred_expression(item, requested=requested)
                    hints.append(dtype if dtype in {"int", "float", "string", "color"} else None)
                tuple_hint = values, tuple(hints)
            return values

        def request_daily_open(item,feed,ticker,symbol,frame,lookahead,security):
            return (security and fixed_standard and lookahead=="on" and
                    not isinstance(ticker,PineTicker) and symbol==self.chart_symbol and
                    frame in {"D","1D"} and type(feed) is FixedTimeframeFeed and
                    ((item.tag=="name" and item.value=="open") or
                     (item.tag=="history" and item.value==("open",0))))

        def request(e):
            nonlocal requests_truncated
            if measured is not None:
                measured["requested_calls"]=measured.get("requested_calls",0)+1
            t=e.token
            security=e.value=="request.security"
            names=("symbol","timeframe","expression","gaps","lookahead","ignore_invalid_symbol") if security else ("symbol","timeframe","expression","ignore_invalid_symbol")
            args={}
            for i,arg in enumerate(e.args):
                key,expr=(arg.value,arg.args[0]) if arg.tag=="kw" else (names[i],arg)
                args[key]=expr if key=="expression" else evaluate(expr)
            selection=args["expression"]
            tuple_arity=requested_tuple_arity(selection,self.functions)
            if tuple_arity and (not security or live or args.get("lookahead","off")!="off"):
                raise t.error("requested tuple-returning functions require historical or Replay request.security with lookahead_off")
            nested=selection.tag=="call" and selection.value=="request.security"
            scoped=nested or self._probe is not None
            if scoped and (live or request_context is not None
                           or self.observed_chart or args.get("lookahead","off")!="off"):
                raise t.error("nested requests require closed fixed feeds without external routing or lookahead")
            if function_depth and (live or self._probe is not None):
                raise t.error("function-local requests require a chart-level closed execution context")
            if live and (request_context is None or request_observation is None):
                raise t.error("realtime request merging is not implemented without explicit feed observations")
            wanted_symbol=args["symbol"]
            wanted_frame=args["timeframe"]
            if not isinstance(wanted_symbol,(str,PineTicker)) or not isinstance(wanted_frame,str):
                raise t.error("request symbol and timeframe must be strings")
            ticker=self.chart_symbol if wanted_symbol=="" else wanted_symbol
            symbol=ticker.symbol if isinstance(ticker,PineTicker) else ticker
            if qualified_ticker is not None and symbol==qualified_ticker:
                symbol=self.chart_symbol
            frame=self.chart_timeframe if wanted_frame=="" else wanted_frame
            if not isinstance(symbol,str) or not symbol:
                raise t.error("request requires a bound symbol")
            try:
                context=(symbol,timeframe_seconds(frame)*1000)
                if not security:
                    ignore_timeframe=args.get("ignore_invalid_timeframe",False)
                    if type(ignore_timeframe) is not bool:
                        raise ValueError("ignore_invalid_timeframe requires a boolean")
                    nominal=self.nominal_chart_ms or bar.time_close-bar.time
                    if context[1]>nominal:
                        if not ignore_timeframe:
                            raise ValueError("lower_tf does not accept a higher timeframe")
                        return tuple(None for _ in selection.args) if selection.tag=="tuple" else None
                feed=self.feeds.get(context)
                if scoped and (isinstance(ticker,PineTicker) or isinstance(feed,ObservedTimeframeFeed)):
                    raise ValueError("nested requests do not accept transformed or observed feeds")
                ignore=args.get("ignore_invalid_symbol",False)
                if type(ignore) is not bool:
                    raise ValueError("ignore_invalid_symbol requires a boolean")
                state="unknown"
                if request_context is not None:
                    modifier=ticker.modifier if isinstance(ticker,PineTicker) else ""
                    state=request_context.state_at(FeedIdentity(*context,modifier),bar.time)
                if state=="unavailable" or (feed is None and ignore and state!="available"):
                    # Availability is per caller route, no cache poisoning or fabricated
                    # samples. It never overrides the independent lookahead policy.
                    selection=args["expression"]
                    gaps,lookahead=args.get("gaps","off"),args.get("lookahead","off")
                    if gaps not in ("off","on") or lookahead not in ("off","on"):
                        raise ValueError("unsupported gaps or lookahead")
                    nominal=self.nominal_chart_ms or bar.time_close-bar.time
                    items=selection.args if selection.tag=="tuple" else (selection,)
                    if security and lookahead=="on" and context[1]>nominal and not self.allow_future:
                        for item in items:
                            if item.tag=="history":
                                offset=item.value[1]
                            elif item.tag=="expr_history":
                                offset=item.value if isinstance(item.value,int) else 0
                            else:
                                offset,_=lagged_expression(item,self._remote_scalar_names)
                            if not offset:
                                raise ValueError("unoffset higher-timeframe lookahead would expose future data")
                    if security:
                        missing=[None for _ in items]
                    else:
                        missing=[PineArray(inferred_expression(item,requested=True) or "float",
                                           (),reference_type=ref_type) for item in items]
                    if self.audit_requests and len(unavailable_requests)<256:
                        unavailable_requests.append((t.line,t.column,symbol,frame,state))
                    if tuple_arity:
                        return (None,)*tuple_arity
                    if selection.tag=="tuple":
                        return tuple_result(missing, items, requested=True) if security else tuple(missing)
                    return missing[0]
                if feed is None:
                    raise ValueError("requested feed unavailable; no fallback")
                if live:
                    if isinstance(ticker,PineTicker):
                        raise ValueError("live requested transformed feeds are not supported")
                    selection=args["expression"]
                    items=selection.args if selection.tag=="tuple" else (selection,)
                    gaps,lookahead=args.get("gaps","off"),args.get("lookahead","off")
                    nominal=self.nominal_chart_ms or bar.time_close-bar.time
                    if (gaps not in ("off","on") or lookahead not in ("off","on")
                            or max(nominal,context[1])%min(nominal,context[1])):
                        raise ValueError("invalid live requested lookahead or resolution")
                    asof=request_observation.asof_ms
                    preview=request_observation.developing.get(FeedIdentity(*context))
                    caller_width=(timeframe_seconds(self.chart_timeframe)*1000
                                  if security and self.chart_timeframe else nominal)
                    lower_scalar=security and context[1]<caller_width
                    if lower_scalar:
                        # Realtime scalar security selects the current intrabar
                        # for either lookahead mode. Only the verified fixed grid
                        # has unambiguous boundaries here; security_lower_tf
                        # remains the path for actual-edge arrays.
                        if (self.observed_chart or type(feed) is not FixedTimeframeFeed
                                or nominal!=caller_width or bar.time%nominal
                                or bar.time_close-bar.time!=nominal):
                            raise ValueError("live lower-frame scalar requests require aligned fixed grids")
                        if preview is not None:
                            width=context[1]
                            if preview.time%width or preview.time_close-preview.time!=width:
                                raise ValueError("live lower-frame preview is off the requested fixed grid")
                            # At the chart's closing revision a preview may
                            # start precisely at the next chart window. Its
                            # value is not the current window's last intrabar.
                            if preview.time==bar.time_close:
                                preview=None
                    result=[]
                    for item in items:
                        if request_daily_open(item,feed,ticker,symbol,frame,lookahead,security):
                            result.append(daily_witness[1] if daily_witness is not None
                                          and (gaps=="off" or bar.time==day_open_ms) else None)
                            continue
                        field_name=item.value[0] if item.tag=="history" else item.value
                        if item.tag not in {"name","history"} or field_name not in REMOTE_FIELDS:
                            if lower_scalar:
                                raise ValueError("live lower-frame scalar requests support raw fields only")
                            if not security:
                                if bar.time_close-bar.time>nominal:
                                    raise ValueError("live calculated intrabars exceed the nominal chart interval")
                                if (type(feed) is FixedTimeframeFeed and
                                        (bar.time%nominal or bar.time_close-bar.time!=nominal)):
                                    raise ValueError("live calculated intrabars require aligned fixed chart edges")
                                if type(feed) not in (FixedTimeframeFeed,ObservedTimeframeFeed):
                                    raise ValueError("live calculated intrabars require verified provider edges")
                                series,offset=calculated_series(context,feed,symbol,frame,item,gaps,
                                                                lookahead,False,live_lower_asof=asof)
                                result.append(calculated_array(item,closed_intrabars(
                                    series,chart_open=bar.time,asof=asof,offset=offset)))
                                continue
                            if not (lookahead=="on" and type(feed) is FixedTimeframeFeed
                                    and context[1]>nominal and not bar.time%nominal):
                                raise ValueError("live calculated requests require a confirmed fixed HTF grid")
                            series,offset=calculated_series(context,feed,symbol,frame,item,gaps,
                                                            lookahead,security,live_fixed_interval=nominal)
                            result.append(series.security(bar.time,nominal,
                                                          gaps=gaps,lookahead=lookahead,offset=offset))
                            continue
                        field,off=item.value if item.tag=="history" else (item.value,0)
                        val=raw_observation(feed,field=field,offset=off,chart_open=bar.time,asof=asof,
                                            developing=preview,gaps=gaps,lower=not security,
                                            confirmed_fixed_bucket=(security and lookahead=="on" and off>0
                                                and type(feed) is FixedTimeframeFeed and context[1]>nominal))
                        if not security:
                            typ="int" if field in {"bar_index","time","time_close"} else "float"
                            val=PineArray(typ,val,reference_type=ref_type)
                        result.append(val)
                    if selection.tag=="tuple":
                        return tuple_result(result, items, requested=True) if security else tuple(result)
                    return result[0]
                if isinstance(ticker,PineTicker):
                    context=(*context,ticker.modifier)
                    if context not in self.remote_series:
                        prior=None
                        def heikin(_i,sample):
                            nonlocal prior
                            b=sample.value
                            closing=(b.open+b.high+b.low+b.close)/4
                            opening=(b.open+b.close)/2 if prior is None else (prior.open+prior.close)/2
                            new=Bar(b.time,b.time_close,opening,max(b.high,opening,closing),min(b.low,opening,closing),closing,b.volume)
                            prior=new
                            return new
                        self.remote_series[context]=(feed.projected(heikin) if isinstance(feed,ObservedTimeframeFeed)
                            else FixedTimeframeFeed(feed.interval_ms,tuple(TimedValue(sample.open_ms,heikin(i,sample))
                                       for i,sample in enumerate(feed.samples))))
                    feed=self.remote_series[context]
                selection=args["expression"]
                items=selection.args if selection.tag=="tuple" else (selection,)
                values=[]
                for item in items:
                    lookahead=args.get("lookahead","off")
                    gaps=args.get("gaps","off")
                    if request_daily_open(item,feed,ticker,symbol,frame,lookahead,security):
                        if gaps not in {"off","on"}:
                            raise ValueError("unsupported gaps or lookahead")
                        v=daily_witness[1] if daily_witness is not None and (
                            gaps=="off" or bar.time==day_open_ms) else None
                        if request_receipts is not None:
                            if len(request_receipts)<256:
                                request_receipts.append(RequestReceipt(bar.time,bar.time_close,
                                    (t.line,t.column),symbol,frame,gaps,lookahead,0,"open",v,None,
                                    (day_open_ms,day_open_ms+day_ms) if daily_witness is not None else None,
                                    False,False))
                            else:
                                requests_truncated=True
                        values.append(v)
                        continue
                    # Keep observation offsets and fixed alignment identical for
                    # raw and evaluated feeds; do not read arbitrary future rows.
                    if item.tag in {"name","history"} and (
                            item.value[0] if item.tag=="history" else item.value) in REMOTE_FIELDS:
                        name,offset=item.value if item.tag=="history" else (item.value,0)
                        # Resolve only the matching sealed row (or explicitly enabled
                        # historical lookahead row). Raw fields have no executable
                        # state; they share the validated feed's immutable timing.
                        series=feed
                    else:
                        name=None
                        series,offset=calculated_series(context,feed,symbol,frame,item,args.get("gaps","off"),
                                                        args.get("lookahead","off"),security,
                                                        tuple_arity=tuple_arity)
                    observed=isinstance(series,ObservedTimeframeFeed)
                    nominal=self.nominal_chart_ms or bar.time_close-bar.time
                    if security:
                        bounds=(bar.time,bar.time_close,nominal) if observed else (bar.time,bar.time_close-bar.time)
                        v=series.security(*bounds,gaps=args.get("gaps","off"),
                                          lookahead=args.get("lookahead","off"),offset=offset,
                                          allow_future=self.allow_future,field=name,
                                          **({"confirmed_nonaligned":True}
                                             if not observed and not scoped and not self.observed_chart
                                             and not isinstance(ticker,PineTicker) and symbol==self.chart_symbol
                                             and lookahead=="on" and gaps=="off" and offset>0
                                             and series.interval_ms>chart_width
                                             and series.interval_ms % chart_width else {}))
                    else:
                        if observed:
                            v=series.lower_tf(bar.time,bar.time_close,nominal,offset,field=name)
                        else:
                            v=series.lower_tf(bar.time,bar.time_close-bar.time,offset=offset,field=name)
                        if name is None:
                            v=calculated_array(item,v)
                        else:
                            typ="int" if name in {"time","time_close","bar_index"} else "float"
                            v=PineArray(typ,v,reference_type=ref_type)
                    if request_receipts is not None and security:
                        if len(request_receipts)<256:
                            request_receipts.append(capture_request(feed,bar,(t.line,t.column),symbol,frame,
                                args.get("gaps","off"),args.get("lookahead","off"),offset,name or "expression",v,
                                self.allow_future))
                        else:
                            requests_truncated=True
                    values.append(v)
                if tuple_arity and values[0] is None:
                    return (None,)*tuple_arity
                if selection.tag=="tuple":
                    return tuple_result(values, items, requested=True) if security else tuple(values)
                return values[0]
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

        table_previous=None
        def table_store():
            nonlocal table_previous
            if self.tables is None:
                self.tables=PineTableStore()
                self.committed_tables=self.tables.snapshot()
            if table_previous is None:
                table_previous=self.tables.snapshot()
                self.tables.restore(self.committed_tables)
            return self.tables

        def invoke_drawing(name,pos,kwargs,t):
            if measured is not None:
                measured["visual_calls"]=measured.get("visual_calls",0)+1
            def normalize(x):
                return "#{:02X}{:02X}{:02X}{:02X}".format(x.r,x.g,x.b,x.a) if isinstance(x,PineColor) else x
            try:
                pos=tuple(map(normalize,pos))
                kwargs={k:normalize(v) for k,v in kwargs.items()}
                if name in TABLE_OPERATIONS:
                    return table_store().call(name,pos,kwargs,bar_index=self.count)
                if name in POINT_OPERATIONS:
                    return call_chart_point(name,pos,kwargs,bar_index=self.count,bar_time=bar.time)
                store=drawing_store()
                if v5 and name == "label.new" and "textcolor" not in kwargs:
                    point_overload = "point" in kwargs or bool(pos and isinstance(pos[0], PineChartPoint))
                    if len(pos) < (7 if point_overload else 8):
                        kwargs["textcolor"] = "color.black"
                return dispatch_point_drawing(store,name,pos,kwargs,bar_index=self.count,xloc_of=store.xloc_of) if name in POINT_DRAWING_OPERATIONS else store.call(name,pos,kwargs,bar_index=self.count)
            except PineDrawingError as error:
                raise t.error(str(error)) from error

        function_depth=0
        callsites=[]
        def user_invoke(candidates,pos,kws,t,*,fallback=False):
            if measured is not None:
                measured["user_dispatches"]=measured.get("user_dispatches",0)+1
            nonlocal function_depth
            first = candidates[0]
            names, direct = self._function_parameters[(first.token.line, first.token.column)]
            # Fully supplied unique untyped targets cannot hit overload,
            # default-expression or typed-binding logic. Scope/restore and
            # observable parameter history below remain shared.
            if len(candidates) == 1 and direct and not kws and len(pos) == len(names):
                f, binding = first, dict(zip(names, pos))
            else:
                selected=[]
                for f in candidates:
                    names,_=self._function_parameters[(f.token.line, f.token.column)]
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
                if not selected and fallback:
                    return MISSING
                if not selected or len(selected)>1 and selected[0][0]==selected[1][0]:
                    raise t.error("no unique matching user overload")
                _,f,binding=selected[0]
            if function_depth>=16:
                raise t.error("user function exceeds call depth")
            hidden=set(local_keys)|set(binding)
            saved={n:bindings_snapshot(n) for n in hidden}
            for n in hidden:
                if n in global_values and n not in binding:
                    current[n]=global_values[n]
                    for m in (modes,bank_keys,types):
                        m.pop(n,None)
                    local_keys.pop(n,None)
                else:
                    restore_binding(n,(MISSING,)*5)
            current.update(binding)
            function_depth+=1
            callsites.append((t.line,t.column))
            for n,dtype,_ in f.body:
                local_keys[n]=("param",tuple(callsites),n)
                # An explicitly typed missing parameter otherwise has no
                # value from which assignment/tuple binding can infer type.
                if binding[n] is None and dtype in {"int","float","string","color"}:
                    types[n]=dtype
            try:
                if f.expr.tag=="function_block":
                    result=[None]
                    if block(f.alternative,True,result):
                        raise t.error("unexpected flow leaving a function")
                    return result[0]
                return evaluate(f.expr)
            finally:
                for n in binding:
                    observe_binding(n)
                function_depth-=1
                callsites.pop()
                for n,receipt in saved.items():
                    restore_binding(n,receipt)

        def dispatch_collection(dispatch, method, receiver, *args):
            nonlocal remaining
            # Pine v5 rejects user-facing negative indices. Keep internal
            # last()/pop(), user overloads, and v6 bounds unchanged.
            if (v5 and dispatch is dispatch_array and isinstance(receiver, PineArray)
                    and method in ("get", "set", "insert", "remove")
                    and args and type(args[0]) is int and args[0] < 0):
                raise PineCollectionError(f"array.{method} negative index requires Pine v6")
            if (dispatch is dispatch_array and isinstance(receiver,PineArray)
                    and method in {"min", "max"} and args and type(args[0]) is int
                    and args[0] > 0):
                size=len(receiver)
                work=size*max(1,size.bit_length())
                if work > remaining:
                    raise PineCollectionError(f"array.{method} rank exceeds the per-update statement budget")
                remaining-=work
            if dispatch is dispatch_matrix and method in MATRIX_READ_SCANS and not args:
                work=matrix_inspection_work(receiver,method)
                if work > remaining:
                    raise PineCollectionError(f"matrix.{method} exceeds the per-update statement budget")
                remaining-=work
            if dispatch is dispatch_matrix and method == "rank" and not args:
                work=matrix_rank_work(receiver)
                if work > remaining:
                    raise PineCollectionError("matrix.rank exceeds the per-update statement budget")
                remaining-=work
            if dispatch is dispatch_matrix and method == "mult" and len(args) == 1:
                work=matrix_product_work(receiver,args[0])
                if work > remaining:
                    raise PineCollectionError("matrix.mult exceeds the per-update statement budget")
                remaining-=work
            if journal is not None:
                journal.record_collection(receiver, method)
            return dispatch(method, receiver, *args)

        def dispatch_named_tabular(namespace,method,pos,kws,t):
            matrix=namespace=="matrix"
            if matrix and method in {"fill","submatrix"}:
                bounds=("from_row","to_row","from_column","to_column")
                names=("id","value",*bounds) if method=="fill" else ("id",*bounds)
                required=2 if method=="fill" else 1
            else:
                signatures=MATRIX_NAMED_PARAMETERS if matrix else MAP_NAMED_PARAMETERS
                names=signatures.get(method)
                if names is None:
                    raise t.error(f"named arguments are not implemented for {namespace}.{method}")
                required=len(names)
            try:
                selected=bind_args(pos,kws,names,required=required)
                obj=selected[names[0]]
                receiver_type=PineMatrix if matrix else PineMap
                if not isinstance(obj,receiver_type):
                    raise PineCollectionError(f"{namespace} operation requires a non-na {receiver_type.__name__} ID")
                if matrix and method in {"fill","submatrix"}:
                    defaults=(0,obj.row_count,0,obj.column_count)
                    values=tuple(selected.get(name,default) for name,default in zip(bounds,defaults))
                    if method=="fill":
                        values=(selected["value"],*values)
                else:
                    values=tuple(selected[name] for name in names[1:])
                return dispatch_collection(dispatch_matrix if matrix else dispatch_map,method,obj,*values)
            except ValueError as error:
                if isinstance(error,PineError):
                    raise
                raise t.error(str(error)) from error

        def dispatch_array_options(method,pos,kws,t):
            try:
                names, required = ARRAY_OPTION_SIGNATURES[method]
                selected = bind_args(pos, kws, names, required=required)
                receiver=selected[names[0]]
                if method in ARRAY_ORDER_METHODS:
                    schema=self.schema.get(receiver.element_type) if isinstance(receiver,PineArray) else None
                    if schema is not None:
                        if self.program.version!=6:
                            raise PineCollectionError("sorting UDT arrays requires Pine v6")
                        return dispatch_collection(sort_udt_array,method,receiver,schema,
                                                  selected.get("order","order.ascending"),
                                                  selected.get("sort_field",0))
                    if "sort_field" in selected:
                        raise PineCollectionError("sort_field requires an array of user-defined objects")
                rest = tuple(selected[name] for name in names[1:] if name in selected)
                return dispatch_collection(dispatch_array, method, receiver, *rest)
            except ValueError as err:
                if isinstance(err,PineError):
                    raise
                raise t.error(str(err)) from err

        def invoke_postfix(obj,method,pos,kws,t):
            if ("method",method) in self.functions:
                result=user_invoke(self.functions[("method",method)],(obj,*pos),kws,t,fallback=True)
                if result is not MISSING:
                    return result
            if isinstance(obj,PineChartPoint) and method=="copy":
                return invoke_drawing("chart.point.copy",(obj,*pos),kws,t)
            if isinstance(obj,PineDrawingRef):
                return invoke_drawing(obj.kind+"."+method,(obj,*pos),kws,t)
            if isinstance(obj,PineArray) and method in ARRAY_OPTION_SIGNATURES:
                return dispatch_array_options(method,(obj,*pos),kws,t)
            if kws and isinstance(obj,(PineMatrix,PineMap)):
                return dispatch_named_tabular("matrix" if isinstance(obj,PineMatrix) else "map",
                                              method,(obj,*pos),kws,t)
            if kws:
                raise t.error("named built-in collection method arguments are not implemented")
            try:
                if isinstance(obj,PineObject) and method=="copy" and not pos:
                    return copy_udt(obj)
                if isinstance(obj,PineMap):
                    return dispatch_collection(dispatch_map, method,obj,*pos)
                if isinstance(obj,PineMatrix):
                    return dispatch_collection(dispatch_matrix, method,obj,*pos)
                return dispatch_collection(dispatch_array, method,obj,*pos)
            except PineCollectionError as error:
                raise t.error(str(error)) from error

        def session_time(name,args,kws,t):
            p=bind_args(args,kws,("timeframe","session","timezone"))
            raw_frame=p.get("timeframe","")
            session=p.get("session","")
            if not isinstance(raw_frame,str) or not isinstance(session,str):
                raise t.error("timeframe and session must be strings")
            frame=raw_frame or self.chart_timeframe
            interval=bar.time_close-bar.time
            if frame and frame.endswith(("W","M")):
                raise t.error("exchange-calendar weeks/months are not implemented")
            width=timeframe_seconds(frame)*1000 if frame else interval
            comparison_width=self.nominal_chart_ms if self.observed_chart else interval
            if session and session!="24x7":
                zone=p.get("timezone") or self.chart_meta.get("syminfo.timezone")
                edges=session_clock_bar(bar.time,comparison_width,width,session,zone)
                if edges is None:
                    return None
                opened,closed=edges
            else:
                if p.get("timezone") not in (None,"UTC"):
                    raise t.error("timezone conversion needs an explicit session")
                if self.observed_chart:
                    if width!=comparison_width:
                        raise t.error("time() on observed charts requires the chart resolution")
                    opened,closed=bar.time,bar.time_close
                else:
                    if width<interval or width%interval or bar.time%interval:
                        raise t.error("time() only supports fixed aligned UTC upper/equal frames")
                    opened=bar.time//width*width
                    closed=opened+width
            return opened if name=="time" else closed

        def ta_source(expr, positional_index):
            # The positional values are canonicalized by the ordinary binder.
            # Type recovery must inspect the same AST argument, not its order
            # in the source when named parameters were reordered.
            for arg in expr.args:
                if arg.tag == "kw" and arg.value == "source":
                    return arg.args[0]
            return expr.args[positional_index]

        def builtin_ta(e, t, v):
            name = e.value
            if name == "math.sum":
                return ta_call(t, "sum", v)
            fn = name[3:]
            if fn == "tr":
                if len(v) != 1 or type(v[0]) is not bool:
                    raise t.error("ta.tr requires a boolean handle_na")
                # This overload depends on the preceding confirmed chart
                # candle, not the last candle on which this lexical site ran.
                previous_range = chart_true_range()
                return bar.high - bar.low if previous_range is None and v[0] else previous_range
            if fn in {"kc", "kcw"}:
                if len(v) not in (3,4) or len(v)==4 and type(v[3]) is not bool:
                    raise t.error(f"ta.{fn} expects source, length, multiplier and optional bool useTrueRange")
                span=chart_true_range() if len(v)==3 or v[3] else bar.high-bar.low
                return ta_call(t,fn,(*v[:3],span))
            if fn in {"atr", "wpr"} and len(v) == 1:
                v = (bar.high,bar.low,bar.close,*v)
            elif fn in {"highest","highestbars","lowest","lowestbars"} and len(v) == 1:
                v = (bar.high if fn.startswith("highest") else bar.low,*v)
            elif fn in {"pivothigh","pivotlow"} and len(v) == 2:
                v = (bar.high if fn == "pivothigh" else bar.low,*v)
            if fn in {"vwma","mfi"}:
                v=(*v,bar.volume)
            elif fn=="vwap":
                v=(*v[:2],bar.volume,*v[2:])
            if fn == "change" and len(v) in (1, 2):
                result = ta_call(t, fn, v)
                if (result is None and not v5 and
                        (type(v[0]) is bool or (v[0] is None and
                         inferred_expression(ta_source(e, 0)) == "bool"))):
                    return False
                return result
            if fn=="valuewhen" and len(v)==3:
                event,source,occurrence=v
                event=condition(event,t)
                is_color=type(source) is PineColor or (
                    source is None and inferred_expression(ta_source(e,1))=="color")
                if type(source) is PineColor:
                    # An immutable packed scalar preserves alpha and keeps the
                    # existing bounded TA window/checkpoint representation.
                    source=(source.r<<24)|(source.g<<16)|(source.b<<8)|source.a
                result=ta_call(t,fn,(event,source,occurrence))
                if is_color and result is not None:
                    return PineColor(*result.to_bytes(4,"big"))
                if result is None and not v5 and type(source) is bool:
                    return False
                return result
            if fn=="barssince" and len(v)==1:
                v=(condition(v[0],t),self.count)
            if fn in {"supertrend","dmi","sar"}:
                v=(bar.high,bar.low,bar.close,*v)
            if fn == "stoch" and len(v) == 4:
                length = next((arg.args[0] for arg in e.args
                               if arg.tag == "kw" and arg.value == "period"), e.args[3])
                return ta_call(t, fn, v, dynamic=length.tag != "number")
            if fn == "mode" and len(v) == 2:
                length = next((arg.args[0] for arg in e.args
                               if arg.tag == "kw" and arg.value == "length"), e.args[1])
                result = ta_call(t, fn, v, dynamic=length.tag != "number")
                if result is not None and inferred_expression(ta_source(e, 0)) == "float":
                    return float(result)
                return result
            if fn == "sma" and (t.line,t.column) in self.program.dynamic_sma_sites:
                return ta_call(t,"dynamic_sma",v)
            dynamic=(fn in DYNAMIC_EXTREMA and e.args[-1].tag!="number" or
                     fn in DYNAMIC_PIVOTS and (t.line,t.column) in self.program.dynamic_pivot_sites or
                     fn in DYNAMIC_MOMENTUM and (t.line,t.column) in self.program.dynamic_momentum_sites)
            return ta_call(t,fn,v,dynamic=dynamic)

        prior_count_prefix = self._strategy_count_prefix
        exact_broker = type(broker) is PineBroker
        count_prefix = (prior_count_prefix[1:] if exact_broker and
                        prior_count_prefix is not None and
                        prior_count_prefix[0] is self.broker._closed else None)

        def strategy_outcomes():
            nonlocal count_prefix
            end = broker.closed_trade_count
            offset, wins, losses = count_prefix or (0, 0, 0)
            if offset > end:
                offset, wins, losses = 0, 0, 0
            for index in range(offset, end):
                profit = broker.closed_trade_at(index).net_profit
                wins += profit > 0
                losses += profit < 0
            count_prefix = end, wins, losses
            return wins, losses, end - wins - losses

        def strategy_value(name, token):
            if broker is None:
                raise token.error("strategy state unavailable")
            k = name[9:]
            if k == "opentrades":
                return broker.open_trade_count
            if k == "closedtrades":
                return broker.closed_trade_count if type(broker) is PineBroker else len(broker.closed_trades)
            if k == "eventrades":
                if exact_broker:
                    return strategy_outcomes()[2]
                return sum(trade.net_profit == 0 for trade in broker.closed_trades)
            if k in {"wintrades", "losstrades"}:
                if exact_broker:
                    return strategy_outcomes()[k == "losstrades"]
                return sum(trade.net_profit > 0 if k == "wintrades" else trade.net_profit < 0
                           for trade in broker.closed_trades)
            if k == "margin_liquidation_price" and broker.config.margin is None:
                raise token.error("margin liquidation price requires explicit offline profile")
            value = getattr(broker, k)
            return None if value is None else float(value)

        current_value = current.get
        native_scalar = _native_scalar

        def sampled_history(e, value, offset, dynamic):
            if value is not None and infer(value) not in {"int","float","bool","string","color"}:
                raise e.token.error("only scalar expression history is implemented")
            key=(tuple(callsites),e.token.line,e.token.column)
            expression_samples[key]=(value,5000 if dynamic else offset)
            history=self.expression_history.get(key,())
            return (value if offset==0 else history[-offset] if len(history)>=offset
                    else False if not v5 and type(value) is bool else None)

        def evaluate(e):
            nonlocal visual_count
            t=e.token
            tag=e.tag
            if tag == "name":
                name = e.value
                bound = resolve_name(name, MISSING)
                if bound is _NAME_STRATEGY:
                    return strategy_value(name, t)
                if bound is _NAME_TRUE_RANGE:
                    # Built-in chart SERIES, not a call-site TA accumulator.
                    return current["ta.tr"] if "ta.tr" in current else chart_true_range()
                if bound is not MISSING:
                    return bound
                if name in CALENDAR_PARTS and name not in current:
                    try:
                        return calendar_part(name, bar.time, self.chart_meta.get("syminfo.timezone"))
                    except ValueError as exc:
                        raise t.error(str(exc)) from exc
                if name in VOLUME_SERIES and "ta" in current:
                    return field_value(name,t)
                value = current_value(name, MISSING)
                if value is not MISSING:
                    return value
                if name in {"line.all","box.all","label.all"}:
                    kind=name.split(".")[0]
                    return PineArray(kind,drawing_store().all(kind),reference_type=ref_type)
                if "." in name and name.split(".",1)[0] in current:
                    return field_value(name,t)
                raise t.error(f"context value unavailable: {name}")
            if tag == "lit":
                return e.value
            if tag == "number":
                got=self._numeric_literals.get(e.value)
                if got is not None:
                    return got
                try:
                    got=int(e.value) if e.value.isdigit() else float(e.value)
                except ValueError as ex:
                    raise t.error("invalid number") from ex
                if not number(got):
                    raise t.error("numeric literal is outside supported range")
                self._numeric_literals[e.value]=got
                return got
            if tag == "choice":
                test, yes, no = e.args
                selected, other = (yes, no) if condition(evaluate(test), t) else (no, yes)
                value = evaluate(selected)
                # Resolve a mixed numeric branch without ever executing the
                # unchosen arm (it may contain stateful calls or fail).
                if type(value) is int and inferred_expression(other) == "float":
                    return float(value)
                return value
            if tag == "unary":
                v = evaluate(e.args[0])
                if e.value == "not":
                    return not condition(v, t)
                if v is None or number(v):
                    return binary(e.value, 0, v, t)
                raise t.error("expected numeric operand")
            if tag == "binary":
                if (native_scalar is not None and e.value in ("+", "-", "*", "/", "%")
                        and (e.args[0].tag in ("binary", "unary")
                             or e.args[1].tag in ("binary", "unary"))):
                    direct = native_scalar(e, current, v5)
                    if direct is not NotImplemented:
                        return direct
                a = evaluate(e.args[0])
                if e.value in {"and", "or"}:
                    if v5:
                        # v5 evaluates both operands, even when the first
                        # determines the result (e.g. a stateful call site).
                        b = evaluate(e.args[1])
                        lhs, rhs = condition(a, t), condition(b, t)
                        return lhs and rhs if e.value == "and" else lhs or rhs
                    if e.value == "and":
                        return condition(a, t) and condition(evaluate(e.args[1]), t)
                    return condition(a, t) or condition(evaluate(e.args[1]), t)
                b = evaluate(e.args[1])
                if (v5 and e.value == "/" and type(a) is type(b) is int and b
                        and (t.line, t.column) in self.program.v5_constant_divisions):
                    quotient = abs(a) // abs(b)
                    return -quotient if (a < 0) != (b < 0) else quotient
                return binary(e.value, a, b, t)
            if tag=="field":
                receiver=evaluate(e.args[0])
                if not isinstance(receiver,(PineObject,PineChartPoint)) or e.value not in receiver.fields:
                    raise t.error(f"unknown field: {e.value}")
                return receiver.fields[e.value]
            if tag=="invoke":
                obj=evaluate(e.args[0])
                pos,kws=args_values(e.args[1:],t)
                return invoke_postfix(obj,e.value,pos,kws,t)
            if tag=="expr_history":
                expression=e.args[0]
                if not v5 and expression.tag=="field":
                    receiver=evaluate(expression.args[0])
                    if isinstance(receiver,PineObject):
                        raise t.error("Pine v6 cannot history-reference UDT fields directly; assign the field to a variable first")
                    if not isinstance(receiver,PineChartPoint) or expression.value not in receiver.fields:
                        raise expression.token.error(f"unknown field: {expression.value}")
                    value=receiver.fields[expression.value]
                else:
                    value=evaluate(expression)
                offset=e.value if e.value is not None else evaluate(e.args[1])
                if type(offset) is not int or not 0<=offset<=5000:
                    raise t.error("history offset must be an int in [0, 5000]")
                if v5 and e.args[0].tag in ("lit", "number"):
                    # Literal values are invariant. Availability comes from
                    # committed bars, not how often this lexical arm ran.
                    return value if offset <= self.count else None
                return sampled_history(e, value, offset, e.value is None)
            if tag in _HISTORY_TAGS:
                if measured is not None:
                    measured["named_history_reads"]=measured.get("named_history_reads",0)+1
                if tag == "history":
                    name, offset = e.value
                else:
                    name, offset = e.value, evaluate(e.args[0])
                    if type(offset) is not int or not 0 <= offset <= 5000:
                        raise t.error("history offset must be an int in [0, 5000]")
                if name in STRATEGY_VALUES:
                    # Do not make an unavailable offline strategy/profile
                    # appear as an ordinary missing prior bar.
                    if broker is None or name == "strategy.margin_liquidation_price" and broker.config.margin is None:
                        return strategy_value(name, t)
                    if offset == 0:
                        return strategy_value(name, t)
                    series = self.history.get(name, ())
                    return series[-offset] if len(series) >= offset else None
                if name in VOLUME_SERIES and "ta" in current:
                    raise t.error("history of a shadowed volume-series member is not supported")
                if name in MATH_CONSTANTS:
                    return MATH_CONSTANTS[name] if offset <= self.count else None
                if name in WEEKDAY_CONSTANTS:
                    return WEEKDAY_CONSTANTS[name] if offset <= self.count else None
                if name in CALENDAR_PARTS and name not in current:
                    source = self.history.get("time", ())
                    stamp = bar.time if offset == 0 else source[-offset] if len(source) >= offset else None
                    try:
                        return calendar_part(name, stamp, self.chart_meta.get("syminfo.timezone"))
                    except ValueError as exc:
                        raise t.error(str(exc)) from exc
                constants=palette if name in palette else MODE_CONSTANTS if name in MODE_CONSTANTS else DRAWING_CONSTANTS
                if name in constants:
                    return constants[name] if offset<=self.count else None
                if name not in current:
                    if "." in name and name.split(".",1)[0] in current:
                        value=field_value(name,t,history=True)
                        if v5:
                            return sampled_history(e, value, offset, tag=="dynamic_history")
                    raise t.error(f"context history unavailable: {name}")
                if isinstance(current[name], (PineArray,PineObject,PineMap,PineMatrix,PineDrawingRef,PineChartPoint)) or types.get(name,"").startswith("array<") or types.get(name) in self.schema:
                    raise t.error("history of collection IDs is not implemented")
                if offset == 0:
                    return current[name]
                series = self.local_history.get(local_keys[name],()) if name in local_keys else self.history.get(name, ())
                if len(series) >= offset:
                    return series[-offset]
                return False if not v5 and type(current[name]) is bool else None
            if tag == "call":
                # Skip the ordinary call dispatcher only when neither a user
                # function nor a local receiver can take precedence. The same
                # argument evaluation order and TA kernel handle both routes.
                namespace = _TA_DIRECT_NAMESPACE.get(e.value)
                if (namespace is not None and namespace not in current
                        and ("function", e.value) not in self.functions):
                    signature=TA_NAMED_SIGNATURES.get(e.value)
                    if signature and any(arg.tag=="kw" for arg in e.args):
                        try:
                            names,required=signature
                            pos,kw=args_values(e.args,t)
                            selected=bind_args(pos,kw,names,required=required)
                            return builtin_ta(e,t,tuple(selected[name] for name in names if name in selected))
                        except ValueError as err:
                            if isinstance(err,PineError):
                                raise
                            raise t.error(str(err)) from err
                    return builtin_ta(e, t, tuple(map(evaluate, e.args)))
            if tag=="call" and e.value=="timestamp":
                pos,kws=args_values(e.args,t)
                try:
                    return call_timestamp(pos,kws,self.chart_meta.get("syminfo.timezone"))
                except (ValueError,OverflowError) as err:
                    raise t.error(str(err)) from err
            if tag=="call" and e.value in {"time","time_close"}:
                try:
                    p,k=args_values(e.args,t)
                    return session_time(e.value,p,k,t)
                except (ValueError,OverflowError) as err:
                    if isinstance(err,PineError):
                        raise
                    raise t.error(str(err)) from err
            if tag=="call" and e.value=="max_bars_back":
                return None  # validated compile-time storage directive
            if tag == "call" and e.value in ENTRY_RISK_DIRECTIVES:
                return None  # compile-time directive applies regardless of line order
            if tag=="call" and e.value in STRATEGY_COMMANDS:
                k=e.value.split(".")[1]
                if broker is None:
                    raise t.error("strategy emulator unavailable")
                names={"entry":("id","direction","qty","limit","stop"),
                       "order":("id","direction","qty","limit","stop","oca_name","oca_type"),"exit":("id","from_entry","qty","stop","limit","trail_price","trail_points","trail_offset","profit","loss","qty_percent"),"close":("id","qty","immediately","qty_percent"),
                       "close_all":("immediately",),"cancel":("id",),"cancel_all":()}[k]
                required={"entry":2,"order":2,"exit":1,"close":1,"cancel":1,"close_all":0,"cancel_all":0}[k]
                args,kws=args_values(e.args,t)
                try:
                    if k=="exit" and len(args)>5:
                        raise PineBrokerError("relative and trailing exit parameters must be named in the offline profile")
                    if k=="close" and len(args)>3:
                        raise PineBrokerError("close qty_percent must be named in the offline profile")
                    fields = bind_args(args,kws,names,required=required)
                    if k == "exit" and (fields.get("profit") is not None or fields.get("loss") is not None
                                        or (fields.get("trail_price") is not None and fields.get("trail_points") is not None)):
                        fields["pine_version"] = 5 if v5 else 6
                    if k == "entry" and (self.program.entry_risk_direction != "all"
                                         or self.program.entry_risk_max_qty is not None):
                        return broker.entry_in_direction(
                            self.program.entry_risk_direction,
                            max_quantity=self.program.entry_risk_max_qty,
                            **fields,
                        )
                    return getattr(broker,k)(**fields)
                except (PineBrokerError,ValueError) as err:
                    raise t.error(str(err)) from err
            if tag=="call" and e.value in STRATEGY_GETTERS:
                if broker is None:
                    raise t.error("strategy trade ledger unavailable")
                pos,kw=args_values(e.args,t)
                try:
                    i=bind_args(pos,kw,("trade_num",),required=1)["trade_num"]
                except ValueError as err:
                    raise t.error(str(err)) from err
                if i is None:
                    return None
                if type(i) is not int:
                    raise t.error("trade number must be an integer")
                _,ledger,k=e.value.split(".")
                if ledger=="opentrades":
                    trade=broker.open_trade_at(i)
                    if trade is None:
                        return None
                    if k=="size":
                        return float(trade.quantity_signed)
                    if k=="entry_id":
                        return trade.entry_id
                    if k=="entry_bar_index":
                        return trade.entry_bar
                    if k=="profit":
                        return float(trade.openprofit)
                    if k=="profit_percent":
                        value=broker.trade_profit_percent(trade)
                        return None if value is None else float(value)
                    return float(getattr(trade,k))
                trade=broker.closed_trade_at(i)
                if trade is None:
                    return None
                if k=="size":
                    return float(trade.quantity)*(1 if trade.direction=="long" else -1)
                if k in {"entry_id","exit_id"}:
                    return getattr(trade,k)
                if k=="profit":
                    return float(trade.net_profit)
                if k=="profit_percent":
                    value=broker.trade_profit_percent(trade)
                    return None if value is None else float(value)
                if k=="commission":
                    return float(trade.entry_fee+trade.exit_fee)
                if k.endswith("_bar_index"):
                    return getattr(trade,k.removesuffix("_index"))
                return float(getattr(trade,k))
            if tag=="call" and e.value=="plot":
                site=(t.line,t.column)
                ref=self._plot_sites.get(site)
                if ref is None:
                    ref=self._plot_sites[site]=PinePlotRef(site,self._plot_owner)
                if len(e.args)<=2 and all(a.tag!="kw" for a in e.args):
                    v=evaluate(e.args[0])
                    title=evaluate(e.args[1]) if len(e.args)==2 else "Plot"
                    if v is not None and not number(v) or type(title) is not str:
                        raise t.error("plot requires numeric series and literal title")
                    if _collect_output:
                        plots.append((title,v))
                    return ref
                pos,kw=args_values(e.args,t)
                try:
                    fields=bind_args(pos,kw,("series","title","color","linewidth","style","trackprice","histbase","offset","join","editable"),
                                    required=1,extras=("show_last","display","format","precision","force_overlay"))
                    v=fields["series"]
                    title=fields.get("title","Plot")
                    if v is not None and not number(v) or type(title) is not str:
                        raise ValueError("plot requires numeric series and literal title")
                    if fields.get("color") is not None and not isinstance(fields["color"],PineColor):
                        raise ValueError("plot color must be color or na")
                    if _collect_output:
                        plots.append((title,v))
                    if len(fields) > 1 + ("title" in fields):
                        visual_count += 1
                        if _collect_output:
                            visuals.append(("plot",tuple(fields.items())))
                except ValueError as err:
                    raise t.error(str(err)) from err
                return ref
            if tag=="call" and e.value=="fill":
                pos,kws=args_values(e.args,t)
                try:
                    f=bind_args(pos,kws,("plot1","plot2","color","title","editable","show_last","fillgaps"),required=2)
                    for key in ("plot1","plot2"):
                        ref=f[key]
                        if not isinstance(ref,PinePlotRef) or ref.owner is not self._plot_owner:
                            raise ValueError("fill requires plot references from this script")
                        f[key]=ref.site
                    if f.get("color") is not None and not isinstance(f["color"],PineColor):
                        raise ValueError("fill requires a color or na")
                    if visual_count>=256:
                        raise ValueError("visual receipt limit exceeded")
                    visual_count += 1
                    if _collect_output:
                        visuals.append(("fill",tuple(f.items())))
                    return None
                except ValueError as err:
                    raise t.error(str(err)) from err
            if tag=="call" and e.value in OUTPUT_CALLS:
                pos,kw=args_values(e.args,t)
                marker=e.value in {"plotshape","plotchar"}
                names=("series","title","char" if e.value=="plotchar" else "style","location","color","offset","text","textcolor","size") if marker else ("color","offset","editable","show_last","title")
                try:
                    fields=bind_args(pos,kw,names,required=1)
                    if marker:
                        active=fields["series"]
                        if active is not None and type(active) is not bool and not number(active):
                            raise ValueError("marker series must be bool, numeric, or na")
                    else:
                        active=fields["color"]
                        if active is not None and not isinstance(active,PineColor):
                            raise ValueError("color output requires color or na")
                    if visual_count>=256:
                        raise ValueError("visual receipt limit exceeded")
                    visual_count += 1
                    if _collect_output:
                        visuals.append((e.value,tuple(fields.items())))
                except ValueError as err:
                    raise t.error(str(err)) from err
                return None
            if tag=="call" and e.value in {"alert","alertcondition"}:
                return alert_call(e)
            if tag=="call" and ("function",e.value) in self.functions:
                pos,kws=args_values(e.args,t)
                return user_invoke(self.functions[("function",e.value)],pos,kws,t)
            if tag=="tabular_ctor":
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
            if tag=="call" and e.value in _DRAWING_DISPATCH:
                pos,kws=args_values(e.args,t)
                return invoke_drawing(e.value,pos,kws,t)
            if tag=="call" and e.value.startswith(("map.","matrix.")):
                name,op=e.value.split(".",1)
                pos,kws=args_values(e.args,t)
                if kws:
                    return dispatch_named_tabular(name,op,pos,kws,t)
                if not pos:
                    raise t.error("requires positional tabular receiver and arguments")
                try:
                    return dispatch_collection(dispatch_map if name=="map" else dispatch_matrix, op,pos[0],*pos[1:])
                except PineCollectionError as error:
                    raise t.error(str(error)) from error
            if tag == "tuple":
                return tuple_result(map(evaluate,e.args), e.args)
            if tag == "call" and e.value in CALENDAR_PARTS:
                try:
                    args, kwargs = args_values(e.args, t)
                    fields = bind_args(args, kwargs, ("time", "timezone"), required=1)
                    return calendar_part(e.value, fields["time"],
                                         fields.get("timezone", self.chart_meta.get("syminfo.timezone")))
                except ValueError as exc:
                    raise t.error(str(exc)) from exc
            if tag == "call" and e.value in REMOTE_NAMES:
                return request(e)
            if tag == "call" and e.value in INPUT_FORM_NAMES:
                try:
                    options, field = input_form_arguments(e, self.program.version)
                    values = {key: (field if key == "defval" and field is not None else evaluate(arg))
                              for key, arg in options.items()}
                    display = values.get("display", "display.all")
                    if type(display) is not str or display not in (
                            "display.all", "display.none", "display.status_line", "display.data_window"):
                        raise ValueError("invalid input display option")
                    title = values.get("title", "")
                    override = self.inputs.get(f"{t.line}:{t.column}", self.inputs.get(title, MISSING)
                                               if type(title) is str else MISSING)
                    if field is not None:
                        selected = call_input("string", (), values, override)
                        if selected not in INPUT_SOURCE_FIELDS:
                            raise ValueError("input price-source override must select a built-in price field")
                        # This is the current execution context's sample, not a
                        # literal-input cache entry or a chart-global price.
                        value = getattr(bar, selected)
                        if not number(value):
                            raise ValueError("invalid input price sample")
                        return float(value)
                    kind = _SCALAR_TYPE_NAMES.get(type(values["defval"]))
                    if kind is None:
                        raise ValueError("input requires a supported constant scalar or built-in price source")
                    return call_input(kind, (), values, override)
                except PineError:
                    raise
                except ValueError as err:
                    raise t.error(str(err)) from err
            if tag=="call" and e.value.startswith(("str.","color.","input.","timeframe.")):
                prefix,name=e.value.split(".",1)
                try:
                    if prefix == "input" and name in INPUT_NAMES:
                        key = id(e)
                        entry = self._literal_input_cache.get(key)
                        if entry is not None:
                            location, title, previous, result, dependencies = entry
                            if (self.inputs.get(location, self.inputs.get(title, MISSING)) is previous
                                    and (not dependencies or
                                         (current_value(dependencies[0][0], MISSING) is dependencies[0][1]
                                          if len(dependencies) == 1 else
                                          all(current_value(binding, MISSING) is value
                                              for binding, value in dependencies)))):
                                return result
                        args,kws=args_values(e.args,t)
                        title=kws.get("title",args[1] if len(args)>1 else "")
                        location=f"{t.line}:{t.column}"
                        override=self.inputs.get(location,self.inputs.get(title,MISSING) if isinstance(title,str) else MISSING)
                        result=call_input(name,args,kws,override)
                        if (type(title) is str and (override is MISSING or type(override) in _INPUT_CACHE_TYPES)
                                and type(result) in _INPUT_CACHE_TYPES):
                            names = self._input_dependency_plans.get(key, MISSING)
                            if names is MISSING:
                                names = self._input_dependency_plans[key] = _input_dependencies(e.args, expression_names)
                            if names is not None:
                                dependencies = tuple((binding, current_value(binding, MISSING))
                                                     for binding in names)
                                if all(type(value) in _INPUT_CACHE_TYPES or value is None
                                       for _, value in dependencies):
                                    self._literal_input_cache[key] = (location, title, override, result, dependencies)
                        return result
                    args,kws=args_values(e.args,t)
                    if prefix=="color":
                        return call_color(name,args,kws)
                    if prefix=="str":
                        if name=="tonumber" and args==(None,):
                            return None
                        if name=="tostring" and kws.get("format",args[1] if len(args)>1 else None)=="format.mintick":
                            market_tick=self.chart_meta.get("syminfo.mintick")
                            if market_tick is None:
                                raise ValueError("format.mintick requires explicit symbol_mintick")
                            val=kws.get("value",args[0] if args else None)
                            if val is None:
                                return "NaN"
                            if not number(val):
                                raise ValueError("format.mintick requires a numeric value")
                            from decimal import Decimal, ROUND_HALF_UP
                            tick=Decimal(str(market_tick)).normalize()
                            return format((Decimal(str(val))/tick).quantize(Decimal("1"),rounding=ROUND_HALF_UP)*tick,"f")
                        if name=="format_time" and len(args)<3 and "timezone" not in kws:
                            zone=self.chart_meta.get("syminfo.timezone")
                            if zone is None:
                                raise ValueError("str.format_time requires an explicit or exchange timezone")
                            kws["timezone"]=zone
                        return call_string(name,args,kws,exchange_zone=self.chart_meta.get("syminfo.timezone"))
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
            if tag == "call" and e.value.endswith(".new") and e.value[:-4] in self.schema:
                return instantiate(e.value[:-4],e.args,t)
            if (tag == "call" and e.value.endswith(".copy") and e.value[:-5] in self.schema
                    and e.value[:-5] not in current):
                if len(e.args) != 1 or e.args[0].tag == "kw":
                    raise t.error("user-defined type copy requires one positional object")
                obj = typed(evaluate(e.args[0]), e.value[:-5], t)
                if obj is None:
                    raise t.error("cannot copy a missing user-defined object")
                return copy_udt(obj)
            if tag=="call" and "." in e.value:
                receiver,method=e.value.rsplit(".",1)
                if receiver.split(".",1)[0] in current:
                    obj=field_value(receiver,t)
                    if ("method",method) in self.functions:
                        pos,kws=args_values(e.args,t)
                        return invoke_postfix(obj,method,pos,kws,t)
                    if isinstance(obj,PineChartPoint) and method=="copy":
                        pos,kws=args_values(e.args,t)
                        return invoke_drawing("chart.point.copy",(obj,*pos),kws,t)
                    if isinstance(obj,PineDrawingRef):
                        pos,kws=args_values(e.args,t)
                        return invoke_drawing(obj.kind+"."+method,(obj,*pos),kws,t)
                    if isinstance(obj,PineArray) and method in ARRAY_OPTION_SIGNATURES:
                        pos,kws=args_values(e.args,t)
                        return dispatch_array_options(method,(obj,*pos),kws,t)
                    if isinstance(obj,(PineMap,PineMatrix)):
                        pos,kws=args_values(e.args,t)
                        if kws:
                            return invoke_postfix(obj,method,pos,kws,t)
                        try:
                            return dispatch_collection(dispatch_map if isinstance(obj,PineMap) else dispatch_matrix, method,obj,*pos)
                        except PineCollectionError as error:
                            raise t.error(str(error)) from error
            if (tag=="call" and e.value.startswith("array.") and
                    e.value[6:] in ARRAY_OPTION_SIGNATURES):
                pos,kws=args_values(e.args,t)
                return dispatch_array_options(e.value[6:],pos,kws,t)
            if tag == "call" and e.value == "runtime.error":
                pos, kws = args_values(e.args, t)
                try:
                    message = bind_args(pos, kws, ("message",), required=1)["message"]
                except ValueError as error:
                    raise t.error(str(error)) from error
                if type(message) is not str:
                    raise t.error("runtime.error requires a string message")
                # Use the existing positioned failure/rollback and diagnostic
                # route, bounded to one line rather than emitting a log/result.
                detail = "".join(c if c.isprintable() else " " for c in message[:480])
                raise t.error(f"runtime.error: {detail}")
            if tag == "call" and e.value == "math.round":
                pos, kws = args_values(e.args, t)
                try:
                    bound = bind_args(pos, kws, ("number", "precision"), required=1)
                except ValueError as exc:
                    raise t.error(str(exc)) from exc
                value = bound["number"]
                precision = bound.get("precision", 0)
                if precision is None:
                    return None
                if type(precision) is not int:
                    raise t.error("math.round precision requires an int")
                if value is None:
                    return None
                if not number(value):
                    raise t.error("math.round requires numeric input")
                # Beyond the finite float exponent range, scaling cannot
                # affect the representable result. Never exponentiate an
                # arbitrary int supplied by a Pine series.
                if precision >= 324:
                    return float(value)
                if precision <= -309:
                    return 0.0
                grid = Fraction(10 ** -precision) if precision <= 0 else Fraction(1, 10 ** precision)
                quantized = math.floor(Fraction(str(value)) / grid + Fraction(1, 2)) * grid
                if "precision" not in bound:
                    result = int(quantized)
                    if not number(result):
                        raise t.error("rounded value outside supported integer range")
                    return result
                try:
                    return float(quantized)
                except OverflowError:
                    return None
            if tag == "array_ctor":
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
            if tag == "call" and name=="math.sum":
                return ta_call(t,"sum",v)
            if tag == "call" and name.startswith("ta."):
                return builtin_ta(e, t, v)
            try:
                if tag == "array_ctor":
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
                    return dispatch_collection(dispatch_array, method, v[0], *v[1:])
                if "." in name:
                    receiver, method = name.rsplit(".",1)
                    if receiver.split(".",1)[0] in current:
                        obj=field_value(receiver,t)
                        if isinstance(obj,PineObject) and method=="copy" and not v:
                            return copy_udt(obj)
                        return dispatch_collection(dispatch_array, method, obj, *v)
            except PineCollectionError as error:
                raise t.error(str(error)) from error
            if name == "plot":
                if ((v[0] is not None and not number(v[0]))
                        or len(v) == 2 and type(v[1]) is not str):
                    raise t.error("plot accepts a numeric series and an optional string title")
                if _collect_output:
                    plots.append((v[1] if len(v) == 2 else "Plot", v[0]))
            elif name in LOG_CALLS:
                if type(v[0]) is not str:
                    raise t.error(f"{name} requires a string message or format")
                try:
                    message = v[0] if len(v) == 1 else call_string("format", v, {})
                except (ValueError, ArithmeticError) as error:
                    raise t.error(f"{name}: {error}") from error
                if _collect_output:
                    if name == "log.warning":
                        message = "[WARNING] " + message
                    elif name == "log.error":
                        message = "[ERROR] " + message
                    logs.append(message)
            elif name in {"bool","int","float"}:
                a=v[0]
                if a is None:
                    return False if name=="bool" else None
                if not number(a) and not (name=="bool" and type(a) is bool):
                    raise t.error(f"{name} cast requires a numeric operand")
                return {"bool":bool,"int":int,"float":float}[name](a)
            elif name in {"ticker.standard","ticker.heikinashi"}:
                raw=v[0].symbol if isinstance(v[0],PineTicker) else v[0]
                if qualified_ticker is not None and raw==qualified_ticker:
                    raw=self.chart_symbol
                if type(raw) is not str or not __import__("re").fullmatch(r"[A-Za-z0-9_.-]+:[A-Za-z0-9_./!-]+",raw):
                    raise t.error("ticker transformation requires a known standard symbol identifier")
                return raw if name=="ticker.standard" else PineTicker(raw,"heikinashi")
            elif name in SCALAR_FLOAT_MATH:
                if any(a is None for a in v):
                    return None
                if not all(number(a) for a in v):
                    raise t.error("math operation requires numeric operands")
                try:
                    result=SCALAR_FLOAT_MATH[name][0](*v)
                except (ValueError, OverflowError):
                    return None
                return result if math.isfinite(result) else None
            elif name in {"math.todegrees","math.toradians"}:
                a=v[0]
                if a is None:
                    return None
                if not number(a):
                    raise t.error("angle conversion requires numeric input")
                result=(math.degrees if name=="math.todegrees" else math.radians)(a)
                return result if math.isfinite(result) else None
            elif name in {"math.floor","math.ceil"}:
                a=v[0]
                if a is None:
                    return None
                if not number(a):
                    raise t.error("integer rounding requires numeric input")
                rounded=(math.floor if name=="math.floor" else math.ceil)(a)
                if not number(rounded):
                    raise t.error("rounded value outside supported integer range")
                return rounded
            elif name == "na":
                return v[0] is None
            elif name == "fixnan":
                value = v[0]
                dtype = inferred_expression(e.args[0]) if value is None else infer(value)
                allowed = ("int", "float", "color", "bool") if v5 else ("int", "float", "color")
                if ((dtype is not None and dtype not in allowed)
                        or (value is not None and not (number(value) or type(value) is PineColor
                                                       or (v5 and type(value) is bool)))):
                    raise t.error("fixnan requires an int, float, color, or v5 bool series")
                return ta_call(t, "fixnan", v)
            elif name == "nz":
                value = v[0]
                dtype = inferred_expression(e.args[0]) if value is None else infer(value)
                if dtype == "color" or (dtype is None and len(v) == 2 and type(v[1]) is PineColor):
                    if len(v) == 2 and v[1] is not None and type(v[1]) is not PineColor:
                        raise t.error("color nz replacement must be a color")
                    return value if value is not None else v[1] if len(v) == 2 else PineColor(0, 0, 0, 0)
                if v5 and (type(v[0]) is bool or v[0] is None and inferred_expression(e.args[0])=="bool"):
                    if len(v)==2 and v[1] is not None and type(v[1]) is not bool:
                        raise t.error("boolean nz replacement must be bool")
                    return v[0] if v[0] is not None else v[1] if len(v)==2 else False
                if not all(x is None or number(x) for x in v):
                    raise t.error("nz accepts numeric values only in this subset")
                if v[0] is not None:
                    return v[0]
                if len(v)==2:
                    return v[1]
                return 0.0 if inferred_expression(e.args[0])=="float" else 0
            elif name=="math.round_to_mintick":
                value=v[0]
                if value is None:
                    return None
                tick=self.chart_meta.get("syminfo.mintick")
                if tick is None:
                    raise t.error("math.round_to_mintick requires explicit symbol mintick")
                if not number(value):
                    raise t.error("math.round_to_mintick requires numeric input")
                step=Fraction(str(tick))
                # Native TVC:GOLD smoke: literal +0.0005/-0.0005 become
                # +0.001/-0.001. This math function is not a broker rule.
                multiple=math.floor(abs(Fraction(str(value)))/step+Fraction(1,2))
                result=float(multiple*step*(-1 if value<0 else 1))
                if not number(result):
                    raise t.error("rounded value outside supported range")
                return result
            elif name=="math.sign":
                a=v[0]
                if a is None:
                    return None
                if not number(a):
                    raise t.error("math.sign requires numeric input")
                return (a>0)-(a<0)
            elif name == "math.avg":
                if not all(x is None or number(x) for x in v):
                    raise t.error("math.avg requires numeric operands")
                if None in v:
                    return None
                if all(type(x) is int for x in v):
                    # Preserve int64 differences before converting the mean.
                    return sum(v) / len(v)
                try:
                    if not any(type(x) is int and abs(x) > 2**53 for x in v):
                        return math.fsum(v) / len(v)
                except OverflowError:
                    # A representable mean can still have an overflowing sum.
                    pass
                # Also avoid losing int64 units in mixed numeric averages.
                # Exact rational fallback is bounded by native variadic arity.
                return float(sum(map(Fraction,v)) / len(v))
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
        frames=[]
        global_values={}
        def bindings_snapshot(key):
            # Read all five binding tables in the existing order. This avoids
            # a generator allocation per hidden/local binding on user calls.
            return (current.get(key,MISSING), types.get(key,MISSING),
                    modes.get(key,MISSING), bank_keys.get(key,MISSING),
                    local_keys.get(key,MISSING))

        def restore_binding(key, state):
            value, dtype, mode, bank_key, local_key = state
            if value is MISSING:
                current.pop(key,None)
            else:
                current[key]=value
            if dtype is MISSING:
                types.pop(key,None)
            else:
                types[key]=dtype
            if mode is MISSING:
                modes.pop(key,None)
            else:
                modes[key]=mode
            if bank_key is MISSING:
                bank_keys.pop(key,None)
            else:
                bank_keys[key]=bank_key
            if local_key is MISSING:
                local_keys.pop(key,None)
            else:
                local_keys[key]=local_key

        def local_binding(key):
            frames[-1][key]=bindings_snapshot(key)
            for m in (types,modes,bank_keys,local_keys):
                m.pop(key,None)

        remaining = self.statement_budget
        def spend(stmt):
            nonlocal remaining
            remaining -= 1
            if remaining < 0:
                raise stmt.token.error("execution exceeds per-update statement budget")

        def infer(value):
            if isinstance(value,PineArray):
                return f"array<{value.element_type}>"
            if isinstance(value,PinePlotRef):
                return "plot"
            if isinstance(value,PineTicker):
                return "string"
            if isinstance(value,(PineObject,PineDrawingRef,PineChartPoint)):
                return value.kind
            if isinstance(value,PineMap):
                return f"map<{value.key_type},{value.value_type}>"
            if isinstance(value,PineMatrix):
                return f"matrix<{value.element_type}>"
            return _SCALAR_TYPE_NAMES.get(type(value))

        def tabular_result_type(namespace, method, args, requested, receiver=None):
            if namespace == "map" and method == "get":
                names = MAP_NAMED_PARAMETERS[method]
            elif namespace == "matrix" and (method in ("get", "row", "col") or method in MATRIX_AGGREGATES):
                names = MATRIX_NAMED_PARAMETERS[method]
            else:
                return None
            pos, kw = ([] if receiver is None else [receiver]), {}
            # Bind syntax nodes, not values. An unselected conditional arm may
            # contain a stateful call or throw; type recovery must not run it.
            for arg in args:
                if arg.tag == "kw":
                    if arg.value in kw:
                        return None
                    kw[arg.value] = arg.args[0]
                elif kw:
                    return None
                else:
                    pos.append(arg)
            try:
                bound = bind_args(pos, kw, names, required=len(names))
            except ValueError:
                return None
            container = inferred_expression(bound["id"], requested)
            if not container or not container.startswith(namespace+"<"):
                return None
            arguments = container[len(namespace)+1:-1]
            if namespace == "map":
                return arguments.split(",", 1)[1]
            if method in MATRIX_AGGREGATES:
                if arguments in {"float", "int"}:
                    return "float" if method == "avg" else arguments
                return None
            return arguments if method == "get" else f"array<{arguments}>"

        def inferred_expression(e, requested=False):
            fields={"open":"float","high":"float","low":"float","close":"float","volume":"float",
                    "time":"int","time_close":"int","bar_index":"int",
                    **dict.fromkeys(("syminfo.tickerid", "syminfo.main_tickerid", "syminfo.ticker", "syminfo.prefix"), "string"),
                    **dict.fromkeys(PRICE_AVERAGE_FIELDS, "float")} if requested else {}
            if e.tag=="name":
                if requested and e.value in self._remote_scalar_names:
                    # Already evaluated in lexical order on the caller and
                    # stipulated immutable, so only its type is shared.
                    return types.get(e.value) or infer(current.get(e.value))
                if e.value in fields:
                    return fields[e.value]
                if e.value in ("timeframe.period", "timeframe.main_period"):
                    return "string"
                if e.value == "timeframe.multiplier":
                    return "int"
                if e.value in TIMEFRAME_UNIT_FLAGS:
                    return "bool"
                if e.value == "ta.tr" or (e.value in VOLUME_SERIES and (requested or "ta" not in current)):
                    return "float"
                if e.value in palette:
                    return "color"
                if e.value in MATH_CONSTANTS:
                    return "float"
                if e.value in STRATEGY_VALUES:
                    return "int" if e.value in _STRATEGY_COUNT_VALUES else "float"
                name,*members=e.value.split(".")
                dtype=fields.get(name) or types.get(name) or infer(current.get(name))
                for member in members:
                    if dtype=="chart.point":
                        dtype={"time":"int","index":"int","price":"float"}.get(member)
                    else:
                        dtype=next((f.dtype for f in self.schema.get(dtype,()) if f.name==member),None)
                return dtype
            if e.tag=="field":
                root=inferred_expression(e.args[0],requested)
                return ({"time":"int","index":"int","price":"float"}.get(e.value) if root=="chart.point"
                        else next((f.dtype for f in self.schema.get(root,()) if f.name==e.value),None))
            if e.tag=="number":
                return "int" if e.value.isdigit() else "float"
            if e.tag=="lit":
                return infer(e.value)
            if e.tag=="choice":
                yes,no=(inferred_expression(arm,requested) for arm in e.args[1:])
                if yes==no:
                    return yes
                # A missing arm does not erase the typed arm.
                if not yes or not no:
                    return yes or no
                if {yes,no}=={"int","float"}:
                    return "float"
            if e.tag in {"history","dynamic_history"}:
                key=e.value[0] if e.tag=="history" else e.value
                if v5:
                    if key in MATH_CONSTANTS:
                        return "float"
                    if key in WEEKDAY_CONSTANTS:
                        return "int"
                    if key in palette:
                        return "color"
                if v5 and "." in key and key.split(".",1)[0] in current and key not in current:
                    # Match name inference for supported scalar UDT fields.
                    return inferred_expression(replace(e, tag="name", value=key, args=()), requested)
                if key in STRATEGY_VALUES:
                    return "int" if key in _STRATEGY_COUNT_VALUES else "float"
                return (fields.get(key) or ("float" if key == "ta.tr" or key in VOLUME_SERIES else None)
                        or types.get(key) or infer(current.get(key)))
            if e.tag=="expr_history":
                return inferred_expression(e.args[0],requested)
            if e.tag=="unary":
                if e.value == "not":
                    return "bool"
                operand = inferred_expression(e.args[0], requested)
                return operand if operand in ("int", "float") else None
            if e.tag=="binary":
                if e.value in {"and","or","==","!=",">",">=","<","<="}:
                    return "bool"
                values={inferred_expression(arm,requested) for arm in e.args}
                if e.value == "+" and values == {"string"}:
                    return "string"
                if values <= {"int","float"}:
                    constant_v5_division = v5 and (e.token.line, e.token.column) in self.program.v5_constant_divisions
                    return "float" if "float" in values or (e.value == "/" and not constant_v5_division) else "int"
            if e.tag == "tabular_ctor":
                constructor, *parameters = e.value
                return f"{constructor.split('.', 1)[0]}<{','.join(parameters)}>"
            if (e.tag == "invoke" and e.value in ("get", "row", "col")
                    and ("method", e.value) not in self.functions):
                for namespace in ("map", "matrix"):
                    dtype = tabular_result_type(namespace, e.value, e.args[1:], requested, e.args[0])
                    if dtype:
                        return dtype
            if e.tag == "array_ctor":
                return f"array<{e.value}>"
            if (e.tag == "invoke" and ("method", e.value) not in self.functions
                    and len(e.args) - 1 in ARRAY_VALUE_ARITIES.get(e.value, ())):
                container = inferred_expression(e.args[0], requested)
                if container and container.startswith("array<"):
                    return container[6:-1]
            if e.tag == "call" and "." in e.value:
                target, method = e.value.rsplit(".", 1)
                arities = ARRAY_VALUE_ARITIES.get(method, ())
                if target == "array" and "array" not in current and ("function", e.value) not in self.functions:
                    if e.value[6:] in ARRAY_FACTORIES and method.startswith("new_"):
                        return f"array<{method[4:]}>"
                    if len(e.args) - 1 in arities:
                        receiver = e.args[0]
                        if method in {"min", "max"}:
                            receiver = next((arg.args[0] for arg in e.args
                                             if arg.tag=="kw" and arg.value=="id"), receiver)
                        container = inferred_expression(receiver, requested)
                        if container and container.startswith("array<"):
                            return container[6:-1]
                elif (len(e.args) in arities
                      and ("function", e.value) not in self.functions
                      and ("method", method) not in self.functions):
                    container = inferred_expression(replace(e, tag="name", value=target, args=()), requested)
                    if container and container.startswith("array<"):
                        return container[6:-1]
            if e.tag=="call":
                if e.value in CALENDAR_PARTS or e.value in {"timestamp", "timeframe.in_seconds"}:
                    return "int"
                if (e.value in {"na", "timeframe.change"} and len(e.args) == 1
                        and ("function", e.value) not in self.functions):
                    # Static result typing is required even when the requested
                    # lower-frame window has no available observation.
                    return "bool"
                if e.value == "fixnan" and len(e.args) == 1:
                    return inferred_expression(e.args[0], requested)
                if e.value == "nz" and any(inferred_expression(a, requested) == "color" for a in e.args):
                    return "color"
                if "ta" not in current and ("function", e.value) not in self.functions:
                    if e.value == "ta.change" and len(e.args) in (1, 2):
                        dtype = inferred_expression(ta_source(e, 0), requested)
                        return dtype if dtype in ("int", "float", "bool") else None
                    if requested and e.value == "ta.mom" and len(e.args) == 2:
                        # Match the admitted kernel: an integer source loses no
                        # precision; chart prices are floats. Keep the shape
                        # before any requested candle supplies a numeric sample.
                        dtype = inferred_expression(ta_source(e, 0), requested)
                        return dtype if dtype in ("int", "float") else None
                    if requested and (
                            (e.value in {"ta.roc", "ta.wma"} and len(e.args) == 2) or
                            (e.value == "ta.kcw" and len(e.args) in (3, 4))):
                        return "float"
                if (e.value=="ta.valuewhen" and len(e.args)==3 and "ta" not in current
                        and ("function",e.value) not in self.functions):
                    return inferred_expression(ta_source(e,1),requested)
                if (e.value.startswith("ta.") and "ta" not in current
                        and ("function", e.value) not in self.functions
                        and len(e.args) in TA_DISPERSION_ARITIES.get(e.value[3:], ())):
                    return "float"
                if (e.value in {"ta.range", "ta.mode"} and len(e.args)==2 and "ta" not in current
                        and ("function",e.value) not in self.functions):
                    source_type = inferred_expression(ta_source(e,0), requested)
                    return "int" if source_type == "int" else "float"
                if e.value in {"color.new","color.rgb","color.from_gradient"}:
                    return "color"
                if e.value in STRATEGY_GETTER_TYPES:
                    return STRATEGY_GETTER_TYPES[e.value]
                if e.value in {"ta.sma","ta.ema","ta.rma","ta.atr","ta.rsi","ta.highest","ta.lowest","ta.pivothigh","ta.pivotlow","ta.tr","ta.cum","ta.vwma","ta.hma","ta.mfi","ta.vwap","ta.correlation","ta.linreg","ta.cci","ta.wpr","ta.stoch","ta.sar","ta.alma","ta.swma","ta.tsi","ta.cmo","ta.cog","ta.percentile_nearest_rank","ta.percentile_linear_interpolation"}:
                    return "float"
                if (e.value in {"ta.min","ta.max","ta.rci","ta.percentrank"} and "ta" not in current
                        and ("function",e.value) not in self.functions):
                    return "float"
                if e.value in {"ta.highestbars","ta.lowestbars"}:
                    return "int"
                if e.value in {"ta.crossover","ta.crossunder","ta.cross","ta.rising","ta.falling"}:
                    return "bool"
                if e.value in {"bool","float","int"}:
                    return e.value
                if e.value in {"line.new","box.new","label.new","table.new"}:
                    return e.value.split(".")[0]
                if e.value in {"str.tonumber","color.r","color.g","color.b","color.t","math.abs","math.round_to_mintick","math.todegrees","math.toradians"} or e.value in SCALAR_FLOAT_MATH:
                    return "float"
                if (e.value == "math.round" and len(e.args) in (1, 2) and "math" not in current
                        and ("function", e.value) not in self.functions):
                    return "float" if len(e.args) == 2 else "int"
                if e.value in {"str.length","str.pos","time","time_close","math.floor","math.ceil","ta.barssince"}:
                    return "int"
                if "." in e.value and ("function", e.value) not in self.functions:
                    target, method = e.value.rsplit(".", 1)
                    if method in ("get", "row", "col") or method in MATRIX_AGGREGATES:
                        if target in ("map", "matrix") and target not in current:
                            dtype = tabular_result_type(target, method, e.args, requested)
                            if dtype:
                                return dtype
                        elif ("method", method) not in self.functions:
                            receiver = replace(e, tag="name", value=target, args=())
                            for namespace in ("map", "matrix"):
                                dtype = tabular_result_type(namespace, method, e.args, requested, receiver)
                                if dtype:
                                    return dtype
                if e.value=="math.sum":
                    return "float"
                if (e.value == "math.avg" and "math" not in current
                        and ("function", e.value) not in self.functions):
                    return "float"
                if e.value in {"math.min","math.max"}:
                    values={inferred_expression(a,requested) for a in e.args}
                    if values <= {"int","float"}:
                        return "float" if "float" in values else "int"
                if e.value in ("request.security","request.security_lower_tf"):
                    expression=next((kw.args[0] for kw in e.args if kw.tag=="kw" and kw.value=="expression"),None)
                    if expression is None and len(e.args)>=3 and e.args[2].tag!="kw":
                        expression=e.args[2]
                    if expression is not None and expression.tag!="tuple":
                        element=inferred_expression(expression,requested=True)
                        if e.value=="request.security_lower_tf":
                            return f"array<{element or 'float'}>"
                        return element
            return None

        def execute_switch(s, result):
            key=evaluate(s.expr.args[0]) if s.expr.args else MISSING
            for arm in s.alternative:
                if arm.expr.tag=="default":
                    matches=True
                else:
                    case=evaluate(arm.expr)
                    if key is MISSING:
                        matches=condition(case,arm.token)
                    else:
                        matches=(case is not None and key is not None and binary("==",case,key,arm.token))
                if matches:
                    return block(arm.body,True,result)
            return None

        def right(s):
            if s.expr.tag=="switch":
                result=[None]
                if execute_switch(s,result):
                    raise s.token.error("loop control cannot produce an assigned switch value")
                return result[0]
            if s.expr.tag=="if_value":
                result=[None]
                branch=s.body if condition(evaluate(s.expr.args[0]),s.token) else s.alternative
                if block(branch,True,result):
                    raise s.token.error("loop control in if value is not implemented")
                return result[0]
            return evaluate(s.expr)

        def assignment(s, local=False, prepared=MISSING):
            key, mode, token = s.name, s.mode, s.token
            if "." in key:
                base,field=key.rsplit(".",1)
                obj=field_value(base,token)
                if not isinstance(obj,(PineObject,PineChartPoint)) or field not in obj.fields:
                    raise token.error("invalid field update")
                value=right(s)
                if mode!=":=":
                    value=binary(mode[0],obj.fields[field],value,token)
                if isinstance(obj,PineChartPoint):
                    try:
                        if journal is not None:
                            journal.record_fields(obj)
                        obj.set_field(field,value)
                    except PineDrawingError as err:
                        raise token.error(str(err)) from err
                else:
                    spec=next(f for f in self.schema[obj.kind] if f.name==field)
                    value=typed(value,spec.dtype,token)
                    if journal is not None:
                        journal.record_fields(obj)
                    obj.fields[field]=value
                return
            if mode in {"=", "var", "varip", "const"}:
                cache=("local",tuple(callsites),token.line,token.column) if local else key
                bank = persistent if mode == "var" else intrabar
                value=bank[cache] if mode in {"var","varip"} and cache in bank else (
                    right(s) if prepared is MISSING else prepared)
                if local:
                    local_binding(key)
                    local_keys[key]=cache
                modes[key]=mode
                bank_keys[key]=cache
            else:
                value = right(s)
                if mode != ":=":
                    value = binary(mode[0], current[key], value, token)
            dtype = types.get(key) or s.dtype
            if dtype is None:
                dtype = infer(value) or inferred_expression(s.expr)
                if value is None and dtype is None and s.expr.tag == "call" and s.expr.value.startswith("ta."):
                    target = s.expr.value
                    if target != "ta.change":
                        dtype = "int" if target.endswith("bars") or target=="ta.barssince" else "float"
                if value is None and dtype is None:
                    raise token.error("declaration starts with na; specify a scalar or array type")
                if isinstance(value,PineArray):
                    dtype = f"array<{value.element_type}>"
                elif isinstance(value,PineObject):
                    dtype = value.kind
                elif dtype is None:
                    raise token.error("scalar or reference value required; use destructuring for tuples")
            binding_mode = modes[key]
            if binding_mode == "const" and (dtype.startswith(("array<","map<","matrix<")) or dtype in self.schema or dtype in _REFERENCE_FIELD_TYPES):
                raise token.error("const reference bindings are not implemented")
            if binding_mode == "varip" and (dtype in self.schema or dtype in _REFERENCE_FIELD_TYPES or dtype.startswith(("map<","matrix<"))):
                raise token.error("varip object fields are not implemented")
            value = typed(value,dtype,token)
            current[key], types[key] = value, dtype
            if key not in local_keys:
                global_values[key]=value
            if binding_mode == "var":
                persistent[bank_keys[key]] = value
            elif binding_mode == "varip":
                intrabar[bank_keys[key]] = value

        native_batch = _native_scalar_batch

        def block(statements, local=False, result=None):
            nonlocal tuple_hint
            plan_at = None
            batch_end = 0
            if (native_batch is not None and (not local or native_batch[2]) and result is None
                    and exact_scalar("int") is int and exact_scalar("float") is float):
                plan_at = native_batch[0](statements, v5, self.program.v5_constant_divisions)
            frame={} if local else None
            if local:
                frames.append(frame)
            try:
                for ix,stmt in enumerate(statements):
                    if plan_at:
                        if ix < batch_end:
                            continue
                        candidate = plan_at.get(ix)
                        if candidate is not None:
                            outputs = native_batch[1](candidate, current, types, remaining, local)
                            if outputs is not NotImplemented:
                                batch_end = candidate[0]
                                if local:
                                    # The checked C store already boxed exactly int,
                                    # float, or na for each explicitly typed "=".
                                    # Preserve the ordinary frame snapshot/history
                                    # keys, but avoid re-dispatching assignment/type
                                    # validation per statement.
                                    call_path = tuple(callsites)
                                    for member, value in zip(statements[ix:batch_end], outputs):
                                        spend(member)
                                        key, token = member.name, member.token
                                        local_binding(key)
                                        cache = ("local", call_path, token.line, token.column)
                                        local_keys[key] = bank_keys[key] = cache
                                        modes[key] = "="
                                        current[key], types[key] = value, member.dtype
                                else:
                                    for member, value in zip(statements[ix:batch_end], outputs):
                                        spend(member)
                                        assignment(member, prepared=value)
                                continue
                    spend(stmt)
                    mode = stmt.mode
                    if mode in _ASSIGNMENT_MODES:
                        assignment(stmt, local)
                        continue
                    capture=result if result is not None and ix==len(statements)-1 else None
                    if mode == "destructure":
                        previous_hint = tuple_hint
                        tuple_hint = ()
                        try:
                            rhs=stmt.expr.args[0]
                            values=(right(replace(stmt,expr=rhs))
                                    if rhs.tag in {"switch","if_value"} else evaluate(rhs))
                            hints = tuple_hint[1] if tuple_hint and tuple_hint[0] is values else ()
                        finally:
                            tuple_hint = previous_hint
                        keys=stmt.expr.value
                        # A requested tuple has na per component when gaps_on.
                        if not isinstance(values,tuple) or len(values)!=len(keys):
                            raise stmt.token.error("tuple arity mismatch")
                        for index, (key,value) in enumerate(zip(keys,values)):
                            if key=="_":
                                continue
                            if local:
                                local_binding(key)
                            k=types.get(key) or infer(value) or (hints[index] if hints else None)
                            if k is not None:
                                value=typed(value,k,stmt.token)
                                types[key]=k
                            modes[key]="="
                            if local:
                                local_keys[key]=("tuple",tuple(callsites),stmt.token.line,stmt.token.column,key)
                            current[key]=value
                            if not local:
                                global_values[key]=value
                        continue
                    if stmt.mode in {"type","function","method"}:
                        continue
                    if stmt.mode in {"break", "continue"}:
                        return stmt.mode
                    if stmt.mode == "if":
                        branch = stmt.body if condition(evaluate(stmt.expr),stmt.token) else stmt.alternative
                        signal = block(branch, True, capture)
                        if signal:
                            return signal
                    elif stmt.mode == "while":
                        while condition(evaluate(stmt.expr),stmt.token):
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
                        saved_loop={key:bindings_snapshot(key) for key in keys}
                        for key in keys:
                            local_keys[key]=("loop",tuple(callsites),stmt.token.line,stmt.token.column,key)
                        try:
                            for index,item in iterable:
                                if measured is not None:
                                    measured["collection_loop_visits"]=measured.get("collection_loop_visits",0)+1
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
                            for key,old in saved_loop.items():
                                if key in current:
                                    observe_binding(key)
                                restore_binding(key,old)
                    elif stmt.mode == "for":
                        start, end, step = map(evaluate,stmt.expr.args)
                        if not all(type(n) is int for n in (start,end,step)) or step <= 0:
                            raise stmt.token.error("for requires integer bounds and a positive step")
                        direction = 1 if start <= end else -1
                        key = stmt.expr.value
                        old_counter=bindings_snapshot(key)
                        local_keys[key]=("loop",tuple(callsites),stmt.token.line,stmt.token.column,key)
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
                                if not v5:
                                    end = evaluate(stmt.expr.args[1])
                                    if type(end) is not int:
                                        raise stmt.token.error("for bound must remain integer")
                        finally:
                            observe_binding(key)
                            restore_binding(key,old_counter)
                    elif stmt.expr.tag=="switch" and stmt.name is None:
                        # As with a statement if, the nearest enclosing loop
                        # owns break/continue after the arm scope is restored.
                        signal=execute_switch(stmt,capture)
                        if signal:
                            return signal
                    elif stmt.name is not None:
                        assignment(stmt,local)
                    elif not (stmt.expr.tag=="call" and stmt.expr.value in {"indicator","strategy"}):
                        v=right(stmt)
                        if capture is not None:
                            capture[0]=v
            finally:
                if frame is not None:
                    for key,saved in reversed(tuple(frame.items())):
                        observe_binding(key)
                        restore_binding(key,saved)
                    frames.pop()
        if self.drawings is not None:
            drawing_store()
        if self.tables is not None:
            table_store()
        strategy_receipt=None
        evaluation = post_fill = None
        try:
            block(self.program.statements)
            probe_result=evaluate(self._probe) if self._probe is not None else None
            graph_stats={} if measured is not None or journal is not None else None
            if journal is not None:
                graph_roots=persistence_root_ids(persistent.values())
                reuse_graph=(graph_roots==self._committed_graph_roots and
                             journal.preserves_topology())
            else:
                reuse_graph=False
            graph_index=None
            indexed_this_step=False
            if reuse_graph:
                persistent_ids=self._committed_reference_ids
                graph_stats=self._committed_graph_stats
                graph_index=self._committed_graph_index
            else:
                indexed=(indexed_object_graph(
                    persistent.values(), cell_budget=self._persistent_cell_budget,
                    previous=self._committed_graph_index, dirty=journal.touched_storages(),
                    pack_leaves=self._compact_graph_leaf_packets)
                    if self._incremental_graph_validation else None)
                if indexed is None:
                    persistent_ids=object_ids(persistent.values(), cell_budget=self._persistent_cell_budget,
                                              stats=graph_stats)
                else:
                    graph_index,persistent_ids,graph_stats=indexed
                    indexed_this_step=True
            # An empty bank cannot share identity; persistent still undergoes
            # the complete resource/depth validation, even in historical replay.
            if intrabar and not persistent_ids.isdisjoint(object_ids(intrabar.values())):
                raise PineError("sharing a reference across var and varip is not implemented")
            if measured is not None:
                measured["persistent_graph_cells"]=graph_stats["cells"]
                measured["persistent_graph_references"]=graph_stats["references"]
            if any(isinstance(item,PineObject) for value in intrabar.values()
                   if isinstance(value,PineArray) for item in value.values):
                raise PineError("varip arrays of objects are not implemented")
            if any(isinstance(item,PineDrawingRef) for value in intrabar.values()
                   if isinstance(value,PineArray) for item in value.values):
                raise PineError("varip arrays of drawing references are not implemented")
            if broker is not None:
                # These are Pine's evaluated bar-series samples, not the later
                # process_orders_on_close/immediate fill snapshot. Observe even
                # when a lexical branch did not read a declared history series.
                for name in self._strategy_history_names:
                    if name != "strategy.margin_liquidation_price" or broker.config.margin is not None:
                        current[name] = strategy_value(name, self.program.statements[0].token)
                evaluation = broker.snapshot(*self._strategy_evaluation_cursor) if self.audit_strategy else None
                broker.on_bar_close(self.count,bar.close)
                if evaluation is not None:
                    post_fill = broker.snapshot(*self._strategy_post_fill_cursor)
                    if _collect_output:
                        strategy_receipt = StrategyStepReceipt(bar.time, bar.time_close, evaluation, post_fill)
        except Exception:
            if journal is not None:
                journal.rollback()
                journal=None
            if drawing_previous is not None:
                self.drawings.restore(drawing_previous)
            if table_previous is not None:
                self.tables.restore(table_previous)
            raise
        finally:
            # AST callbacks recurse through these cells. No callback is
            # published in the state or outputs. Retire the per-step closure
            # state promptly rather than waiting for cyclic GC.
            evaluate = block = inferred_expression = None
        if journal is not None:
            if measured is not None:
                measured["journal_written_containers"]=len(journal)
                measured["journal_reused_graph_validation"]=reuse_graph
                measured["indexed_graph_reused_nodes"]=graph_stats.get("indexed_graph_reused_nodes", 0) if indexed_this_step else 0
                measured["indexed_graph_reshaped_nodes"]=graph_stats.get("indexed_graph_reshaped_nodes", 0) if indexed_this_step else 0
            if confirmed:
                self._committed_reference_ids=persistent_ids
                self._committed_graph_roots=graph_roots
                self._committed_graph_stats=graph_stats
                self._committed_graph_index=graph_index
            else:
                journal.rollback()
            # Nested evaluator callbacks close over this cell and are cyclic.
            # Retire the undo images and their prior identity set now; waiting
            # for cyclic GC can retain several large, obsolete banks.
            journal=None
        if confirmed:
            if broker is not None:
                self.broker=broker
                self._strategy_count_prefix = (
                    (broker._closed, *count_prefix)
                    if exact_broker and count_prefix is not None else None
                )
                if evaluation is not None:
                    self._strategy_evaluation_cursor=(evaluation.closed_count, self._strategy_evaluation_cursor[1]+len(evaluation.fills))
                    self._strategy_post_fill_cursor=(post_fill.closed_count, self._strategy_post_fill_cursor[1]+len(post_fill.fills))
                    self.last_strategy_receipt=strategy_receipt
            if table_previous is not None:
                self.committed_tables=self.tables.snapshot()
            if drawing_previous is not None:
                self.committed_drawings=self.drawings.snapshot()
            for key,(sample,depth) in expression_samples.items():
                if depth:
                    history = self.expression_history.get(key)
                    if history is None:
                        history = self.expression_history[key] = deque(maxlen=depth)
                    history.append(sample)
            for name, incoming in current.items():
                depth = self._depth.get(name, 0)
                if depth and not isinstance(incoming,(PineArray,PineObject,PineMap,PineMatrix,PineDrawingRef,PineChartPoint)):
                    history = self.history.get(name)
                    if history is None:
                        history = self.history[name] = deque(maxlen=depth)
                    history.append(incoming)
            self.persistent, self.last_close, self.pending = persistent, bar.time_close, None
            self._prior_chart_close = bar.close
            self._daily_open_witness = daily_witness
            if route is not None:
                self._committed_replay_route=route
            self.ta.update(ta_updates)
            for key,(sample,depth) in local_samples.items():
                history = self.local_history.get(key)
                if history is None:
                    history = self.local_history[key] = deque(maxlen=depth)
                history.append(sample)
            self.last_open_width = bar.time_close-bar.time
            self.count += 1
        else:
            self.pending = bar
        self.intrabar, self.types = intrabar, types
        self._last_request_asof=request_observation.asof_ms if request_observation is not None and not confirmed else None
        if measured is not None:
            measured["statements_charged"]=self.statement_budget-remaining
            measured["visible_drawings"]=len(self.drawings.visible()) if self.drawings is not None else 0
            self.last_operation_counts=measured
        self.probe_value=probe_result
        if request_receipts is not None:
            self.last_request_receipts=tuple(request_receipts)
            self.last_unavailable_requests=tuple(unavailable_requests)
            self.last_request_receipts_truncated=requests_truncated
        if alert_eval is not None and alert_eval.once_already:
            self.alert_once_bar=bar.time
        if _collect_output:
            return TickOutput(self.count - int(confirmed), confirmed, tuple(plots), tuple(logs),
                              tuple(alert_eval.events) if alert_eval is not None else (),tuple(visuals))
        return None
