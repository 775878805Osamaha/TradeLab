"""Owner-local Pine ablation with frozen, single and multi-role research policies."""
import argparse
from dataclasses import dataclass
from decimal import Decimal
from hashlib import sha256
from pathlib import Path
import sqlite3
from time import monotonic

from experiment_identity import load_verified_record
from history_engine.backtest import BacktestError, BacktestScope, bounded_history_pages, run_backtest
from intent_backtest import _engine_hash, _ms, _rows
from market_data import FRAMES
from pine_frontend import PineError
from pipeline import canonical
from quant_desk_evidence import _open_existing
from research_worker_lease import ResearchWorkerBusy, own_research_worker

_MAX_ROWS = 2400
_MIN_ROWS = 400
_EMBARGO = 5
_WINDOWS = (8, 16, 32)
_BASELINE = 16
_MAX_TRAIN_DRAWDOWN = Decimal("100")
_SOURCE = '''//@version=6
strategy("TradeLab development ablation", initial_capital=10000, commission_type=strategy.commission.percent, commission_value=0.1, slippage=1, process_orders_on_close=false, pyramiding=0)
window = input.int(16, "Window")
enabled = input.bool(true, "Active")
average = ta.ema(close, window)
if enabled and bar_index >= window
    if close > average and strategy.position_size == 0
        strategy.entry("L", strategy.long, qty=1)
    if close < average and strategy.position_size > 0
        strategy.close("L")
'''
_TERMS = {
    "initial_capital": "10000", "commission_pct_per_fill": "0.1",
    "slippage_ticks": 1, "units": "1", "pyramiding": 0,
    "execution": "next available bar open", "end": "marked open; not forcibly closed",
}


@dataclass(frozen=True, slots=True)
class TrainingEvidence:
    window: int
    net: Decimal
    drawdown: Decimal
    trades: int


def _hash(raw):
    return sha256(raw.encode("utf-8")).hexdigest()


def _decision(rows):
    """Policies operate on training summaries only and never receive forward rows."""
    if tuple(r.window for r in rows) != _WINDOWS:
        raise ValueError("unexpected fixed catalog")
    traded = [r for r in rows if r.trades > 0]
    single = max(traded, key=lambda r: (r.net, -r.window), default=None)
    eligible = [r for r in traded if r.drawdown <= _MAX_TRAIN_DRAWDOWN]
    # Two deterministic opinions with different objectives; retain both even
    # where a third, independent veto rules out the highest-ranked candidate.
    risk_rank = min(traded, key=lambda r: (r.drawdown, -r.net, r.window), default=None)
    pnl_order = sorted(eligible, key=lambda r: (-r.net, r.window))
    dd_order = sorted(eligible, key=lambda r: (r.drawdown, -r.net, r.window))
    ensemble = min(eligible, key=lambda r: (pnl_order.index(r) + dd_order.index(r),
                                            -r.net, r.window), default=None)
    return {
        "single_nomination": single.window if single else None,
        "lowest_drawdown_nomination": risk_rank.window if risk_rank else None,
        "conflict": single is not None and risk_rank is not None and single != risk_rank,
        "vetoed": [
            {"window": r.window, "reason": "no_train_closes" if not r.trades else
             "training_drawdown_above_cap"} for r in rows if r not in eligible
        ],
        "multi_selection": ensemble.window if ensemble else None,
    }


def _performance(result):
    return {
        "bars": result.bars, "fills": result.fills, "closed_trades": result.closed_trades,
        "net_profit": format(result.final_net_profit, "f"),
        "open_profit": format(result.final_open_profit, "f"),
        "equity": format(result.final_equity, "f"),
        "max_drawdown": format(result.max_drawdown, "f"),
        "market_tape_sha256": result.market_sha256,
        "inputs_sha256": result.input_sha256,
        "execution_sha256": result.strategy_sha256,
    }


def compare_development(root, identifier, *, timeout_seconds=20, cancelled=None):
    """Return one digest-bound, non-executable development-only comparison."""
    if type(timeout_seconds) not in (int, float) or not 0 < timeout_seconds <= 30:
        raise ValueError("invalid comparison deadline")
    with _open_existing(root) as lab, own_research_worker(lab):
        intent, dataset = load_verified_record(lab, identifier)
        return _compare(intent, dataset, deadline=monotonic() + timeout_seconds, cancelled=cancelled)


def _compare(intent, dataset, *, deadline, cancelled=None):
    meta = dataset.receipt
    n = len(dataset.bars)
    if (meta["provider"] != "binance" or meta.get("scope", {}).get("market") != "spot"
            or meta["price_basis"] != "last_trade" or not _MIN_ROWS <= n <= _MAX_ROWS):
        raise ValueError("bounded audited Binance Spot development data required")
    if meta.get("tick_size") is None:
        raise ValueError("explicit audited tick size required for slippage")
    split = n * 3 // 5
    prefix, forward = dataset.bars[:split], dataset.bars[split + _EMBARGO:]
    if any(a.close_time != b.time for a, b in zip(dataset.bars, dataset.bars[1:])):
        raise ValueError("comparison requires one gap-free tape")

    def evaluate(window, bars):
        cutoff = _ms(bars[-1].close_time)
        scope = BacktestScope("binance", meta["symbol"], FRAMES[meta["timeframe"]] * 1000,
                             _ms(bars[0].time), cutoff, cutoff, _MAX_ROWS, meta["tick_size"])
        actual = run_backtest(
            _SOURCE, scope, bounded_history_pages(_rows(bars), _MAX_ROWS),
            inputs={"Window": window if window is not None else _BASELINE,
                    "Active": window is not None},
            cancelled=lambda: (cancelled is not None and cancelled()) or monotonic() >= deadline,
            compact_ledger=True,
        )
        if actual.bars != len(bars) or actual.source_sha256 != _hash(_SOURCE):
            raise ValueError("engine receipt does not match pinned comparison")
        return actual

    train = {window: evaluate(window, prefix) for window in _WINDOWS}
    selection = _decision(tuple(
        TrainingEvidence(window, row.final_net_profit, row.max_drawdown, row.closed_trades)
        for window, row in train.items()
    ))
    arms = {"zero": _BASELINE, "single": selection["single_nomination"],
            "multi": selection["multi_selection"]}
    forward_cache = {window: evaluate(window, forward) for window in dict.fromkeys(arms.values())}
    if len({row.market_sha256 for row in forward_cache.values()}) != 1:
        raise ValueError("forward evidence disagrees on the market tape")
    out = {
        "schema": "tradelab.quant.desk-agent-ablation.v1",
        "scope": "owner_local_development_comparison_only",
        "experiment_sha256": intent["experiment_sha256"],
        "development_data_sha256": intent["development_data_sha256"],
        "source_sha256": _hash(_SOURCE), "comparison_module_sha256": sha256(
            Path(__file__).read_bytes()).hexdigest(),
        "pine_engine_sha256": _engine_hash(), "terms": _TERMS,
        "symbol": meta["symbol"], "timeframe": meta["timeframe"], "tick_size": meta["tick_size"],
        "train_range": [0, split], "embargo_range": [split, split + _EMBARGO],
        "forward_range": [split + _EMBARGO, n],
        "range_semantics": "half_open_zero_based_development_rows",
        "train_cutoff_ms": _ms(prefix[-1].close_time),
        "forward_start_ms": _ms(forward[0].time), "forward_end_ms": _ms(forward[-1].close_time),
        "training": {str(window): _performance(row) for window, row in train.items()},
        "decision": dict(selection, training_drawdown_cap=str(_MAX_TRAIN_DRAWDOWN)),
        "forward": {name: {"window": window, **_performance(forward_cache[window])}
                    for name, window in arms.items()},
        "engine_count": 1,
        "role_model": "deterministic_training_policies_not_language_agents",
        "external_model_used": False, "registered_strategy_executed": False,
        "cross_engine_parity": False, "qualification": False, "holdout_read": False,
        "paper_eligible": False, "execution_allowed": False, "live_order_authority": False,
    }
    payload = canonical(out)
    return {"body": payload, "sha256": _hash(payload)}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    parser.add_argument("development_intent_sha256")
    args = parser.parse_args(argv)
    try:
        result = compare_development(args.root, args.development_intent_sha256)
    except ResearchWorkerBusy:
        parser.exit(2, "local research worker busy\n")
    except (OSError, ValueError, KeyError, sqlite3.Error, BacktestError, PineError):
        parser.error("local development comparison could not be verified")
    print(canonical(result))


if __name__ == "__main__":
    main()
