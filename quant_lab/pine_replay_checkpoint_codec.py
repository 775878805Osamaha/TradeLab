"""Restricted, version-bound object graph for private offline Replay state.

Never unpickle, import a serialized name, invoke a reducer, or execute a
payload. Only these local record classes and fixed storage fields are legal.
Identity is explicit so mutable UDT aliases and drawing/table handles survive.
"""
from collections import deque
from pine_ta_window import TAScalarWindow
from dataclasses import fields
from decimal import Decimal
from math import isfinite
from types import MappingProxyType

from pine_alerts import AlertEvent
from pine_collections import PineArray
from pine_compact_fields import CompactFields
from pine_drawings import (
    PineDrawingRef, PineDrawingStore, _BoundedEventTrace, _Record,
    _Snapshot as DrawingSnapshot, _TraceBlock, _TraceEvent, _TraceState, _event_columns,
)
from pine_equity_sizing import EquityPercentSizing
from pine_graph import PineObject
from pine_margin import MarginEvent, MarginPolicy, MarginState
from pine_mtf import TimedValue
from pine_price_orders import PriceOrder, PricePolicy
from pine_primitives import PineColor
from pine_runtime import PinePlotRef, PineTicker, StrategyStepReceipt, TickOutput, ref_type
from pine_series_ops import SeriesCall
from pine_strategy import (
    BrokerSnapshot, ClosedTrade, ExitBracket, Fill, MarketOrder,
    OcaPriceOrder, OpenTradeState, PineBroker, StrategyConfig, TrailingExit, _Position,
)
from pine_ta import TACall, _Average
from pine_ta_extended import DynamicExtremaCall, DynamicMomentumCall, DynamicPivotCall, MACDCall, ParabolicSARCall, TAExtendedCall
from pine_ta_stage12 import TAStage12Call
from pine_ta_statistics import TAStatisticsCall, _Wilder
from pine_table_point import PineChartPoint, PineTableStore, _Snapshot as TableSnapshot, _Table
from pine_tabular_collections import PineMap, PineMatrix

# A file never selects a module or callable. Keys are fixed, unique schema tags.
_RECORDS = {
    cls.__name__: (cls, tuple(f.name for f in fields(cls))) for cls in (
        AlertEvent, PineDrawingRef, _Record,
        _TraceBlock, _TraceEvent, _TraceState, _Table, EquityPercentSizing,
        PineObject, MarginEvent, MarginPolicy, MarginState,
        TimedValue, PriceOrder, PricePolicy, PineColor, PinePlotRef, PineTicker,
        StrategyStepReceipt, TickOutput, BrokerSnapshot, ClosedTrade, ExitBracket,
        Fill, MarketOrder, OcaPriceOrder, OpenTradeState, StrategyConfig, TrailingExit, _Position,
    )
}
_RECORDS.update({
    "drawing_snapshot": (DrawingSnapshot, tuple(f.name for f in fields(DrawingSnapshot))),
    "table_snapshot": (TableSnapshot, tuple(f.name for f in fields(TableSnapshot))),
})
_STATEFUL = {
    PineArray: "_kind _items _reference_type",
    PineMap: "_key _value _pairs",
    PineMatrix: "_policy _rows _columns _items",
    CompactFields: "_indices _cells",
    PineDrawingStore: "_limits _next_id _objects _owner _shared_kinds _events",
    _BoundedEventTrace: "maxlen state",
    PineChartPoint: "fields",
    PineTableStore: "_events _max_cells _max_tables _next _objects _objects_shared _owner _placements _placements_shared",
    PineBroker: "_active _bar_margin_events _bracket _closed _fills _index _lots _mark _net _oca_orders _paid_fees _pending _position _price_entry _secondary_bracket _trailing config",
    TACall: "_average _loss_average _previous _values _widths name",
    _Average: "kind length result window",
    TAExtendedCall: "_atr _direction _length _line _lower _previous_close _seed _upper name",
    MACDCall: "fast line slow",
    ParabolicSARCall: "_settings _previous _older _trend",
    DynamicExtremaCall: "name values",
    DynamicPivotCall: "name values",
    DynamicMomentumCall: "name values",
    TAStage12Call: "_anchored _bands _half _length _m2 _mean _previous _price_mass _samples _smooth _square_mass _volume_window _weight _window name",
    TAStatisticsCall: "_di _previous _sizes _smoothers _window name",
    _Wilder: "length seed value",
    SeriesCall: "name running values",
}
_RECORDS.update({cls.__name__: (cls, tuple(names.split())) for cls, names in _STATEFUL.items()})
_BY_CLASS = {cls: (tag, names) for tag, (cls, names) in _RECORDS.items()}
_MAX_NODES = 300_000
_MAX_EDGES = 2_000_000
_MAX_STRING = 131072
_MAX_IMMUTABLE_CHAIN = 64


class CheckpointError(ValueError):
    pass


class CheckpointCancelled(CheckpointError):
    pass


def check_cancelled(cancelled):
    if cancelled is not None and cancelled():
        raise CheckpointCancelled("Replay checkpoint operation cancelled")


def _scalar(v):
    kind = type(v)
    if kind is type(None) or kind is bool:
        return True
    if kind is int:
        return -(2**63) <= v < 2**63
    if kind is float:
        return isfinite(v)
    if kind is str:
        return len(v) <= _MAX_STRING
    return False


def _decimal(value):
    if (not value.is_finite() or len(value.as_tuple().digits) > 256 or
            abs(value.as_tuple().exponent) > 1000 or abs(value.adjusted()) > 1000):
        raise CheckpointError("unsupported Decimal in Replay state")
    return value


def encode_graph(root, *, cancelled=None):
    """Encode iteratively; no recursive walk of persistent drawing audit logs."""
    nodes, pending, seen = [], [], {}
    edge_count = 0

    def token(value):
        nonlocal edge_count
        edge_count += 1
        if edge_count > _MAX_EDGES:
            raise CheckpointError("Replay checkpoint graph edge limit exceeded")
        if not edge_count % 1024:
            check_cancelled(cancelled)
        if _scalar(value):
            return value
        if value is ref_type:
            return ["ref_type"]
        identity = id(value)
        if identity not in seen:
            if len(nodes) >= _MAX_NODES:
                raise CheckpointError("Replay checkpoint graph node limit exceeded")
            seen[identity] = len(nodes)
            nodes.append(None)
            # Hold references throughout encoding to prevent Python ID reuse.
            pending.append(value)
        return [seen[identity]]

    root_ref = token(root)
    for idx, obj in enumerate(pending):
        kind = type(obj)
        if kind in (tuple, list, set, frozenset):
            node = [kind.__name__, [token(v) for v in obj]]
        elif kind in (dict, MappingProxyType):
            node = ["dict" if kind is dict else "readonly",
                    [[token(k), token(v)] for k, v in obj.items()]]
        elif kind in (deque, TAScalarWindow):
            node = ["deque", obj.maxlen, [token(v) for v in obj]]
        elif kind is Decimal:
            node = ["decimal", str(_decimal(obj))]
        elif kind is object:
            node = ["owner"]
        elif kind in _BY_CLASS:
            tag, names = _BY_CLASS[kind]
            if hasattr(obj, "__dict__") and set(obj.__dict__) != set(names):
                raise CheckpointError(f"unsupported fields in Replay checkpoint record {tag}")
            node = ["record", tag, [token(getattr(obj, name)) for name in names]]
        else:
            raise CheckpointError(f"unsupported Replay checkpoint value: {kind.__name__}")
        nodes[idx] = node
    check_cancelled(cancelled)
    return [root_ref, nodes]


_native_bind_prevalidated = None


def _bind_validate_trace_event(event):
    if type(event.column_pattern) is not str or type(event.values) is not tuple:
        raise CheckpointError("invalid Replay journal columns")
    columns = _event_columns(event.column_pattern)
    if len(columns) != len(event.values) or "" in columns:
        raise CheckpointError("invalid Replay journal column count")


def decode_graph(document, *, cancelled=None):
    if type(document) is not list or len(document) != 2:
        raise CheckpointError("invalid Replay checkpoint graph")
    root, nodes = document
    if type(nodes) is not list or len(nodes) > _MAX_NODES:
        raise CheckpointError("invalid Replay checkpoint node list")
    absent = object()
    objects = [absent] * len(nodes)
    backings = {}
    edge_count = 0

    for i, node in enumerate(nodes):
        if not i % 1024:
            check_cancelled(cancelled)
        if type(node) is not list or not node or type(node[0]) is not str:
            raise CheckpointError("invalid Replay checkpoint node")
        tag = node[0]
        if tag in ("list", "dict", "set", "readonly", "tuple", "frozenset"):
            if len(node) != 2 or type(node[1]) is not list:
                raise CheckpointError("invalid Replay checkpoint collection")
            if tag == "list":
                objects[i] = []
            elif tag == "dict":
                objects[i] = {}
            elif tag == "set":
                objects[i] = set()
            elif tag == "readonly":
                backings[i] = {}
                objects[i] = MappingProxyType(backings[i])
        elif tag == "deque":
            if (len(node) != 3 or type(node[2]) is not list or
                    (node[1] is not None and (type(node[1]) is not int or not 0 <= node[1] <= _MAX_EDGES or
                                             len(node[2]) > node[1]))):
                raise CheckpointError("invalid Replay checkpoint deque")
            objects[i] = deque(maxlen=node[1])
        elif tag == "owner" and len(node) == 1:
            objects[i] = object()
        elif tag == "decimal" and len(node) == 2 and type(node[1]) is str and len(node[1]) <= 300:
            objects[i] = _decimal(Decimal(node[1]))
        elif (tag == "record" and len(node) == 3 and type(node[1]) is str and
              node[1] in _RECORDS and type(node[2]) is list):
            cls, names = _RECORDS[node[1]]
            if len(names) != len(node[2]):
                raise CheckpointError("unexpected Replay checkpoint record fields")
            objects[i] = object.__new__(cls)
            if cls is CompactFields:
                # The graph hint is transient and intentionally absent from
                # the wire. Both decoders need a valid empty slot on restore.
                objects[i]._graph_hint = None
        else:
            raise CheckpointError("unsupported Replay checkpoint tag")

    if _native_bind_prevalidated is not None and cancelled is None:
        return _native_bind_prevalidated(root, nodes, objects, absent, backings, _RECORDS,
                                         ref_type, None, CheckpointError, CheckpointCancelled,
                                         _bind_validate_trace_event, _MAX_EDGES, _MAX_STRING,
                                         _MAX_IMMUTABLE_CHAIN)
    resolving = set()
    n_nodes = len(nodes)

    def read(token):
        nonlocal edge_count
        edge_count += 1
        if edge_count > _MAX_EDGES:
            raise CheckpointError("Replay checkpoint graph edge limit exceeded")
        if not edge_count % 1024:
            check_cancelled(cancelled)
        # Same checked scalar/reference grammar as the encoder. Test the
        # dominant reference shape first, reusing the exact type dispatch.
        kind = type(token)
        if kind is not list:
            if (token is None or kind is bool or kind is int and -(2**63) <= token < 2**63 or
                    kind is float and isfinite(token) or kind is str and len(token) <= _MAX_STRING):
                return token
            raise CheckpointError("invalid Replay checkpoint reference")
        if len(token) != 1:
            raise CheckpointError("invalid Replay checkpoint reference")
        i = token[0]
        if type(i) is not int:
            if type(i) is str and i == "ref_type":
                return ref_type
            raise CheckpointError("Replay checkpoint reference out of bounds")
        if not 0 <= i < n_nodes:
            raise CheckpointError("Replay checkpoint reference out of bounds")
        if objects[i] is absent:
            if i in resolving or len(resolving) >= _MAX_IMMUTABLE_CHAIN:
                raise CheckpointError("invalid immutable Replay checkpoint cycle/depth")
            resolving.add(i)
            parts = [read(v) for v in nodes[i][1]]
            objects[i] = tuple(parts) if nodes[i][0] == "tuple" else frozenset(parts)
            resolving.remove(i)
        return objects[i]

    def extend_sequence(destination, values):
        # Large finite float windows dominate dense Replay graph restores.
        # Batch validation still charges each scalar edge, with bounded checks
        # for cancellation. A mixed or nonfinite block follows the general
        # checked dispatcher rather than being accepted as a numeric lane.
        nonlocal edge_count
        if len(values) < 32 or type(values[0]) is not float:
            destination.extend(read(v) for v in values)
            return
        for start in range(0, len(values), 1024):
            check_cancelled(cancelled)
            block = values[start:start + 1024]
            if all(type(v) is float and isfinite(v) for v in block):
                edge_count += len(block)
                if edge_count > _MAX_EDGES:
                    raise CheckpointError("Replay checkpoint graph edge limit exceeded")
                destination.extend(block)
            else:
                destination.extend(read(v) for v in block)

    # The immutable resolver references itself. Drop that private reference
    # after the synchronous restore so it cannot keep the decoded graph,
    # encoded tape and cancellation callback alive until cyclic collection.
    try:
        # Seed class attributes first. Lookup tables may hash immutable record
        # keys, whose fields must exist before populating a dictionary.
        for i, node in enumerate(nodes):
            if node[0] == "record":
                _, names = _RECORDS[node[1]]
                for name, token in zip(names, node[2]):
                    object.__setattr__(objects[i], name, read(token))
                if node[1] == "_TraceEvent":
                    event = objects[i]
                    if type(event.column_pattern) is not str or type(event.values) is not tuple:
                        raise CheckpointError("invalid Replay journal columns")
                    columns = _event_columns(event.column_pattern)
                    if len(columns) != len(event.values) or "" in columns:
                        raise CheckpointError("invalid Replay journal column count")
        for i, node in enumerate(nodes):
            tag = node[0]
            if tag == "list":
                extend_sequence(objects[i], node[1])
            elif tag == "deque":
                extend_sequence(objects[i], node[2])
            elif tag == "set":
                objects[i].update(read(v) for v in node[1])
            elif tag in ("dict", "readonly"):
                destination = objects[i] if tag == "dict" else backings[i]
                for pair in node[1]:
                    if type(pair) is not list or len(pair) != 2:
                        raise CheckpointError("invalid Replay checkpoint mapping item")
                    k, v = read(pair[0]), read(pair[1])
                    if k in destination:
                        raise CheckpointError("duplicate Replay checkpoint mapping key")
                    destination[k] = v
            elif tag in ("tuple", "frozenset") and objects[i] is absent:
                read([i])  # Also validate nodes not reachable from root.
        result = read(root)
        check_cancelled(cancelled)
        return result
    finally:
        read = None
