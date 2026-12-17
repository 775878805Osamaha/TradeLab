"""Bounded Pine v6 arrays: mutable IDs, value types and explicitly typed refs.

Nested data in Pine uses UDT fields containing collection IDs. An array
can store those UDT IDs, not another collection directly. The optional
reference_type bridge validates opaque runtime IDs without importing the VM.
"""
from __future__ import annotations

from bisect import bisect_left, bisect_right
from collections import Counter
from copy import deepcopy
from fractions import Fraction
import math
import re
from collections.abc import Callable, Iterable
from typing import Any

MAX_ARRAY_SIZE = 100_000
ReferenceType = Callable[[Any], str | None]
_VALUE_TYPES = frozenset({"int", "float", "bool", "string"})
_TYPE_NAME = re.compile(r"[A-Za-z_][A-Za-z_0-9]*(?:\.[A-Za-z_][A-Za-z_0-9]*)*")
_RESERVED = frozenset({"array", "matrix", "map", "void", "na", "plot", "hline"})


class PineCollectionError(ValueError):
    """Invalid Pine collection operation."""


def _type_name(name: str) -> str:
    if not isinstance(name, str) or not _TYPE_NAME.fullmatch(name) or name in _RESERVED:
        raise PineCollectionError(f"unsupported array element type: {name!r}")
    return name


def _integer(value: Any, label: str) -> int:
    if type(value) is not int:
        raise PineCollectionError(f"{label} must be an int")
    return value


def _inferred(value: Any, bridge: ReferenceType | None) -> str | None:
    if value is None:
        return None
    if isinstance(value, PineArray):
        raise PineCollectionError("collections cannot directly store other collections")
    for klass, name in ((bool, "bool"), (int, "int"), (float, "float"), (str, "string")):
        if type(value) is klass:
            return name
    if bridge is not None and (name := bridge(value)) is not None:
        name = _type_name(name)
        if name in _VALUE_TYPES:
            raise PineCollectionError("opaque reference cannot claim a primitive type")
        return name
    raise PineCollectionError("array element type could not be resolved")


class PineArray:
    __slots__ = ("_kind", "_items", "_reference_type")

    def __init__(self, element_type: str, values: Iterable[Any] = (),
                 reference_type: ReferenceType | None = None) -> None:
        self._kind = _type_name(element_type)
        self._reference_type = reference_type
        self._items: list[Any] = []
        for value in values:
            self._check_growth()
            self._items.append(self._coerce(value))

    def __deepcopy__(self, memo):
        # Pine scalar elements are immutable. Copy the container in one pass;
        # reference elements still share one memo and preserve graph aliases.
        key=id(self)
        if key in memo:
            return memo[key]
        out=object.__new__(type(self))
        memo[key]=out
        out._kind=self._kind
        out._reference_type=self._reference_type
        out._items=(self._items.copy() if self._kind in _VALUE_TYPES
                    else deepcopy(self._items,memo))
        return out

    @property
    def element_type(self) -> str:
        return self._kind

    @property
    def values(self) -> tuple[Any, ...]:
        """Read-only view of current values, preserving contained reference IDs."""
        return tuple(self._items)

    def __len__(self) -> int:
        return len(self._items)

    def _check_growth(self) -> None:
        if len(self) >= MAX_ARRAY_SIZE:
            raise PineCollectionError(f"array size cannot exceed {MAX_ARRAY_SIZE}")

    def _coerce(self, value: Any) -> Any:
        if value is None:
            if self._kind == "bool":
                raise PineCollectionError("Pine v6 bool does not support na")
            return None
        actual = _inferred(value, self._reference_type)
        if actual != self._kind and (actual, self._kind) != ("int", "float"):
            raise PineCollectionError(f"expected array<{self._kind}> element, got {actual}")
        if self._kind == "float":
            try:
                value = float(value)
            except OverflowError as exc:
                raise PineCollectionError("array float must be finite") from exc
            if not math.isfinite(value):
                raise PineCollectionError("array float must be finite; use na")
        return value

    def _index(self, value: Any, *, insertion: bool = False) -> int:
        index = _integer(value, "array index")
        if index < 0:
            index += len(self)
        upper = len(self) if insertion else len(self) - 1
        if not 0 <= index <= upper:
            raise PineCollectionError(f"array index {value} outside size {len(self)}")
        return index

    def __getitem__(self, index: int) -> Any:
        return self._items[self._index(index)]


_METHOD_ARITIES = {
    "get": 1, "set": 2, "push": 1, "pop": 0, "shift": 0, "unshift": 1,
    "clear": 0, "size": 0, "remove": 1, "insert": 2, "first": 0, "last": 0,
    "copy": 0, "reverse": 0, "includes": 1, "indexof": 1, "lastindexof": 1,
    "fill": (1, 3), "join": 1, "sort": (0, 1), "sort_indices": (0, 1),
    "avg": 0, "sum": 0, "min": (0, 1), "max": (0, 1), "range": 0,
    "concat": 1, "stdev": (0, 1), "variance": (0, 1), "abs": 0, "some": 0, "every": 0,
    "covariance": (1, 2), "mode": 0, "percentile_nearest_rank": 1,
    "percentile_linear_interpolation": 1, "percentrank": 1, "standardize": 0,
    "binary_search": 1, "binary_search_leftmost": 1, "binary_search_rightmost": 1,
}

ARRAY_METHODS = frozenset(_METHOD_ARITIES)
# These calls produce the stored element, including a typed na cell.
ARRAY_VALUE_ARITIES = {name: (0, 1) if name in {"min", "max"} else (_METHOD_ARITIES[name],)
                      for name in ("get", "first", "last", "pop", "shift", "remove", "min", "max")}
ARRAY_ORDER_METHODS = frozenset({"sort", "sort_indices"})
ARRAY_DISPERSION_METHODS = frozenset({"stdev", "variance"})
_ARRAY_SEARCH_METHODS = frozenset({
    "binary_search", "binary_search_leftmost", "binary_search_rightmost",
})
ARRAY_OPTION_SIGNATURES = {
    **{method: (("id", "nth"), 1) for method in ("min", "max")},
    **{method: (("id", "order", "sort_field"), 1) for method in ARRAY_ORDER_METHODS},
    **{method: (("id", "biased"), 1) for method in ARRAY_DISPERSION_METHODS},
    **{method: (("id", "val"), 2) for method in _ARRAY_SEARCH_METHODS},
    **{method: (("id",), 1) for method in ("abs", "mode", "some", "every", "standardize")},
    "covariance": (("id1", "id2", "biased"), 2),
    "percentile_nearest_rank": (("id", "percentage"), 2),
    "percentile_linear_interpolation": (("id", "percentage"), 2),
    "percentrank": (("id", "index"), 2),
    "concat": (("id1", "id2"), 2),
}
ARRAY_FACTORIES = frozenset({"from", "new_int", "new_float", "new_bool", "new_string"})


_NUMERIC_REDUCTIONS = frozenset({"avg", "sum", "min", "max", "range"})


def _reduce_numeric(method: str, receiver: PineArray) -> int | float | None:
    return reduce_numeric_cells(method, receiver.element_type, receiver._items)


def reduce_numeric_cells(method, kind, items, *, namespace="array"):
    # Pine array reductions ignore individual na samples, unlike arithmetic
    # between series values. An empty or all-na array has no numeric result.
    if kind not in {"int", "float"}:
        raise PineCollectionError(f"{namespace}.{method} requires a numeric array")
    values = (x for x in items if x is not None)
    first = next(values, None)
    if first is None:
        return None
    if method == "min":
        return min(first, min(values, default=first))
    if method == "max":
        return max(first, max(values, default=first))
    if method == "range":
        lo = hi = first
        for value in values:
            lo, hi = min(lo, value), max(hi, value)
        result = hi - lo
    elif method == "sum" and kind == "int":
        return sum(values, first)
    else:
        count = 1

        def samples():
            nonlocal count
            yield first
            for value in values:
                count += 1
                yield value

        try:
            total = math.fsum(samples())
            result = total / count if method == "avg" else total
        except OverflowError as exc:
            raise PineCollectionError(f"{namespace}.{method} result must be finite") from exc
    if type(result) is float and not math.isfinite(result):
        raise PineCollectionError(f"{namespace}.{method} result must be finite")
    return result


def _dispersion(method: str, receiver: PineArray, biased: bool) -> float | None:
    if receiver.element_type not in {"int", "float"} or type(biased) is not bool:
        raise PineCollectionError(f"array.{method} requires a numeric array and bool bias")
    items = receiver._items
    anchor = next((value for value in items if value is not None), None)
    if anchor is None:
        return None
    count = 0
    scale = 0
    span_overflow = False
    try:
        # Measure relative to an observed value first: nearby exact integer
        # samples must not be rounded to equal doubles before subtraction.
        for value in items:
            if value is None:
                continue
            count += 1
            if not span_overflow:
                delta = abs(value - anchor)
                try:
                    span_overflow = not math.isfinite(delta)
                except OverflowError:
                    span_overflow = True
                if not span_overflow:
                    scale = max(scale, delta)
        degrees = count - (not biased)
        if degrees <= 0:
            return None
        if span_overflow:
            # Opposite finite samples can exceed double range only after
            # subtraction. Divide first in this exceptional case.
            scale = max(abs(value) for value in items if value is not None)
            center = anchor / scale

            def normalized():
                return (value / scale - center for value in items if value is not None)
        elif scale:
            def normalized():
                return ((value - anchor) / scale for value in items if value is not None)
        else:
            return 0.0
        # Re-scan the existing array instead of materializing shifted,
        # filtered and normalized copies, without changing summation order.
        mean = math.fsum(normalized()) / count
        spread = math.fsum((sample - mean) ** 2 for sample in normalized()) / degrees
        result = math.sqrt(spread) * scale if method == "stdev" else (spread * scale) * scale
    except OverflowError as exc:
        raise PineCollectionError(f"array.{method} result must be finite") from exc
    if not math.isfinite(result):
        raise PineCollectionError(f"array.{method} result must be finite")
    return result


def _covariance(left: PineArray, right: Any, biased: bool) -> float | None:
    if (not isinstance(right, PineArray)
            or left.element_type not in {"int", "float"}
            or right.element_type not in {"int", "float"}
            or type(biased) is not bool or len(left) != len(right)):
        raise PineCollectionError("array.covariance requires equal-length numeric arrays and bool bias")

    def pairs():
        return ((x, y) for x, y in zip(left._items, right._items)
                if x is not None and y is not None)

    first = next(pairs(), None)
    if first is None:
        return None
    origin_x, origin_y = first
    # Subtract exact integers before normalization. Normalize each axis
    # separately, so very different units cannot overflow the products.
    try:
        dx = dy = ax = ay = count = 0
        for x, y in pairs():
            dx = max(dx, abs(x - origin_x))
            dy = max(dy, abs(y - origin_y))
            ax = max(ax, abs(x))
            ay = max(ay, abs(y))
            count += 1
        degrees = count - (not biased)
        if degrees <= 0:
            return None
        if not dx or not dy:
            return 0.0
        finite_x, finite_y = math.isfinite(dx), math.isfinite(dy)
        sx, sy = dx if finite_x else ax, dy if finite_y else ay
        ox, oy = (0 if finite_x else origin_x / sx), (0 if finite_y else origin_y / sy)

        def normalized():
            for x, y in pairs():
                yield ((x - origin_x) / sx if finite_x else x / sx - ox,
                       (y - origin_y) / sy if finite_y else y / sy - oy)

        mean_x = math.fsum(x for x, _ in normalized()) / count
        mean_y = math.fsum(y for _, y in normalized()) / count
        spread = math.fsum((x - mean_x) * (y - mean_y) for x, y in normalized()) / degrees
        # Combine scales without first multiplying sx*sy (can overflow even
        # when true covariance is zero or representable).
        mx, ex = math.frexp(sx)
        my, ey = math.frexp(sy)
        ms, es = math.frexp(spread)
        out = math.ldexp(ms * mx * my, ex + ey + es)
    except OverflowError as exc:
        raise PineCollectionError("array.covariance result must be finite") from exc
    if not math.isfinite(out):
        raise PineCollectionError("array.covariance result must be finite")
    return out


def numeric_cells_mode(items):
    counts = Counter(value for value in items if value is not None)
    top = max(counts.values(), default=0)
    return min(value for value, count in counts.items() if count == top) if top else None


def _array_order_statistic(method: str, receiver: PineArray, percentage: Any = None) -> Any:
    if receiver.element_type not in {"int", "float"}:
        raise PineCollectionError(f"array.{method} requires a numeric array")
    if method == "mode":
        return numeric_cells_mode(receiver._items)
    if method == "percentrank":
        if not receiver._items:
            if type(percentage) is not int:
                raise PineCollectionError("percentrank index must be an int")
            return None
        reference = receiver[percentage]
        if reference is None:
            return None
        total = count = 0
        for value in receiver._items:
            if value is not None:
                total += 1
                count += value <= reference
        score = Fraction(count * 100, total)
        return int(score) if receiver.element_type == "int" else float(score)
    if type(percentage) not in (int, float) or not 0 <= percentage <= 100:
        raise PineCollectionError(f"array.{method} requires a percentage in [0, 100]")
    samples = sorted(value for value in receiver._items if value is not None)
    if not samples:
        return None
    numerator, denominator = percentage.as_integer_ratio() if type(percentage) is float else (percentage, 1)
    divisor = 100 * denominator
    if method == "percentile_linear_interpolation":
        left, rest = divmod((len(samples) - 1) * numerator, divisor)
        if not rest:
            return samples[left]
        result = (Fraction(samples[left]) * (divisor - rest)
                  + Fraction(samples[left + 1]) * rest) / divisor
        return int(result) if receiver.element_type == "int" else float(result)
    rank = (len(samples) * numerator + divisor - 1) // divisor
    return samples[max(0, rank - 1)]


def _standardized_array(receiver: PineArray) -> PineArray:
    if receiver.element_type not in ("int", "float"):
        raise PineCollectionError("array.standardize requires a numeric array")
    values = receiver._items
    anchor = next((x for x in values if x is not None), None)
    delta = [None if x is None else x - anchor for x in values]
    if any(x is not None and not math.isfinite(x) for x in delta):
        # Preserve a convex scale when subtracting opposite finite extremes
        # would overflow before normalization.
        absolute = max(abs(x) for x in values if x is not None)
        shift = anchor / absolute
        delta = [None if x is None else x / absolute - shift for x in values]
    span = max((abs(x) for x in delta if x is not None), default=0)
    if not span:
        return PineArray(receiver.element_type, (None for _ in values))
    axis = [None if x is None else x / span for x in delta]
    count = sum(x is not None for x in axis)
    center = math.fsum(x for x in axis if x is not None) / count
    spread = math.sqrt(math.fsum((x - center)**2 for x in axis if x is not None) / count)
    if not spread:
        return PineArray(receiver.element_type, (None for _ in values))
    coerce = int if receiver.element_type == "int" else float
    return PineArray(receiver.element_type,
                     (None if x is None else coerce((x - center) / spread)
                      for x in axis))


def _search_numeric(method: str, receiver: PineArray, target: Any) -> int:
    if (receiver.element_type not in {"int", "float"} or type(target) not in (int, float)
            or type(target) is float and not math.isfinite(target)):
        raise PineCollectionError(f"array.{method} requires a numeric array and finite target")
    values = receiver._items
    previous = None
    for value in values:
        if value is None or previous is not None and value < previous:
            raise PineCollectionError(f"array.{method} requires an ascending array without missing values")
        previous = value
    if not values:
        return -1
    if method == "binary_search_leftmost":
        left = bisect_left(values, target)
        if left < len(values) and values[left] == target:
            return left
        return max(0, left - 1)
    if method == "binary_search_rightmost":
        right = bisect_right(values, target)
        return right - 1 if right and values[right - 1] == target else right
    lo, hi = 0, len(values) - 1
    while lo <= hi:
        i = (lo + hi) // 2
        if values[i] == target:
            return i
        if values[i] < target:
            lo = i + 1
        else:
            hi = i - 1
    return -1


def dispatch_array(method: str, receiver: PineArray, *args: Any) -> Any:
    """Dispatch namespace and method syntax to the same array operation."""
    if not isinstance(receiver, PineArray):
        raise PineCollectionError("array operation requires a non-na PineArray ID")
    method = method.removeprefix("array.")
    if method not in _METHOD_ARITIES:
        raise PineCollectionError(f"unsupported array method: {method}")
    arity = _METHOD_ARITIES[method]
    low, high = arity if isinstance(arity, tuple) else (arity, arity)
    if not low <= len(args) <= high:
        expected = str(low) if low == high else f"{low} to {high}"
        raise PineCollectionError(f"array.{method} expects {expected} argument(s) after ID")
    if method in _NUMERIC_REDUCTIONS:
        if method in {"min", "max"} and args:
            nth = _integer(args[0], "nth")
            if nth < 0:
                raise PineCollectionError("nth must be nonnegative")
            if nth:
                if receiver.element_type not in {"int", "float"}:
                    raise PineCollectionError(f"array.{method} requires a numeric array")
                ranked = sorted((v for v in receiver._items if v is not None),
                                reverse=method == "max")
                if not ranked:
                    return None
                if nth >= len(ranked):
                    raise PineCollectionError("nth exceeds the number of present array elements")
                return ranked[nth]
        return _reduce_numeric(method, receiver)
    if method in {"some","every"}:
        if receiver.element_type not in {"bool","int","float"} or any(x is None for x in receiver._items):
            raise PineCollectionError(f"array.{method} requires present bool or numeric elements")
        return (any if method=="some" else all)(receiver._items)
    items = receiver._items
    if method in ARRAY_DISPERSION_METHODS:
        return _dispersion(method, receiver, args[0] if args else True)
    if method in _ARRAY_SEARCH_METHODS:
        return _search_numeric(method, receiver, args[0])
    if method == "covariance":
        return _covariance(receiver, args[0], args[1] if len(args) == 2 else True)
    if method == "standardize":
        return _standardized_array(receiver)
    if method in {"mode", "percentile_nearest_rank", "percentile_linear_interpolation", "percentrank"}:
        return _array_order_statistic(method, receiver, *args)
    if method == "abs":
        if receiver.element_type not in {"int", "float"}:
            raise PineCollectionError("array.abs requires a numeric array")
        return PineArray(receiver.element_type,
                         (None if value is None else abs(value) for value in items),
                         receiver._reference_type)
    if method == "concat":
        other = args[0]
        if not isinstance(other, PineArray) or other.element_type != receiver.element_type or other is receiver:
            raise PineCollectionError("array.concat requires distinct arrays of the same element type")
        if len(receiver) + len(other) > MAX_ARRAY_SIZE:
            raise PineCollectionError(f"array size cannot exceed {MAX_ARRAY_SIZE}")
        if receiver.element_type not in _VALUE_TYPES and receiver._reference_type is not other._reference_type:
            # The caller can bridge opaque IDs differently across runtime boundaries.
            # Validate the complete append before changing any receiver cell.
            appended = [receiver._coerce(value) for value in other._items]
            items.extend(appended)
        else:
            items.extend(other._items)
        return receiver
    if method in ARRAY_ORDER_METHODS:
        if receiver.element_type not in ("int","float","string"):
            raise PineCollectionError("array sorting requires a numeric or string array")
        order=args[0] if args else "order.ascending"
        if type(order) is not str or order not in ("order.ascending","order.descending"):
            raise PineCollectionError("invalid array sort order")
        descending=order=="order.descending"
        def key(value):
            # Ints stay ints (including exact values above double precision).
            # Missing elements are last ascending, first descending.
            return value is None,0 if value is None else value
        if method=="sort":
            items.sort(key=key,reverse=descending)
            return None
        return PineArray("int",sorted(range(len(items)),key=lambda i:key(items[i]),reverse=descending),
                         receiver._reference_type)
    if method == "size":
        return len(receiver)
    if method == "copy":
        return PineArray(receiver.element_type, items, receiver._reference_type)
    if method == "clear":
        items.clear()
    elif method == "fill":
        value = receiver._coerce(args[0])
        start = _integer(args[1], "fill start") if len(args) > 1 else 0
        end = _integer(args[2], "fill end") if len(args) > 2 else len(receiver)
        if not 0 <= start <= end <= len(receiver):
            raise PineCollectionError("array.fill range is outside array bounds")
        items[start:end] = [value] * (end - start)
    elif method == "join":
        if receiver.element_type not in {"int", "float", "string"} or type(args[0]) is not str:
            raise PineCollectionError("array.join requires a numeric or string array and a string separator")
        return args[0].join("NaN" if x is None else str(x) for x in items)
    elif method == "reverse":
        items.reverse()
    elif method in {"first", "last"}:
        return receiver[0 if method == "first" else -1]
    elif method in {"get", "set", "remove"}:
        index = receiver._index(args[0])
        if method == "get":
            return items[index]
        if method == "remove":
            return items.pop(index)
        items[index] = receiver._coerce(args[1])
    elif method in {"push", "unshift", "insert"}:
        receiver._check_growth()
        if method == "push":
            items.append(receiver._coerce(args[0]))
        elif method == "unshift":
            items.insert(0, receiver._coerce(args[0]))
        else:
            items.insert(receiver._index(args[0], insertion=True), receiver._coerce(args[1]))
    elif method in {"shift", "pop"}:
        return items.pop(receiver._index(0 if method == "shift" else -1))
    else:
        # Search reports -1 when absent; negative indexing is a distinct operation.
        value = receiver._coerce(args[0])
        positions = range(len(items) - 1, -1, -1) if method == "lastindexof" else range(len(items))
        refs = receiver.element_type not in _VALUE_TYPES and receiver.element_type != "color"
        for i in positions:
            same = items[i] is value if refs else items[i] == value
            if same:
                return True if method == "includes" else i
        return False if method == "includes" else -1
    return None


def construct_array(factory: str, element_type: str | None = None, *args: Any,
                    reference_type: ReferenceType | None = None) -> PineArray:
    """Construct array.new<T>, deprecated array.new_T, or array.from.

    Parser should normalize named size/initial_value arguments before dispatch.
    Array IDs supplied as default objects are repeated by reference, not cloned.
    """
    factory = factory.removeprefix("array.")
    if factory == "from":
        if len(args) > MAX_ARRAY_SIZE:
            raise PineCollectionError(f"array size cannot exceed {MAX_ARRAY_SIZE}")
        if element_type is None:
            kinds = {_inferred(value, reference_type) for value in args} - {None}
            if kinds == {"int", "float"}:
                kinds = {"float"}
            if len(kinds) != 1:
                raise PineCollectionError("array.from requires an unambiguous element type")
            element_type = kinds.pop()
        return PineArray(element_type, args, reference_type)
    if factory.startswith("new_"):
        encoded = factory[4:]
        if element_type is not None and element_type != encoded:
            raise PineCollectionError("conflicting array constructor types")
        element_type, factory = encoded, "new"
    if factory != "new" or element_type is None:
        raise PineCollectionError("array.new requires an element type")
    if len(args) > 2:
        raise PineCollectionError("array.new takes size and optional initial_value")
    size = _integer(args[0], "array size") if args else 0
    if not 0 <= size <= MAX_ARRAY_SIZE:
        raise PineCollectionError(f"array size must be in [0, {MAX_ARRAY_SIZE}]")
    arr = PineArray(element_type, reference_type=reference_type)
    value = arr._coerce(args[1] if len(args) == 2 else False if element_type == "bool" else None)
    arr._items = [value] * size
    return arr

