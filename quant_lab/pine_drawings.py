"""Bounded Pine v6 drawing lifecycles, independent of the renderer and VM.

Only coordinate overloads for line, box and label are supported. See
https://www.tradingview.com/pine-script-docs/visuals/lines-and-boxes/
and https://www.tradingview.com/pine-script-docs/visuals/text-and-shapes/.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from functools import lru_cache
import math
import re
from types import MappingProxyType

_KINDS = ("line", "box", "label")
_MAX_DRAWINGS = 500
_MIN, _MAX = -(2**63), 2**63 - 1

# Insertion order is the positional signature of the coordinate overload.
# None in the leading coordinates is a valid Pine na placeholder.
_DEFAULTS = {
    "line": dict(x1=None, y1=None, x2=None, y2=None, xloc="xloc.bar_index",
                 extend="extend.none", color="color.blue", style="line.style_solid",
                 width=1, force_overlay=False),
    "box": dict(left=None, top=None, right=None, bottom=None,
                border_color="color.blue", border_width=1, border_style="line.style_solid",
                extend="extend.none", xloc="xloc.bar_index", bgcolor="color.blue",
                text="", text_size="size.auto", text_color="color.black",
                text_halign="text.align_center", text_valign="text.align_center",
                text_wrap="text.wrap_none", text_font_family="font.family_default",
                force_overlay=False, text_formatting="text.format_none"),
    "label": dict(x=None, y=None, text="", xloc="xloc.bar_index", yloc="yloc.price",
                  color="color.blue", style="label.style_label_down",
                  textcolor="color.white", size="size.normal", textalign="text.align_center",
                  tooltip="", text_font_family="font.family_default", force_overlay=False,
                  text_formatting="text.format_none"),
}
_REQUIRED = {"line": ("x1", "y1", "x2", "y2"), "box": ("left", "top", "right", "bottom"),
             "label": ("x", "y")}
_X_FIELDS = {"line": ("x1", "x2"), "box": ("left", "right"), "label": ("x",)}
_SETTERS = {
    "line": {"set_xloc": ("x1", "x2", "xloc"), "set_xy1": ("x1", "y1"), "set_xy2": ("x2", "y2")},
    "box": {"set_lefttop": ("left", "top"), "set_rightbottom": ("right", "bottom")},
    "label": {"set_xloc": ("x", "xloc"), "set_xy": ("x", "y")},
}
for _kind in _KINDS:
    for _key in _DEFAULTS[_kind]:
        if _key not in {"xloc", "force_overlay"}:
            _SETTERS[_kind]["set_" + _key] = (_key,)
_SETTERS["box"]["set_xloc"] = ("left", "right", "xloc")
_GETTERS = {
    "line": {"x1", "x2", "y1", "y2", "price"},
    "box": {"left", "right", "top", "bottom"},
    "label": {"x", "y", "text"},
}

_XLOC = {"xloc.bar_index", "xloc.bar_time"}
_YLOC = {"yloc.price", "yloc.abovebar", "yloc.belowbar"}
_EXTEND = {"extend.none", "extend.left", "extend.right", "extend.both"}
_LINE_STYLES = {"line.style_" + s for s in ("solid", "dashed", "dotted", "arrow_left",
                                             "arrow_right", "arrow_both")}
_LABEL_STYLES = {"label.style_" + s for s in (
    "none", "xcross", "cross", "triangleup", "triangledown", "flag", "circle",
    "arrowup", "arrowdown", "label_up", "label_down", "label_left", "label_right",
    "label_lower_left", "label_lower_right", "label_upper_left", "label_upper_right",
    "label_center", "square", "diamond", "text_outline")}
_SIZES = {"size." + s for s in ("auto", "tiny", "small", "normal", "large", "huge")}
_H_ALIGN = {"text.align_left", "text.align_center", "text.align_right"}
_V_ALIGN = {"text.align_top", "text.align_center", "text.align_bottom"}
_WRAP = {"text.wrap_none", "text.wrap_auto"}
_FAMILY = {"font.family_default", "font.family_monospace"}
_FORMAT = {"text.format_none", "text.format_bold", "text.format_italic"}
DRAWING_CONSTANTS = {s: s for s in _XLOC | _YLOC | _EXTEND | _LINE_STYLES |
                     _LABEL_STYLES | _SIZES | _H_ALIGN | _V_ALIGN | _WRAP | _FAMILY | _FORMAT}
DRAWING_OPERATIONS = frozenset(
    f"{kind}.{op}"
    for kind in _KINDS
    for op in ("new", "copy", "delete", *_SETTERS[kind],
               *("get_" + key for key in _GETTERS[kind]))
)
DRAWING_FUNCTIONS = DRAWING_OPERATIONS

_STRING_FIELDS = {"text", "tooltip"}
_COLOR_FIELDS = {"color", "bgcolor", "textcolor", "text_color", "border_color"}
_COLOR = re.compile(r"(?:color\.[a-z]+|#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?)\Z")
_ENUM_FIELDS = {
    "xloc": _XLOC, "yloc": _YLOC, "extend": _EXTEND, "style": _LINE_STYLES | _LABEL_STYLES,
    "border_style": _LINE_STYLES - {"line.style_arrow_left", "line.style_arrow_right",
                                    "line.style_arrow_both"},
    "text_halign": _H_ALIGN, "textalign": _H_ALIGN, "text_valign": _V_ALIGN,
    "text_wrap": _WRAP, "text_font_family": _FAMILY, "text_formatting": _FORMAT,
}


class PineDrawingError(ValueError):
    """Invalid or unavailable operation in the modeled Pine subset."""


@dataclass(frozen=True, eq=False)
class PineDrawingRef:
    kind: str
    id: int
    _owner: object = field(repr=False)

    def __deepcopy__(self, memo):
        # Variable/array snapshots may copy IDs but must never fork the handle.
        return self


def _readonly(mapping):
    return mapping if isinstance(mapping, MappingProxyType) else MappingProxyType(mapping)


@dataclass(frozen=True, slots=True)
class _TraceBlock:
    older: _TraceBlock | None
    events: tuple


@dataclass(frozen=True, slots=True)
class _TraceState:
    block: _TraceBlock | None = None
    tail: tuple = ()
    stored: int = 0


@lru_cache(maxsize=256)
def _column_pattern(keys):
    # The journal's field names are owned by the drawing/table engine. This is
    # an ordered scalar wire value, not a Pine reference. A cached Python tuple
    # identity changed when execution resumed from a decoded checkpoint, which
    # made otherwise identical causal repairs disagree with their signed hash.
    if any(type(key) is not str or not key or "\0" in key for key in keys):
        raise PineDrawingError("invalid drawing journal column")
    return "\0".join(keys)


@lru_cache(maxsize=256)
def _event_columns(pattern):
    return tuple(pattern.split("\0")) if pattern else ()


@dataclass(frozen=True, slots=True)
class _TraceEvent:
    action: str
    kind: str
    ident: int
    bar_index: int
    column_pattern: str
    values: tuple

    @classmethod
    def freeze(cls, event):
        values = event["values"]
        return cls(event["action"], event["kind"], event["id"], event["bar_index"],
                   _column_pattern(tuple(values)), tuple(values.values()))

    def record(self):
        return {"action": self.action, "kind": self.kind, "id": self.ident,
                "bar_index": self.bar_index,
                "values": dict(zip(_event_columns(self.column_pattern), self.values))}


class _BoundedEventTrace:
    """Persistent, bounded log with O(1) snapshot and restore.

    Snapshots share frozen blocks. The current trace retains at most its exact
    logical limit plus one bounded compaction window; an externally kept
    snapshot still has its own historical version, just like the old deque.
    """
    _BLOCK_SIZE = 32

    def __init__(self, maxlen):
        self.maxlen = maxlen
        self.state = _TraceState()

    def append(self, event):
        frozen = _TraceEvent.freeze(event)
        previous = self.state
        tail = (*previous.tail, frozen)
        if self.maxlen <= self._BLOCK_SIZE:
            tail = tail[-self.maxlen:]
            self.state = _TraceState(tail=tail, stored=len(tail))
            return

        block = previous.block
        if len(tail) == self._BLOCK_SIZE:
            block = _TraceBlock(block, tail)
            tail = ()
        stored = previous.stored + 1
        state = _TraceState(block, tail, stored)
        if stored > self.maxlen + min(self.maxlen, 1024):
            # Re-link only the live block references. Keep the head tail
            # separate so future appends don't rebuild a full event list.
            chunks = self._newest_chunks(state, self.maxlen - len(tail), skip_tail=True)
            block = None
            for chunk in reversed(chunks):
                block = _TraceBlock(block, chunk)
            state = _TraceState(block, tail, self.maxlen)
        self.state = state

    @staticmethod
    def _newest_chunks(state, count, *, skip_tail=False):
        chunks = []
        if state.tail and not skip_tail and count:
            chunk = state.tail[-count:]
            chunks.append(chunk)
            count -= len(chunk)
        block = state.block
        while block is not None and count:
            chunk = block.events[-count:]
            chunks.append(chunk)
            count -= len(chunk)
            block = block.older
        return chunks

    def records(self):
        chunks = self._newest_chunks(self.state, min(self.maxlen, self.state.stored))
        return [
            event.record()
            for chunk in reversed(chunks)
            for event in chunk
        ]


@dataclass(frozen=True)
class _Record:
    ref: PineDrawingRef
    fields: MappingProxyType
    created_at: int


@dataclass(frozen=True)
class _Snapshot:
    owner: object
    objects: MappingProxyType
    events: _TraceState
    next_id: int


def _bind(args, kwargs, names, required, defaults=None):
    if len(args) > len(names):
        raise PineDrawingError("too many drawing arguments")
    values = dict(zip(names, args))
    for name, value in kwargs.items():
        if name not in names or name in values:
            raise PineDrawingError(f"unknown or duplicate drawing argument: {name}")
        values[name] = value
    missing = [name for name in required if name not in values]
    if missing:
        raise PineDrawingError(f"missing drawing argument: {missing[0]}")
    return {**(defaults or {}), **values}


def _integer(value, name):
    if type(value) is not int or not _MIN <= value <= _MAX:
        raise PineDrawingError(f"{name} must be a Pine int")


def _validate(kind, values, current):
    for name, value in values.items():
        if name in _X_FIELDS[kind]:
            if value is not None:
                _integer(value, name)
                # Pine's line docs allow a bar 10,000 back, the labels/FAQ
                # describe 9,999. Use the documented kind-specific bound.
                past = 9_999 if kind == "label" else 10_000
                if values["xloc"] == "xloc.bar_index" and not current - past <= value <= current + 500:
                    raise PineDrawingError(f"{name} is outside the permitted drawing bar range")
        elif name in _REQUIRED[kind]:
            if value is not None:
                if type(value) is int:
                    _integer(value, name)
                elif type(value) is not float or not math.isfinite(value):
                    raise PineDrawingError(f"{name} must be a finite Pine number or na")
        elif name in _STRING_FIELDS:
            if value is not None and (type(value) is not str or len(value) > 8192):
                raise PineDrawingError(f"{name} must be a bounded string or na")
        elif name in _COLOR_FIELDS:
            if value is not None and not (
                type(value) is int and 0 <= value <= 0xFFFFFFFF
                or type(value) is str and _COLOR.fullmatch(value)
            ):
                raise PineDrawingError(f"invalid {name}")
        elif name in ("size", "text_size"):
            if not (type(value) is int and 1 <= value <= 1000
                    or type(value) is str and value in _SIZES):
                raise PineDrawingError(f"invalid {name}")
        elif name in _ENUM_FIELDS:
            options = _ENUM_FIELDS[name]
            if name == "style":
                options = _LABEL_STYLES if kind == "label" else _LINE_STYLES
            if type(value) is not str or value not in options:
                raise PineDrawingError(f"invalid {name}")
        elif name in ("width", "border_width"):
            _integer(value, name)
            if not (0 if name == "border_width" else 1) <= value <= 1000:
                raise PineDrawingError(f"invalid {name}")
        elif name == "force_overlay" and type(value) is not bool:
            raise PineDrawingError("force_overlay must be bool")


def _renderable(obj):
    values = obj.fields
    if obj.ref.kind == "label":
        return values["x"] is not None and (values["y"] is not None or values["yloc"] != "yloc.price")
    if any(values[key] is None for key in _REQUIRED[obj.ref.kind]):
        return False
    if obj.ref.kind == "line":
        return (values["x1"], values["y1"]) != (values["x2"], values["y2"])
    return (values["left"], values["top"]) != (values["right"], values["bottom"])


class PineDrawingStore:
    """Per-script allocator. Snapshot states share only immutable-by-contract records.

    The active object count is exact (Pine documents an approximate visual
    display limit), per kind, and includes IDs with missing coordinates.
    """
    def __init__(self, *, max_lines_count=50, max_boxes_count=50,
                 max_labels_count=50, max_events=10_000):
        self._limits = dict(zip(_KINDS, (max_lines_count, max_boxes_count, max_labels_count)))
        for kind, limit in self._limits.items():
            if type(limit) is not int or not 1 <= limit <= _MAX_DRAWINGS:
                raise PineDrawingError(f"max {kind} count must be an int in 1..500")
        if type(max_events) is not int or not 1 <= max_events <= 100_000:
            raise PineDrawingError("max_events must be an int in 1..100000")
        self._owner = object()
        self._next_id = 1
        self._objects = {kind: {} for kind in _KINDS}
        self._shared_kinds = set()
        self._events = _BoundedEventTrace(max_events)

    @property
    def events(self):
        """JSON-ready copy of the bounded, chronological mutation trace."""
        return self._events.records()

    def all(self, kind):
        if kind not in _KINDS:
            raise PineDrawingError(f"unsupported drawing kind: {kind}")
        return tuple(obj.ref for obj in self._objects[kind].values())

    def xloc_of(self, ref):
        if not isinstance(ref,PineDrawingRef) or ref._owner is not self._owner:
            raise PineDrawingError("expected a drawing reference for this store")
        record=self._objects.get(ref.kind,{}).get(ref.id)
        if record is None:
            raise PineDrawingError("drawing no longer exists")
        return record.fields["xloc"]

    def visible(self):
        """JSON-ready copies of renderable objects in global creation order."""
        return sorted(
            ({"kind": obj.ref.kind, "id": obj.ref.id, "created_at": obj.created_at,
              **obj.fields}
             for objects in self._objects.values() for obj in objects.values() if _renderable(obj)),
            key=lambda value: value["id"],
        )

    def snapshot(self):
        self._shared_kinds.update(_KINDS)
        return _Snapshot(self._owner, _readonly({
            kind: _readonly(items) for kind, items in self._objects.items()
        }), self._events.state, self._next_id)

    def restore(self, snapshot):
        if not isinstance(snapshot, _Snapshot) or snapshot.owner is not self._owner:
            raise PineDrawingError("cannot restore a snapshot from a different drawing store")
        self._objects = dict(snapshot.objects)
        self._shared_kinds = set(_KINDS)
        self._events.state = snapshot.events
        # An ID escaping an unconfirmed iteration must not alias a new drawing.
        self._next_id = max(self._next_id, snapshot.next_id)

    def clone(self):
        clone = type(self)(max_lines_count=self._limits["line"], max_boxes_count=self._limits["box"],
                           max_labels_count=self._limits["label"], max_events=self._events.maxlen)
        clone._owner = self._owner
        clone.restore(self.snapshot())
        return clone

    def _writable_objects(self, kind):
        if kind in self._shared_kinds:
            self._objects[kind] = dict(self._objects[kind])
            self._shared_kinds.remove(kind)
        return self._objects[kind]

    def _event(self, action, ref, bar_index, values=None):
        self._events.append(dict(action=action, kind=ref.kind, id=ref.id,
                                 bar_index=bar_index, values=dict(values or {})))

    def _allocate(self, kind, data, bar_index, source=None):
        ref = PineDrawingRef(kind, self._next_id, self._owner)
        self._next_id += 1
        objects = self._writable_objects(kind)
        objects[ref.id] = _Record(ref, _readonly(dict(data)), bar_index)
        self._event("new" if source is None else "copy", ref, bar_index,
                    data if source is None else {**data, "source_id": source.id})
        if len(objects) > self._limits[kind]:
            old = objects.pop(next(iter(objects)))
            self._event("gc", old.ref, bar_index)
        return ref

    def call(self, name, args=(), kwargs=None, *, bar_index):
        if name not in DRAWING_OPERATIONS:
            raise PineDrawingError(f"unsupported drawing operation: {name}")
        _integer(bar_index, "current bar index")
        if bar_index < 0:
            raise PineDrawingError("current bar index must be nonnegative")
        kind, op = name.split(".")
        kwargs = kwargs or {}
        if op == "new":
            fields = _bind(args, kwargs, tuple(_DEFAULTS[kind]), _REQUIRED[kind], _DEFAULTS[kind])
            _validate(kind, fields, bar_index)
            return self._allocate(kind, fields, bar_index)
        parameters = _SETTERS[kind].get(op, ("x",) if name == "line.get_price" else ())
        # Pine names a setter's input after the property ('x', 'y', 'text',
        # etc.). Extra positional or unknown named arguments are rejected.
        argument_names = ("id", *parameters)
        bound = _bind(args, kwargs, argument_names, argument_names)
        ref = bound.pop("id")
        if ref is None:
            return None
        if not isinstance(ref, PineDrawingRef) or ref.kind != kind or ref._owner is not self._owner:
            raise PineDrawingError(f"expected {kind} drawing reference")
        objects = self._objects[kind]
        obj = objects.get(ref.id)
        if obj is None or obj.ref is not ref:  # A stale ID cannot alias another object.
            return None
        if op == "delete":
            del self._writable_objects(kind)[ref.id]
            self._event("delete", ref, bar_index)
            return None
        if op == "copy":
            return self._allocate(kind, obj.fields, bar_index, source=ref)
        if name == "line.get_price":
            fields = obj.fields
            if fields["xloc"] != "xloc.bar_index":
                raise PineDrawingError("line.get_price requires xloc.bar_index")
            x = bound["x"]
            if x is None:
                return None
            _integer(x, "x")
            x1, y1, x2, y2 = (fields[k] for k in _REQUIRED[kind])
            if None in (x1, y1, x2, y2) or x1 == x2:
                return None
            result = y1 + (x - x1) / (x2 - x1) * (y2 - y1)
            return result if math.isfinite(result) else None
        if op.startswith("get_"):
            return obj.fields[op[4:]]
        data = {**obj.fields, **bound}
        # A color or a label text change does not move an old object. Apply
        # bar distance checks to the coordinates explicitly being relocated,
        # including when their interpretation (xloc) changes.
        for key in _X_FIELDS[kind]:
            if key not in bound and "xloc" not in bound:
                data[key] = None
        _validate(kind, data, bar_index)
        self._writable_objects(kind)[ref.id] = _Record(
            ref, _readonly({**obj.fields, **bound}), obj.created_at
        )
        self._event("set", ref, bar_index, bound)
        return None
