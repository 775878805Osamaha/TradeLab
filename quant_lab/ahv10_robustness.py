"""Research-only diagnostics for a complete AHV10 acceptance replay.

Uses the existing Pine replay evidence; never changes order fills, sizing,
margin, or execution. A frozen-ledger cost stress is NOT a cost-aware rerun.
"""
from collections import defaultdict
from decimal import Decimal, InvalidOperation
from math import isfinite
from random import Random
import re

D = Decimal
MAX_BARS = 100_000
MAX_WORK = 25_000_000
BLOCKED = dict(qualification=False, paper_eligible=False,
               execution_allowed=False, live_order_authority=False,
               holdout_read=False)


def _decimal(value, *, minimum=None):
    if isinstance(value, bool) or not isinstance(value, (str, int, float, Decimal)):
        raise ValueError("invalid decimal")
    try:
        if len(str(value)) > 96:
            raise ValueError("decimal too long")
        out = D(str(value))
        if not out.is_finite() or (out and abs(out.adjusted()) > 18):
            raise ValueError("nonfinite or out-of-range decimal")
        if minimum is not None and out < minimum:
            raise ValueError("decimal below minimum")
        return out
    except InvalidOperation as exc:
        raise ValueError("invalid decimal") from exc


def _time(value):
    if type(value) is not int or not 0 <= value < 2**63:
        raise ValueError("invalid UTC millisecond time")
    return value


def _money(value):
    return format(value, "f")


def _curve(equity, capital):
    peak = capital
    dd = D(0)
    pct = D(0)
    for value in equity:
        peak = max(peak, value)
        dd = max(dd, peak - value)
        pct = max(pct, (peak - value) / peak * 100)
    return dict(final_equity=_money(equity[-1]), pnl=_money(equity[-1]-capital),
                return_pct=_money((equity[-1]/capital-1)*100),
                max_drawdown=_money(dd), max_drawdown_pct=_money(pct))


def analyze_frozen_replay(report, *, expected_source_sha256, initial_capital,
                          point_value, commission_bps, full_spread_bps,
                          slippage_bps, carry_cost_by_bar, cancelled=lambda: False):
    """Apply declared hypothetical incremental costs at each recorded fill.

    'carry_cost_by_bar' must explicitly be a mapping of signed quote currency
    costs (positive charge, negative credit; {} declares none). It may contain
    confirmed funding, borrow and overnight charges. No missing charge is
    inferred. Actual historical fills and margin events remain unchanged.
    """
    if (not isinstance(expected_source_sha256, str)
            or not re.fullmatch(r"[0-9a-f]{64}", expected_source_sha256)
            or report.get("source_sha256") != expected_source_sha256
            or report.get("mode") != "original"):
        raise ValueError("original source identity required")
    cap = _decimal(initial_capital, minimum=D("0.000000000001"))
    point = _decimal(point_value, minimum=D("0.000000000001"))
    rates = tuple(_decimal(x, minimum=D(0)) for x in
                  (commission_bps, full_spread_bps, slippage_bps))
    if any(x > 10_000 for x in rates):
        raise ValueError("invalid basis-point cost")
    states, fills, closes = report["state"], report["fills"], report["closes"]
    if (type(report.get("bars")) is not int or not 1 <= report["bars"] <= MAX_BARS
            or len(states) != report["bars"] or len(fills) > MAX_BARS*8
            or len(closes) > MAX_BARS*8):
        raise ValueError("complete bounded replay required")
    if type(carry_cost_by_bar) is not dict:
        raise ValueError("explicit carry-cost schedule required")
    times, equity = [], []
    previous_end = -1
    for row in states:
        if cancelled():
            raise ValueError("research cancelled")
        start, end = _time(row["time"]), _time(row["time_close"])
        if not previous_end <= start < end:
            raise ValueError("overlapping or unordered bars")
        previous_end = end
        times.append(start)
        post = row["post_fill"]
        e = _decimal(post["equity"])
        if e != cap + _decimal(post["netprofit"]) + _decimal(post["openprofit"]):
            raise ValueError("equity reconciliation failed")
        equity.append(e)
    if states[-1]["post_fill"]["count"] != len(closes):
        raise ValueError("incomplete closed trade ledger")
    if sum((_decimal(x["net_profit"]) for x in closes), D(0)) != _decimal(
            states[-1]["post_fill"]["netprofit"]):
        raise ValueError("closed P&L reconciliation failed")
    known_times = set(times)
    added = defaultdict(lambda: D(0))
    totals = dict(commission=D(0), spread=D(0), slippage=D(0), carry=D(0))
    for fill in fills:
        if cancelled():
            raise ValueError("research cancelled")
        t = _time(fill["filled_time"])
        idx = fill["filled_bar"]
        if type(idx) is not int or not 0 <= idx < len(times) or times[idx] != t:
            raise ValueError("fill outside recorded replay")
        if _decimal(fill["fee"]) != 0:
            raise ValueError("nonzero baseline fees require separately reconciled cost attribution")
        notional = (_decimal(fill["price"], minimum=D("0.000000000001")) *
                    _decimal(fill["quantity"], minimum=D("0.000000000001")) * point)
        charges = (notional*rates[0]/10_000, notional*rates[1]/20_000,
                   notional*rates[2]/10_000)
        for name, charge in zip(("commission", "spread", "slippage"), charges, strict=True):
            totals[name] += charge
            added[t] += charge
    for t, cost in carry_cost_by_bar.items():
        if _time(t) not in known_times:
            raise ValueError("carry cost outside recorded replay")
        cost = _decimal(cost)
        totals["carry"] += cost
        added[t] += cost
    accumulated = D(0)
    stressed = []
    for t, e in zip(times, equity, strict=True):
        accumulated += added[t]
        stressed.append(e-accumulated)
    if accumulated != sum(totals.values(), D(0)):
        # Decimal roundoff can accumulate on very long irregular tapes.
        if abs(accumulated-sum(totals.values(), D(0))) > D("0.00000001"):
            raise ValueError("cost reconciliation failed")
    result = dict(schema="tradelab.quant.ahv10-frozen-stress.v1",
                  source_sha256=expected_source_sha256, bar_count=len(times),
                  scope="historical_frozen_fills_not_cost_aware_execution",
                  initial_capital=_money(cap), source_margin_events=len(report["margin"]),
                  stressed_margin_events=None, fill_count=len(fills),
                  input_cost_bps=dict(commission=_money(rates[0]),
                                      full_spread=_money(rates[1]),
                                      slippage=_money(rates[2])),
                  costs={k:_money(v) for k,v in totals.items()},
                  cost_total=_money(accumulated), baseline=_curve(equity,cap),
                  frozen_cost_stress=_curve(stressed,cap),
                  unavailable=["cost_aware_position_sizing", "cost_aware_margin",
                               "true_walk_forward", "independent_holdout"], **BLOCKED)
    return result, tuple(stressed)


def _percentile(values, q):
    rows = sorted(values)
    index = (len(rows)-1)*q
    lower = int(index)
    return rows[lower] + (rows[min(lower+1,len(rows)-1)]-rows[lower])*(index-lower)


def block_bootstrap(equity, *, initial_capital, paths, block_bars, seed,
                    cancelled=lambda: False):
    """Seeded moving-block bootstrap of observed bar-close equity returns.

    Does not rerun strategy or model fills, liquidation, funding or market paths.
    The result is conditional on this historical sequence, not a forecast.
    """
    if not 20 <= len(equity) <= MAX_BARS:
        raise ValueError("bootstrap requires at least 20 complete bar returns")
    if (type(paths) is not int or not 100 <= paths <= 10_000
            or type(block_bars) is not int or not 2 <= block_bars <= len(equity)//2
            or type(seed) is not int or not 0 <= seed < 2**63
            or paths*len(equity) > MAX_WORK):
        raise ValueError("invalid bootstrap resource budget")
    cap = float(_decimal(initial_capital, minimum=D("0.000000000001")))
    returns, prior = [], cap
    for value in equity:
        current = float(_decimal(value))
        if current <= 0:
            raise ValueError("bootstrap unavailable after nonpositive equity")
        r = current/prior-1
        if not isfinite(r):
            raise ValueError("nonfinite return")
        returns.append(r)
        prior = current
    rng = Random(seed)
    end_returns, drawdowns = [], []
    n = len(returns)
    for _ in range(paths):
        if cancelled():
            raise ValueError("research cancelled")
        wealth = peak = 1.0
        max_dd = 0.0
        remaining = n
        while remaining:
            start = rng.randrange(n-block_bars+1)
            take = min(remaining, block_bars)
            for r in returns[start:start+take]:
                wealth *= 1+r
                if not isfinite(wealth):
                    raise ValueError("bootstrap numeric overflow")
                peak = max(peak, wealth)
                max_dd = max(max_dd, 1-wealth/peak)
            remaining -= take
        end_returns.append((wealth-1)*100)
        drawdowns.append(max_dd*100)
    return dict(schema="tradelab.quant.ahv10-block-bootstrap.v1",
                scope="conditional_historical_bar_return_resampling_not_forecast",
                paths=paths, block_bars=block_bars, seed=seed, observed_bars=n,
                return_pct={f"p{int(q*100)}":_percentile(end_returns,q) for q in (.05,.5,.95)},
                max_drawdown_pct={f"p{int(q*100)}":_percentile(drawdowns,q) for q in (.05,.5,.95)},
                fraction_paths_with_loss=sum(x<0 for x in end_returns)/paths,
                **BLOCKED)


def walk_forward_plan(*, development_bars, train_bars, validation_bars,
                      embargo_bars, rolling=True):
    """Plan strictly chronological development folds; does not execute Pine.

    All window ends are exclusive. The caller must establish warm-up,
    position-boundary and declared lookback/holding-period adequacy.
    """
    if (any(type(x) is not int for x in (development_bars,train_bars,
                                        validation_bars,embargo_bars))
            or not 1 <= development_bars <= MAX_BARS
            or min(train_bars,validation_bars,embargo_bars) < 1
            or type(rolling) is not bool):
        raise ValueError("invalid walk-forward plan")
    folds = []
    end_train = train_bars
    while end_train+embargo_bars+validation_bars <= development_bars:
        begin_validation = end_train+embargo_bars
        end_validation = begin_validation+validation_bars
        folds.append(dict(train=[end_train-train_bars if rolling else 0,end_train],
                          embargo=[end_train,begin_validation],
                          validation=[begin_validation,end_validation]))
        end_train += validation_bars
        if len(folds)>128:
            raise ValueError("fold budget exceeded")
    if len(folds)<2:
        raise ValueError("at least two full validation folds required")
    return dict(schema="tradelab.quant.ahv10-walkforward-plan.v1",
                state="planned_not_executed", mode="rolling" if rolling else "anchored",
                development_bars=development_bars, folds=folds,
                **BLOCKED)


def run_pinned_acceptance_diagnostic(fixture_dir, source, *, commission_bps,
                                     full_spread_bps, slippage_bps,
                                     carry_cost_by_bar, paths, block_bars, seed):
    """Reuse the verified private AHV10 replay (historic 1h evidence, NOT 3m).

    Never write source or receipts to Git. This opt-in backend entry point
    requires the original acceptance fixtures; it is not a mobile bridge.
    """
    from ahv10_acceptance import PIN, PROPERTIES, run
    report = run(fixture_dir, source, "original")
    result, curve = analyze_frozen_replay(
        report, expected_source_sha256=PIN["source"],
        initial_capital=PROPERTIES["Initial capital"],
        point_value=PROPERTIES["Point value"], commission_bps=commission_bps,
        full_spread_bps=full_spread_bps, slippage_bps=slippage_bps,
        carry_cost_by_bar=carry_cost_by_bar)
    return dict(stress=result, monte_carlo=block_bootstrap(
        curve, initial_capital=PROPERTIES["Initial capital"],
        paths=paths, block_bars=block_bars, seed=seed),
        evidence_scope="pinned_historical_1h_acceptance_not_current_3m",
        **BLOCKED)
