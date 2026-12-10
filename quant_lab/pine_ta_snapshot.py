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
from pine_ta_extended import DynamicExtremaCall, MACDCall, TAExtendedCall
from pine_ta_stage12 import TAStage12Call
from pine_ta_statistics import TAStatisticsCall, _Wilder


_OWNED = frozenset((SeriesCall, TACall, _Average, DynamicExtremaCall, MACDCall,
                    TAExtendedCall, TAStage12Call, TAStatisticsCall, _Wilder))
_ATOMIC = frozenset((type(None), bool, int, float, str))


def snapshot_ta(call):
    """Clone an evaluator-owned TA call without changing its stored format."""
    memo = {}

    def own(v):
        kind = type(v)
        if kind in _ATOMIC:
            return v
        key = id(v)
        if key in memo:
            return memo[key]
        if kind in (deque, list):
            # Ordinary TA windows carry only scalar samples (including na).
            # Even a future algorithm storing mutable samples remains safe.
            if all(type(item) in _ATOMIC for item in v):
                result = v.copy()
                memo[key] = result
                return result
        elif kind is tuple and all(type(item) in _ATOMIC for item in v):
            return v
        elif kind in _OWNED:
            result = object.__new__(kind)
            memo[key] = result
            result.__dict__.update((name, own(value)) for name, value in v.__dict__.items())
            return result
        return deepcopy(v, memo)

    return own(call)
