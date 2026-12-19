"""Owner-local CPython broker memo experiment; does not enable any default."""
from contextlib import contextmanager
from copy import deepcopy
from decimal import Decimal
from unittest.mock import patch
import sys

from pine_strategy import ClosedTrade, Fill, PineBroker


def native_snapshot(native, broker):
    if type(broker) is not PineBroker:
        return deepcopy(broker)
    memo = native.ledger_memo(broker._fills, broker._closed, Fill, ClosedTrade, Decimal)
    return deepcopy(broker) if memo is None else deepcopy(broker, memo)


@contextmanager
def broker_snapshot_experiment(native, *, reuse_prefix=True, reuse_watched=False, diagnostics=None):
    import pine_runtime

    if hasattr(sys, '_is_gil_enabled') and not sys._is_gil_enabled():
        raise RuntimeError('COLD_NATIVE_PROBE_REQUIRES_GIL')

    if reuse_watched and not reuse_prefix:
        raise ValueError("Row watchers require prefix reuse")
    cached = getattr(native, "ledger_memo_watched", None) if reuse_watched else None
    stats = getattr(native, "watched_memo_stats", None) if cached is not None else None
    initial_stats = stats() if stats is not None else (0, 0, 0)
    checked_fallbacks = 0
    cached = native.ledger_memo_cached if cached is None else cached
    calls = [0]
    cache = None

    def snapshot(broker):
        nonlocal cache, checked_fallbacks
        calls[0] += 1
        if not reuse_prefix or type(broker) is not PineBroker:
            cache = None
            return native_snapshot(native, broker)
        if reuse_watched and stats is None:
            checked_fallbacks += 1
        fills, closed = broker._fills, broker._closed
        result = cached(fills, closed, Fill, ClosedTrade, Decimal, cache)
        if result is None or broker._fills is not fills or broker._closed is not closed:
            cache = None
            if reuse_watched and stats is not None:
                checked_fallbacks += 1
            return native_snapshot(native, broker)
        memo, cache = result
        return deepcopy(broker, memo)

    # The benchmark process is isolated and owns the runtime; this is not
    # suitable as an app-wide switch or for concurrent jobs in one process.
    with patch.object(pine_runtime, "snapshot_broker_for_bar", snapshot):
        try:
            yield calls
        finally:
            cache = None
            if diagnostics is not None:
                diagnostics.update(zip(
                    ("cache_hits", "append_extensions", "full_validations"),
                    (last - first for first, last in zip(
                        initial_stats, stats() if stats is not None else (0, 0, 0))),
                ))
                diagnostics["checked_fallbacks"] = checked_fallbacks
