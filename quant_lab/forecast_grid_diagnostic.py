"""Evaluate one frozen synthetic trade ledger across the 22x25 filter grid.

No file, broker or forecast model access. This diagnostic design cannot test
position-dependent entries, stop placement, real fees, or market profitability.
"""
from dataclasses import dataclass
from decimal import Decimal, localcontext

from forecast_grid import HORIZONS, THRESHOLDS_BPS


@dataclass(frozen=True)
class Opportunity:
    signal_at: int
    entry_at: int
    exit_at: int
    side: int
    origin_price: Decimal
    entry_price: Decimal
    exit_price: Decimal
    size: Decimal
    model_levels: tuple[Decimal, ...]
    statistical_levels: tuple[Decimal, ...]


def _positive(price):
    return isinstance(price, Decimal) and price.is_finite() and price > 0


def _validate_opportunities(rows):
    if not rows:
        raise ValueError("empty diagnostic ledger")
    prev = None
    for o in rows:
        if (not isinstance(o, Opportunity) or any(type(x) is not int for x in
            (o.signal_at, o.entry_at, o.exit_at, o.side)) or o.side not in (-1, 1)
            or not o.signal_at < o.entry_at < o.exit_at
            or (prev is not None and o.signal_at < prev)):
            raise ValueError("opportunities must be ordered and non-overlapping")
        if (type(o.model_levels) is not tuple or type(o.statistical_levels) is not tuple
            or len(o.model_levels) != len(HORIZONS) or len(o.statistical_levels) != len(HORIZONS)
            or not all(map(_positive, (o.origin_price, o.entry_price, o.exit_price,
                                       o.size, *o.model_levels, *o.statistical_levels)))):
            raise ValueError("invalid prices, quantity or forecast coverage")
        prev = o.exit_at


def _fills(o, slip, fee):
    entry = o.entry_price * (1 + o.side * slip)
    exit_price = o.exit_price * (1 - o.side * slip)
    commission = (entry + exit_price) * o.size * fee
    pnl = o.side * (exit_price-entry) * o.size-commission
    return entry, exit_price, commission, pnl


def _equity_curve(rows, fills, initial_capital, selected, forecasts=None):
    balance = peak = initial_capital
    drawdown = missed_gains = avoided_losses = Decimal(0)
    equity, decisions = [], []
    for i, (o, take, values) in enumerate(zip(rows, selected, fills)):
        entry, exit_price, fee, pnl = values
        if take:
            balance += pnl
        elif pnl > 0:
            missed_gains += pnl
        elif pnl < 0:
            avoided_losses -= pnl
        peak = max(peak, balance)
        drawdown = max(drawdown, (peak-balance)/peak)
        equity.append(str(balance))
        decisions.append({"signal_at": o.signal_at, "entry_at": o.entry_at, "exit_at": o.exit_at,
                          "side": o.side, "size": str(o.size), "filled": take,
                          "matched_entry_price": str(entry), "matched_exit_price": str(exit_price),
                          "matched_commission": str(fee), "net_if_taken": str(pnl),
                          "signed_forecast_bps": str(forecasts[i]) if forecasts is not None else None})
    return {"trades": sum(selected), "skipped": len(rows)-sum(selected),
            "pnl": str(balance-initial_capital), "max_drawdown_fraction": str(drawdown),
            "missed_gains": str(missed_gains), "avoided_losses": str(avoided_losses),
            "equity": equity, "decisions": decisions}


def run_synthetic_pnl_grid(opportunities, *, capital=Decimal("10000"),
                           commission_bps=5, slippage_bps=4):
    """Reuse frozen forecasts/fills across thresholds; risk is fixed not compounded.

    Comparison is conditional on the given nonoverlapping synthetic ledger. The
    caller is responsible for provenance of its in-memory input objects. This
    code reads no data source and does not establish holdout independence.
    """
    rows = tuple(opportunities)
    _validate_opportunities(rows)
    if not _positive(capital) or not all(type(x) is int and 0 <= x < 10000
                                        for x in (commission_bps, slippage_bps)):
        raise ValueError("invalid capital or cost settings")
    with localcontext() as ctx:
        ctx.prec = 34
        fee, slip = Decimal(commission_bps)/10000, Decimal(slippage_bps)/10000
        fills = tuple(_fills(o, slip, fee) for o in rows)
        cash_floor = max(o.size * max(o.entry_price, entry) + charge
                         for o, (entry, _, charge, _) in zip(rows, fills))
        if capital + sum(min(Decimal(0), pnl) for _, _, _, pnl in fills) < cash_floor:
            raise ValueError("diagnostic size not fundable even under fixed cash reserve")
        cells = []
        all_moves = {}
        for lead in HORIZONS:
            heads = {
                "candidate": tuple(o.model_levels[lead-1] for o in rows),
                "persistence": tuple(o.origin_price for o in rows),
                "statistical": tuple(o.statistical_levels[lead-1] for o in rows),
            }
            all_moves[lead] = {
                name: tuple(o.side*(level-o.origin_price)/o.origin_price*10000
                            for o, level in zip(rows, estimates))
                for name, estimates in heads.items()
            }
            for threshold in THRESHOLDS_BPS:
                cells.append({"horizon": lead, "threshold_bps": threshold,
                              "models": {name:_equity_curve(rows, fills, capital,
                                         tuple(v >= threshold for v in moves), moves)
                                         for name, moves in all_moves[lead].items()}})
        return {"mode": "synthetic_diagnostic_only", "trade_evidence": False,
                "initial_capital": str(capital), "commission_bps": commission_bps,
                "slippage_bps": slippage_bps, "horizons": HORIZONS,
                "thresholds_bps": THRESHOLDS_BPS, "cells": cells,
                "unfiltered": _equity_curve(rows, fills, capital, (True,)*len(rows))}
