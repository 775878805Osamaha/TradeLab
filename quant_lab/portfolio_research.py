"""Offline, chronological minimum-variance research; no trading permissions."""

from __future__ import annotations

import argparse
from dataclasses import asdict, dataclass
from datetime import datetime, timedelta, timezone
import hashlib
import json
import math
from pathlib import Path
import re

SHA256 = re.compile(r"[0-9a-f]{64}\Z")
LABEL = re.compile(r"[a-zA-Z0-9_.:-]{1,128}\Z")
TRAIN_MIN, OOS_MIN, MAX_SERIES, MAX_ROWS = 60, 30, 32, 100_000


class AllocationBlocked(ValueError):
    """Research precondition or solver failed; no allocation is returned."""


@dataclass(frozen=True)
class StrategyReturns:
    strategy_id: str
    strategy_revision_sha256: str
    data_sha256: str
    manifest_sha256: str
    exposure_group: str
    closes: tuple[datetime, ...]
    returns: tuple[float, ...]


def _identifier(value, pattern, label):
    if not isinstance(value, str) or pattern.fullmatch(value) is None:
        raise AllocationBlocked(f"invalid {label}")
    return value


def _utc(t):
    if not isinstance(t, datetime) or t.utcoffset() != timedelta(0):
        raise AllocationBlocked("timestamps must be UTC-aware")
    return t.astimezone(timezone.utc)


def _canon(value):
    return json.dumps(value, sort_keys=True, allow_nan=False, separators=(",", ":")).encode()


def _digest(value):
    return hashlib.sha256(_canon(value)).hexdigest()


def _cap(value, name):
    if type(value) not in (int, float) or not math.isfinite(value) or not 0 < value <= 1:
        raise AllocationBlocked(f"{name} must be finite and within (0, 1]")
    return float(value)


def _validate(series, train_through):
    if not 2 <= len(series) <= MAX_SERIES:
        raise AllocationBlocked("need 2–32 synchronized strategy sleeves")
    if len({s.strategy_id for s in series}) != len(series):
        raise AllocationBlocked("duplicate strategy ID")
    if len({(s.strategy_revision_sha256, s.data_sha256) for s in series}) != len(series):
        raise AllocationBlocked("duplicate strategy and market evidence")
    if not TRAIN_MIN + OOS_MIN <= len(series[0].closes) <= MAX_ROWS:
        raise AllocationBlocked("insufficient or excessive synchronized history")
    grid = tuple(map(_utc, series[0].closes))
    step = grid[1] - grid[0]
    if step <= timedelta(0) or any(b-a != step for a,b in zip(grid,grid[1:])):
        raise AllocationBlocked("nonuniform, duplicate, gapped or unordered close grid")
    if train_through not in grid:
        raise AllocationBlocked("train cutoff must match an audited closing timestamp")
    ntrain = grid.index(train_through) + 1
    if ntrain < max(TRAIN_MIN,3*len(series)) or len(grid)-ntrain < OOS_MIN:
        raise AllocationBlocked("insufficient disjoint train and evaluation windows")
    for sleeve in series:
        _identifier(sleeve.strategy_id,LABEL,"strategy ID")
        _identifier(sleeve.exposure_group,LABEL,"exposure group")
        for h in (sleeve.strategy_revision_sha256,sleeve.data_sha256,sleeve.manifest_sha256):
            _identifier(h,SHA256,"provenance SHA-256")
        if len(sleeve.closes) != len(grid) or any(_utc(t) != g for t,g in zip(sleeve.closes,grid)):
            raise AllocationBlocked("series do not share the exact UTC close grid")
        if len(sleeve.returns) != len(grid) or any(type(x) not in (int,float)
                or not math.isfinite(x) or not -.999999 < x <= 10 for x in sleeve.returns):
            raise AllocationBlocked("invalid or missing simple returns")
    return grid,ntrain


def returns_for_strategy(dataset, idea, *, strategy_id):
    """Produce marked simulated returns from a hash-verified market_data.Dataset."""
    from lab import POLICY, research, simulate
    from market_data import Dataset

    if not isinstance(dataset,Dataset) or idea not in research():
        raise AllocationBlocked("need existing audited dataset and known strategy variant")
    source=dataset.receipt
    if source["provider"] not in ("binance","ctrader") or source["bar_count"]!=len(dataset.bars):
        raise AllocationBlocked("invalid dataset contract")
    # Fee-inclusive marked equity from the existing local simulator; no fill
    # from a real account, and the final bar includes modeled liquidation.
    equity=simulate(dataset.bars,idea,capture=True)["equity"]
    returns=tuple(v/b-1 for b,v in zip((1.,*equity[:-1]),equity))
    revision=_digest({"engine":"tradelab_legacy_next_open_simulation", "idea":asdict(idea),
                      "policy":asdict(POLICY)})
    return StrategyReturns(strategy_id,revision,source["sha256"],source["manifest_sha256"],
                           f'{source["provider"]}:{source["symbol"]}',tuple(b.close_time for b in dataset.bars),
                           returns)


def _metrics(returns):
    import numpy as np
    # No annualization or estimated market frictions. Exponentiation may
    # exceed double range on unreasonable inputs; fail closed on overflow.
    logs=np.cumsum(np.log1p(returns))
    if not np.isfinite(logs).all() or abs(float(logs[-1]))>700:
        raise AllocationBlocked("portfolio return compound overflow")
    peak=np.maximum.accumulate(np.r_[0.,logs])[1:]
    dd=1-np.exp(logs-peak)
    return {"bars":len(returns),"cumulative_return":float(np.expm1(logs[-1])),
            "stddev_per_bar":float(np.std(returns,ddof=1)),
            "max_drawdown":float(np.max(dd))}


def allocate(series, *, train_through, max_weight=.65, max_group_weight=.75,
             max_abs_correlation=.85):
    """Fit fixed research weights on train only, then measure held-forward returns.

    Allocation is a candidate, not permission to trade or a change to desk risk.
    Correlation caps are conservative: any disallowed pair blocks the whole
    submission; the function never cherry-picks a subset to get a fit.
    """
    import numpy as np
    import skfolio
    from skfolio import RiskMeasure
    from skfolio.optimization import MeanRisk, ObjectiveFunction

    series=tuple(series)
    cutoff=_utc(train_through)
    grid,ntrain=_validate(series,cutoff)
    cap=_cap(max_weight,"sleeve cap")
    group_cap=_cap(max_group_weight,"group cap")
    corr_cap=_cap(max_abs_correlation,"correlation cap")
    groups={}
    for i,s in enumerate(series):
        groups.setdefault(s.exposure_group,[]).append(i)
    if sum(min(group_cap,cap*len(members)) for members in groups.values())<1-1e-12:
        raise AllocationBlocked("full investment infeasible under sleeve/exposure caps")
    x=np.array([s.returns for s in series],dtype=np.float64).T
    train=x[:ntrain].copy()
    if np.any(np.std(train,axis=0,ddof=1)<1e-10):
        raise AllocationBlocked("flat or near-flat train strategy sleeve")
    corr=np.corrcoef(train,rowvar=False)
    offdiag=np.abs(corr[np.triu_indices(len(series),1)])
    if not np.all(np.isfinite(corr)) or float(max(offdiag))>corr_cap:
        raise AllocationBlocked("training sleeve correlation exceeds research cap")
    cov=np.cov(train,rowvar=False)
    eig=np.linalg.eigvalsh(cov)
    if not np.all(np.isfinite(eig)) or eig[0] <= eig[-1]*1e-8:
        raise AllocationBlocked("ill-conditioned training covariance")
    # Constraints expressed using groups named by safe positional IDs.
    gnames={key:f"G{n}" for n,key in enumerate(sorted(groups))}
    gseries=[gnames[s.exposure_group] for s in series]
    constraints=[f"{name} <= {group_cap:.16g}" for name in gnames.values()]
    try:
        # Rescale all components equally for solver conditioning only; the
        # optimum is invariant to an overall positive covariance factor.
        scale=float(np.max(np.std(train,axis=0,ddof=1)))
        model=MeanRisk(objective_function=ObjectiveFunction.MINIMIZE_RISK,
            risk_measure=RiskMeasure.VARIANCE, min_weights=0., max_weights=cap,
            groups=[gseries], linear_constraints=constraints,solver="CLARABEL")
        model.fit(train/scale)
        w=np.asarray(model.weights_,dtype=float)
    except Exception as exc:  # External solver is not part of the trust boundary.
        raise AllocationBlocked("optimizer did not produce a verifiable solution") from exc
    if (w.shape != (len(series),) or not np.all(np.isfinite(w)) or
            np.any(w < -1e-7) or np.any(w > cap+1e-7) or abs(float(w.sum())-1)>1e-7):
        raise AllocationBlocked("invalid weights or sleeve/budget breach")
    w=np.maximum(w,0.)
    w/=sum(w)
    group_weights={k:float(sum(w[i] for i in members)) for k,members in groups.items()}
    if max(w)>cap+1e-7 or any(v>group_cap+1e-7 for v in group_weights.values()):
        raise AllocationBlocked("exposure validation failed")
    equal=np.full(len(series),1/len(series))
    hold=x[ntrain:].copy()
    tstrings=[t.isoformat() for t in grid]
    fit_receipt={"train_closes_utc":tstrings[:ntrain],"train_returns":train.tolist(),
                 "frozen_settings":{"caps":[cap,group_cap,corr_cap],"solver":"CLARABEL",
                                    "engine_version":skfolio.__version__},
                 "ordered_sleeves":[[s.strategy_id,s.strategy_revision_sha256,s.exposure_group]
                                    for s in series]}
    evaluation_receipt={"evaluation_closes_utc":tstrings[ntrain:],"evaluation_returns":hold.tolist()}
    return {
        "mode":"research_only","execution_allowed":False,"risk_approval":False,
        "qualification":"candidate_only_not_independent_or_approved",
        "model":"fixed research target weights reset each bar; excludes portfolio rebalance costs",
        "risk_reference":"research caps only; existing risk policy not changed",
        "engine":{"library":"skfolio","version":skfolio.__version__,"solver":"CLARABEL",
                  "objective":"minimum_train_variance"},
        "constraints":{"max_weight":cap,"max_group_weight":group_cap,"max_abs_corr":corr_cap},
        "train":{"end":cutoff.isoformat(),"fit_sha256":_digest(fit_receipt),"bars":ntrain,
                 "max_abs_pair_correlation":float(max(offdiag))},
        "evaluation":{"start":tstrings[ntrain],"end":tstrings[-1],
                      "evaluation_sha256":_digest(evaluation_receipt),"weights_refit":False,
                      "optimized":_metrics(hold@w),"equal_weight_baseline":_metrics(hold@equal)},
        "allocations":[{"strategy_id":s.strategy_id,"revision_sha256":s.strategy_revision_sha256,
                        "data_sha256":s.data_sha256,"manifest_sha256":s.manifest_sha256,
                        "exposure_group":s.exposure_group,"weight":float(v)}
                        for s,v in zip(series,w)],
        "group_weights":group_weights,
    }


def main():
    from lab import Idea
    from market_data import load_dataset

    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--source",nargs=3,action="append",required=True,metavar=("ID","CSV","MANIFEST"),
                   help="repeat for synchronized audited sleeves")
    p.add_argument("--train-through",required=True,help="inclusive exact UTC bar-close timestamp")
    p.add_argument("--output",type=Path,required=True)
    args=p.parse_args()
    try:
        # Predeclared fixed variants, never selected using the evaluation segment.
        series=[returns_for_strategy(load_dataset(csv,m),Idea(4+i,10+i,0.),
                     strategy_id=key) for i,(key,csv,m) in enumerate(args.source)]
        receipt=allocate(series,train_through=datetime.fromisoformat(args.train_through))
        with args.output.open("x",encoding="utf-8") as f:
            json.dump(receipt,f,indent=2,allow_nan=False)
            f.write("\n")
    except (ValueError,OSError) as exc:
        p.error(str(exc))


if __name__=="__main__":
    main()
