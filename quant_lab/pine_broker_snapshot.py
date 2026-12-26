"""Transaction snapshots for the offline, sequential Pine broker."""
from copy import deepcopy
from decimal import Decimal

from pine_strategy import ClosedTrade, Fill, PineBroker


_IMMUTABLE_ROW_FIELD_TYPES = frozenset((str, int, bool, Decimal, type(None)))


def snapshot_broker_for_bar(broker: PineBroker) -> PineBroker:
    """Copy working state without reconstructing immutable fill/trade rows.

    The private ledgers only contain frozen rows created by the broker from
    immutable values. Copy the list containers so appends and rollback deletions
    cannot touch the committed list. Share the rows via the deepcopy memo to
    preserve aliases to them elsewhere in the copied state. Open positions,
    balances, pending state, and all other attributes follow regular deepcopy.
    """
    if type(broker) is not PineBroker:
        return deepcopy(broker)
    memo = {}
    for ledger, row_type in ((broker._fills, Fill), (broker._closed, ClosedTrade)):
        if type(ledger) is not list:
            return deepcopy(broker)
        for row in ledger:
            state = getattr(row, "__dict__", None)
            if (type(row) is not row_type or type(state) is not dict
                    or not _IMMUTABLE_ROW_FIELD_TYPES.issuperset(map(type, state.values()))):
                # A Python extension may put a mutable value into a frozen
                # dataclass; frozen itself does not certify deep immutability.
                return deepcopy(broker)
            memo[id(row)] = row
        memo[id(ledger)] = ledger.copy()
    return deepcopy(broker, memo)
