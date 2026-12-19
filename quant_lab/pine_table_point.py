"""Headless Pine v6 table and chart.point subset with no broker/UI side effects.

References: tradingview.com/pine-script-docs/visuals/tables/ and
tradingview.com/pine-script-docs/language/type-system/#chart-points.
Table resource budgets and retained trace are explicit runtime limits.
"""
from __future__ import annotations

from dataclasses import dataclass, field, replace
from types import MappingProxyType
import math
import re

from pine_drawings import (
    DRAWING_CONSTANTS, PineDrawingError, PineDrawingRef, _BoundedEventTrace, _TraceState, _readonly,
)

_POSITIONS = frozenset(f"position.{y}_{x}" for y in ("top", "middle", "bottom")
                       for x in ("left", "center", "right"))
TABLE_POINT_CONSTANTS = {**DRAWING_CONSTANTS, **{s: s for s in _POSITIONS}}
TABLE_CONSTANTS = TABLE_POINT_CONSTANTS
POINT_FIELDS = frozenset(("time", "index", "price"))
_I64 = range(-(2**63), 2**63)
_COLOR = re.compile(r"(?:color\.[a-z]+|#[0-9A-Fa-f]{6}(?:[0-9A-Fa-f]{2})?)\Z")

_POINT_ARGS = {
    "new": ("time", "index", "price"),
    "copy": ("id",),
    "now": ("price",),
    "from_index": ("index", "price"),
    "from_time": ("time", "price"),
}
POINT_OPERATIONS = frozenset("chart.point." + op for op in _POINT_ARGS)

_TABLE_DEFAULTS = dict(bgcolor=None, frame_color=None, frame_width=0, border_color=None,
                       border_width=0, force_overlay=False)
_CELL_DEFAULTS = dict(text="", width=0, height=0, text_color="color.black",
                      text_halign="text.align_center", text_valign="text.align_center",
                      text_size="size.normal", bgcolor=None, tooltip="",
                      text_font_family="font.family_default",
                      text_formatting="text.format_none")
_TABLE_SET = frozenset(_TABLE_DEFAULTS) - {"force_overlay"} | {"position"}
_TABLE_REQUIRED = ("position", "columns", "rows")
_CELL_KEYS = ("table_id", "column", "row")
_REGION_KEYS = ("table_id", "start_column", "start_row", "end_column", "end_row")

TABLE_OPERATIONS = frozenset({
    "table.new", "table.delete", "table.cell", "table.clear", "table.merge_cells",
    *("table.set_" + key for key in _TABLE_SET),
    *("table.cell_set_" + key for key in _CELL_DEFAULTS),
})
TABLE_SIGNATURES = {
    "table.new": (3, 3 + len(_TABLE_DEFAULTS)),
    "table.delete": (1, 1),
    "table.cell": (3, 3 + len(_CELL_DEFAULTS)),
    "table.clear": (3, 5),
    "table.merge_cells": (5, 5),
    **{"table.set_" + key: (2, 2) for key in _TABLE_SET},
    **{"table.cell_set_" + key: (4, 4) for key in _CELL_DEFAULTS},
}
POINT_SIGNATURES = {"chart.point." + key: (len(args), len(args))
                    for key, args in _POINT_ARGS.items()}

_POINT_NEW = {
    "line.new": (
        ("first_point", "second_point"), ("x1", "y1", "x2", "y2"),
        ("xloc", "extend", "color", "style", "width", "force_overlay"),
    ),
    "box.new": (
        ("top_left", "bottom_right"), ("left", "top", "right", "bottom"),
        ("border_color", "border_width", "border_style", "extend", "xloc", "bgcolor",
         "text", "text_size", "text_color", "text_halign", "text_valign", "text_wrap",
         "text_font_family", "force_overlay", "text_formatting"),
    ),
    "label.new": (
        ("point",), ("x", "y"),
        ("text", "xloc", "yloc", "color", "style", "textcolor", "size", "textalign",
         "tooltip", "text_font_family", "force_overlay", "text_formatting"),
    ),
}
_POINT_SET = {
    "line.set_first_point": "line.set_xy1",
    "line.set_second_point": "line.set_xy2",
    "box.set_top_left_point": "box.set_lefttop",
    "box.set_bottom_right_point": "box.set_rightbottom",
    "label.set_point": "label.set_xy",
}
POINT_DRAWING_OPERATIONS = frozenset(_POINT_NEW) | frozenset(_POINT_SET)


class PineTablePointError(PineDrawingError):
    """Invalid call in the modeled table or point subset."""


def _integer(value, key):
    if type(value) is not int or value not in _I64:
        raise PineTablePointError(f"{key} must be a Pine int")


def _number(value, key):
    if type(value) is int:
        _integer(value, key)
    elif type(value) is not float or not math.isfinite(value):
        raise PineTablePointError(f"{key} must be a finite Pine number")


def _bind(args, kwargs, names, required=(), defaults=None):
    if len(args) > len(names):
        raise PineTablePointError("too many arguments")
    supplied = dict(zip(names, args))
    for key, value in (kwargs or {}).items():
        if key in supplied or key not in names:
            raise PineTablePointError(f"unknown or duplicate argument: {key}")
        supplied[key] = value
    # Report the first missing required field without building a list.
    for key in required:
        if key not in supplied:
            raise PineTablePointError(f"missing argument: {key}")
    if not defaults:
        return supplied
    data = defaults.copy()
    data.update(supplied)
    return data


def _point_value(key, value):
    if key not in POINT_FIELDS:
        raise PineTablePointError(f"unknown chart.point field: {key}")
    if value is not None:
        (_number if key == "price" else _integer)(value, key)


@dataclass(eq=False)
class PineChartPoint:
    """A mutable three-field reference. Deepcopy is handled by the VM graph."""
    kind = "chart.point"
    fields: dict = field(default_factory=dict)

    def __init__(self, time=None, index=None, price=None):
        values = dict(time=time, index=index, price=price)
        for key, value in values.items():
            _point_value(key, value)
        self.fields = values

    def get_field(self, key):
        _point_value(key, None)
        return self.fields[key]

    def set_field(self, key, value):
        _point_value(key, value)
        self.fields[key] = value

    @property
    def time(self):
        return self.get_field("time")

    @time.setter
    def time(self, value):
        self.set_field("time", value)

    @property
    def index(self):
        return self.get_field("index")

    @index.setter
    def index(self, value):
        self.set_field("index", value)

    @property
    def price(self):
        return self.get_field("price")

    @price.setter
    def price(self, value):
        self.set_field("price", value)

    def coordinates(self, xloc):
        if xloc not in ("xloc.bar_index", "xloc.bar_time"):
            raise PineTablePointError("invalid drawing xloc")
        x = self.time if xloc == "xloc.bar_time" else self.index
        # na in the unused field must not be silently replaced with the
        # other coordinate system (or the current bar).
        return x, self.price


def call_chart_point(name, args=(), kwargs=None, *, bar_index=None, bar_time=None):
    if name not in POINT_OPERATIONS:
        raise PineTablePointError(f"unsupported chart.point operation: {name}")
    op = name.split(".")[-1]
    fields = _POINT_ARGS[op]
    values = _bind(args, kwargs, fields, fields)
    if op == "copy":
        source = values["id"]
        if not isinstance(source, PineChartPoint):
            raise PineTablePointError("chart.point.copy requires a chart.point reference")
        return PineChartPoint(**source.fields)
    if op == "now":
        _integer(bar_index, "current bar index")
        _integer(bar_time, "current bar time")
        values.update(index=bar_index, time=bar_time)
    return PineChartPoint(**values)


def dispatch_point_drawing(drawings, name, args=(), kwargs=None, *, bar_index, xloc_of=None):
    """Adapt documented point overloads to the scalar drawing store."""
    parts = _POINT_NEW.get(name)
    kwargs = kwargs or {}
    if parts and ((args and isinstance(args[0], PineChartPoint))
                  or any(key in kwargs for key in parts[0])):
        point_names, scalar_names, options = parts
        parsed = _bind(args, kwargs, point_names + options, point_names)
        points = [parsed.pop(key) for key in point_names]
        if any(not isinstance(p, PineChartPoint) for p in points):
            raise PineTablePointError("drawing overload requires chart.point references")
        xloc = parsed.get("xloc", "xloc.bar_index")
        scalars = [value for p in points for value in p.coordinates(xloc)]
        return drawings.call(name, (), {**dict(zip(scalar_names, scalars)), **parsed},
                             bar_index=bar_index)
    if name in _POINT_SET:
        translated = dict(kwargs)
        # Some reference-manual signatures use endpoint-specific names.
        for key in ("first_point", "second_point", "top_left", "bottom_right"):
            if key in translated:
                if "point" in translated:
                    raise PineTablePointError("duplicate point argument")
                translated["point"] = translated.pop(key)
        parsed = _bind(args, translated, ("id", "point"), ("id", "point"))
        ref, point = parsed["id"], parsed["point"]
        if not isinstance(point, PineChartPoint):
            raise PineTablePointError("drawing setter requires a chart.point reference")
        if ref is None:
            return None
        if not isinstance(ref, PineDrawingRef) or ref.kind != name.split(".")[0]:
            raise PineTablePointError("invalid drawing reference for point setter")
        resolver = xloc_of or getattr(drawings, "xloc_of", None)
        if resolver is not None:
            xloc = resolver(ref)
            if xloc is None:
                return None  # Stale object, consistent with scalar setters.
        else:
            xloc = next((value["xloc"] for value in drawings.visible()
                         if value["kind"] == ref.kind and value["id"] == ref.id), None)
            if xloc is None:
                raise PineTablePointError("point setter cannot resolve xloc of an invisible drawing")
        return drawings.call(_POINT_SET[name], (ref, *point.coordinates(xloc)), {},
                             bar_index=bar_index)
    return drawings.call(name, args, kwargs, bar_index=bar_index)


_ENUMS = {
    "position": _POSITIONS,
    "text_size": frozenset(s for s in DRAWING_CONSTANTS if s.startswith("size.")),
    "text_formatting": frozenset(s for s in DRAWING_CONSTANTS if s.startswith("text.format_")),
    "text_font_family": frozenset(s for s in DRAWING_CONSTANTS if s.startswith("font.family_")),
    "text_halign": {"text.align_left", "text.align_center", "text.align_right"},
    "text_valign": {"text.align_top", "text.align_center", "text.align_bottom"},
}


_VALIDATION_KIND = {
    "width": 1, "height": 1, "frame_width": 2, "border_width": 2,
    "text": 3, "tooltip": 3, "bgcolor": 4, "text_color": 4,
    "frame_color": 4, "border_color": 4, "force_overlay": 6,
    **dict.fromkeys(_ENUMS, 5),
}

def _validate(values):
    for key, value in values.items():
        kind = _VALIDATION_KIND.get(key)
        if kind == 1:
            _number(value, key)
            if not 0 <= value <= 100:
                raise PineTablePointError(f"{key} must be in 0..100")
        elif kind == 2:
            _integer(value, key)
            if not 0 <= value <= 1000:
                raise PineTablePointError(f"{key} must be in 0..1000")
        elif kind == 3:
            if type(value) is not str or len(value) > 8192:
                raise PineTablePointError(f"{key} must be a string of at most 8192 characters")
        elif kind == 4:
            if value is not None and not (
                type(value) is int and 0 <= value <= 0xFFFFFFFF
                or type(value) is str and _COLOR.fullmatch(value)
            ):
                raise PineTablePointError(f"invalid {key}")
        elif key == "text_size" and type(value) is int:
            if not 1 <= value <= 1000:
                raise PineTablePointError("invalid integer text_size")
        elif kind == 5:
            if type(value) is not str or value not in _ENUMS[key]:
                raise PineTablePointError(f"invalid {key}")
        elif kind == 6 and type(value) is not bool:
            raise PineTablePointError("force_overlay must be bool")


@dataclass(frozen=True)
class _Table:
    ref: PineDrawingRef
    props: MappingProxyType
    cells: MappingProxyType
    merges: tuple = ()


@dataclass(frozen=True)
class _Snapshot:
    owner: object
    objects: MappingProxyType
    placements: MappingProxyType
    events: _TraceState
    next_id: int


class PineTableStore:
    """Bounded table records; only the current occupant of a position renders."""
    def __init__(self, *, max_tables=128, max_cells=4096, max_events=10_000):
        for value, key, cap in ((max_tables, "max_tables", 1024),
                                (max_cells, "max_cells", 65_536),
                                (max_events, "max_events", 100_000)):
            _integer(value, key)
            if not 1 <= value <= cap:
                raise PineTablePointError(f"{key} must be in 1..{cap}")
        self._max_tables, self._max_cells = max_tables, max_cells
        self._next = 1
        self._owner = object()
        self._objects = {}
        self._placements = {}
        self._objects_shared = self._placements_shared = False
        self._events = _BoundedEventTrace(max_events)

    @property
    def events(self):
        return self._events.records()

    def inspect(self, ref):
        """Non-Pine debug view, never a fictitious Pine getter."""
        obj = self._record(ref)
        if obj is None:
            return None
        return {"kind": "table", "id": ref.id, **obj.props,
                "cells": [dict(column=c, row=r, **props)
                          for (c, r), props in sorted(obj.cells.items())],
                "merges": [list(span) for span in obj.merges]}

    def visible(self):
        view = []
        for ref in sorted(self._placements.values(), key=lambda ref: ref.id):
            if self._objects[ref.id].cells:
                view.append(self.inspect(ref))
        return view

    def snapshot(self):
        self._objects_shared = self._placements_shared = True
        return _Snapshot(self._owner, _readonly(self._objects), _readonly(self._placements),
                         self._events.state, self._next)

    def restore(self, snap):
        if not isinstance(snap, _Snapshot) or snap.owner is not self._owner:
            raise PineTablePointError("cannot restore snapshot from a different table store")
        self._objects = snap.objects
        self._placements = snap.placements
        self._objects_shared = self._placements_shared = True
        self._events.state = snap.events
        self._next = max(self._next, snap.next_id)

    def clone(self):
        other = type(self)(max_tables=self._max_tables, max_cells=self._max_cells,
                           max_events=self._events.maxlen)
        other._owner = self._owner
        other.restore(self.snapshot())
        return other

    def _record(self, ref):
        if ref is None:
            return None
        if not isinstance(ref, PineDrawingRef) or ref.kind != "table" or ref._owner is not self._owner:
            raise PineTablePointError("expected table reference")
        obj = self._objects.get(ref.id)
        return obj if obj is not None and obj.ref is ref else None

    def _writable_objects(self):
        if self._objects_shared:
            self._objects = dict(self._objects)
            self._objects_shared = False
        return self._objects

    def _writable_placements(self):
        if self._placements_shared:
            self._placements = dict(self._placements)
            self._placements_shared = False
        return self._placements

    def _event(self, op, ref, bar_index, values=None):
        self._events.append(dict(action=op, kind="table", id=ref.id,
                                 bar_index=bar_index, values=dict(values or {})))

    @staticmethod
    def _address(obj, column, row):
        _integer(column, "column")
        _integer(row, "row")
        if not 0 <= column < obj.props["columns"] or not 0 <= row < obj.props["rows"]:
            raise PineTablePointError("table cell coordinates out of bounds")
        return column, row

    @staticmethod
    def _placement(props):
        # Force-overlay tables belong to the main chart, not the script pane.
        return props["force_overlay"], props["position"]

    def call(self, name, args=(), kwargs=None, *, bar_index):
        if name not in TABLE_OPERATIONS:
            raise PineTablePointError(f"unsupported table operation: {name}")
        _integer(bar_index, "current bar index")
        if bar_index < 0:
            raise PineTablePointError("current bar index must be nonnegative")
        op = name[6:]
        if op == "new":
            data = _bind(args, kwargs, _TABLE_REQUIRED + tuple(_TABLE_DEFAULTS),
                         _TABLE_REQUIRED, _TABLE_DEFAULTS)
            _validate(data)
            columns, rows = data["columns"], data["rows"]
            _integer(columns, "columns")
            _integer(rows, "rows")
            used = sum(o.props["columns"] * o.props["rows"] for o in self._objects.values())
            if columns < 1 or rows < 1 or used + columns * rows > self._max_cells:
                raise PineTablePointError("table dimensions exceed active cell budget")
            if len(self._objects) >= self._max_tables:
                raise PineTablePointError("active table cap exceeded")
            ref = PineDrawingRef("table", self._next, self._owner)
            self._next += 1
            self._writable_objects()[ref.id] = _Table(ref, MappingProxyType(data), MappingProxyType({}))
            self._writable_placements()[self._placement(data)] = ref
            self._event("new", ref, bar_index, data)
            return ref

        if op == "delete":
            keys = required = ("table_id",)
        elif op.startswith("set_"):
            keys = required = ("table_id", op[4:])
        elif op == "cell":
            keys, required = _CELL_KEYS + tuple(_CELL_DEFAULTS), _CELL_KEYS
        elif op.startswith("cell_set_"):
            keys = required = _CELL_KEYS + (op[9:],)
        else:
            keys, required = _REGION_KEYS, _REGION_KEYS if op == "merge_cells" else _REGION_KEYS[:3]
        data = _bind(args, kwargs, keys, required, _CELL_DEFAULTS if op == "cell" else None)
        ref = data.pop("table_id")
        obj = self._record(ref)
        if obj is None:
            return None
        if op == "delete":
            key = self._placement(obj.props)
            if self._placements.get(key) is ref:
                del self._writable_placements()[key]
            del self._writable_objects()[ref.id]
        elif op.startswith("set_"):
            _validate(data)
            props = {**obj.props, **data}
            if op == "set_position":
                before, after = self._placement(obj.props), self._placement(props)
                if before != after and self._placements.get(before) is ref:
                    del self._writable_placements()[before]
                self._writable_placements()[after] = ref
            self._writable_objects()[ref.id] = replace(obj, props=MappingProxyType(props))
        elif op == "cell" or op.startswith("cell_set_"):
            address = self._address(obj, data["column"], data["row"])
            props = {key: value for key, value in data.items() if key not in {"column", "row"}}
            _validate(props)
            cells = dict(obj.cells)
            if op != "cell":
                if address not in cells:
                    raise PineTablePointError("populate a table cell before changing its properties")
                props = {**cells[address], **props}
            cells[address] = MappingProxyType(props)
            self._writable_objects()[ref.id] = replace(obj, cells=MappingProxyType(cells))
        else:
            c0, r0 = self._address(obj, data["start_column"], data["start_row"])
            c1, r1 = self._address(obj, data.setdefault("end_column", c0),
                                   data.setdefault("end_row", r0))
            if c1 < c0 or r1 < r0:
                raise PineTablePointError("table region starts after its end")
            if op == "merge_cells":
                if any(c0 <= x1 and x0 <= c1 and r0 <= y1 and y0 <= r1
                       for x0, y0, x1, y1 in obj.merges):
                    raise PineTablePointError("table merge overlaps an existing merge")
                self._writable_objects()[ref.id] = replace(obj, merges=obj.merges + ((c0, r0, c1, r1),))
            else:
                # Clearing data does not change the table's structural merges.
                cells = {p: v for p, v in obj.cells.items()
                         if not (c0 <= p[0] <= c1 and r0 <= p[1] <= r1)}
                self._writable_objects()[ref.id] = replace(obj, cells=MappingProxyType(cells))
        self._event(op, ref, bar_index, data)
        return None
