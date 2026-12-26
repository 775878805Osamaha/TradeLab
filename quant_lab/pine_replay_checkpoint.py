"""Private durable representation of a closed causal Replay position.

The compiled chart and immutable candle feeds are rebound from the caller's
already validated session. Only evaluated state goes on disk; all derived raw
or transformed projections rebuild lazily. Computed request children retain
their evaluated prefix, not the caller's unread prices.
"""
from dataclasses import replace
from hashlib import sha256
import json
from pathlib import Path
import sys

from ahv10_state_receipt import runtime_fingerprint
from pine_feed_context import RequestContext
from pine_frontend import Expr
from pine_graph import object_ids
from pine_mtf import IncrementalFixedFeed, TimedValue
from pine_replay_checkpoint_codec import CheckpointError, check_cancelled, decode_graph, encode_graph
from pine_runtime import (PineRuntime, StrategyStepReceipt, TickOutput, requested_tuple_arity,
                          timeframe_seconds, valid_requested_tuple)
from pine_runtime import number, requested_worker_program
from pine_series_ops import lagged_expression
from pine_session_feed import ObservedTimeframeFeed

# All pointer-keyed/immutable compiler caches and construction-time market
# configuration stay out of the durable body. The seed supplies those anew.
_DYNAMIC = tuple(sorted("""
    _plot_sites _plot_owner probe_value last_request_receipts last_unavailable_requests
    last_request_receipts_truncated chart_meta broker last_strategy_receipt
    _strategy_evaluation_cursor _strategy_post_fill_cursor history expression_history local_history
    alert_once_bar persistent intrabar types ta tables committed_tables drawings committed_drawings
    last_close _prior_chart_close last_open_width _committed_replay_route count
""".split()))
_DYNAMIC_KEYS = frozenset(_DYNAMIC)
_BASE = Path(__file__).resolve().parent


def _json(value):
    return json.dumps(value, ensure_ascii=True, separators=(",", ":"), allow_nan=False).encode("ascii")


def provenance(bars, config, symbol, timeframe, context, *, cancelled=None):
    check_cancelled(cancelled)
    h = sha256()

    def item(value):
        data = _json(value)
        h.update(len(data).to_bytes(8, "big"))
        h.update(data)

    item(["TradeLab private causal confirmed Replay", 1, sys.version_info[:2], runtime_fingerprint()])
    for filename in ("pine_replay_session.py", "pine_replay_checkpoint.py",
                     "pine_replay_checkpoint_codec.py", "pine_replay_checkpoint_store.py",
                     "pine_replay_checkpoint_segments.py", "pine_replay_checkpoint_delta.py",
                     "pine_replay_checkpoint_binary.py"):
        item([filename, sha256((_BASE / filename).read_bytes()).hexdigest()])
    item([symbol, timeframe, len(config)])

    def series(rows):
        item(len(rows))
        for i, bar in enumerate(rows):
            if not i % 1024:
                check_cancelled(cancelled)
            item([bar.time, bar.time_close, bar.open, bar.high, bar.low, bar.close, bar.volume])

    series(bars)
    for key, source, settings in config:
        item([key, sha256(source.encode("utf-8")).hexdigest()])
        profile = dict(sorted((k, v) for k, v in settings.items() if k not in ("feeds", "observed_feeds")))
        item(encode_graph(profile, cancelled=cancelled))
        for name in ("feeds", "observed_feeds"):
            feeds = settings.get(name) or {}
            item([name, len(feeds)])
            for identity, rows in sorted(feeds.items()):
                item(identity)
                series(rows)
    if context is None:
        item(None)
    else:
        if type(context) is not RequestContext or context.mode != "replay":
            raise CheckpointError("durable Replay requires a causal route")
        item([context.mode, context.session_id, context.panel_id, context.chart_ticker_id])
        for identity, windows in sorted(context.availability.items()):
            item([identity.symbol, identity.period_ms, identity.modifier,
                  [(v.start_ms, v.end_ms, v.state) for v in windows]])
    check_cancelled(cancelled)
    return h.hexdigest()


def _snapshot_dynamic(runtime):
    if (type(runtime) is not PineRuntime or runtime.allow_future or runtime.pending is not None or
            runtime._object_mutation_journal or runtime._incremental_graph_validation or
            runtime._last_request_asof is not None or runtime.count < 0 or
            runtime.broker is not None and runtime.broker._active):
        raise CheckpointError("this runtime is not a supported closed causal checkpoint")
    state={k: getattr(runtime, k) for k in _DYNAMIC}
    if runtime._daily_open_witness is not None:
        state["_daily_open_witness"]=runtime._daily_open_witness
    return state


def _locate_probe(program, coordinates):
    """Resolve a persisted locator only against freshly compiled source.

    No parsed expression, compiled object or executable code comes from disk.
    The location identifies exactly the rebase transform used by the runtime.
    """
    scopes = list(program.statements)
    matches = []
    while scopes:
        stmt = scopes.pop()
        # Function/method bodies here are parameter descriptors, not Stmts;
        # actual block expressions are retained under the function Expr.
        if stmt.mode not in ("function","method"):
            scopes.extend(stmt.body)
        scopes.extend(stmt.alternative)
        pending = [stmt.expr]
        while pending:
            node = pending.pop()
            pending.extend(node.args)
            if node.tag != "call" or node.value not in ("request.security", "request.security_lower_tf"):
                continue
            for index, argument in enumerate(node.args):
                if argument.tag == "kw":
                    if argument.value != "expression":
                        continue
                    selected = argument.args[0]
                elif index == 2:
                    selected = argument
                else:
                    continue
                items = selected.args if selected.tag == "tuple" else (selected,)
                for raw in items:
                    offset, item = 0, raw
                    if raw.tag == "expr_history" and isinstance(raw.value, int):
                        offset, item = raw.value, raw.args[0]
                    possibilities = [(offset, item)]
                    if not offset and node.value == "request.security":
                        possibilities.append(lagged_expression(item,frozenset(s.name for s in program.remote_scalars)))
                    for lag, expression in possibilities:
                        if (expression.token.line, expression.token.column, lag) == coordinates:
                            matches.append(expression)
    if not matches or any(candidate != matches[0] for candidate in matches):
        raise CheckpointError("durable requested expression is not uniquely bound to declared Pine")
    return matches[0]


def _capture_calculated(runtime, *, cancelled=None):
    result = []
    for key, (child, feed) in runtime.remote_contexts.items():
        check_cancelled(cancelled)
        if child.remote_contexts or child.feeds or type(child._probe) is not Expr:
            raise CheckpointError("nested durable requested contexts are not supported")
        if child._probe != _locate_probe(runtime.program, key[-3:]):
            raise CheckpointError("calculated checkpoint probe identity changed")
        source = runtime.feeds.get(key[:2])
        if type(feed) is ObservedTimeframeFeed and type(source) is ObservedTimeframeFeed:
            if (child.count != len(feed._value_prefix) or child.count > len(source.samples) or
                    child.count and source._closes[child.count - 1] > runtime.last_close):
                raise CheckpointError("requested checkpoint prefix contains unavailable prices")
            data = ("observed", feed._value_prefix)
        elif type(feed) is IncrementalFixedFeed and child.count == len(feed.samples):
            if feed.samples and feed.samples[-1].open_ms + feed.interval_ms > runtime.last_close:
                raise CheckpointError("requested checkpoint prefix crosses the chart close")
            data = ("fixed", feed.samples)
        else:
            raise CheckpointError("unsupported calculated checkpoint feed")
        result.append((key, child.chart_timeframe, _snapshot_dynamic(child), data))
    return result


def capture(cursor, engines, rows, *, cancelled=None, binary_encoder=None):
    if not engines or not rows or len(engines) != len(rows):
        raise CheckpointError("Replay does not have a published closed position")
    state = []
    for key, runtime in engines:
        if cursor != runtime.count:
            raise CheckpointError("cannot persist a partially executed Replay position")
        state.append((key, _snapshot_dynamic(runtime), _capture_calculated(runtime, cancelled=cancelled)))
    root = (cursor, tuple(state), rows)
    if binary_encoder is not None:
        # Only the synchronous, host-only build lab passes a checked local
        # encoder. Live Replay and the authenticated reader are unchanged.
        return binary_encoder(root, cancelled=cancelled)
    return encode_graph(root, cancelled=cancelled)


def _apply(runtime, state, *, cursor, last_close, viewport=None, route=None):
    if (type(state) is not dict or set(state)-{"_daily_open_witness"} != _DYNAMIC_KEYS or
            type(state["count"]) is not int or state["count"] != cursor or state["last_close"] != last_close or
            type(state["chart_meta"]) is not dict or
            state["chart_meta"].get("chart.right_visible_bar_time") != viewport or
            state["_committed_replay_route"] != route):
        raise CheckpointError("invalid durable Replay runtime coordinates")
    # Market metadata and execution behavior are pinned to the freshly
    # compiled seed; only the dynamic right edge can differ.
    meta = dict(state["chart_meta"])
    meta.pop("chart.right_visible_bar_time", None)
    if meta != runtime.chart_meta:
        raise CheckpointError("Replay checkpoint chart identity changed")
    for bank in ("persistent", "intrabar"):
        if type(state[bank]) is not dict:
            raise CheckpointError("invalid durable Replay variable bank")
    ids = object_ids(state["persistent"].values(), cell_budget=runtime._persistent_cell_budget)
    if not ids.isdisjoint(object_ids(state["intrabar"].values(), cell_budget=runtime._persistent_cell_budget)):
        raise CheckpointError("durable checkpoint aliases incompatible persistence banks")
    if (type(state["broker"]) is not type(runtime.broker) or
            state["broker"] is not None and
            (state["broker"]._active or state["broker"].config != runtime.broker.config)):
        raise CheckpointError("durable checkpoint broker policy changed")
    witness=state.get("_daily_open_witness")
    if "_daily_open_witness" in state:
        if (not runtime._observes_daily_open or runtime._probe is not None or
                runtime.observed_chart or meta.get("chart.is_standard") is not True or
                meta.get("syminfo.timezone")!="UTC" or
                type(witness) is not tuple or len(witness)!=2 or
                type(witness[0]) is not int or witness[0]<0 or witness[0]%86400000 or
                not number(witness[1]) or type(last_close) is not int or
                not witness[0]<last_close<=witness[0]+86400000):
            raise CheckpointError("invalid witnessed daily open")
    runtime.__dict__.update(state)
    runtime._daily_open_witness=witness


def _restore_calculated(runtime, items, *, context=None, cancelled=None):
    if type(items) is not list or len(items) > 40:
        raise CheckpointError("invalid calculated request checkpoint collection")
    for item in items:
        check_cancelled(cancelled)
        if type(item) is not tuple or len(item) != 4:
            raise CheckpointError("invalid calculated request checkpoint")
        key, timeframe, dynamic, data = item
        if (type(key) is not tuple or len(key) < 5 or key in runtime.remote_contexts or
                key[:2] not in runtime.feeds or type(timeframe) is not str or
                timeframe_seconds(timeframe) * 1000 != key[1] or
                type(dynamic) is not dict or type(data) is not tuple or len(data) != 2 or
                type(data[1]) is not list):
            raise CheckpointError("unsupported durable requested-context identity")
        expr = _locate_probe(runtime.program, key[-3:])
        program = requested_worker_program(runtime.program,expr)
        source = runtime.feeds[key[:2]]
        mode, values = data
        count = len(values)
        if count > len(source.samples):
            raise CheckpointError("invalid requested checkpoint prefix length")
        arity=requested_tuple_arity(expr,runtime.functions)
        if arity:
            if count and not valid_requested_tuple(dynamic.get("probe_value"),arity):
                raise CheckpointError("invalid requested tuple checkpoint probe")
            for index, entry in enumerate(values):
                if not index % 1024:
                    check_cancelled(cancelled)
                value=entry.value if type(entry) is TimedValue else entry
                if not valid_requested_tuple(value,arity):
                    raise CheckpointError("invalid requested tuple checkpoint sample")
        if mode == "observed" and type(source) is ObservedTimeframeFeed:
            calculated = source.calculated([])
            calculated._value_prefix.extend(values)
            last_close = source._closes[count - 1] if count else None
            observed = True
        elif mode == "fixed" and type(source) is not ObservedTimeframeFeed:
            calculated = IncrementalFixedFeed(source.interval_ms)
            for index, v in enumerate(values):
                if not index % 1024:
                    check_cancelled(cancelled)
                if type(v) is not TimedValue or v.open_ms != source._opens[index]:
                    raise CheckpointError("durable fixed requested feed timing changed")
                calculated.append(v)
            last_close = calculated.samples[-1].open_ms + calculated.interval_ms if count else None
            observed = False
        else:
            raise CheckpointError("unsupported durable calculated feed")
        if last_close is not None and last_close > runtime.last_close:
            raise CheckpointError("durable requested context would expose future data")
        child = PineRuntime("", inputs=runtime.inputs, chart_symbol=key[0], chart_timeframe=timeframe,
                            compact_object_storage=runtime._compact_object_storage,
                            chart_standard=runtime.chart_meta.get("chart.is_standard"),
                            observed_chart=observed, _program=program, _probe=expr,
                            _main_timeframe=runtime._main_timeframe,
                            _main_tickerid=(context.chart_ticker_id if context else None)
                                           or runtime._main_tickerid)
        _apply(child, dynamic, cursor=count, last_close=last_close)
        runtime.remote_contexts[key] = child, calculated


def restore(document, cursor, engines, bar, *, context=None, cancelled=None):
    """Restore only into fresh privately constructed engines; never publish here."""
    state = decode_graph(document, cancelled=cancelled)
    if (type(state) is not tuple or len(state) != 3 or type(state[0]) is not int or state[0] != cursor or
            type(state[1]) is not tuple or type(state[2]) is not tuple or
            len(state[1]) != len(engines) or len(state[2]) != len(engines)):
        raise CheckpointError("durable Replay position does not match its requested cursor")
    route = (context.session_id, context.panel_id) if context is not None else None
    for (key, runtime), record, row in zip(engines, state[1], state[2]):
        check_cancelled(cancelled)
        if (type(record) is not tuple or len(record) != 3 or record[0] != key or
                type(row) is not tuple or len(row) != 3 or row[0] != key or
                type(row[1]) is not TickOutput or not row[1].confirmed or row[1].bar_index != cursor - 1 or
                row[2] is not None and (type(row[2]) is not StrategyStepReceipt or
                                        row[2].time != bar.time or row[2].time_close != bar.time_close)):
            raise CheckpointError("unexpected durable Replay output receipt")
        _apply(runtime, record[1], cursor=cursor, last_close=bar.time_close, viewport=bar.time, route=route)
        if runtime.last_strategy_receipt != row[2]:
            raise CheckpointError("durable Replay broker receipt changed")
        _restore_calculated(runtime, record[2], context=context, cancelled=cancelled)
    return engines, state[2]
