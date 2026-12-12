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
def broker_snapshot_experiment(native):
    import pine_runtime

    if hasattr(sys, '_is_gil_enabled') and not sys._is_gil_enabled():
        raise RuntimeError('COLD_NATIVE_PROBE_REQUIRES_GIL')

    calls = [0]

    def snapshot(broker):
        calls[0] += 1
        return native_snapshot(native, broker)

    # The benchmark process is isolated and owns the runtime; this is not
    # suitable as an app-wide switch or for concurrent jobs in one process.
    with patch.object(pine_runtime, "snapshot_broker_for_bar", snapshot):
        yield calls
