"""Versioned offline-only Pine boundary prototype. No order transmission."""
from dataclasses import fields, is_dataclass
from decimal import Decimal
from functools import lru_cache
import hashlib
import json
import math
import re
import time

from pine_frontend import PineError, compile_pine
from pine_graph import PersistentGraphCellLimit
from pine_runtime import Bar, PineRuntime
from pine_strategy import PineBrokerError

VERSION = 1
MAX_ROWS = 100_000
MAX_SOURCE = 65_536
MAX_MESSAGE = 16 * 1024 * 1024
MODES = {"historical", "replay", "realtime"}
REQUEST = {"version", "script", "inputs", "context", "updates", "response"}
FEED_REQUEST = REQUEST | {"feeds"}
MAX_SUPPLEMENTAL_FEEDS = 8
MAX_SUPPLEMENTAL_ROWS = 100_000


class ContractError(ValueError):
    pass


class Cancelled(ContractError):
    pass


def check_cancelled(cancelled):
    if cancelled is not None and cancelled():
        raise Cancelled("execution cancelled; no intermediate state returned")


def require(condition, message):
    if not condition:
        raise ContractError(message)


def validate(request):
    require(isinstance(request, dict), "unexpected request fields")
    version = request.get("version")
    require(type(version) is int and version in (VERSION, 2), "unsupported version")
    require(request.keys() == (FEED_REQUEST if version == 2 else REQUEST), "unexpected request fields")
    source = request["script"]
    require(isinstance(source, str) and 0 < len(source.encode("utf-8")) <= MAX_SOURCE, "invalid source length")
    overrides = request["inputs"]
    require(isinstance(overrides, dict) and len(overrides) <= 128, "invalid input overrides")
    require(all(isinstance(k, str) and 0 < len(k) <= 256 and
                (type(v) in (str, bool, int) or type(v) is float and math.isfinite(v))
                for k, v in overrides.items()), "expected scalar input overrides")
    context = request["context"]
    require(isinstance(context, dict) and context.keys() ==
            {"symbol", "timeframe", "mode", "statement_budget"}, "unexpected context fields")
    require(isinstance(context["mode"], str) and context["mode"] in MODES, "unsupported execution mode")
    require(isinstance(context["symbol"], str) and 0 < len(context["symbol"]) <= 64, "invalid symbol")
    require(isinstance(context["timeframe"], str) and 0 < len(context["timeframe"]) <= 8, "invalid timeframe")
    budget = context["statement_budget"]
    require(type(budget) is int and 1000 <= budget <= 10000, "invalid statement budget")
    require(request["response"] in ("summary", "events"), "invalid response mode")
    rows = request["updates"]
    require(isinstance(rows, list) and 0 < len(rows) <= MAX_ROWS, "invalid update count")
    require(request["response"] != "events" or len(rows) <= 256, "events response limited to 256 updates")

    # Each row is the complete price snapshot at that update, not a price delta.
    previous_open = previous_close = None
    previous_confirmed = True
    for row in rows:
        require(isinstance(row, list) and len(row) == 8, "update must have eight fields")
        t, end, o, h, lo, close, volume, confirmed = row
        require(type(t) is int and type(end) is int and 0 <= t < end < 2**53, "invalid UTC bar interval")
        require(type(confirmed) is bool and (confirmed or context["mode"] == "realtime"), "invalid confirmation")
        require(all(type(v) in (int, float) and abs(v) <= 1e100 and math.isfinite(v)
                    for v in (o, h, lo, close, volume)), "invalid OHLCV number")
        require(lo <= min(o, close) <= max(o, close) <= h and volume >= 0, "invalid OHLCV range")
        if previous_open is not None:
            if previous_confirmed:
                require(t >= previous_close, "overlapping or repeated confirmed bar")
            else:
                require(t == previous_open and end == previous_close, "next bar before confirmation")
        previous_open, previous_close, previous_confirmed = t, end, confirmed
    if version == 2:
        return validate_supplemental_feeds(request["feeds"], context, previous_close)
    return {}


def validate_supplemental_feeds(raw, context, chart_edge):
    """Accept only finite sealed fixed-interval bars within the chart prefix."""
    require(context["mode"] != "realtime", "supplemental feeds require closed historical/Replay mode")
    require(type(raw) is list and 1 <= len(raw) <= MAX_SUPPLEMENTAL_FEEDS, "invalid supplemental feed count")
    feeds, keys = {}, set()
    count = 0
    for feed in raw:
        require(type(feed) is dict and feed.keys() == {"symbol", "timeframe", "rows"},
                "invalid supplemental feed envelope")
        symbol, tf, rows = feed["symbol"], feed["timeframe"], feed["rows"]
        require(type(symbol) is str and re.fullmatch(r"[A-Za-z0-9._:/!-]{1,64}", symbol) is not None,
                "invalid supplemental symbol")
        require(type(tf) is str and re.fullmatch(r"[1-9][0-9]{0,3}S?", tf) is not None,
                "supplemental feed timeframe must be a fixed minute/second interval")
        period = (int(tf[:-1]) if tf.endswith("S") else int(tf) * 60) * 1000
        key = (symbol, period)
        require(key not in keys, "duplicate supplemental feed")
        keys.add(key)
        require(type(rows) is list and len(rows) > 0, "empty supplemental feed")
        count += len(rows)
        require(count <= MAX_SUPPLEMENTAL_ROWS, "supplemental rows exceed limit")
        validated = []
        prior = None
        for row in rows:
            require(type(row) is list and len(row) == 7, "supplemental OHLCV field count")
            t, end, o, h, lo, close, volume = row
            require(type(t) is int and type(end) is int and
                    0 <= t < end <= chart_edge and end-t == period and
                    (prior is None or t >= prior), "misaligned, overlapping or future supplemental bar")
            require(all(type(v) in (int, float) and abs(v) <= 1e100 and math.isfinite(v)
                        for v in (o, h, lo, close, volume)), "invalid supplemental OHLCV number")
            require(lo <= min(o, close) <= max(o, close) <= h and volume >= 0,
                    "invalid supplemental OHLCV range")
            validated.append(Bar(*row))
            prior = end
        feeds[(symbol, tf)] = validated
    return feeds


def to_wire(value):
    if value is None or type(value) in (bool, int, float, str):
        return value
    if isinstance(value, Decimal):
        return str(value)
    if isinstance(value, dict):
        return {key: to_wire(v) for key, v in value.items()}
    if isinstance(value, (tuple, list)):
        return [to_wire(v) for v in value]
    if is_dataclass(value):
        return {f.name: to_wire(getattr(value, f.name)) for f in fields(value) if not f.name.startswith("_")}
    raise ContractError(f"unsupported output type {type(value).__name__}")


def encode(value):
    return json.dumps(value, ensure_ascii=True, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("ascii")


def percentile(sorted_samples, p):
    return sorted_samples[math.ceil(len(sorted_samples) * p) - 1]


@lru_cache(maxsize=4)
def _cached_program(source):
    """Store only successful immutable ASTs, keyed by the exact source text."""
    return compile_pine(source)


def execute(request, *, cancelled=None, cache_program=False):
    """A request owns its engine; local workers may reuse a bounded AST."""
    phase, index = "validation", None
    wire_version = 2 if type(request) is dict and type(request.get("version")) is int and request["version"] == 2 else VERSION
    try:
        check_cancelled(cancelled)
        feeds = validate(request)
        check_cancelled(cancelled)
        source, context, rows = request["script"], request["context"], request["updates"]
        phase = "compile"
        before = time.perf_counter_ns()
        program = _cached_program(source) if cache_program else None
        check_cancelled(cancelled)
        engine = PineRuntime(source, inputs=request["inputs"], chart_symbol=context["symbol"],
                             chart_timeframe=context["timeframe"], statement_budget=context["statement_budget"],
                             audit_strategy=True, allow_future=False, feeds=feeds, _program=program)
        compiled = time.perf_counter_ns()
        phase = "execution"
        digest, latencies = hashlib.sha256(), []
        events = [] if request["response"] == "events" else None
        last_confirmed_open = None
        for index, row in enumerate(rows):
            check_cancelled(cancelled)
            started = time.perf_counter_ns()
            out = engine.step(Bar(*row[:7]), mode=context["mode"], confirmed=row[-1],
                              dataset_last=index == len(rows) - 1)
            latencies.append(time.perf_counter_ns() - started)
            last_confirmed_open = row[0] if row[-1] else last_confirmed_open
            observation = {"time": row[0], "time_close": row[1], "tick": to_wire(out),
                           "strategy": to_wire(engine.last_strategy_receipt) if row[-1] else None}
            digest.update(encode(observation) + b"\n")
            if events is not None:
                events.append(observation)
        execution_elapsed = time.perf_counter_ns() - compiled
        drawing_state = (None if engine.drawings is None else
                         {"visible": to_wire(engine.drawings.visible()), "retained_trace": to_wire(engine.drawings.events)})
        digest.update(encode(drawing_state) + b"\n")
        latencies.sort()
        result = {"version": wire_version, "ok": True, "output_sha256": digest.hexdigest(),
                  "source_sha256": hashlib.sha256(source.encode()).hexdigest(),
                  "cursor": {"mode": context["mode"], "updates": len(rows), "bar_index": out.bar_index,
                             "confirmed": rows[-1][-1], "last_committed_open_ms": last_confirmed_open},
                  "timing": {"compile_ns": compiled - before, "execution_ns": execution_elapsed,
                             **{f"step_p{int(p * 100)}_ns": percentile(latencies, p) for p in (.5, .95, .99)}}}
        check_cancelled(cancelled)
        if events is not None:
            result["events"] = events
            result["drawings"] = drawing_state
            require(len(encode(result)) <= MAX_MESSAGE, "events response exceeds wire limit")
        return result
    except (PineError, PineBrokerError, ContractError, RecursionError, UnicodeError) as exc:
        string = str(exc)
        position = re.match(r"^(\d+):(\d+):", string)
        resource_limited = isinstance(exc, PersistentGraphCellLimit)
        error = {
            "phase": "cancelled" if isinstance(exc, Cancelled) else phase,
            "update_index": index, "type": "PineError" if resource_limited else type(exc).__name__,
            "message": string[:512], "line": int(position[1]) if position else None,
            "column": int(position[2]) if position else None,
        }
        if resource_limited and wire_version == 2:
            error["resource"] = exc.receipt()
        return {"version": wire_version, "ok": False, "error": error}
