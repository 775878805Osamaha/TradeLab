"""Offline, single-process witness for reads of committed layout values.

This module is never enabled by an application/runtime setting. It reports an
observed lower bound, not dead-cell analysis or a resource admission policy.
"""

from collections import Counter, defaultdict
from collections.abc import Mapping
from contextlib import contextmanager
import sys

from pine_compact_fields import CompactFields
from pine_graph import PineObject, _FLAT_ARRAY_TYPES, _REFERENCE_TYPES, object_ids
from pine_collections import PineArray
from pine_graph_receipt import _describe

import pine_runtime
from pine_runtime import PineRuntime


_RUNTIME_FILE = PineRuntime.step.__code__.co_filename
_READ_CALLERS = frozenset(("evaluate", "field_value", "assignment"))
# Include the shared shallow-copy path; exclude graph/host snapshots.
_COPY_CALLERS = frozenset(("invoke_postfix", "evaluate", "copy_udt"))


class _ObjectWitness:
    __slots__ = ("fields", "kind", "read", "copied", "overwritten")

    def __init__(self, fields, kind):
        # Pin the layout to exclude ID reuse even if the script drops the
        # object after the checkpoint. Include this diagnostic overhead in
        # neither runtime performance nor live resource accounting.
        self.fields = fields
        self.kind = kind
        self.read = self.copied = self.overwritten = 0


class _ArrayWitness:
    """Follow original slot provenance through in-place resizes and reordering."""
    __slots__ = ("array", "kind", "origins", "size", "read", "copied", "retired")

    def __init__(self, array, kind):
        self.array = array
        self.kind = kind
        self.size = len(array)
        self.origins = list(range(self.size))
        self.read, self.copied, self.retired = set(), set(), set()

    @staticmethod
    def _add(bucket, origin):
        if origin is not None:
            bucket.add(origin)

    def consume(self, method, args, result):
        origins = self.origins  # Pre-operation positions; results are post-operation.
        if method in {"get", "first", "last"}:
            offset = args[0] if method == "get" else 0 if method == "first" else -1
            self._add(self.read, origins[offset])
        elif method in {"pop", "shift", "remove"}:
            offset = args[0] if method == "remove" else -1 if method == "pop" else 0
            # The engine returns this value. Statement liveness is not inferred.
            self._add(self.read, origins.pop(offset))
        elif method == "set":
            self._add(self.retired, origins[args[0]])
            origins[args[0]] = None
        elif method in {"push", "unshift", "insert"}:
            if method == "push":
                origins.append(None)
            else:
                offset = args[0] if method == "insert" else 0
                origins.insert(offset, None)
        elif method in {"clear", "fill"}:
            start = args[1] if method == "fill" and len(args) > 1 else 0
            end = args[2] if method == "fill" and len(args) > 2 else len(origins)
            self.retired.update(i for i in origins[start:end] if i is not None)
            origins[start:end] = [None] * (end-start) if method == "fill" else []
        elif method == "reverse":
            origins.reverse()
        elif method in {"copy", "join"}:
            output = self.copied if method == "copy" else self.read
            output.update(i for i in origins if i is not None)
        elif method in {"indexof", "lastindexof"}:
            if result < 0:
                window = origins
            elif method == "indexof":
                window = origins[:result+1]
            else:
                window = origins[result:]
            self.read.update(i for i in window if i is not None)
        # Includes is intentionally not reconstructed: a true result does not
        # identify which index ended the search. Array size observes shape only.
        if len(origins) != len(self.array):
            raise RuntimeError("array future access provenance disagrees with runtime size")

    def counts(self):
        copied = self.copied - self.read
        retired = self.retired - self.read - self.copied
        return {
            "cells": self.size,
            "original_value_read_or_yielded": len(self.read),
            "copied_without_observed_read": len(copied),
            "overwritten_or_removed_without_observed_read": len(retired),
            "not_observed": self.size - len(self.read) - len(copied) - len(retired),
        }


class _Cohort:
    def __init__(self, bank, bar, budget, *, track_arrays):
        self.bar = bar
        self.objects = {}
        self.arrays = {} if track_arrays else None
        validated = {}
        ids = object_ids(bank.values(), cell_budget=budget, stats=validated)
        self.total = validated["cells"]
        self.references = validated["references"]
        self.budget = budget
        self.outside = Counter()
        visited = set()
        stack = list(bank.values())
        while stack:
            obj = stack.pop()
            key = id(obj)
            if key not in ids or key in visited:
                continue
            visited.add(key)
            kind, children, _ = _describe(obj)
            if isinstance(obj, PineObject) and type(obj.fields) is CompactFields:
                self.objects.setdefault(id(obj.fields), _ObjectWitness(obj.fields, kind))
            elif type(obj) is PineArray and self.arrays is not None:
                self.arrays[key] = _ArrayWitness(obj, kind)
            else:
                self.outside[kind] += len(children)
            if not isinstance(obj, PineArray) or obj.element_type not in _FLAT_ARRAY_TYPES:
                stack.extend(v for v in children if isinstance(v, _REFERENCE_TYPES))
        array_cells = sum(item.size for item in self.arrays.values()) if self.arrays is not None else 0
        field_cells = sum(len(item.fields) for item in self.objects.values())
        if visited != ids or self.total != field_cells + array_cells + sum(self.outside.values()):
            raise RuntimeError("future access cohort disagrees with the charged graph")

    def snapshot(self, end_bar):
        if end_bar <= self.bar:
            raise ValueError("end of observation must follow checkpoint")
        kinds = defaultdict(Counter)
        for item in self.objects.values():
            counts = kinds[item.kind]
            counts["cells"] += len(item.fields)
            counts["original_value_directly_read"] += item.read.bit_count()
            counts["copied_without_direct_read"] += (item.copied & ~item.read).bit_count()
            prior = item.copied | item.read
            counts["overwritten_without_observed_use"] += (item.overwritten & ~prior).bit_count()
            counts["not_observed"] += len(item.fields) - (prior | item.overwritten).bit_count()
        if any(v["cells"] != sum(n for k, n in v.items() if k != "cells") for v in kinds.values()):
            raise AssertionError("future access classifications do not partition tracked cells")
        result = {
            "checkpoint_committed_bar": self.bar, "last_observed_committed_bar": end_bar,
            "live_cells_at_checkpoint": self.total, "live_references_at_checkpoint": self.references,
            "udt_cells_by_original_value_access": {k: dict(v) for k, v in sorted(kinds.items())},
            "untracked_cells_by_kind": dict(sorted(self.outside.items())),
            "eligible_for_removal": 0,
            "scope": "historical commits only; explicit UDT field reads and language-level shallow UDT copy, not collection cells, serialization or later feeds",
        }
        if self.arrays is not None:
            arrays = defaultdict(Counter)
            for item in self.arrays.values():
                arrays[item.kind].update(item.counts())
            result["array_cells_by_original_value_access"] = {k: dict(v) for k, v in sorted(arrays.items())}
            result["scope"] = ("confirmed historical commits; tracks explicit UDT and exact-array operations "
                               "on original identities, not all copies, short-circuit includes or future feeds")
        return result


@contextmanager
def observe_future_reads(*, track_arrays=False):
    """Yield a cohort registry and restore hooks even if an audit aborts.

    Intended for a dedicated offline historical worker only. Hooks are
    process-global, so never use this around concurrent runtime calls.
    """
    cohorts = []
    get, put, copy = CompactFields.__getitem__, CompactFields.__setitem__, CompactFields.copy
    array_get = PineArray.__getitem__
    array_dispatch = pine_runtime.dispatch_array
    if getattr(get, "_future_access_hook", False):
        raise RuntimeError("future access audit already active")

    def reading(fields, name):
        result = get(fields, name)
        caller = sys._getframe(1)
        if caller.f_code is Mapping.get.__code__:
            caller = caller.f_back
        if caller.f_code.co_filename == _RUNTIME_FILE and caller.f_code.co_name in _READ_CALLERS:
            key = id(fields)
            for cohort in cohorts:
                witness = cohort.objects.get(key)
                if witness is not None:
                    witness.read |= (1 << fields._indices[name]) & ~witness.overwritten
        return result

    def writing(fields, name, value):
        put(fields, name, value)
        caller = sys._getframe(1)
        if caller.f_code.co_filename == _RUNTIME_FILE and caller.f_code.co_name == "assignment":
            key = id(fields)
            for cohort in cohorts:
                witness = cohort.objects.get(key)
                if witness is not None:
                    witness.overwritten |= 1 << fields._indices[name]

    def copying(fields):
        result = copy(fields)
        caller = sys._getframe(1)
        if caller.f_code.co_filename == _RUNTIME_FILE and caller.f_code.co_name in _COPY_CALLERS:
            key = id(fields)
            for cohort in cohorts:
                witness = cohort.objects.get(key)
                if witness is not None:
                    witness.copied |= ((1 << len(fields)) - 1) & ~witness.overwritten
        return result

    def array_reading(array, index):
        value = array_get(array, index)
        if sys._getframe(1).f_code.co_filename == _RUNTIME_FILE:
            for cohort in cohorts:
                item = cohort.arrays.get(id(array))
                if item is not None:
                    item._add(item.read, item.origins[index])
        return value

    def array_call(method, receiver, *args):
        value = array_dispatch(method, receiver, *args)
        kind = method.removeprefix("array.")
        for cohort in cohorts:
            item = cohort.arrays.get(id(receiver))
            if item is not None:
                item.consume(kind, args, value)
        return value

    def capture(bank, *, committed_bar, cell_budget):
        cohort = _Cohort(bank, committed_bar, cell_budget, track_arrays=track_arrays)
        cohorts.append(cohort)
        return cohort

    reading._future_access_hook = True
    CompactFields.__getitem__, CompactFields.__setitem__, CompactFields.copy = reading, writing, copying
    if track_arrays:
        PineArray.__getitem__ = array_reading
        pine_runtime.dispatch_array = array_call
    try:
        yield capture
    finally:
        CompactFields.__getitem__, CompactFields.__setitem__, CompactFields.copy = get, put, copy
        if track_arrays:
            PineArray.__getitem__ = array_get
            pine_runtime.dispatch_array = array_dispatch
