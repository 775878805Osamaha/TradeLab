"""Private, offline and optional VectorBT training screen and bounded execution comparison.

VectorBT is separately installed for private evaluation, not a production
dependency. The halt model is historical only; it never admits candidates or
replaces the operational risk gate.
"""
import argparse
from collections import Counter
from dataclasses import asdict
from hmac import compare_digest
import json
import math
from pathlib import Path
import re
from time import perf_counter

from lab import POLICY, research, signals, simulate
from market_data import Dataset, MarketBar, load_dataset

VECTORBT_VERSION = "1.2.2"
MAX_TRAIN_BARS = 3000
RTOL = 1e-9
ATOL = 1e-12


def _development_window(data, *, study_bars, development_sha256):
    receipt = data.receipt
    scope = receipt.get("scope", {})
    actual_sha = receipt.get("sha256")
    if (not isinstance(actual_sha, str) or not isinstance(development_sha256, str)
            or re.fullmatch(r"[0-9a-f]{64}", development_sha256) is None
            or not compare_digest(actual_sha, development_sha256)):
        raise ValueError("exact owner-approved development CSV SHA-256 required")
    if (receipt.get("provider"), scope.get("market")) != ("binance", "spot"):
        raise ValueError("audited Binance Spot data only")
    if (type(study_bars) is not int or study_bars < 500
            or len(data.bars) != study_bars*4//5):
        raise ValueError("exact 80% development partition is required")
    train_count = study_bars*3//5
    if train_count > MAX_TRAIN_BARS:
        raise ValueError("training window exceeds local 3000-bar safety cap")
    return data.bars[:train_count]


def _orders_for_positions(held, open_prices, close_prices, utc_days, np):
    """Plan long-only orders with a causal, vectorized daily-halt state machine.

    Control valuations are computed independently of the reference simulator.
    VectorBT subsequently executes the orders and supplies the audited ledger.
    """
    count, width = held.shape
    orders = np.zeros(held.shape, dtype=float)
    price = np.broadcast_to(open_prices[:, None], orders.shape).copy()
    cash = np.ones(width)
    units = np.zeros(width)
    day_start = np.ones(width)
    prior_close_equity = np.ones(width)
    halted = np.zeros(width, dtype=bool)
    pending = np.zeros(width, dtype=bool)
    halt_counts = np.zeros(width, dtype=int)
    cost = (POLICY.fee_bps + POLICY.slippage_bps)/10000

    for i, (opened, closed) in enumerate(zip(open_prices, close_prices, strict=True)):
        if i == 0 or utc_days[i] != utc_days[i-1]:
            day_start = prior_close_equity.copy()
            halted.fill(False)
        # A previously scheduled liquidation survives the reset, including a
        # gap across midnight. It consumes this open; no same-open reentry.
        target = held[i-1] if i else np.zeros(width, dtype=bool)
        opening_breach = (~halted) & (cash + units*opened <= day_start*(1-POLICY.daily_loss))
        halted |= opening_breach
        exiting = (units > 0) & (pending | halted | ~target)
        orders[i, exiting] = -1.
        cash[exiting] += units[exiting]*opened*(1-cost)
        units[exiting] = 0.
        if i < count-1:
            entering = (units == 0) & (~halted) & (~pending) & target
            orders[i, entering] = POLICY.position_fraction
            allocation = cash[entering]*POLICY.position_fraction
            cash[entering] -= allocation
            units[entering] = allocation/(opened*(1+cost))
        prior_close_equity = cash + units*closed
        pending = (~halted) & (prior_close_equity <= day_start*(1-POLICY.daily_loss))
        halt_counts += opening_breach | pending
        halted |= pending

    terminal = units > 0
    orders[-1, terminal] = -1.
    price[-1, terminal] = close_prices[-1]
    return orders, price, terminal, halt_counts


def _family_target_columns(bars, ideas, np, pd):
    """Vectorized indicators/masks; causal across rows even for held state."""
    close = pd.Series([b.close for b in bars], dtype="float64")
    high = pd.Series([b.high for b in bars], dtype="float64")
    low = pd.Series([b.low for b in bars], dtype="float64")
    opened = np.asarray([b.open for b in bars])
    prior_close = close.shift(1)
    tr = pd.Series(np.maximum.reduce([
        (high-low).to_numpy(),
        (high-prior_close).abs().to_numpy(),
        (low-prior_close).abs().to_numpy(),
    ]))
    close_values = close.to_numpy()
    previous_high = high.shift(1).to_numpy()
    groups = {}
    for n in {i.lookback for i in ideas}:
        groups[n] = (
            close.shift(n).to_numpy(),
            high.shift(1).rolling(n).max().to_numpy(),
            close.shift(1).rolling(n).mean().to_numpy(),
            tr.shift(1).rolling(n).mean().to_numpy(),
        )
    entries, reset = [], []
    for idea in ideas:
        old_close, old_high, mean, atr = groups[idea.lookback]
        early_exit = np.zeros(len(bars), dtype=bool)
        if idea.family == "time_series_momentum":
            entry = close_values > old_close*(1+idea.threshold)
        elif idea.family == "donchian_breakout":
            entry = close_values > old_high*(1+idea.threshold)
        elif idea.family == "mean_reversion":
            entry = close_values < mean*(1-idea.threshold)
            early_exit = close_values >= mean
        elif idea.family == "atr_range_expansion":
            entry = ((close_values-opened) > idea.threshold*atr) & (atr > 0) & (close_values > previous_high)
        else:
            raise ValueError(f"unsupported vector strategy family: {idea.family}")
        entry[:idea.lookback] = False
        entries.append(entry)
        reset.append(early_exit)
    entries = np.column_stack(entries)
    reset = np.column_stack(reset)
    persistence = np.asarray([i.persistence for i in ideas])
    until = np.full(len(ideas),-1,dtype=int)
    output = np.empty_like(entries)
    # A finite-state holding rule advances one bar at a time across all
    # configurations. Window statistics only use prior candles.
    for i in range(len(bars)):
        until = np.where(reset[i],-1,until)
        until = np.where((i>until) & entries[i], i+persistence-1,until)
        output[i] = i<=until
    return output


def _compare(bars, reference, baseline_signals, held, records, equity, final_close, modeled_halts):
    for i,(expected,observed) in enumerate(zip(baseline_signals,held,strict=True)):
        if expected != observed:
            return {"status":"different_signal","bar":i,"time":bars[i].time.isoformat(),
                    "reference_signal":expected,"vectorbt_signal":bool(observed)}
    if reference["daily_halts"] != modeled_halts:
        return {"status":"different_daily_halt_count","reference_halts":reference["daily_halts"],
                "vectorbt_halts":modeled_halts}
    events = reference["events"]
    for i,(r,e) in enumerate(zip(records,events)):
        bar = int(r["idx"])
        source = bars[bar]
        stamp = source.close_time if bar == len(bars)-1 and final_close else source.time
        observed = (stamp.isoformat(), "entry" if int(r["side"]) == 0 else "exit",
                    float(r["price"]),float(r["size"]),float(r["fees"]))
        expected = tuple(e[k] for k in ("at","type","price","quantity","execution_cost"))
        if observed[:2] != expected[:2] or not all(
                math.isclose(a,b,rel_tol=RTOL,abs_tol=ATOL)
                for a,b in zip(observed[2:],expected[2:])):
            return {"status":"different_order","order":i,"expected":expected,"observed":observed}
    if len(records) != len(events):
        return {"status":"different_order_count","first_missing_event":min(len(records),len(events)),
                "reference":len(events),"vectorbt":len(records)}
    for i,(a,b) in enumerate(zip(reference["equity"],equity,strict=True)):
        if not math.isclose(a,float(b),rel_tol=RTOL,abs_tol=ATOL):
            return {"status":"different_equity","bar":i,"time":bars[i].time.isoformat(),
                    "reference_equity":a,"vectorbt_equity":float(b)}
    return {"status":"matched" if events else "inconclusive_no_orders","events":len(events),
            "equity_bars":len(bars),"daily_halts":modeled_halts,"relative_tolerance":RTOL,"absolute_tolerance":ATOL}


def screen(data, *, study_bars, development_sha256, extended_families=False):
    """Training-only ranking with an independent per-configuration audit."""
    bars = _development_window(data, study_bars=study_bars, development_sha256=development_sha256)
    import numpy as np
    import pandas as pd
    import vectorbt as vbt
    if vbt.__version__ != VECTORBT_VERSION:
        raise ValueError(f"this local evaluation was pinned to VectorBT {VECTORBT_VERSION}")
    t0 = perf_counter()
    legacy_ideas = research()
    extra = []
    if extended_families:
        from research_families import catalog, positions
        extra = catalog()
    ideas = [*legacy_ideas,*extra]
    index = pd.DatetimeIndex([b.time for b in bars])
    close = pd.Series([b.close for b in bars],index=index)
    windows = sorted({n for idea in legacy_ideas for n in (idea.fast,idea.slow)})
    averages = vbt.MA.run(close,window=windows).ma
    held = np.column_stack([
        (averages[idea.fast] > averages[idea.slow]*(1+idea.edge)).to_numpy() for idea in legacy_ideas
    ])
    if extra:
        held = np.column_stack([held,_family_target_columns(bars,extra,np,pd)])
    size, price, terminal, halts = _orders_for_positions(
        held,np.asarray([b.open for b in bars]),close.to_numpy(),[b.time.date() for b in bars],np)
    total_cost = (POLICY.fee_bps + POLICY.slippage_bps)/10000
    p = vbt.Portfolio.from_orders(
        close,size=pd.DataFrame(np.where(size==0,np.nan,size),index=index),price=price,
        size_type="percent",direction="longonly",fees=total_cost,
        init_cash=1.,cash_sharing=False,raise_reject=True,
    )
    # Compute finite final returns/drawdown against initial 1.0, not a
    # third-party defaults bundle or a fabricated deposit.
    eq = p.value().to_numpy()
    if eq.shape != (len(bars), len(ideas)) or not np.isfinite(eq).all():
        raise RuntimeError("unexpected VectorBT equity matrix")
    peaks = np.maximum.accumulate(np.maximum(eq,1.),axis=0)
    drawdown = (1.-eq/peaks).max(axis=0)
    orders_by_col = [[] for _ in ideas]
    for record in p.orders.records_arr:
        orders_by_col[int(record["col"])].append(record)
    rows, family_counts, matched_orders = [], {}, 0
    status_counts = Counter()
    for c, idea in enumerate(ideas):
        if c < len(legacy_ideas):
            family = "sma_cross"
            baseline = signals(bars,idea)
            reference = simulate(bars,idea,capture=True)
        else:
            family = idea.family
            baseline = positions(bars,idea)
            reference = simulate(bars,idea,capture=True,targets=baseline)
        audit = _compare(bars,reference,baseline,held[:,c],orders_by_col[c],eq[:,c],bool(terminal[c]),int(halts[c]))
        status = audit["status"]
        status_counts[status] += 1
        family_counts.setdefault(family,Counter())[status] += 1
        if status == "matched":
            matched_orders += audit["events"]
        rows.append({"candidate":asdict(idea),"family":family,"parity":audit,
                     "return":float(eq[-1,c]-1.),"max_drawdown":float(drawdown[c]),
                     "score":float(eq[-1,c]-1.-drawdown[c])})
    fixed = {"candidate":asdict(ideas[0]),**rows[0]["parity"]}
    if fixed["status"] == "matched":
        fixed["status"] = "matched_fixed_candidate_only"  # Compatibility with v1 receipts.
    ranked = sorted(rows,key=lambda r:r["score"],reverse=True)
    return {
        "schema":1,"stage":"offline_training_screen_only","vectorbt_version":vbt.__version__,
        "data_receipt":data.receipt,"development_bars":len(data.bars),"train_bars":len(bars),
        "train_start":bars[0].time.isoformat(),"train_end_exclusive":bars[-1].close_time.isoformat(),
        "screened_configurations":len(ideas),"independent_strategy_families":len(family_counts),
        "model":{"fees_plus_slippage_fraction_per_side":total_cost,
                 "buy_allocation":POLICY.position_fraction,
                 "daily_halt_simulated":True,"next_open":True,
                 "daily_halt_fraction":POLICY.daily_loss,
                 "daily_boundary":"UTC", "operational_risk_gate":False,
                 "terminal_mark":"sell at final close if still signaled else sell at final open",
                 "long_only":True,"fills_modeled":True},
        "fixed_candidate_audit":fixed,
        "comparison":{"status_counts":dict(status_counts),
                      "family_status_counts":{k:dict(v) for k,v in family_counts.items()},
                      "matched_order_events":matched_orders,
                      "matched_equity_observations":len(bars)*status_counts["matched"],
                      "profile":"prior_close_next_open_utc_daily_halt_offline_model",
                      "matched_daily_halts":sum(r["parity"]["daily_halts"] for r in rows
                                                if r["parity"]["status"] == "matched"),
                      "all_configurations_match":status_counts["matched"]==len(ideas)},
        "ranking":ranked,"elapsed_s_excluding_imports":perf_counter()-t0,
        "validation_ran":False,"final_holdout_opened":False,
        "routing_allowed":False,"production_ready":False,
    }


def warehouse_screen(warehouse, *, development_sha256, manifest_sha256,
                     receipt_sha256, study_bars, extended_families=False):
    """Read exact owner-pinned Parquet and replay the existing two-engine study."""
    for value in (development_sha256, manifest_sha256, receipt_sha256):
        if not isinstance(value, str) or re.fullmatch(r"[0-9a-f]{64}", value) is None:
            raise ValueError("three explicit lowercase owner pins are required")
    if type(study_bars) is not int or not 500 <= study_bars <= 5001:
        raise ValueError("invalid study size for the capped VectorBT study")
    receipt = warehouse.receipt(development_sha256,
                               expected_receipt_sha256=receipt_sha256)
    source = receipt["source"]
    count = study_bars * 4 // 5
    if (source.get("manifest_sha256") != manifest_sha256
            or source.get("bar_count") != count
            or receipt["study_bars"] != study_bars
            or (source.get("provider"), source.get("scope", {}).get("market"))
                != ("binance", "spot")):
        raise ValueError("warehouse metadata differs from the owner-approved study")
    # One extra row detects accidental truncation of an oversized partition.
    rows = warehouse.query(development_sha256, limit=count + 1,
                           expected_receipt_sha256=receipt_sha256)
    bars = tuple(MarketBar(o, op, h, lo, cl, v, c)
                 for o, c, op, h, lo, cl, v in rows)
    start, end = (source[k].replace("Z", "+00:00")
                  for k in ("first_open", "last_close_exclusive"))
    if (len(bars) != count or bars[0].time.isoformat() != start
            or bars[-1].close_time.isoformat() != end
            or any(a.close_time != b.time for a, b in zip(bars, bars[1:]))):
        raise ValueError("warehouse candles differ from the audited bounds")
    result = screen(Dataset(bars, source), study_bars=study_bars,
                    development_sha256=development_sha256,
                    extended_families=extended_families)
    return {**result, "warehouse_input": {
        "partition": "development_only",
        "receipt_sha256": receipt_sha256,
        "segment_sha256": [part["sha256"] for part in receipt["segments"]],
        "read_bars": count,
    }}


def warehouse_main(argv=None):
    """Explicit opt-in CLI; existing source/manifest screen is unchanged."""
    from warehouse import Warehouse

    parser = argparse.ArgumentParser(description=warehouse_screen.__doc__)
    parser.add_argument("warehouse", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--study-bars", required=True, type=int)
    parser.add_argument("--development-sha256", required=True)
    parser.add_argument("--manifest-sha256", required=True)
    parser.add_argument("--receipt-sha256", required=True)
    parser.add_argument("--extended-families", action="store_true")
    args = parser.parse_args(argv)
    result = warehouse_screen(
        Warehouse(args.warehouse), study_bars=args.study_bars,
        development_sha256=args.development_sha256,
        manifest_sha256=args.manifest_sha256, receipt_sha256=args.receipt_sha256,
        extended_families=args.extended_families)
    # Serialize before creating an owner-only output; never overwrite a study.
    encoded = json.dumps(result, ensure_ascii=False, indent=2,
                         allow_nan=False).encode() + b"\n"
    import os
    fd = os.open(args.output, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    with os.fdopen(fd, "wb") as out:
        out.write(encoded)
    print(json.dumps({
        "warehouse_input": result["warehouse_input"],
        "comparison": result["comparison"],
        "routing_allowed": result["routing_allowed"],
    }, indent=2))


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv",type=Path)
    parser.add_argument("manifest",type=Path)
    parser.add_argument("output",type=Path)
    parser.add_argument("--study-bars",required=True,type=int)
    parser.add_argument("--development-sha256",required=True)
    parser.add_argument("--extended-families",action="store_true")
    a=parser.parse_args()
    result=screen(load_dataset(a.csv,a.manifest),study_bars=a.study_bars,
                  development_sha256=a.development_sha256,extended_families=a.extended_families)
    with a.output.open("x",encoding="utf-8") as f:
        json.dump(result,f,ensure_ascii=False,indent=2,allow_nan=False)
    print(json.dumps({k:v for k,v in result.items() if k not in ("ranking","data_receipt")},indent=2))


if __name__=="__main__":
    import sys
    if len(sys.argv) > 1 and sys.argv[1] == "warehouse":
        warehouse_main(sys.argv[2:])
    else:
        main()
