"""Bounded, typed Pine v6 map and matrix IDs for the offline VM."""
from __future__ import annotations

from fractions import Fraction
import math

from pine_collections import MAX_ARRAY_SIZE, PineArray, PineCollectionError, _integer, numeric_cells_mode, reduce_numeric_cells

MAX_MAP_PAIRS = MAX_ARRAY_SIZE // 2
# The keys below have canonical value representations in the current VM.
# Enums and colors are deliberately unsupported as keys until typed VM
# representations are available; UDT/reference IDs are never key types.
_KEY_TYPES = frozenset({"int", "float", "bool", "string"})
_MAP_ARITY = {
    "put": 2, "get": 1, "remove": 1, "contains": 1, "size": 0,
    "clear": 0, "keys": 0, "values": 0, "copy": 0, "put_all": 1,
}
MATRIX_INSPECTIONS = frozenset({
    "is_square", "is_binary", "is_zero", "is_identity", "is_diagonal",
    "is_antidiagonal", "is_symmetric", "is_antisymmetric", "is_triangular",
})
MATRIX_AGGREGATES = frozenset({"avg", "mode", "median"})
MATRIX_READ_SCANS = MATRIX_INSPECTIONS | MATRIX_AGGREGATES
_MATRIX_ARITY = {
    "get": 2, "set": 3, "rows": 0, "columns": 0, "elements_count": 0,
    "row": 1, "col": 1, "copy": 0, "transpose": 0,
    "swap_rows": 2, "swap_columns": 2, "reshape": 2, "submatrix": range(5),
    "fill": range(1, 6), "reverse": 0, "sum": 1, "diff": 1, "mult": 1,
    "min": 0, "max": 0, "trace": 0, "det": 0, "inv": 0, "rank": 0,
    **dict.fromkeys(MATRIX_READ_SCANS, 0),
}
MAP_METHODS = frozenset(_MAP_ARITY)
MATRIX_METHODS = frozenset(_MATRIX_ARITY)

# Fixed-arity parameters documented in the public namespace API. Range
# defaults for fill/submatrix are receiver-dependent and bound by the VM.
MAP_NAMED_PARAMETERS = {
    **{name: ("id",) for name in ("size", "clear", "keys", "values", "copy")},
    **{name: ("id", "key") for name in ("get", "contains", "remove")},
    "put": ("id", "key", "value"),
}
MATRIX_NAMED_PARAMETERS = {
    **dict.fromkeys(MATRIX_READ_SCANS, ("id",)),
    **{name: ("id",) for name in ("rows", "columns", "elements_count",
                                   "copy", "transpose", "reverse", "min", "max", "trace", "det", "inv", "rank")},
    "get": ("id", "row", "column"),
    "set": ("id", "row", "column", "value"),
    "row": ("id", "row"),
    "col": ("id", "column"),
    "swap_rows": ("id", "row1", "row2"),
    "swap_columns": ("id", "column1", "column2"),
    "reshape": ("id", "rows", "columns"),
    "sum": ("id1", "id2"),
    "diff": ("id1", "id2"),
    "mult": ("id1", "id2"),
}
_MISSING = object()


def _method(name, namespace, methods, args):
    if not isinstance(name, str):
        raise PineCollectionError(f"{namespace} method must be a string")
    name = name.removeprefix(namespace + ".")
    if name not in methods:
        raise PineCollectionError(f"unsupported {namespace} method: {name}")
    allowed = methods[name]
    if isinstance(allowed, range):
        if len(args) not in allowed:
            raise PineCollectionError(f"{namespace}.{name} expects {allowed.start} to {allowed.stop - 1} arguments after ID")
    elif len(args) != allowed:
        raise PineCollectionError(f"{namespace}.{name} expects {methods[name]} argument(s) after ID")
    return name


def _element(policy, value):
    if isinstance(value, (PineMap, PineMatrix)):
        raise PineCollectionError("collections cannot directly store other collections")
    return policy._coerce(value)


class PineMap:
    """Insertion-order string, numeric or bool keys and typed values."""
    __slots__ = ("_key", "_value", "_pairs")

    def __init__(self, key_type, value_type, reference_type=None):
        if not isinstance(key_type, str) or key_type not in _KEY_TYPES:
            raise PineCollectionError(f"unsupported map key type: {key_type!r}")
        self._key = PineArray(key_type)
        self._value = PineArray(value_type, reference_type=reference_type)
        self._pairs = {}

    @property
    def key_type(self):
        return self._key.element_type

    @property
    def value_type(self):
        return self._value.element_type

    @property
    def entries(self):
        """Read-only snapshot in Pine insertion order, retaining value IDs."""
        return tuple(self._pairs.items())

    def __len__(self):
        return len(self._pairs)

    def _checked_key(self, key):
        if key is None:
            raise PineCollectionError("na map keys are unsupported")
        return self._key._coerce(key)

    def _absent(self):
        return False if self.value_type == "bool" else None

    def _copy(self):
        out = PineMap(self.key_type, self.value_type, self._value._reference_type)
        out._pairs.update(self._pairs)
        return out


def construct_map(factory, key_type, value_type, *args, reference_type=None):
    if factory not in {"new", "map.new"} or args:
        raise PineCollectionError("map.new<K,V> takes no value arguments")
    return PineMap(key_type, value_type, reference_type)


def dispatch_map(method, receiver, *args):
    if not isinstance(receiver, PineMap):
        raise PineCollectionError("map operation requires a non-na PineMap ID")
    method = _method(method, "map", _MAP_ARITY, args)
    pairs = receiver._pairs
    if method == "size":
        return len(pairs)
    if method == "copy":
        return receiver._copy()
    if method == "clear":
        pairs.clear()
        return None
    if method == "keys":
        return PineArray(receiver.key_type, pairs.keys())
    if method == "values":
        return PineArray(receiver.value_type, pairs.values(), receiver._value._reference_type)
    if method == "put_all":
        other = args[0]
        if (not isinstance(other, PineMap) or other.key_type != receiver.key_type
                or other.value_type != receiver.value_type):
            raise PineCollectionError("map.put_all requires matching key and value types")
        if len(pairs) + sum(key not in pairs for key in other._pairs) > MAX_MAP_PAIRS:
            raise PineCollectionError("map entry limit exceeded")
        # Validate all values before mutation, including differing opaque-ID bridges.
        validated = {key: _element(receiver._value, value) for key, value in other._pairs.items()}
        pairs.update(validated)
        return None
    key = receiver._checked_key(args[0])
    if method == "contains":
        return key in pairs
    if method == "get":
        return pairs.get(key, receiver._absent())
    if method == "remove":
        return pairs.pop(key, receiver._absent())
    value = _element(receiver._value, args[1])
    if key not in pairs and len(pairs) == MAX_MAP_PAIRS:
        raise PineCollectionError("map entry limit exceeded")
    previous = pairs.get(key, receiver._absent())
    pairs[key] = value
    return previous


def _dim(value, name):
    n = _integer(value, name)
    if not 0 <= n <= MAX_ARRAY_SIZE:
        raise PineCollectionError(f"{name} outside collection limits")
    return n


class PineMatrix:
    """Rectangular typed matrix; copied rows/columns retain element IDs only."""
    __slots__ = ("_policy", "_rows", "_columns", "_items")

    def __init__(self, element_type, rows=0, columns=0, value=_MISSING, reference_type=None):
        self._policy = PineArray(element_type, reference_type=reference_type)
        self._rows = _dim(rows, "row count")
        self._columns = _dim(columns, "column count")
        count = self._rows * self._columns
        if count > MAX_ARRAY_SIZE:
            raise PineCollectionError("matrix element limit exceeded")
        if value is _MISSING:
            value = False if element_type == "bool" else None
        self._items = [_element(self._policy, value)] * count

    @property
    def element_type(self):
        return self._policy.element_type

    @property
    def row_count(self):
        return self._rows

    @property
    def column_count(self):
        return self._columns

    def row_arrays(self):
        """Fresh shallow row copies, for implementation of Pine for-in."""
        for row in range(self._rows):
            yield self._row(row)

    def _index(self, value, length, label):
        index = _integer(value, label)
        if not 0 <= index < length:
            raise PineCollectionError(f"{label} {index} outside length {length}")
        return index

    def _row(self, index):
        start = self._index(index, self._rows, "row index") * self._columns
        return self._array(self._items[start:start + self._columns])

    def _col(self, index):
        start = self._index(index, self._columns, "column index")
        return self._array(self._items[start::self._columns])

    def _array(self, items):
        return PineArray(self.element_type, items, self._policy._reference_type)

    def _offset(self, r, c):
        return (self._index(r, self._rows, "row index") * self._columns
                + self._index(c, self._columns, "column index"))

    def _blank_like(self, rows, columns):
        return PineMatrix(self.element_type, rows, columns, reference_type=self._policy._reference_type)


def construct_matrix(factory, element_type, *args, reference_type=None):
    if factory not in {"new", "matrix.new"} or len(args) > 3:
        raise PineCollectionError("matrix.new<T> takes optional rows, columns, initial_value")
    return PineMatrix(element_type, *args, reference_type=reference_type)


def _matrix_binary(method, left, right):
    kind = left.element_type
    if kind not in {"int", "float"}:
        raise PineCollectionError(f"matrix.{method} requires a numeric matrix")
    if isinstance(right, PineMatrix):
        if (right.element_type != kind or right.row_count != left.row_count
                or right.column_count != left.column_count):
            raise PineCollectionError(f"matrix.{method} requires matching shape and element type")
        pairs = zip(left._items, right._items)
    else:
        scalar = left._policy._coerce(right)
        if scalar is None:
            raise PineCollectionError(f"matrix.{method} requires a concrete numeric scalar")
        pairs = ((value, scalar) for value in left._items)

    result = left._blank_like(left.row_count, left.column_count)
    for i, (a, b) in enumerate(pairs):
        if a is not None and b is not None:
            value = a + b if method == "sum" else a - b
            if kind == "int" and not -(2**63) <= value < 2**63:
                raise PineCollectionError(f"matrix.{method} result outside supported integer range")
            result._items[i] = left._policy._coerce(value)
    return result


def matrix_product_work(left, right):
    """Validate the admitted product and bound work before result allocation."""
    if not isinstance(left, PineMatrix) or left.element_type not in {"int", "float"}:
        raise PineCollectionError("matrix.mult requires a numeric matrix")
    kind = left.element_type
    inner = left.column_count
    if isinstance(right, PineMatrix):
        if not inner or right.element_type != kind or right.row_count != inner:
            raise PineCollectionError("matrix.mult requires compatible numeric matrix dimensions and types")
        outputs = left.row_count * right.column_count
        work = outputs * inner
    elif isinstance(right, PineArray):
        if not inner or right.element_type != kind or len(right) != inner:
            raise PineCollectionError("matrix.mult requires a compatible typed column vector")
        outputs = left.row_count
        work = outputs * inner
    else:
        if left._policy._coerce(right) is None:
            raise PineCollectionError("matrix.mult requires a concrete scalar")
        outputs = work = len(left._items)
    if outputs > 10_000 or work > 100_000:
        raise PineCollectionError("matrix.mult exceeds the bounded local product size")
    return max(1, work)


def _matrix_product(left, right):
    matrix_product_work(left, right)
    rows, inner = left.row_count, left.column_count

    def typed(value):
        if left.element_type == "int" and not -(2**63) <= value < 2**63:
            raise PineCollectionError("matrix.mult result outside supported integer range")
        return left._policy._coerce(value)

    if not isinstance(right, (PineMatrix, PineArray)):
        scalar = left._policy._coerce(right)
        out = left._blank_like(rows, inner)
        for i, value in enumerate(left._items):
            if value is not None:
                out._items[i] = typed(value * scalar)
        return out

    result_is_matrix = isinstance(right, PineMatrix)
    width = right.column_count if result_is_matrix else 1
    out = left._blank_like(rows, width) if result_is_matrix else PineArray(left.element_type)
    for row in range(rows):
        for col in range(width):
            x_off = row * inner

            def products():
                for k in range(inner):
                    x, y = left._items[x_off+k], right._items[k*width+col]
                    yield x * y

            # Keep missingness explicit rather than treating an unwitnessed
            # input coefficient as a real zero.
            if any(left._items[x_off+k] is None or right._items[k*width+col] is None
                   for k in range(inner)):
                value = None
            else:
                try:
                    value = typed(sum(products()) if left.element_type == "int" else math.fsum(products()))
                except (OverflowError, ValueError) as exc:
                    if isinstance(exc, PineCollectionError):
                        raise
                    raise PineCollectionError("matrix.mult result must be finite") from exc
            if result_is_matrix:
                out._items[row*width+col] = value
            else:
                out._items.append(value)
    return out


def _matrix_exact_output(value, kind, method):
    if kind == "int":
        if value.denominator != 1:
            raise PineCollectionError("fractional inverse requires a float matrix")
        answer = value.numerator
        if not -(2**63) <= answer < 2**63:
            raise PineCollectionError(f"matrix.{method} result outside supported integer range")
        return answer
    try:
        answer = float(value)
    except OverflowError as exc:
        raise PineCollectionError(f"matrix.{method} result outside finite float range") from exc
    if not math.isfinite(answer) or (answer == 0 and value != 0):
        raise PineCollectionError(f"matrix.{method} result outside finite float range")
    return answer


def _matrix_square_algebra(receiver, method):
    """Exact pivot decisions, with a small fixed per-call work bound."""
    dim = receiver._rows
    kind = receiver.element_type
    invert = method == "inv"
    if kind not in {"int", "float"} or not 1 <= dim <= 8 or dim != receiver._columns:
        raise PineCollectionError(f"matrix.{method} requires a numeric square matrix of size 1–8")
    if any(value is None for value in receiver._items):
        raise PineCollectionError(f"matrix.{method} requires all elements to be present")
    values = [Fraction(value) for value in receiver._items]
    work = [values[i*dim:(i+1)*dim] for i in range(dim)]
    if invert:
        for i, row in enumerate(work):
            row.extend(Fraction(int(i == col)) for col in range(dim))
    determinant = Fraction(1)
    for col in range(dim):
        pivot = max(range(col, dim), key=lambda r: abs(work[r][col]))
        if work[pivot][col] == 0:
            if invert:
                raise PineCollectionError("matrix.inv requires a nonsingular matrix")
            return 0 if kind == "int" else 0.0
        if col != pivot:
            work[col], work[pivot] = work[pivot], work[col]
            determinant = -determinant
        source = work[col]
        scale = source[col]
        determinant *= scale
        if invert:
            source[:] = [value / scale for value in source]
            for j, row in enumerate(work):
                if j != col and row[col]:
                    ratio = row[col]
                    row[:] = [dst - ratio * src for dst, src in zip(row, source)]
        else:
            for row in work[col+1:]:
                if row[col]:
                    ratio = row[col] / scale
                    for pos in range(col+1, dim):
                        row[pos] -= ratio * source[pos]
                    row[col] = Fraction(0)
    if not invert:
        return _matrix_exact_output(determinant, kind, method)
    # A new matrix ID is made only after every result cell has passed bounds.
    results = [_matrix_exact_output(value, kind, method)
               for row in work for value in row[dim:]]
    result = receiver._blank_like(dim, dim)
    result._items[:] = results
    return result


def matrix_rank_work(matrix):
    """Use the same shape bound as exact square algebra, also for rectangles."""
    if (not isinstance(matrix, PineMatrix) or matrix.element_type not in {"int", "float"}
            or not 1 <= matrix.row_count <= 8 or not 1 <= matrix.column_count <= 8):
        raise PineCollectionError("matrix.rank requires a numeric matrix of size 1–8 in each dimension")
    return matrix.row_count * matrix.column_count * min(matrix.row_count, matrix.column_count)


def _matrix_rank(matrix):
    matrix_rank_work(matrix)
    if any(sample is None for sample in matrix._items):
        raise PineCollectionError("matrix.rank requires all elements to be present")
    rows, cols = matrix.row_count, matrix.column_count
    work = [[Fraction(sample) for sample in matrix._items[i*cols:(i+1)*cols]]
            for i in range(rows)]
    rank = 0
    for col in range(cols):
        pivot = next((i for i in range(rank, rows) if work[i][col]), None)
        if pivot is None:
            continue
        work[rank], work[pivot] = work[pivot], work[rank]
        source = work[rank]
        for i in range(rank+1, rows):
            row = work[i]
            if row[col]:
                ratio = row[col] / source[col]
                for j in range(col+1, cols):
                    row[j] -= ratio * source[j]
                row[col] = Fraction(0)
        rank += 1
        if rank == rows:
            break
    return rank


def matrix_inspection_work(receiver, method):
    """Bound each scan in the existing per-update statement budget."""
    if not isinstance(receiver, PineMatrix) or method == "is_square":
        return 0
    size = len(receiver._items)
    return size * (1 + size.bit_length()) if method == "median" else 2 * size


def _inspect_matrix(method, receiver):
    rows, cols, items = receiver._rows, receiver._columns, receiver._items
    if method == "is_square":
        return rows == cols
    if receiver.element_type not in {"int", "float"}:
        raise PineCollectionError(f"matrix.{method} requires a numeric matrix")
    # Positive structural claims require a complete nonempty witness.
    if not items or any(value is None for value in items):
        return False
    if method == "is_binary":
        return all(value in (0, 1) for value in items)
    if method == "is_zero":
        return all(value == 0 for value in items)
    if rows != cols:
        return False
    at = lambda r, c: items[r * cols + c]
    if method == "is_identity":
        return all(at(r, c) == int(r == c) for r in range(rows) for c in range(cols))
    if method == "is_diagonal":
        return all(at(r, c) == 0 for r in range(rows) for c in range(cols) if r != c)
    if method == "is_antidiagonal":
        return all(at(r, c) == 0 for r in range(rows) for c in range(cols)
                   if r + c != cols - 1)
    if method == "is_symmetric":
        return all(at(r, c) == at(c, r) for r in range(rows) for c in range(r))
    if method == "is_antisymmetric":
        return all(at(r, c) == -at(c, r) for r in range(rows) for c in range(r + 1))
    assert method == "is_triangular"
    upper = lower = True
    for r in range(rows):
        for c in range(r):
            upper = upper and at(r, c) == 0
            lower = lower and at(c, r) == 0
            if not upper and not lower:
                return False
    return True


def dispatch_matrix(method, receiver, *args):
    if not isinstance(receiver, PineMatrix):
        raise PineCollectionError("matrix operation requires a non-na PineMatrix ID")
    method = _method(method, "matrix", _MATRIX_ARITY, args)
    rows, cols, items = receiver._rows, receiver._columns, receiver._items
    if method in MATRIX_INSPECTIONS:
        return _inspect_matrix(method, receiver)
    if method in MATRIX_AGGREGATES:
        kind = receiver.element_type
        if kind not in {"int", "float"}:
            raise PineCollectionError(f"matrix.{method} requires a numeric matrix")
        if method == "mode":
            return numeric_cells_mode(items)
        if method == "median":
            values = sorted(value for value in items if value is not None)
            if not values:
                return None
            mid = len(values) // 2
            if len(values) % 2:
                return values[mid]
            midpoint = (Fraction(values[mid - 1]) + Fraction(values[mid])) / 2
            return int(midpoint) if kind == "int" else float(midpoint)
        return reduce_numeric_cells(method, kind, items, namespace="matrix")
    if method in {"det", "inv"}:
        return _matrix_square_algebra(receiver, method)
    if method == "rank":
        return _matrix_rank(receiver)
    if method in {"sum", "diff"}:
        return _matrix_binary(method, receiver, args[0])
    if method == "mult":
        return _matrix_product(receiver, args[0])
    if method in {"min","max","trace"}:
        kind=receiver.element_type
        if kind not in {"int","float"}:
            raise PineCollectionError(f"matrix.{method} requires a numeric matrix")
        if method in {"min","max"}:
            reduce=min if method=="min" else max
            return reduce((x for x in items if x is not None),default=None)
        if rows!=cols:
            raise PineCollectionError("matrix.trace requires a square matrix")
        indices=range(0,len(items),cols+1)
        if not rows or any(items[i] is None for i in indices):
            return None
        if kind=="int":
            answer=sum(items[i] for i in indices)
            if not -(2**63)<=answer<2**63:
                raise PineCollectionError("matrix.trace result outside supported integer range")
            return answer
        try:
            result=math.fsum(items[i] for i in indices)
        except (OverflowError,ValueError) as error:
            raise PineCollectionError("matrix.trace result must be finite") from error
        if not math.isfinite(result):
            raise PineCollectionError("matrix.trace result must be finite")
        return result
    if method == "rows":
        return rows
    if method == "columns":
        return cols
    if method == "elements_count":
        return len(items)
    if method == "get":
        return items[receiver._offset(*args)]
    if method == "set":
        offset = receiver._offset(*args[:2])
        items[offset] = _element(receiver._policy, args[2])
    elif method == "fill":
        # Bounds are half-open. Never allocate beyond the existing shape.
        defaults = (0, rows, 0, cols)
        bounds = tuple(_integer(v, "fill bound") for v in args[1:])
        r0, r1, c0, c1 = bounds + defaults[len(bounds):]
        if not (0 <= r0 <= r1 <= rows and 0 <= c0 <= c1 <= cols):
            raise PineCollectionError("matrix fill bounds outside shape")
        # A reference initializer stays the same ID in each selected cell.
        value = _element(receiver._policy, args[0])
        segment = [value] * (c1-c0)
        for r in range(r0, r1):
            items[r*cols+c0:r*cols+c1] = segment
    elif method == "reverse":
        # The row-major element order is reversed without reshaping the ID.
        items.reverse()
    elif method == "row":
        return receiver._row(args[0])
    elif method == "col":
        return receiver._col(args[0])
    elif method == "copy":
        out = receiver._blank_like(rows, cols)
        out._items[:] = items
        return out
    elif method == "transpose":
        out = receiver._blank_like(cols, rows)
        out._items = [items[r * cols + c] for c in range(cols) for r in range(rows)]
        return out
    elif method == "reshape":
        new_rows = _dim(args[0], "row count")
        new_cols = _dim(args[1], "column count")
        if new_rows * new_cols != len(items):
            raise PineCollectionError("matrix reshape must preserve element count")
        receiver._rows, receiver._columns = new_rows, new_cols
    elif method == "submatrix":
        defaults = (0, rows, 0, cols)
        r0, r1, c0, c1 = tuple(_integer(v, "slice bound") for v in args) + defaults[len(args):]
        if not (0 <= r0 <= r1 <= rows and 0 <= c0 <= c1 <= cols):
            raise PineCollectionError("matrix slice bounds outside shape")
        out = receiver._blank_like(r1 - r0, c1 - c0)
        if out._items:
            out._items = [items[r * cols + c] for r in range(r0, r1) for c in range(c0, c1)]
        return out
    elif method == "swap_rows":
        a, b = (receiver._index(i, rows, "row index") * cols for i in args)
        items[a:a+cols], items[b:b+cols] = items[b:b+cols], items[a:a+cols]
    else:
        a, b = (receiver._index(i, cols, "column index") for i in args)
        for r in range(0, len(items), cols):
            items[r+a], items[r+b] = items[r+b], items[r+a]
    return None
