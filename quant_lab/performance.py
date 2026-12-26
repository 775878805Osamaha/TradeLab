"""Offline QuantStats reference checks on vetted equity, not promotion evidence."""
from __future__ import annotations

import argparse
import csv
from datetime import datetime, timedelta, timezone
from hashlib import sha256
from html import escape
from importlib.metadata import version
import json
from math import expm1, isclose, isfinite, log, log1p, sqrt
from pathlib import Path
import re
from statistics import NormalDist, mean, stdev
from time import perf_counter

from lab import Idea, simulate
from market_data import FRAMES, load_dataset

_PIN = "0.0.86"
_ABS_TOL = 2e-10
_REL_TOL = 1e-8
_MIN_TAIL = 100
_LABELS = {
    "total_return": "العائد التراكمي",
    "annual_return": "العائد السنوي المركب",
    "annual_volatility": "التقلب السنوي",
    "annual_sharpe": "شارب السنوي",
    "annual_sortino": "سورتينو السنوي",
    "max_drawdown": "أقصى تراجع",
    "calmar": "كالمار",
    "recovery_factor": "عامل التعافي",
    "normal_var_95_per_period": "القيمة المعرضة للخطر (نموذج طبيعي، 95٪ لكل فترة)",
    "normal_cvar_95_per_period": "متوسط الذيل (نموذج طبيعي، 95٪ لكل فترة)",
}


def _number(value):
    if type(value) not in (int, float):
        raise ValueError("expected real finite numeric values; no missing observations")
    try:
        result = float(value)
    except OverflowError:
        raise ValueError("non-finite numeric value") from None
    if not isfinite(result):
        raise ValueError("non-finite numeric value")
    return result


def _points(points, period):
    if not isinstance(period, timedelta) or period <= timedelta(0):
        raise ValueError("the expected observation period is required")
    rows = []
    for t, value in points:
        if not isinstance(t, datetime) or t.utcoffset() != timedelta(0):
            raise ValueError("every observation must be explicitly UTC")
        t = t.astimezone(timezone.utc)
        v = _number(value)
        if not 1e-100 <= v <= 1e100:
            raise ValueError("equity must be positive and within finite report bounds")
        if rows and t - rows[-1][0] != period:
            raise ValueError("duplicate, disordered, or missing equity observation")
        rows.append((t, v))
        if len(rows) > 1_000_001:
            raise ValueError("report sample exceeds supported limit")
    if len(rows) < 3:
        raise ValueError("at least three equity observations are required")
    return rows


def _risk_ratio(numerator, denominator):
    return numerator / denominator if denominator > 1e-15 else None


def _standalone(ts, values, n_year, risk_free):
    returns = [b/a - 1 for a, b in zip(values, values[1:])]
    if any(not isfinite(x) or x <= -1 for x in returns):
        raise ValueError("equity returns exceed supported precision")
    rf = expm1(log1p(risk_free)/n_year)
    excess = [x-rf for x in returns]
    sd = stdev(returns)
    downside = sqrt(mean([min(0, x)**2 for x in excess]))
    peak, trail = values[0], []
    months = {}
    for time, v, prior in zip(ts[1:], values[1:], values):
        peak = max(peak, v)
        trail.append(v/peak-1)
        # A period is attributed to the UTC month in which it closes.
        key = time.strftime("%Y-%m")
        months[key] = months.get(key, 1) * (v/prior)
    drawdown = min(0, min(trail))
    long_enough = len(returns) >= n_year
    annual = expm1((log(values[-1])-log(values[0])) * n_year/len(returns)) if long_enough else None
    normal = NormalDist()
    z = normal.inv_cdf(.05)
    use_tail = len(returns) >= _MIN_TAIL and sd > 1e-15
    total = values[-1]/values[0]-1
    metrics = {
        "total_return": total,
        "annual_return": annual,
        "annual_volatility": sd*sqrt(n_year),
        "annual_sharpe": _risk_ratio(mean(excess)*sqrt(n_year), sd),
        "annual_sortino": _risk_ratio(mean(excess)*sqrt(n_year), downside),
        "max_drawdown": drawdown,
        "calmar": _risk_ratio(annual, -drawdown) if annual is not None else None,
        "recovery_factor": _risk_ratio(total, -drawdown),
        "normal_var_95_per_period": mean(returns)+sd*z if use_tail else None,
        "normal_cvar_95_per_period": mean(returns)-sd*normal.pdf(z)/.05 if use_tail else None,
    }
    return returns, excess, trail, {k:v-1 for k,v in months.items()}, metrics


def _reference(ts, values, returns, excess, metrics, n_year):
    import pandas as pd
    from quantstats import stats

    if version("QuantStats") != _PIN:
        raise RuntimeError(f"reference profile requires QuantStats=={_PIN}")
    series = pd.Series(returns, index=pd.DatetimeIndex(ts[1:]), dtype=float)
    exc = pd.Series(excess, index=series.index, dtype=float)
    # Force an unambiguous positive price series instead of relying on the
    # reference adapter guessing the difference between returns and 1.0 equity.
    floor = min(values)
    prices = pd.Series([100*v/floor for v in values],
                       index=pd.DatetimeIndex(ts), dtype=float)
    observed = {
        "total_return": stats.comp(series),
        "annual_volatility": stats.volatility(series, periods=n_year, prepare_returns=False),
        "max_drawdown": stats.max_drawdown(prices),
    }
    if metrics["annual_return"] is not None:
        observed["annual_return"] = stats.cagr(series, periods=n_year)
    if metrics["annual_sharpe"] is not None:
        observed["annual_sharpe"] = stats.sharpe(exc, periods=n_year)
    if metrics["annual_sortino"] is not None:
        observed["annual_sortino"] = stats.sortino(exc, periods=n_year)
    if metrics["normal_var_95_per_period"] is not None:
        observed["normal_var_95_per_period"] = stats.value_at_risk(series,prepare_returns=False)
        observed["normal_cvar_95_per_period"] = stats.conditional_value_at_risk(
            series, prepare_returns=False, method="parametric")
    return observed


def _fingerprint(rows):
    return sha256(json.dumps([[t.isoformat(),v] for t,v in rows],
                             separators=(",",":"),allow_nan=False).encode()).hexdigest()


def report_equity(points, *, period, periods_per_year, annual_risk_free, source_sha256,
                  rolling_window=24, benchmark=None, benchmark_source_sha256=None):
    if type(periods_per_year) is not int or not 1 <= periods_per_year <= 600_000:
        raise ValueError("supply an explicit number of periods per year")
    risk_free = _number(annual_risk_free)
    if not -1 < risk_free <= 10:
        raise ValueError("invalid effective annual risk-free rate")
    if not isinstance(source_sha256, str) or not re.fullmatch("[a-f0-9]{64}",source_sha256):
        raise ValueError("source SHA-256 must be supplied")
    if type(rolling_window) is not int or not 2 <= rolling_window <= 1024:
        raise ValueError("rolling window must contain 2–1024 periods")
    if (benchmark is None) != (benchmark_source_sha256 is None):
        raise ValueError("benchmark data and its source fingerprint must be supplied together")
    now = perf_counter()
    rows = _points(points, period)
    if len(rows)*rolling_window > 25_000_000:
        raise ValueError("rolling diagnostics exceed operation limit")
    ts, values = zip(*rows)
    returns, excess, trail, months, metrics = _standalone(ts,values,periods_per_year,risk_free)
    expected = metrics.copy()
    observed = _reference(ts,values,returns,excess,metrics,periods_per_year)
    parity = {}
    for metric, val in observed.items():
        v = float(val)
        ok = isfinite(v) and isclose(v, expected[metric],abs_tol=_ABS_TOL,rel_tol=_REL_TOL)
        parity[metric] = {"independent":expected[metric],"quantstats": v if isfinite(v) else None,
                          "status":"match" if ok else "mismatch"}
        if not ok:
            metrics[metric] = None
    # Derived numbers are also suppressed when a prerequisite is disputed.
    if metrics["annual_return"] is None or metrics["max_drawdown"] is None:
        metrics["calmar"] = None
    if metrics["total_return"] is None or metrics["max_drawdown"] is None:
        metrics["recovery_factor"] = None
    rolling = []
    for right in range(rolling_window,len(rows)):
        left=right-rolling_window
        window=excess[left:right]
        rolling.append({"at":ts[right].isoformat(),
                        "return":values[right]/values[left]-1,
                        "annual_sharpe":_risk_ratio(mean(window)*sqrt(periods_per_year),stdev(window))})
    benchmark_record=None
    if benchmark is not None:
        if not isinstance(benchmark_source_sha256,str) or not re.fullmatch("[a-f0-9]{64}",benchmark_source_sha256):
            raise ValueError("benchmark source SHA-256 must be supplied")
        b=_points(benchmark,period)
        if tuple(t for t,_ in b)!=ts:
            raise ValueError("benchmark must use the exact same UTC equity grid")
        b_return=b[-1][1]/b[0][1]-1
        benchmark_record={"source_sha256":benchmark_source_sha256,"equity_sha256":_fingerprint(b),
                          "total_return":b_return,
                          "excess_total_return":None if metrics["total_return"] is None
                          else metrics["total_return"]-b_return}
    return {
        "scope":"historical_diagnostics_only_not_strategy_approval",
        "source_sha256":source_sha256, "equity_sha256":_fingerprint(rows),
        "bars":len(returns), "period_seconds":period.total_seconds(),
        "periods_per_year":periods_per_year,"annual_risk_free":risk_free,
        "reference":f"QuantStats {_PIN}","absolute_tolerance":_ABS_TOL,
        "relative_tolerance":_REL_TOL,
        "status":"mismatch" if any(p["status"]=="mismatch" for p in parity.values()) else "verified",
        "metrics":metrics, "parity":parity,
        "monthly_return_utc_close_group":months,
        "rolling_window_periods":rolling_window,"rolling":rolling,"benchmark":benchmark_record,
        "underwater":[{"at":t.isoformat(),"drawdown":v} for t,v in zip(ts[1:],trail)],
        "runtime_ms":(perf_counter()-now)*1e3,
        "trade_metrics":None,"live_trading":False,
    }


def from_simulation(dataset, idea, *, periods_per_year, annual_risk_free):
    interval = FRAMES[dataset.receipt["timeframe"]]
    period = timedelta(seconds=interval)
    sim = simulate(dataset.bars, idea, capture=True)
    points = [(dataset.bars[0].time, 1.0)] + [
        (bar.close_time,equity) for bar,equity in zip(dataset.bars,sim["equity"],strict=True)]
    report = report_equity(points,period=period,periods_per_year=periods_per_year,
                           annual_risk_free=annual_risk_free,source_sha256=dataset.receipt["sha256"])
    report["scope"] = "development_simulation_not_out_of_sample_or_approval"
    report["idea"] = {"fast":idea.fast,"slow":idea.slow,"edge":idea.edge}
    report["trade_metrics"] = {k:sim[k] for k in (
        "net_profit","profit_factor","expectancy","win_rate","average_trade",
        "max_consecutive_losses","transaction_costs","trades")}
    events = sim["events"]
    report["trade_metrics"]["average_holding_seconds"] = mean(
        (datetime.fromisoformat(ex["at"])-datetime.fromisoformat(en["at"])).total_seconds()
        for en,ex in zip(events[::2],events[1::2],strict=True)
    ) if events else None
    for key, simulation in (("total_return",sim["return"]),("max_drawdown",-sim["max_drawdown"])):
        compared=report["metrics"][key]
        match=compared is not None and isclose(compared,simulation,abs_tol=_ABS_TOL,rel_tol=_REL_TOL)
        report["parity"][key]["tradelab_simulation_summary"] = simulation
        if not match:
            report["status"] = "mismatch"
            report["parity"][key]["status"] = "mismatch"
            report["metrics"][key]=None
            report["metrics"]["recovery_factor"]=None
            if key=="max_drawdown":
                report["metrics"]["calmar"]=None
    return report


def write_csv(report,path):
    with Path(path).open("x",encoding="utf-8-sig",newline="") as f:
        writer=csv.writer(f)
        writer.writerow(("metric","value","status"))
        for k,v in report["metrics"].items():
            writer.writerow((k,"" if v is None else v,
                             report["parity"].get(k,{}).get("status","unavailable" if v is None else "derived")))


def write_arabic_html(report,path):
    status = "متطابق ضمن الحدود الموثقة" if report["status"]=="verified" else "اختلاف؛ لا تعتمد النتائج المتأثرة"
    rows = []
    for key,val in report["metrics"].items():
        label = _LABELS.get(key,key)
        rendered = "غير متاح" if val is None else f"{val:.8g}"
        rows.append(f"<tr><th>{escape(label)}</th><td>{escape(rendered)}</td></tr>")
    source = escape(report["source_sha256"])
    with Path(path).open("x",encoding="utf-8") as f:
        f.write('<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8">'
                '<title>تقرير أداء تريد لاب</title><h1>تقرير أداء تريد لاب</h1>'
                '<p>بحث تاريخي فقط. النتائج ليست اعتمادًا لاستراتيجية ولا دليل أداء مستقبلي.</p>'
                f'<p>{escape(status)}</p><p>بصمة المصدر: <code dir="ltr">{source}</code></p>'
                f'<p>عدد الفترات في السنة: {report["periods_per_year"]}. '
                f'المعدل السنوي الخالي من المخاطر: {report["annual_risk_free"]:.6g}.</p>'
                '<table><thead><tr><th>المقياس</th><th>القيمة (العوائد كسور عشرية)</th></tr></thead>'
                f'<tbody>{"".join(rows)}</tbody></table></html>')


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("csv");p.add_argument("manifest")
    p.add_argument("--periods-per-year",type=int,required=True)
    p.add_argument("--annual-risk-free",type=float,required=True)
    p.add_argument("--json",type=Path,required=True);p.add_argument("--html",type=Path)
    p.add_argument("--csv-report",type=Path)
    a=p.parse_args()
    report=from_simulation(load_dataset(a.csv,a.manifest),Idea(fast=5,slow=15,edge=0.001),
                           periods_per_year=a.periods_per_year,annual_risk_free=a.annual_risk_free)
    with a.json.open("x",encoding="utf-8") as f:
        json.dump(report,f,ensure_ascii=False,indent=2,allow_nan=False)
    if a.html:write_arabic_html(report,a.html)
    if a.csv_report:write_csv(report,a.csv_report)
    return 0 if report["status"]=="verified" else 1


if __name__=="__main__":
    raise SystemExit(main())
