"""TradeLab Quant Lab: isolated, deterministic, offline research prototype."""
import argparse
import csv
import json
import math
from collections import Counter
from dataclasses import dataclass, asdict
from datetime import datetime, timezone
from pathlib import Path
from statistics import mean

@dataclass(frozen=True)
class Policy:
    fee_bps: float = 10
    slippage_bps: float = 5
    daily_loss: float = .04
    position_fraction: float = .10
    max_monthly_trades: int = 120
    min_trades: int = 5

POLICY = Policy()

@dataclass(frozen=True)
class Bar:
    time: datetime
    open: float
    close: float
    volume: float

@dataclass(frozen=True)
class Idea:
    fast: int
    slow: int
    edge: float

def load_csv(path):
    bars = []
    with open(path, newline="", encoding="utf-8-sig") as f:
        for row in csv.DictReader(f):
            t = datetime.fromisoformat(row["timestamp"].replace("Z", "+00:00"))
            if t.tzinfo is None:
                raise ValueError("timestamp must have timezone")
            t = t.astimezone(timezone.utc)
            o, c, v = (float(row[k]) for k in ("open", "close", "volume"))
            if not all(map(math.isfinite, (o,c,v))) or min(o,c) <= 0 or v < 0:
                raise ValueError("invalid OHLCV row")
            if bars and t <= bars[-1].time:
                raise ValueError("timestamps must be strictly increasing")
            bars.append(Bar(t,o,c,v))
    if len(bars) < 500:
        raise ValueError("at least 500 bars required")
    step = bars[1].time-bars[0].time
    if any(b.time-a.time != step for a,b in zip(bars,bars[1:])):
        raise ValueError("irregular bars: normalize session/gap policy first")
    return bars

def scout(bars):
    returns = [b.close/a.close-1 for a,b in zip(bars,bars[1:])]
    return {"bars": len(bars), "trend": bars[-1].close/bars[0].close-1,
            "mean_abs_return": mean(map(abs, returns))}

def research():
    return [Idea(f,f+g,e) for f in range(2,22) for g in range(3,13)
            for e in (0,.0005,.001,.002)]

def signals(bars, idea):
    # Only closed candles up to i are visible. Orders fill at i+1 open.
    prefix = [0.]
    for b in bars:
        prefix.append(prefix[-1]+b.close)
    out = []
    for i in range(len(bars)):
        n = i+1
        if n < idea.slow:
            out.append(False)
        else:
            fast = (prefix[n]-prefix[n-idea.fast])/idea.fast
            slow = (prefix[n]-prefix[n-idea.slow])/idea.slow
            out.append(fast > slow*(1+idea.edge))
    return out

def simulate(bars, idea, cost_multiplier=1., policy=POLICY):
    if not bars or cost_multiplier < 1:
        raise ValueError("invalid simulation input")
    sig = signals(bars, idea)
    cost = (policy.fee_bps+policy.slippage_bps)*cost_multiplier/10000
    cash, qty, entry, peak, dd = 1.,0.,0.,1.,0.
    pnl, months = [],Counter()
    day, start, halted, halts = None,1.,False,0
    pending_exit, prior_equity = False,1.
    def sell(price, stamp):
        nonlocal cash,qty,entry
        proceeds = qty*price*(1-cost)
        cash += proceeds
        pnl.append(proceeds-entry)
        months[stamp.strftime("%Y-%m")] += 1
        qty = entry = 0.
    for i,b in enumerate(bars):
        opening = cash+qty*b.open
        if b.time.date() != day:
            day,start,halted = b.time.date(),prior_equity,False
        if opening <= start*(1-policy.daily_loss) and not halted:
            halted=True
            halts+=1
        if qty and (pending_exit or halted or not (i and sig[i-1])):
            sell(b.open,b.time)
        forced_exit = pending_exit
        pending_exit = False
        if not qty and not halted and not forced_exit and i and sig[i-1] and i < len(bars)-1:
            entry = cash*policy.position_fraction
            cash -= entry
            qty = entry/(b.open*(1+cost))
        equity = cash+qty*b.close
        # A close-based loss breach schedules exit at the next open, not a guaranteed fill.
        if equity <= start*(1-policy.daily_loss) and not halted:
            halted=True
            pending_exit=True
            halts+=1
        prior_equity=equity
        peak=max(peak,equity)
        dd=max(dd,1-equity/peak)
    if qty:
        sell(bars[-1].close,bars[-1].time)
    dd=max(dd,1-cash/peak)
    gain=sum(x for x in pnl if x>0)
    loss=-sum(x for x in pnl if x<0)
    return {"return":cash-1,"max_drawdown":dd,"trades":len(pnl),
            "profit_factor":gain/loss if loss else None,
            "max_monthly_trades":max(months.values(),default=0),"daily_halts":halts}

def acceptable(m, policy=POLICY):
    return (m["trades"]>=policy.min_trades and m["return"]>0
            and m["max_drawdown"]<=.10 and m["profit_factor"] is not None
            and m["profit_factor"]>=1.2
            and m["max_monthly_trades"]<=policy.max_monthly_trades)

def score(m):
    return m["return"]-m["max_drawdown"]

def judge(bars, idea):
    normal=simulate(bars,idea)
    stress=simulate(bars,idea,1.5)
    # The worst observed non-overlapping week in this validation partition.
    weeks={}
    for b in bars:
        iso=b.time.isocalendar()
        weeks.setdefault((iso.year,iso.week),[]).append(b)
    eligible=[w for w in weeks.values() if len(w)>=idea.slow+2]
    worst=min(eligible,key=lambda w:w[-1].close/w[0].open) if eligible else None
    crash=simulate(worst,idea,1.5) if worst else None
    passed=acceptable(normal) and acceptable(stress) and crash is not None and crash["max_drawdown"]<=.04
    return {"normal":normal,"stress":stress,"worst_week":crash,"passed":passed}

def lab(bars):
    # Chronological train 60%, validation 20%, final holdout 20%.
    a,b=int(len(bars)*.6),int(len(bars)*.8)
    train,validation,holdout=bars[:a],bars[a:b],bars[b:]
    ideas=research()
    ranked=[]
    for idea in ideas:
        m=simulate(train,idea)
        if acceptable(m):
            ranked.append((score(m),idea,m))
    ranked.sort(key=lambda x:x[0],reverse=True)
    candidates=[]
    for _,idea,m in ranked[:12]:
        verdict=judge(validation,idea)
        candidates.append({"idea":asdict(idea),"train":m,"validation":verdict})
    survivors=[x for x in candidates if x["validation"]["passed"]]
    survivors.sort(key=lambda x:score(x["validation"]["stress"]),reverse=True)
    # Portfolio prototype chooses ONE strategy; no correlated allocation yet.
    selected=survivors[0] if survivors else None
    final=None
    if selected:
        final=judge(holdout,Idea(**selected["idea"]))
    return {"mode":"offline_backtest_only","scout":scout(train),"generated":len(ideas),
            "train_passed":len(ranked),"validation_tested":len(candidates),
            "validation_passed":len(survivors),"candidates":candidates,
            "selected":selected,"holdout":final,
            "eligible_for_future_paper_review":bool(final and final["passed"]),
            "live_trading":False,"paper_execution_connected":False,
            "policy":asdict(POLICY)}

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("csv")
    parser.add_argument("--output",required=True)
    args=parser.parse_args()
    report=lab(load_csv(args.csv))
    # Exclusive creation: retain the original run rather than silently overwrite it.
    with Path(args.output).open("x",encoding="utf-8") as f:
        json.dump(report,f,indent=2,allow_nan=False)
    print(json.dumps({k:report[k] for k in ("mode","generated","train_passed",
          "validation_passed","eligible_for_future_paper_review")},indent=2))

if __name__=="__main__":
    main()
