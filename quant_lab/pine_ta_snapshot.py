"""Transaction snapshots for the runtime's owned numeric TA state.

Numeric windows are copied in C. Other state must remain isolated from an
unsuccessful or repeated same-bar execution. Unknown objects and container
contents fall back to deepcopy; the general Pine reference graph is not
handled here.
"""
from collections import deque
from copy import deepcopy

from pine_series_ops import SeriesCall
from pine_ta import TACall, _Average
from pine_ta_extended import DynamicExtremaCall, DynamicMomentumCall, DynamicPivotCall, MACDCall, TAExtendedCall
from pine_ta_stage12 import TAStage12Call
from pine_ta_window import TAScalarWindow, atomic_samples
from pine_ta_statistics import TAStatisticsCall, _Wilder


_OWNED = frozenset((SeriesCall, TACall, _Average, DynamicExtremaCall, DynamicMomentumCall, DynamicPivotCall, MACDCall,
                    TAExtendedCall, TAStage12Call, TAStatisticsCall, _Wilder))
_ATOMIC = frozenset((type(None), bool, int, float, str))


def snapshot_ta(call):
    """Clone an evaluator-owned TA call without changing its stored format."""
    memo = {}

    def own(v, *, scalar_window=False):
        kind = type(v)
        if kind in _ATOMIC:
            return v
        key = id(v)
        if key in memo:
            return memo[key]
        if kind is TAScalarWindow:
            result = v.copy()
            memo[key] = result
            return result
        if kind in (deque, list):
            # Ordinary TA windows carry only scalar samples (including na).
            # Even a future algorithm storing mutable samples remains safe.
            if atomic_samples(v):
                result = (TAScalarWindow._from_validated(v, v.maxlen)
                          if scalar_window and kind is deque else v.copy())
                memo[key] = result
                return result
        elif kind is tuple and atomic_samples(v):
            return v
        elif kind in _OWNED:
            result = object.__new__(kind)
            memo[key] = result
            # Capture the admitted values deque first, even if an extra
            # attribute aliases it and was inserted earlier by a trusted host.
            window = kind in (SeriesCall, DynamicExtremaCall, DynamicMomentumCall, DynamicPivotCall) and "values" in v.__dict__
            if window:
                own(v.__dict__["values"], scalar_window=True)
            data = v.__dict__.copy()
            for name, value in data.items():
                if type(value) not in _ATOMIC:
                    data[name] = own(value)
            result.__dict__ = data
            return result
        return deepcopy(v, memo)

    try:
        return own(call)
    finally:
        # The recursive callback holds the per-call alias memo. Break the
        # cycle immediately so obsolete windows do not wait for cyclic GC.
        own = None
