"""Purged portfolio walk-forward diagnostics on public Binance development bars only."""
from __future__ import annotations

from dataclasses import asdict, dataclass
from datetime import datetime, timedelta, timezone
from itertools import product
from hashlib import sha256
from math import fsum, isfinite, log1p, prod
from pathlib import Path
from random import Random
from statistics import median
from tempfile import TemporaryDirectory
from time import perf_counter
import argparse
import json

from lab import POLICY, acceptable, score, simulate
from long_binance_research import MARKETS, MONTHS, _audited_write, _manifest, _month_bounds, read_checked_zip
from research_families import FAMILIES, catalog, positions


FRAME = "1h"
COSTS = (1., 2., 4.)
FOLDS = 4
BLOCKS = (24, 72, 168)
BOOTSTRAP_SEED = 14301
RESAMPLES = 4095
# Fixed catalog causal lookback plus one next-open handoff. Extra slack protects
# independent train liquidation and evaluation warmup state boundaries.
GAP = 48
SYNCHRONIZED_MARKETS = tuple(MARKETS)


def digest(payload):
    return sha256(json.dumps(payload, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()).hexdigest()


@dataclass(frozen=True)
class Fold:
    train_stop: int
    test_start: int
    test_stop: int


def plan_folds(count):
    """All bounds are half-open and the ignored gap never contributes returns."""
    if type(count) is not int or count < 480:
        raise ValueError("walk-forward requires at least 480 development bars")
    mid = count // 2
    folds = tuple(Fold(mid + i*(count-mid)//FOLDS-GAP,
                       mid + i*(count-mid)//FOLDS,
                       mid + (i+1)*(count-mid)//FOLDS) for i in range(FOLDS))
    if folds[0].train_stop < 150:
        raise ValueError("insufficient training prefix")
    return folds


def load_public_development(archives):
    """Official public zipped source checked in full; only first 80% parsed to Dataset."""
    result = {}
    lineage = {}
    start, _ = _month_bounds(MONTHS[0])
    _, stop = _month_bounds(MONTHS[-1])
    total = int((stop-start).total_seconds()/3600)
    quota = total * 4 // 5
    with TemporaryDirectory(prefix="omx-wf-stage12-") as tmp:
        for symbol in SYNCHRONIZED_MARKETS:
            selected = []
            receipts = []
            for month in MONTHS:
                label = f"{symbol}-{FRAME}-{month}"
                content, h = read_checked_zip(archives, label)
                rows = content.splitlines(keepends=True)
                a, b = _month_bounds(month)
                expected = int((b-a).total_seconds()/3600)
                if len(rows) != expected:
                    raise ValueError(f"public archive row-count mismatch: {label}")
                take = min(expected, quota-len(selected))
                selected += rows[:take]
                receipts.append({"month":month, "archive_sha256":h,"source_rows":expected,"evaluated_prefix_rows":take})
            if len(selected) != quota:
                raise ValueError("public development slice size mismatch")
            source = b"".join(selected)
            spec = _manifest(symbol, FRAME, source, datetime.now(timezone.utc).isoformat())
            dataset = _audited_write(Path(tmp), symbol, source, spec)
            bars = dataset.bars
            if bars[0].time != start or int((bars[-1].close_time-start).total_seconds()/3600) != quota:
                raise ValueError("public development start/end mismatch")
            result[symbol] = bars
            lineage[symbol] = {"source": receipts, "development_sha256":dataset.receipt["sha256"],
                               "source_bars":total,"development_bars":quota,"excluded_public_rows":total-quota}
    return result, lineage


def apply_heldforward(history, train_choice, cost):
    """Warm signal state on earlier bars, but start evaluation funds flat."""
    bars, start, stop = history
    cached = positions(bars[:stop], train_choice)
    # Pre-OOS candle's target is observable at the first OOS open. Include that
    # preceding candle strictly as an inert shim so the simulator can consume
    # the first next-open signal; drop its unchanged equity from OOS results.
    test_bars = bars[start-1:stop]
    m = simulate(test_bars, train_choice, cost, capture=True, targets=cached[start-1:stop])
    if m["equity"][0] != 1 or m["events"] and m["events"][0]["at"] < bars[start].time.isoformat():
        raise AssertionError("unexpected pre-evaluation transaction")
    return m["equity"][1:], {k:m[k] for k in ("trades","transaction_costs","return","max_drawdown","profit_factor","max_monthly_trades","daily_halts")}


def family_candidates():
    grouped = {name:[] for name in FAMILIES}
    for idea in catalog():
        grouped[idea.family].append(idea)
    return grouped


def neighbor_indices(idea, entries):
    """Differ in one parameter by one predeclared discrete step."""
    key = ("lookback","persistence","threshold")
    axes = [sorted({getattr(i,k) for i in entries}) for k in key]
    coord = [a.index(getattr(idea,k)) for a,k in zip(axes,key)]
    return tuple(i for i,v in enumerate(entries)
                 if sum(abs(a.index(getattr(v,k)) - c) for a,c,k in zip(axes,coord,key)) == 1)


def choose(prefix, menu):
    rows = [(i, simulate(prefix,v,targets=positions(prefix,v))) for i,v in enumerate(menu)]
    # Applicable existing gate is not modified. Retain rank-1 diagnostic
    # if nobody qualifies, explicitly non-approved; never silently drop it
    # from family-wise correction or assign it to production.
    eligible = [(i,m) for i,m in rows if acceptable(m)]
    ident, best = max(eligible or rows,key=lambda t:(score(t[1]),-t[0]))
    return ident, best, len(eligible)


def returns(equity):
    if not equity or any(not isfinite(x) or x <= 0 for x in equity):
        raise ValueError("invalid marked equity")
    return tuple(log1p(y/x-1) for x,y in zip((1.,*equity[:-1]),equity))


def block_pvalue(fold_returns, block_size, *, draws=RESAMPLES, seed=BOOTSTRAP_SEED):
    """One-sided sign randomization of complete chronological block sums.

    Do not let blocks span fold resets. Conditional null requires exchangeable
    signs of nonzero equal-duration block sums. This is exploratory; not a
    guarantee for nonstationary prices or correlated walk-forward selections.
    """
    if type(block_size) is not int or block_size <= 0 or type(draws) is not int or draws < 255:
        raise ValueError("invalid block-test configuration")
    complete = []
    tail = 0
    for seq in fold_returns:
        if any(not isfinite(x) for x in seq):
            raise ValueError("nonfinite log return")
        lim = len(seq)//block_size*block_size
        complete.extend(fsum(seq[i:i+block_size]) for i in range(0,lim,block_size))
        tail += len(seq)-lim
    active = [x for x in complete if abs(x)>1e-15]
    if len(active) < 8:
        return {"p":None,"blocks":len(complete),"nonzero_blocks":len(active),"omitted_tail":tail,
                "draws":0,"observed_log_sum":fsum(complete)}
    obs = fsum(active)
    # Small tests are exact. Monte Carlo p includes the observed assignment.
    if len(active) <= 12:
        total = 1 << len(active)
        hits = sum(fsum(v*s for v,s in zip(active,bit)) >= obs-1e-14
                   for bit in product((-1,1),repeat=len(active)))
        p = hits/total
        exact = True
    else:
        total = draws
        rng = Random(seed)
        hits = sum(fsum(v if rng.getrandbits(1) else -v for v in active) >= obs-1e-14
                   for _ in range(draws))
        p = (hits+1)/(draws+1)
        exact = False
    return {"p":p,"blocks":len(complete),"nonzero_blocks":len(active),"omitted_tail":tail,
            "draws":total,"exact":exact,"observed_log_sum":obs}


def holm(p_values):
    if any(p is not None and (not isfinite(p) or not 0 <= p <= 1) for p in p_values.values()):
        raise ValueError("invalid p-value")
    seq = sorted(p_values,key=lambda k:(1.0 if p_values[k] is None else p_values[k], k))
    output, high = {}, 0.
    for i,key in enumerate(seq):
        raw = p_values[key]
        high = max(high, min(1.,(len(seq)-i)*(1. if raw is None else raw)))
        output[key] = high if raw is not None else None
    return output


def equal_split(equity_sequences):
    """Each sleeve starts at one, then no in-fold rebalancing to target weights."""
    if not equity_sequences or len({len(x) for x in equity_sequences}) != 1:
        raise ValueError("equal-split sleeves need like-for-like grid")
    return tuple(fsum(x)/len(x) for x in zip(*equity_sequences))


def quote_compound(equities):
    return prod(x[-1] for x in equities)-1


def run(markets, lineage):
    time_started = perf_counter()
    names = SYNCHRONIZED_MARKETS
    if tuple(markets) != names:
        raise ValueError("market scope/order differs from predeclared family")
    grid = tuple(b.close_time for b in markets[names[0]])
    if any(t.tzinfo is None or t.utcoffset() != timedelta(0) for t in grid) or any(
            b-a != timedelta(hours=1) for a,b in zip(grid,grid[1:])):
        raise ValueError("close grid must be one-hour and UTC")
    if any(tuple(b.close_time for b in seq)!=grid for seq in markets.values()):
        raise ValueError("all market close grids must be synchronized")
    schedules=plan_folds(len(grid))
    group=family_candidates()
    ref={}
    by_market={}
    for name in names:
        bars = markets[name]
        for family,menu in group.items():
            key = f"{name}:{family}"
            by_market[key] = []
            ref[key] = {m:[] for m in COSTS}
            for fold in schedules:
                ident, training, available = choose(bars[:fold.train_stop],menu)
                idea = menu[ident]
                scenario = {}
                for cost in COSTS:
                    equity, stats=apply_heldforward((bars, fold.test_start, fold.test_stop),idea,cost)
                    scenario[str(cost)] = stats
                    ref[key][cost].append(equity)
                adjacent = [menu[x] for x in neighbor_indices(idea, menu)]
                neighbor_net = [apply_heldforward((bars,fold.test_start,fold.test_stop),idea_n,2.)[1]["return"]
                                for idea_n in adjacent]
                baseline = scenario["2.0"]["return"]
                by_market[key].append({"chosen":asdict(idea),"chosen_catalog_index":ident,
                    "train_eligible":available,"train_gate_passed":bool(available),
                    "train_return":training["return"],"train_last_close":grid[fold.train_stop-1].isoformat(),
                    "test_first_close":grid[fold.test_start].isoformat(),"test_last_close":grid[fold.test_stop-1].isoformat(),
                    "scenarios":scenario,"adjacent_parameter_count":len(adjacent),
                    "adjacent_positive_at_2x":sum(x>0 for x in neighbor_net),
                    "adjacent_median_at_2x":median(neighbor_net),"chosen_vs_adjacent_median_at_2x":baseline-median(neighbor_net)})
    market_lookup = dict(ref)
    for family in FAMILIES:
        market_lookup[f"equal_split:{family}"] = {
            cost:[equal_split([ref[f"{name}:{family}"][cost][i] for name in names])
                  for i in range(FOLDS)] for cost in COSTS}
    reports={}
    for label,sleeve in market_lookup.items():
        # 2x and 72 bars are fixed primary before examining metrics, remaining
        # block sizes and cost stresses are descriptive sensitivity only.
        xs=[returns(seq) for seq in sleeve[2.]]
        reports[label] = {"compounded_return":{str(c):quote_compound(seq) for c,seq in sleeve.items()},
            "fold_positive_at_2x":sum(e[-1]>1 for e in sleeve[2.]),
            "sign_sensitivity":{str(n):block_pvalue(xs,n) for n in BLOCKS}}
    adjustments=holm({k:v["sign_sensitivity"]["72"]["p"] for k,v in reports.items()})
    for key,row in reports.items():
        row["primary_holm_adjusted_p"] = adjustments[key]
    said = dict(schema=1,source_lineage=lineage,scope="development-only public Binance Spot", folds=[asdict(f) for f in schedules],
                development_grid=dict(bars=len(grid),first=grid[0].isoformat(),last=grid[-1].isoformat()),
                purge_bars=GAP,family_variant_count={k:len(v) for k,v in group.items()},
                fold_market_diagnostics=by_market,sleeves=reports,primary_tests=len(reports),
                acceptance_policy_unchanged=True,trade_permitted=False,holdout_read=False,
                portfolio_note="synthetic equal sleeve split at each fold start; no intra-fold rebalancing")
    return dict(said, result_sha256=digest(said),wall_seconds=perf_counter()-time_started)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("public_archives", type=Path)
    args=p.parse_args()
    data, lineage=load_public_development(args.public_archives)
    print(json.dumps(run(data,lineage),indent=2,sort_keys=True,allow_nan=False))


if __name__=="__main__":
    main()
