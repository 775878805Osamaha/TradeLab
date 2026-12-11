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

from pine_runtime import PineRuntime


_RUNTIME_FILE = PineRuntime.step.__code__.co_filename
_READ_CALLERS = frozenset(("evaluate", "field_value", "assignment"))
_COPY_CALLERS = frozenset(("invoke_postfix", "evaluate"))


class _ObjectWitness:
    __slots__ = ("fields", "kind", "read", "copied", "overwritten")

    def __init__(self, fields, kind):
        # Pin the layout to exclude ID reuse even if the script drops the
        # object after the checkpoint. Include this diagnostic overhead in
        # neither runtime performance nor live resource accounting.
        self.fields = fields
        self.kind = kind
        self.read = self.copied = self.overwritten = 0


class _Cohort:
    def __init__(self, bank, bar, budget):
        self.bar = bar
        self.objects = {}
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
            else:
                self.outside[kind] += len(children)
            if not isinstance(obj, PineArray) or obj.element_type not in _FLAT_ARRAY_TYPES:
                stack.extend(v for v in children if isinstance(v, _REFERENCE_TYPES))
        if visited != ids or self.total != sum(map(lambda w: len(w.fields), self.objects.values())) + sum(self.outside.values()):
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
        return {
            "checkpoint_committed_bar": self.bar, "last_observed_committed_bar": end_bar,
            "live_cells_at_checkpoint": self.total, "live_references_at_checkpoint": self.references,
            "udt_cells_by_original_value_access": {k: dict(v) for k, v in sorted(kinds.items())},
            "untracked_cells_by_kind": dict(sorted(self.outside.items())),
            "eligible_for_removal": 0,
            "scope": "historical commits only; explicit UDT field reads and language-level shallow UDT copy, not collection cells, serialization or later feeds",
        }


@contextmanager
def observe_future_reads():
    """Yield a cohort registry and restore hooks even if an audit aborts.

    Intended for a dedicated offline historical worker only. Hooks are
    process-global, so never use this around concurrent runtime calls.
    """
    cohorts = []
    get, put, copy = CompactFields.__getitem__, CompactFields.__setitem__, CompactFields.copy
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

    def capture(bank, *, committed_bar, cell_budget):
        cohort = _Cohort(bank, committed_bar, cell_budget)
        cohorts.append(cohort)
        return cohort

    reading._future_access_hook = True
    CompactFields.__getitem__, CompactFields.__setitem__, CompactFields.copy = reading, writing, copying
    try:
        yield capture
    finally:
        CompactFields.__getitem__, CompactFields.__setitem__, CompactFields.copy = get, put, copy
