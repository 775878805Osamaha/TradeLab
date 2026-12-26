"""Read-only projection for the persisted Desk journey; never execution authority."""
from decimal import Decimal, InvalidOperation
import re

_SCHEMA = "tradelab.quant.desk-research-analytics.v1"
_ARMS = ("zero", "single", "multi")
_NUMBERS = ("net_profit", "open_profit", "equity", "max_drawdown")
_COUNTS = ("bars", "fills", "closed_trades")
_UNAVAILABLE = {
    "equity_curve": "not_recorded_in_ablation_receipt",
    "drawdown_curve": "not_recorded_in_ablation_receipt",
    "sharpe_ratio": "requires_unsampled_equity_returns",
    "sortino_ratio": "requires_unsampled_equity_returns",
    "profit_factor": "requires_complete_closed_trade_ledger",
    "expectancy": "requires_complete_closed_trade_ledger",
    "actual_trading_costs": "requires_complete_fill_fee_ledger",
    "walk_forward": "one_forward_window_only",
    "monte_carlo": "not_performed",
}
_NON_AUTHORITY = ("qualification", "holdout_read", "paper_eligible",
                  "execution_allowed", "live_order_authority")


def _digest(value):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9a-f]{64}", value):
        raise ValueError("invalid persisted comparison digest")
    return value


def _quote_value(value):
    if (not isinstance(value, str) or len(value) > 100 or
            not re.fullmatch(r"-?[0-9]+(?:\.[0-9]+)?", value)):
        raise ValueError("invalid persisted quote-currency amount")
    try:
        if not Decimal(value).is_finite():
            raise ValueError("invalid persisted quote-currency amount")
    except InvalidOperation:
        raise ValueError("invalid persisted quote-currency amount") from None
    return value


def _count(value):
    if type(value) is not int or not 0 <= value <= 2_147_483_647:
        raise ValueError("invalid persisted comparison count")
    return value


def _range(value):
    if not isinstance(value, list) or len(value) != 2:
        raise ValueError("invalid comparison row range")
    start, end = map(_count, value)
    if end <= start:
        raise ValueError("empty comparison row range")
    return [start, end]


def project(journey):
    """Project verified Desk receipts for UI. No engine or dependency is invoked."""
    if (type(journey) is not dict or any(journey.get(key) is not False
                                       for key in _NON_AUTHORITY)):
        raise ValueError("explicitly non-executable journey required")
    out = {
        "schema": _SCHEMA, "status": "pending", "authoritative_execution": False,
        "scope": "one_binance_spot_development_split",
        "engine_status": {"pine": "pending", "quantstats": "not_run",
                          "vectorbt": "not_run", "freqtrade": "not_run"},
        "unavailable": dict(_UNAVAILABLE), "forward": [],
    }
    comparison = journey.get("comparison")
    if comparison is None:
        if journey.get("state") == "complete":
            raise ValueError("complete journey lacks its comparison receipt")
        return out
    context = journey["session"]["context"]
    if (journey.get("state") != "complete" or
            comparison.get("schema") != "tradelab.quant.desk-agent-ablation.v1" or
            comparison.get("role_model") != "deterministic_training_policies_not_language_agents" or
            any(comparison.get(k) is not False for k in
                (*_NON_AUTHORITY, "external_model_used", "registered_strategy_executed",
                 "cross_engine_parity")) or
            comparison.get("engine_count") != 1 or
            comparison["experiment_sha256"] != context["experiment_sha256"] or
            comparison["development_data_sha256"] != context["data_sha256"]):
        raise ValueError("persisted comparison is outside the projected research scope")
    train = _range(comparison["train_range"])
    embargo = _range(comparison["embargo_range"])
    forward = _range(comparison["forward_range"])
    if train[0] != 0 or train[1] != embargo[0] or embargo[1] != forward[0]:
        raise ValueError("overlapping or ambiguous comparison ranges")
    if set(comparison["forward"]) != set(_ARMS):
        raise ValueError("incomplete forward comparison arms")
    tape = None
    for arm in _ARMS:
        metrics = comparison["forward"][arm]
        observed = _digest(metrics["market_tape_sha256"])
        if tape is not None and observed != tape:
            raise ValueError("comparison arms use different market tapes")
        tape = observed
        counts = {k: _count(metrics[k]) for k in _COUNTS}
        if counts["bars"] != forward[1] - forward[0]:
            raise ValueError("comparison row count differs from the frozen range")
        out["forward"].append({
            "arm": arm, "window": (None if metrics["window"] is None
                                     else _count(metrics["window"])), **counts,
            **{k: _quote_value(metrics[k]) for k in _NUMBERS},
        })
    terms = comparison["terms"]
    out.update(
        status="available", comparison_sha256=_digest(journey["comparison_sha256"]),
        market_tape_sha256=tape, role_model=comparison["role_model"],
        train_range=train, embargo_range=embargo, forward_range=forward,
        forward_start_ms=comparison["forward_start_ms"],
        forward_end_ms=comparison["forward_end_ms"],
        conditions={
            "initial_capital": _quote_value(terms["initial_capital"]),
            "commission_pct_per_fill": _quote_value(terms["commission_pct_per_fill"]),
            "slippage_ticks": _count(terms["slippage_ticks"]),
            "units": _quote_value(terms["units"]),
            "execution": terms["execution"], "end": terms["end"],
        },
    )
    out["engine_status"]["pine"] = "executed"
    return out
