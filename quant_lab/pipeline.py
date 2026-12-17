"""Separate research and final evaluation. Offline only; no order credentials."""
from __future__ import annotations

import argparse
from dataclasses import asdict
from datetime import datetime, timezone
from hashlib import sha256
import json
import math
from pathlib import Path
import os
import random
import sqlite3
from statistics import mean, stdev

from lab import POLICY, Idea, acceptable, research, score, signals, simulate

ENGINE = "tradelab_next_open_v2"
MIN_FINAL_TRADES = 30


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)


def digest(value):
    return sha256(canonical(value).encode()).hexdigest()


def timestamp(value):
    dt = datetime.fromisoformat(value)
    if dt.utcoffset() is None:
        raise ValueError("a timezone is required")
    return dt.astimezone(timezone.utc)


def bounds(data):
    bars = data.bars
    return {
        "first_open": bars[0].time.astimezone(timezone.utc).isoformat(),
        "end_exclusive": bars[-1].close_time.astimezone(timezone.utc).isoformat(),
        "bars": len(bars),
    }


def scope(data):
    receipt = data.receipt
    provider = receipt["provider"]
    symbol = receipt["symbol"]
    if provider not in ("binance", "ctrader"):
        raise ValueError("unknown provider")
    return (provider, symbol, receipt["timeframe"])


def instrument_terms(receipt):
    source = receipt["scope"]
    return tuple(source.get(k) for k in ("account_scope","server","symbol_id","contract_size")) + (
        receipt["price_basis"],receipt["tick_size"],
    )


def metrics(bars, idea, cost=1.0, *, simulator=simulate):
    r = simulator(bars, idea, cost, capture=True)
    position_returns = r.pop("position_returns")
    equity = r.pop("equity")
    r.pop("events")
    bar_returns = [b/a-1 for a,b in zip([1.]+equity[:-1],equity) if a>0.]
    downside = math.sqrt(mean([min(0.,v)**2 for v in bar_returns]))
    volatility = stdev(bar_returns) if len(bar_returns)>1 else 0.
    r["sharpe_per_bar"] = mean(bar_returns)/volatility if volatility else None
    r["sortino_per_bar"] = mean(bar_returns)/downside if downside else None
    r["trade_return_interval"] = None
    if len(position_returns) >= MIN_FINAL_TRADES:
        # Consecutive blocks retain short-run serial dependence; descriptive
        # only, not corrected for strategy selection or regime changes.
        rng = random.Random(4381)
        n = len(position_returns)
        block = max(2, round(n ** (1/3)))
        samples = []
        for _ in range(400):
            boot = []
            while len(boot) < n:
                i = rng.randrange(n)
                boot.extend(position_returns[(i+j)%n] for j in range(block))
            samples.append(mean(boot[:n]))
        samples.sort()
        r["trade_return_interval"] = {
            "method":"circular_block_bootstrap", "resamples":400,
            "block_trades":block, "confidence":.95,
            "low":samples[9], "high":samples[389],
            "selection_corrected":False,
        }
    return r


def assess(bars, idea, *, simulator=simulate):
    if len(bars) < max(idea.slow+2, 35):
        return {"passed":False,"reasons":["insufficient_bars"]}
    costs = {str(cost):metrics(bars,idea,cost,simulator=simulator) for cost in (1.,1.5,2.)}
    # Worst UTC ISO week by asset return, selected before inspecting strategy PnL.
    weeks = {}
    for bar in bars:
        year, week, _ = bar.time.isocalendar()
        weeks.setdefault((year,week), []).append(bar)
    eligible = [w for w in weeks.values() if len(w)>=idea.slow+2]
    worst = min(eligible,key=lambda w:w[-1].close/w[0].open) if eligible else None
    stress = metrics(worst,idea,2.,simulator=simulator) if worst else None
    why = []
    for factor,m in costs.items():
        if m["trades"] < MIN_FINAL_TRADES:
            why.append(f"sample_below_{MIN_FINAL_TRADES}@{factor}x")
        if not acceptable(m):
            why.append(f"base_research_gate_failed@{factor}x")
    if stress is None:
        why.append("no_week_with_enough_bars")
    elif stress["max_drawdown"]>.04:
        why.append("worst_week_drawdown_exceeds_4_percent")
    return {"passed":not why,"reasons":why,"cost_scenarios":costs,"worst_week":stress,
            "worst_week_start":worst[0].time.isoformat() if worst else None}


def development(data, planned_bars: int):
    """This entry point receives development data only, not the final data."""
    bh = bounds(data)
    if type(planned_bars) is not int or planned_bars < 500:
        raise ValueError("study needs at least 500 bars")
    cutoff = planned_bars*4//5
    if bh["bars"] != cutoff:
        raise ValueError(f"development must contain exactly {cutoff} bars")
    split = planned_bars*3//5
    train, validation = data.bars[:split], data.bars[split:]
    ranked = []
    ideas = research()
    trials = []
    for ordinal, idea in enumerate(ideas):
        m = simulate(train,idea)
        passed = acceptable(m)
        trials.append({
            "idea": asdict(idea),
            "train": {key: m[key] for key in ("trades", "return", "max_drawdown",
                                             "profit_factor", "max_monthly_trades")},
            "stage": "train_passed_unselected" if passed else "train_rejected",
        })
        if passed:
            ranked.append((score(m),idea,m,ordinal))
    ranked.sort(key=lambda x:x[0],reverse=True)
    proposals = []
    for _,idea,m,ordinal in ranked[:12]:
        result = assess(validation,idea)
        trials[ordinal]["stage"] = (
            "validation_passed" if result["passed"] else "validation_rejected"
        )
        proposals.append({"idea":asdict(idea),"train":m,"validation":result})
    survivors = [p for p in proposals if p["validation"]["passed"]]
    survivors.sort(key=lambda p:score(p["validation"]["cost_scenarios"]["2.0"]),reverse=True)
    return {"schema":1,"engine":ENGINE,"stage":"development","execution":"offline_only",
            "planned_bars":planned_bars,"train_bars":split,"validation_bars":cutoff-split,
            "final_bars":planned_bars-cutoff,"source_scope":list(scope(data)),
            "data_receipt":data.receipt,"development_window":bh,"policy":asdict(POLICY),
            "research_hypothesis":"fast vs slow moving average trend; next open fills",
            "independent_strategy_families":1,"variants_tested":len(ideas),
            "train_passed":len(ranked),"validation_passed":len(survivors),
            "trial_census":{"schema":1,"window":"development_only",
                            "rows":trials,"sha256":digest(trials)},
            "candidates":proposals,"selected":survivors[0]["idea"] if survivors else None,
            "risk_approval":False,"live_trading":False}


def sealed_candidate(report):
    if (report["schema"], report["engine"], report["stage"],report["policy"]) != (
            1, ENGINE, "development",asdict(POLICY)):
        raise ValueError("unrecognized research or policy")
    selected = report["selected"]
    if selected is None:
        raise ValueError("no finalist; do not reveal holdout")
    if (type(selected.get("fast")) is not int or type(selected.get("slow")) is not int
            or type(selected.get("edge")) not in (float,int)):
        raise ValueError("unrecognized candidate parameters")
    idea = Idea(**selected)
    if idea not in research() or report["variants_tested"] != len(research()):
        raise ValueError("finalist not in the registered search space")
    return idea


def bind_final_database(path):
    # No network or account permissions. Deploy with a separate Unix account,
    # private input directory and ACL before using real confidential holdouts.
    fd = os.open(path,os.O_CREAT | os.O_RDWR,0o600)
    os.close(fd)
    db=sqlite3.connect(path, timeout=10, isolation_level=None)
    db.execute("""CREATE TABLE IF NOT EXISTS final_runs (
        scope TEXT NOT NULL, start TEXT NOT NULL, stop TEXT NOT NULL,
        development_digest TEXT PRIMARY KEY, receipt TEXT NOT NULL,
        status TEXT NOT NULL CHECK(status IN ('attempted','complete'))
    )""")
    return db


def judge_final(data, report, ledger_path):
    idea = sealed_candidate(report)
    return _evaluate_final(data, report, ledger_path, idea=idea, engine=ENGINE,
                           signal_fn=signals, simulator=simulate)


def _evaluate_final(data, report, ledger_path, *, idea, engine, signal_fn, simulator):
    """Evaluate only an already-qualified candidate, sharing the anti-reuse ledger."""
    head, fin = report["development_window"], bounds(data)
    plan = report["planned_bars"]
    if (type(plan) is not int or plan<500 or head["bars"] != plan*4//5
            or report["train_bars"] != plan*3//5
            or report["final_bars"] != plan-plan*4//5):
        raise ValueError("development split not registered")
    if (list(scope(data)) != report["source_scope"]
            or instrument_terms(data.receipt) != instrument_terms(report["data_receipt"])):
        raise ValueError("different provider/instrument/account/timeframe")
    end_dev = timestamp(head["end_exclusive"])
    start, stop = fin["first_open"],fin["end_exclusive"]
    if fin["bars"] != report["final_bars"] or timestamp(start)<end_dev:
        raise ValueError("holdout overlaps development or bar count differs")
    if scope(data)[0]=="binance" and timestamp(start)!=end_dev:
        raise ValueError("unexpected gap at Binance development boundary")
    # Do not let a repacked CSV or alternate timeframe reset the same
    # provider/symbol window. Outcome is not read until reservation commits.
    key = canonical(scope(data)[:2])
    h = digest(report)
    db = bind_final_database(ledger_path)
    try:
        db.execute("BEGIN IMMEDIATE")
        same = db.execute("""SELECT 1 FROM final_runs WHERE development_digest=?
            OR (scope=? AND start<? AND stop>?) LIMIT 1""",(h,key,stop,start)).fetchone()
        if same:
            raise ValueError("candidate or overlapping holdout already used")
        db.execute("INSERT INTO final_runs VALUES (?,?,?,?,?,?)",
                   (key,start,stop,h,canonical(data.receipt),"attempted"))
        db.execute("COMMIT")
        checked = signal_fn(data.bars,idea)
        # Prefix check gates this exact deterministic signal path, not general
        # evidence of Pine parity/repainting absence.
        for cut in (len(checked)//4,len(checked)//2,len(checked)-1):
            if cut and checked[:cut]!=signal_fn(data.bars[:cut],idea):
                raise RuntimeError(f"prefix signal divergence at cutoff {cut}")
        result = assess(data.bars,idea,simulator=simulator)
        outcome = {"schema":1,"engine":engine,"stage":"sealed_holdout",
                   "development_sha256":h,"data_receipt":data.receipt,
                   "window":fin,"idea":asdict(idea),"verdict":result,
                   "prefix_check":"sampled_prefix_invariance_passed",
                   "selection_corrected":False,"approval":False,"live_trading":False}
        db.execute("UPDATE final_runs SET status='complete' WHERE development_digest=?",(h,))
        return outcome
    finally:
        db.close()


def arabic_report(report):
    if report["stage"] == "development":
        return ("تقرير تطوير مختبر تريد لاب\n"
                f"إعدادات مختبرة: {report['variants_tested']} لعائلة واحدة.\n"
                f"اجتاز التدريب: {report['train_passed']}.\n"
                f"اجتاز التحقق: {report['validation_passed']}.\n"
                "الاختبار النهائي منفصل ولم يُفتح في هذا التشغيل.\n"
                "لا اعتماد للتنفيذ ولا تداول حقيقي.")
    verdict = report["verdict"]
    reasons = {"insufficient_bars":"شموع غير كافية",
               "no_week_with_enough_bars":"لا يوجد أسبوع ببيانات كافية",
               "worst_week_drawdown_exceeds_4_percent":"تجاوز تراجع أسوأ أسبوع ٤٪"}
    def localized(code):
        if code.startswith("sample_below"): return "عينة صفقات غير كافية: " + code.split("@")[-1]
        if code.startswith("base_research_gate"): return "لم يجتز فحص الأداء: " + code.split("@")[-1]
        return reasons[code]
    return ("تقرير الاختبار النهائي المستقل\n"
            +("اجتاز الفحوص المحدودة." if verdict["passed"] else
              "أسباب الرفض: "+"؛ ".join(map(localized,verdict["reasons"])))
            +"\nلا اعتماد للتنفيذ. تصحيح الانتقاء الإحصائي غير منفّذ.")


def main():
    from market_data import load_dataset
    p=argparse.ArgumentParser(description=__doc__)
    commands=p.add_subparsers(dest="command",required=True)
    for name in ("research","judge"):
        c=commands.add_parser(name)
        c.add_argument("csv",type=Path)
        c.add_argument("manifest",type=Path)
        c.add_argument("--output",type=Path,required=True)
        if name=="research":
            c.add_argument("--study-bars",type=int,required=True)
        else:
            c.add_argument("--proposal",type=Path,required=True)
            c.add_argument("--ledger",type=Path,required=True)
    a=p.parse_args()
    if a.output.exists():
        p.error("output exists; use a new output path")
    try:
        if a.command == "research":
            report = development(load_dataset(a.csv,a.manifest), a.study_bars)
        else:
            proposal=json.loads(a.proposal.read_text(encoding="utf-8"))
            sealed_candidate(proposal)  # Reject before even opening the final CSV.
            report=judge_final(load_dataset(a.csv,a.manifest),proposal,a.ledger)
        report["arabic_report"] = arabic_report(report)
        with a.output.open("x",encoding="utf-8") as f:
            f.write(json.dumps(report,ensure_ascii=False,indent=2,allow_nan=False)+"\n")
        print(report["arabic_report"])
    except (LookupError,TypeError,ValueError) as e:
        p.error(str(e))


if __name__ == "__main__":
    main()
