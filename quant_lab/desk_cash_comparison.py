"""Versioned development-only Binance Spot cash simulation; no order authority."""
from dataclasses import dataclass, replace
from datetime import datetime, timedelta, timezone
from decimal import Decimal, ROUND_CEILING, ROUND_FLOOR, localcontext
from hashlib import sha256
import json
import math
from pathlib import Path
from random import Random
import re
from statistics import fmean, stdev
from time import monotonic

from desk_agent_ablation import TrainingEvidence, _decision
from experiment_identity import load_verified_record, read_record
from history_engine.backtest import BacktestCancelled, BacktestScope
from intent_backtest import _engine_hash, _ms
from market_data import FRAMES
from pine_runtime import Bar, PineRuntime
from pipeline import canonical
from research_worker_lease import own_research_worker

SCHEMA = "tradelab.quant.desk-cash-spot.v2"
SCOPE = "owner_local_development_comparison_only"
FLAGS = dict(qualification=False, holdout_read=False, execution_allowed=False,
             live_order_authority=False, paper_eligible=False, risk_approval=False)
ARMS = ("zero", "single", "multi")
BOOKS = ("curve", "fills", "closed", "rejections")
WINDOWS = (8, 16, 32)
PINE = """//@version=6
indicator("TradeLab cash EMA intent")
window = input.int(16, "Window")
average = ta.ema(close, window)
plot(bar_index < window ? 0 : close > average ? 1 : close < average ? -1 : 0, "Cash intent")
"""
D = Decimal
MAX_ROWS = 2400
MAX_BLOB = 768 * 1024
MAX_REPORTS = 24
HASH = re.compile(r"[0-9a-f]{64}\Z")


@dataclass(frozen=True, slots=True)
class Terms:
    capital: Decimal = D("10000")
    allocation: Decimal = D("0.95")
    fee: Decimal = D("0.001")
    tick: Decimal = D("0.01")
    slippage_ticks: int = 1
    quantity_step: Decimal = D("0.00001")
    minimum_notional: Decimal = D("5")

    def validate(self):
        numbers = (self.capital, self.allocation, self.fee, self.tick,
                   self.quantity_step, self.minimum_notional)
        if (any(type(x) is not D or not x.is_finite() or x < 0 or
                x.adjusted() > 12 or x.as_tuple().exponent < -12 for x in numbers)
                or min(self.capital, self.tick, self.quantity_step) <= 0
                or not 0 < self.allocation <= 1 or self.fee >= 1
                or type(self.slippage_ticks) is not int or not 0 <= self.slippage_ticks <= 100):
            raise ValueError("invalid cash comparison terms")

    def wire(self):
        return {"initial_capital": fmt(self.capital), "allocation": fmt(self.allocation),
                "commission_pct_per_fill": fmt(self.fee * 100),
                "price_tick": fmt(self.tick), "slippage_ticks": self.slippage_ticks,
                "quantity_step": fmt(self.quantity_step), "minimum_notional": fmt(self.minimum_notional),
                "filter_evidence": "explicit_research_assumption_not_historical_exchange_info",
                "execution": "confirmed_close_intent_next_available_open",
                "buy_sizing": "floor_cash_fraction_including_fee_at_fill_price",
                "sell_sizing": "entire_open_lot_at_next_open_or_reject",
                "end": "mark_at_close_keep_inventory_recorded",
                "short": False, "leverage": False}


def fmt(x):
    return format(x, "f")


def _series(bars, window, stop, scope):
    if window is None:
        return (0,) * len(bars)
    runtime = PineRuntime(PINE, inputs={"Window": window},
                          chart_symbol=scope.pine_symbol(), chart_timeframe=scope.pine_timeframe())
    series = []
    for bar in bars:
        stop()
        result = runtime.step(Bar(_ms(bar.time), _ms(bar.close_time), bar.open,
                                  bar.high, bar.low, bar.close, bar.volume))
        data = result.plots
        if len(data) != 1 or data[0][1] not in (-1, 0, 1):
            raise ValueError("Pine cash intent unavailable")
        series.append(int(data[0][1]))
    return tuple(series)


def _metrics(curve, closed, period_seconds):
    daily = 365 * 86400 / period_seconds
    returns = [float(b / a - 1) for a, b in zip(curve, curve[1:])]
    excess = fmean(returns) if returns else None
    vol = stdev(returns) if len(returns) >= 2 else None
    downside = math.sqrt(fmean(min(0, x) ** 2 for x in returns)) if returns else 0
    wins = [x for x in closed if x > 0]
    losses = [x for x in closed if x < 0]
    return {"sharpe": excess / vol * math.sqrt(daily) if vol else None,
            "sortino": excess / downside * math.sqrt(daily) if downside else None,
            "profit_factor": fmt(sum(wins) / -sum(losses)) if losses else None,
            "expectancy": fmt(sum(closed) / len(closed)) if closed else None,
            "win_rate": len(wins) / len(closed) if closed else None,
            "return_samples": len(returns),
            "annual_periods": daily, "risk_free_rate": 0}


def simulate(bars, signals, terms, *, stop=lambda: None, ledger=True):
    """Flat-only starting account, finite next-open orders, precise journal."""
    terms.validate()
    if len(bars) != len(signals) or not 1 <= len(bars) <= MAX_ROWS:
        raise ValueError("cash simulation range mismatch")
    with localcontext() as ctx:
        ctx.prec = 80
        cash, units, gain, fees = terms.capital, D(0), D(0), D(0)
        peak, worst = cash, D(0)
        lot = pending = None
        fills, trades, rejected, curve = [], [], [], []
        equities, pnls = [cash], []
        for row, (bar, signal) in enumerate(zip(bars, signals)):
            stop()
            op, close = D(str(bar.open)), D(str(bar.close))
            opened, ended = _ms(bar.time), _ms(bar.close_time)
            if (not op.is_finite() or not close.is_finite() or min(op, close) <= 0
                    or max(op, close) > D("1e12") or signal not in (-1, 0, 1)
                    or (row and bars[row - 1].close_time != bar.time)):
                raise ValueError("invalid cash candle or Pine intent")
            if pending:
                side, signal_utc = pending
                buy = side == "buy"
                direction = ROUND_CEILING if buy else ROUND_FLOOR
                price = ((op / terms.tick).to_integral_value(rounding=direction)
                         + (terms.slippage_ticks if buy else -terms.slippage_ticks)) * terms.tick
                if price <= 0:
                    reason = "invalid_slipped_price"
                else:
                    qty = (((cash * terms.allocation) /
                           (price * (1 + terms.fee) * terms.quantity_step))
                           .to_integral_value(rounding=ROUND_FLOOR) * terms.quantity_step) if buy else units
                    notional = qty * price
                    fee = notional * terms.fee
                    reason = ("insufficient_balance" if qty <= 0 or
                              (buy and notional + fee > cash) else
                              "below_minimum_notional" if notional < terms.minimum_notional else "")
                if reason:
                    rejected.append({"side": side, "signal_ms": signal_utc, "open_ms": opened, "reason": reason})
                else:
                    before = cash
                    fees += fee
                    if buy:
                        cash -= notional + fee
                        units = qty
                    else:
                        cash += notional - fee
                        units = D(0)
                    if cash < 0 or units < 0:
                        raise ValueError("negative balance after simulated fill")
                    fill = {"fill": len(fills), "side": side, "signal_ms": signal_utc,
                            "open_ms": opened, "price": fmt(price), "quantity": fmt(qty),
                            "notional": fmt(notional), "fee": fmt(fee),
                            "cash_before": fmt(before), "cash_after": fmt(cash), "units_after": fmt(units)}
                    fills.append(fill)
                    if buy:
                        lot = (fill["fill"], notional + fee)
                    else:
                        net = notional - fee - lot[1]
                        gain += net
                        pnls.append(net)
                        trades.append({"entry_fill": lot[0], "exit_fill": fill["fill"], "net": fmt(net)})
                        lot = None
                pending = None
            final_equity = cash + units * close
            peak = max(peak, final_equity)
            drawdown = peak - final_equity
            worst = max(worst, drawdown)
            equities.append(final_equity)
            if ledger:
                curve.append({"close_ms": ended, "equity": fmt(final_equity), "cash": fmt(cash),
                              "units": fmt(units), "drawdown": fmt(drawdown)})
            if (units == 0 and signal == 1) or (units > 0 and signal == -1):
                pending = ("buy" if signal == 1 else "sell", ended)
        if pending:
            rejected.append({"side": pending[0], "signal_ms": pending[1], "open_ms": None,
                             "reason": "end_of_window_no_next_open"})
        summary = {"bars": len(bars), "fills": len(fills), "closed_trades": len(trades),
                   "rejection_count": len(rejected), "net_profit": fmt(final_equity - terms.capital),
                   "realized": fmt(gain),
                   "unrealized": fmt(units * close - lot[1] if lot else D(0)),
                   "equity": fmt(final_equity), "cash": fmt(cash), "open_units": fmt(units),
                   "max_drawdown": fmt(worst), "trading_fees": fmt(fees),
                   **_metrics(equities, pnls, (bars[0].close_time - bars[0].time).total_seconds())}
        return summary, {"curve": curve, "fills": fills, "closed": trades, "rejections": rejected}


def _json_bytes(value):
    return canonical(value).encode()


def _digest(value):
    return sha256(_json_bytes(value)).hexdigest()


def _artifact(lab, wire):
    data = _json_bytes(wire)
    if len(data) > MAX_BLOB:
        raise ValueError("cash comparison evidence exceeds artifact quota")
    return lab.put(data)


def _lookup(lab, intent):
    if type(intent) is not str or HASH.fullmatch(intent) is None:
        raise ValueError("invalid cash comparison intent")
    with lab.queue._transaction() as db:
        table = db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='desk_cash_reports_v2'").fetchone()
        row = db.execute("SELECT report FROM desk_cash_reports_v2 WHERE intent=?", (intent,)).fetchone() if table else None
    return row[0] if row else None


def read(lab, intent):
    pin = _lookup(lab, intent)
    if not pin:
        return None
    record = read_record(lab, intent)
    raw = lab.get(pin, max_bytes=32768)
    report = json.loads(raw)
    if (not record or _json_bytes(report) != raw or report["schema"] != SCHEMA
            or report["scope"] != SCOPE or report["experiment_sha256"] != intent
            or report["development_data_sha256"] != record["development_data_sha256"]
            or any(report.get(k) is not False for k in FLAGS)):
        raise ValueError("invalid cash comparison identity")
    return report


def _read_book(lab, intent, arm):
    if arm not in ARMS:
        raise ValueError("invalid cash comparison arm")
    report = read(lab, intent)
    if not report:
        raise ValueError("cash report not found")
    index = next(a for a in report["forward"] if a["arm"] == arm)
    digest = index["ledger_sha256"]
    raw = lab.get(digest, max_bytes=MAX_BLOB)
    ledger = json.loads(raw)
    if (_json_bytes(ledger) != raw or ledger["experiment_sha256"] != intent
            or ledger["schema"] != SCHEMA + ".ledger"
            or ledger["development_data_sha256"] != report["development_data_sha256"]):
        raise ValueError("cash ledger identity mismatch")
    return report, index, ledger


def ledger_page(lab, intent, arm, kind, offset=0, limit=32):
    if (kind not in BOOKS or type(offset) is not int
            or type(limit) is not int or not 0 <= offset <= MAX_ROWS + 1 or not 1 <= limit <= 32):
        raise ValueError("invalid cash ledger page")
    _, _, ledger = _read_book(lab, intent, arm)
    entries = ledger[kind]
    return {"scope": SCOPE, "intent": intent, "arm": arm, "kind": kind,
            "offset": offset, "total": len(entries), "rows": entries[offset:offset+limit], **FLAGS}


def verify_quantstats_equity(lab, intent, arm):
    """Use the existing independent metrics adapter over exactly the v2 equity.

    Availability is optional. Results never become a new execution engine
    or change completion/identity of the underlying cash simulation.
    """
    from importlib.metadata import PackageNotFoundError, version
    try:
        if version("QuantStats") != "0.0.86":
            raise PackageNotFoundError("QuantStats")
    except PackageNotFoundError:
        return {"status": "unavailable", "reason": "quantstats_profile_not_installed", **FLAGS}
    from performance import report_equity
    report, index, ledger = _read_book(lab, intent, arm)
    if index["status"] == "abstained":
        return {"status": "abstained", "reason": "no_strategy_selected", **FLAGS}
    frequency = FRAMES[report["timeframe"]]
    step = timedelta(seconds=frequency)
    first_close = datetime.fromtimestamp(ledger["curve"][0]["close_ms"] / 1000, timezone.utc)
    points = [(first_close - step, float(report["conditions"]["initial_capital"]))]
    points.extend((datetime.fromtimestamp(x["close_ms"] / 1000, timezone.utc), float(x["equity"]))
                  for x in ledger["curve"])
    observed = report_equity(points, period=step, periods_per_year=365*86400//frequency,
                             annual_risk_free=0, source_sha256=index["ledger_sha256"])
    return {"status": observed["status"], "reference": observed["reference"], "arm": arm,
            "scope": "same_equity_metrics_only_not_execution_parity",
            "source_sha256": observed["source_sha256"], "equity_sha256": observed["equity_sha256"],
            "bars": observed["bars"], "metrics": observed["metrics"], "parity": observed["parity"], **FLAGS}


def _monte(rows, stop):
    # Independent descriptive bootstrap of forward returns, never a forecast.
    equity = [D(x["equity"]) for x in rows]
    returns = [float(b / a) for a, b in zip(equity, equity[1:])]
    if len(returns) < 40:
        return None
    rng, terminal, block = Random(406), [], 8
    for _ in range(256):
        stop()
        points = []
        while len(points) < len(returns):
            n = rng.randrange(len(returns) - block + 1)
            points += returns[n:n + block]
        terminal.append(math.prod(points[:len(returns)]) - 1)
    terminal.sort()
    return {"samples": 256, "block_bars": block, "seed": 406,
            "baseline_forward_terminal_return_p05": terminal[12],
            "baseline_forward_terminal_return_p50": terminal[127],
            "baseline_forward_terminal_return_p95": terminal[242],
            "interpretation": "descriptive_same_development_forward_not_independent_validation"}


def run(lab, intent, *, cancelled=lambda: False, timeout_seconds=24):
    if type(timeout_seconds) not in (float, int) or not 0 < timeout_seconds <= 30:
        raise ValueError("invalid cash comparison deadline")
    deadline = monotonic() + timeout_seconds

    def stop():
        if cancelled() or monotonic() >= deadline:
            raise BacktestCancelled("cash comparison paused or expired")

    with own_research_worker(lab):
        stop()
        prior = read(lab, intent)
        if prior is not None:
            return prior
        with lab.queue._transaction() as db:
            table = db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='desk_cash_reports_v2'").fetchone()
            if table and db.execute("SELECT count(*) FROM desk_cash_reports_v2").fetchone()[0] >= MAX_REPORTS:
                raise ValueError("cash comparison report quota reached")
        record, data = load_verified_record(lab, intent)
        meta, bars = data.receipt, data.bars
        if (meta["provider"] != "binance" or meta["scope"].get("market") != "spot"
                or meta.get("price_basis") != "last_trade" or not 400 <= len(bars) <= MAX_ROWS
                or meta["symbol"] not in ("BTCUSDT", "ETHUSDT") or meta.get("tick_size") is None):
            raise ValueError("only the qualified development Spot tape can be replayed")
        if any(a.close_time != b.time for a, b in zip(bars, bars[1:])):
            raise ValueError("cash comparison requires gap-free data")
        terms = Terms(tick=D(meta["tick_size"]),
                      quantity_step=D("0.00001") if meta["symbol"] == "BTCUSDT" else D("0.0001"))
        frame = FRAMES[meta["timeframe"]] * 1000
        scope = BacktestScope("binance", meta["symbol"], frame, _ms(bars[0].time),
                              _ms(bars[-1].close_time), _ms(bars[-1].close_time), MAX_ROWS)
        scope.expected_bars()

        def training(end):
            t = bars[:end]
            rows = {w: simulate(t, _series(t, w, stop, scope), terms, stop=stop, ledger=False)[0]
                    for w in WINDOWS}
            selection = _decision(tuple(TrainingEvidence(w, D(rows[w]["net_profit"]),
                                       D(rows[w]["max_drawdown"]), rows[w]["closed_trades"]) for w in WINDOWS))
            return rows, selection

        split = len(bars) * 3 // 5
        training_rows, decision = training(split)
        f = bars[split+5:]
        choices = (16, decision["single_nomination"], decision["multi_selection"])
        report_rows, books = [], []
        monte = None
        for arm, w in zip(ARMS, choices):
            summary, data_rows = simulate(f, _series(f, w, stop, scope), terms, stop=stop)
            books.append({"schema": SCHEMA + ".ledger", "experiment_sha256": intent,
                "development_data_sha256": record["development_data_sha256"], **data_rows})
            report_rows.append({"arm": arm, "window": w, "status": "abstained" if w is None else "simulated",
                                **summary})
            if arm == "zero":
                monte = _monte(data_rows["curve"], stop)
        baseline_signal = _series(f, 16, stop, scope)
        sensitivity = []
        for multiplier in (1, 2):
            tested = replace(terms, fee=terms.fee * multiplier,
                             slippage_ticks=terms.slippage_ticks * multiplier)
            seen = simulate(f, baseline_signal, tested, stop=stop, ledger=False)[0]
            sensitivity.append({"baseline_window": 16, "cost_multiplier": multiplier,
                                "commission_pct_per_fill": fmt(tested.fee * 100),
                                "slippage_ticks": tested.slippage_ticks,
                                **{k: seen[k] for k in ("net_profit", "trading_fees", "fills",
                                                         "closed_trades", "max_drawdown")}})
        folds = []
        # Separate descriptive walk-forward on the same allowed development tape:
        # refit each expanding prefix, reset starting capital, gap, then freeze.
        for train_fraction, end_fraction in ((50,65),(65,80),(80,100)):
            begin, end = len(bars)*train_fraction//100, len(bars)*end_fraction//100
            _, chosen = training(begin)
            w = chosen["single_nomination"]
            out = bars[begin+5:end]
            oos = simulate(out, _series(out, w, stop, scope), terms, stop=stop, ledger=False)[0]
            folds.append({"train_range": [0, begin], "embargo_range": [begin, begin+5],
                         "forward_range": [begin+5, end], "window": w,
                         "status": "abstained" if w is None else "simulated", **oos})
        report = {"schema": SCHEMA, "scope": SCOPE, "experiment_sha256": intent,
            "development_data_sha256": record["development_data_sha256"],
            "pine_engine_sha256": _engine_hash(), "signal_sha256": sha256(PINE.encode()).hexdigest(),
            "cash_model_sha256": sha256(Path(__file__).read_bytes()).hexdigest(),
            "terms_sha256": _digest(terms.wire()), "conditions": terms.wire(), "symbol": meta["symbol"], "timeframe": meta["timeframe"],
            "train_range": [0, split], "embargo_range": [split, split+5], "forward_range": [split+5,len(bars)],
            "training": {str(w): s for w, s in training_rows.items()},
            "forward": report_rows, "walk_forward": folds,
            "cost_sensitivity_baseline": sensitivity,
            "walk_forward_semantics": "expanding_reselected_each_fold_development_only",
            "baseline_monte_carlo": monte, "status": "available",
            "engines": {"pine": "signal_executed", "cash_spot": "simulated",
                        "quantstats": "not_run", "vectorbt": "not_run", "freqtrade": "not_run"},
            **FLAGS}
        stop()
        for row, book in zip(report_rows, books):
            row["ledger_sha256"] = _artifact(lab, book)
        digest = _artifact(lab, report)
        with lab.queue._transaction() as db:
            db.execute("CREATE TABLE IF NOT EXISTS desk_cash_reports_v2 (intent TEXT PRIMARY KEY, report TEXT NOT NULL)")
            if db.execute("SELECT count(*) FROM desk_cash_reports_v2").fetchone()[0] >= MAX_REPORTS:
                raise ValueError("cash comparison report quota reached")
            db.execute("INSERT INTO desk_cash_reports_v2 VALUES (?, ?)", (intent, digest))
        return read(lab, intent)
