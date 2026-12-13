"""Explicit isolated process-only installation, with exact deque fallback."""
from collections import deque
from contextlib import contextmanager
import sys

import pine_ta
from pine_ta_window import TAScalarWindow


@contextmanager
def native_extrema_experiment(module):
    if hasattr(sys, "_is_gil_enabled") and not sys._is_gil_enabled():
        raise RuntimeError("NATIVE_EXTREMA_REQUIRES_GIL")
    if pine_ta._native_recent_extrema is not None:
        raise RuntimeError("NATIVE_EXTREMA_ALREADY_ACTIVE")
    counts = {"native_calls": 0, "fallback_calls": 0}
    evaluate = module.recent_extrema

    def native(window, length, high, report_offset):
        kind = type(window)
        if kind is deque or kind is TAScalarWindow:
            value = evaluate(window, kind, length, high, report_offset)
            if value is not NotImplemented:
                counts["native_calls"] += 1
                return value
        counts["fallback_calls"] += 1
        return NotImplemented

    pine_ta._native_recent_extrema = native
    try:
        yield counts
    finally:
        pine_ta._native_recent_extrema = None
