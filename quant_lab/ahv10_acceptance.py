"""Private, opt-in AHV10 acceptance replay. No network or credential access.

The checked-in manifest identifies the immutable evidence. The original
script, native exports and private local receipts are never copied into Git.
"""
from __future__ import annotations

import argparse
from collections import defaultdict
from dataclasses import asdict
from datetime import datetime, timezone
from decimal import Decimal as D
from hashlib import sha256
from io import BytesIO
import json
import os
import re
from pathlib import Path
from time import perf_counter

from ahv10_acceptance_metrics import diagnostic
from pine_context_archive import read_native_batch, combine_batches
from pine_equity_sizing import EquityPercentSizing
from pine_frontend import compile_pine
from pine_margin import MarginPolicy
from pine_native_strategy_logs import read_native_strategy_logs
from pine_native_trade_list import read_trade_list
from pine_runtime import Bar, PineRuntime

PIN = {
    "source": "c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7",
    "warmup/gold_A.csv": "3f5d8a0523f9e7ceb02114fd02668d1b298d8739b1d897789a7287f23f6adde8",
    "warmup/gold_B.csv": "838dc0899d4be65129f908b791586f23cd5f5ae4772350d3dd5b3c241cd16406",
    "warmup/gold_C.csv": "2911f4479df4d6f1a6b2a6ffa39d811a28ba84206e04b0269488edb58c192075",
    "warmup/silver_A.csv": "258a1e08a0d8ceb2828b8cd4424774ddc0f385347a66db25183c058c02d01e6d",
    "warmup/silver_B.csv": "b40407101ed430975b9a53795a9b766cee7a6a8984eb5bb63bf7f475885f6134",
    "warmup/silver_C.csv": "d88411de007dd0e1ac98e687ecd4b61fa57878eb641e23a5acb63070df359d9f",
    "Native_AHV10_Observer_297.csv": "471c324804f0ff303642509a342f6e9a0bed4bc23cb1994d405dc7f53c6e8680",
    "Native_AHV10_List_Of_Trades.csv": "f4242a1c1bee360cc5845a1214a13faa4a55e5cccc6e15d378ccf46c01b35913",
    "Native_AHV10_Official_Strategy_Report.xlsx": "32849de03bfd329818e1c899399174a77f77e8b0d5455b98720a24f586f7bc5c",
}
CAPTURE_FAMILY = "fbda5ab439584863eec3e236b398ee43b6493846e59ffd88160d15717aa4141b"
ORIGIN = int(datetime(2025, 1, 1, 23, tzinfo=timezone.utc).timestamp()) * 1000
PLOTS = {"buy": "AHV9 Buy", "sell": "AHV9 Sell", "raw_stop": "AHV9 RawStop", "target": "AHV9 Target"}
APPENDIX = ('\nplot(buy ? 1 : 0,"AHV9 Buy")\nplot(sell ? 1 : 0,"AHV9 Sell")\n'
            'plot(curStop,"AHV9 RawStop")\nplot(targetLine,"AHV9 Target")\n')
FULL_STATE_APPENDIX = '\nplot((tradeNow or inPos) ? 1 : 0,"AHV11 Exit Update Requested")\n'
PROPERTIES = {
    "Symbol": "TVC:GOLD", "Timeframe": "1 hour", "Point value": "1",
    "Chart type": "Candles", "Currency": "USD", "Tick size": "0.001",
    "Initial capital": "10000", "Default order size": "100% of equity",
    "Pyramiding": "0 orders", "Commission": "0", "Slippage": "0 ticks",
    "Long leverage": "1x", "Short leverage": "1x", "Script execution": "On bar close",
    "Bar detalization": "Default (4 ticks per bar)", "Limit order execution": "Requested price",
    "Order execution delay": "None",
}


class AcceptanceError(ValueError):
    pass


def require(ok, message):
    if not ok:
        raise AcceptanceError(message)


def checked_bytes(path, key):
    result = path.read_bytes()
    require(sha256(result).hexdigest() == PIN[key], f"immutable evidence hash mismatch: {key}")
    return result


def native_inputs(raw, source):
    from openpyxl import load_workbook  # optional, only for the private replay
    workbook = load_workbook(BytesIO(raw), read_only=True, data_only=True)
    try:
        rows = tuple(workbook["Properties"].values)[1:]
        props = dict(rows)
        require(len(rows) == len(props), "duplicate native property title")
        require(all(props.get(k) == v for k, v in PROPERTIES.items()), "native strategy properties changed")
        compiled = compile_pine(source)
        require(dict(compiled.indicator_options).get("process_orders_on_close") is True,
                "source must process orders on close")
        entries = {}
        for stmt in compiled.statements:
            e = stmt.expr
            if e.tag != "call" or not str(e.value).startswith("input."):
                continue
            kind = e.value.split(".")[1]
            title = e.args[1].value
            require(title in props and title not in entries, "unresolved or duplicate pinned input title")
            raw_value = str(props[title])
            if kind == "bool":
                require(raw_value in {"On", "Off"}, f"invalid boolean input: {title}")
                value = raw_value == "On"
            elif kind == "session":
                m = re.fullmatch(r"([0-9]{2}):([0-9]{2}) — ([0-9]{2}):([0-9]{2})", raw_value)
                require(m is not None, f"unrecognized native session display: {title}")
                value = m.expand(r"\1\2-\3\4")
            elif kind in {"float", "int"}:
                value = {"float": float, "int": int}[kind](D(raw_value))
            else:
                value = raw_value
            entries[title] = value
        require(len(entries) == 87, "native input count differs from pinned source")
        return entries
    finally:
        workbook.close()


def close_row(x, chart):
    row = asdict(x)
    row.update(entry_time=chart[x.entry_bar].time, exit_time=chart[x.exit_bar].time,
               fee=x.entry_fee+x.exit_fee)
    return row


def compare_closes(native, local):
    require(len(native) == len(local) == 234, f"closed ledger count: {len(native)} native, {len(local)} local")
    expected_counts = {"BUY EXIT": 137, "SELL EXIT": 82, "Margin call": 15}
    counts = {key: 0 for key in expected_counts}
    for a, b in zip(native, local):
        expected = dict(entry_time=a.entry_ms, exit_time=a.exit_ms, direction=a.side,
                        entry_price=a.entry_price, exit_price=a.exit_price, quantity=a.size,
                        entry_id=a.entry_id, exit_id="Close position order" if a.exit_id=="Margin call" else a.exit_id)
        for key, value in expected.items():
            require(value == b[key], f"close {a.number}, {key}: native {value!r}, local {b[key]!r}")
        require(a.exit_id in counts, f"unexpected native exit ID at close {a.number}")
        counts[a.exit_id] += 1
        require(abs(a.net_profit_displayed - b["net_profit"]) <= D(".005"), f"close {a.number}: net P&L")
        require(abs(a.commission_displayed - b["fee"]) <= D(".005"), f"close {a.number}: fee")
    require(counts == expected_counts, f"native exit distribution changed: {counts}")


def compare_margins(native, events):
    groups = defaultdict(list)
    for trade in native:
        groups[trade.entry_ms, trade.entry_id, trade.side, trade.entry_price].append(trade)
    expected = []
    for trade in native:
        if trade.exit_id != "Margin call":
            continue
        group = groups[trade.entry_ms, trade.entry_id, trade.side, trade.entry_price]
        tails = [r for r in group if r.number > trade.number]
        require(tails and tails[-1].exit_id != "Margin call",
                f"remaining quantity not independently inferable for close {trade.number}")
        remaining = sum((r.size for r in tails), D(0))
        expected.append((trade.exit_ms, trade.exit_price, trade.size, remaining))
    require(len(expected) == len(events) == 15, "native and local margin count must both equal 15")
    for i, (want, actual) in enumerate(zip(expected, events), 1):
        local = tuple(actual[k] for k in ("time", "price", "liquidated", "remaining"))
        require(want == local, f"margin {i}: native {want!r}, local {local!r}")


def matches(a, b):
    if a is None or b is None or type(a) is bool or type(b) is bool:
        return type(a) is type(b) and a == b
    return abs(D(str(a)) - D(str(b))) <= D("1e-8")


def replay(source, chart, higher, peer, target, inputs, *, observer, full_state=False):
    require(not full_state or observer,"full explicit chart observations require the separate observer source")
    peak=D(str(PROPERTIES["Initial capital"]))
    observed_source=source + (APPENDIX if observer else "") + (FULL_STATE_APPENDIX if full_state else "")
    engine = PineRuntime(observed_source,
        observed_feeds={(target.symbol, target.timeframe): chart, (target.symbol, "120"): higher,
                        ("OANDA:XAGUSD", "60"): peer},
        chart_symbol=target.symbol, chart_timeframe=target.timeframe, inputs=inputs,
        chart_standard=True, exchange_timezone=target.exchange_timezone, symbol_type="commodity",
        right_visible_bar_time=chart[-1].time, symbol_mintick=float(target.tick_size),
        symbol_pointvalue=float(target.point_value), audit_strategy=True,
        verified_protective_stop_grid=True,
        diagnostic_equity_sizing=EquityPercentSizing(100, target.quantity_step),
        verified_bracket_limit_float_noise=True,
        margin_policy=MarginPolicy(100, 100, target.quantity_step, substep_clip="1",
                                   same_node_exit_priority="bracket"))
    native = {o.timestamp_ms:o.fields for o in target.observations if o.kind == "bar"}
    compared = 0
    observations, trades, fills, margins, state = [], [], [], [], []
    start = perf_counter()
    for b in chart:
        tick = engine.step(b)
        receipt = engine.last_strategy_receipt
        z, after = receipt.evaluation, receipt.post_fill
        trades.extend(close_row(x, chart) for x in after.new_closed)
        fills.extend(asdict(x) | {"submitted_time": chart[x.submitted_bar].time,
                                 "filled_time": chart[x.filled_bar].time} for x in after.fills)
        margins.extend({"time": b.time, "price": x.before.mark, "liquidated": x.liquidated,
                        "remaining": x.after.quantity, "detail": asdict(x)} for x in after.margin_events)
        if not observer or full_state:
            evaluation={"equity": z.equity, "netprofit": z.netprofit, "openprofit": z.openprofit,
                        "count":z.closed_count, "position":asdict(z.position) if z.position else None}
            if full_state:
                plots=dict(tick.plots)
                margin=z.margin_state
                peak=max(peak,z.equity)
                evaluation |= {"position_size":z.position.quantity_signed if z.position else D(0),
                    "position_avg_price":z.position.entry_price if z.position else None,
                    "closed_trades":z.closed_count, "open_trades":int(z.position is not None),
                    "liquidation_price":margin.liquidation_price if margin is not None else None,
                    "derived_margin_at_close":abs(z.position.quantity_signed)*D(str(b.close))*D(str(target.point_value))
                                              if z.position else D(0),
                    "evaluation_equity_drawdown":peak-z.equity}
                evaluation["derived_funds_at_close"]=z.equity-evaluation["derived_margin_at_close"]
                evaluation["exit_update_requested"]=bool(plots["AHV11 Exit Update Requested"])
                evaluation.update({k: bool(plots[v]) if k in {"buy","sell"} else plots[v] for k,v in PLOTS.items()})
            state.append(dict(time=b.time, time_close=b.time_close,
                evaluation=evaluation,
                post_fill={"equity":after.equity, "netprofit":after.netprofit, "openprofit":after.openprofit,
                    "count":after.closed_count, "position":asdict(after.position) if after.position else None,
                    "pending":[asdict(p) for p in after.pending],
                    "margin":asdict(after.margin_state) if after.margin_state is not None else None}))
        if b.time in native:
            values = dict(equity=z.equity, netprofit=z.netprofit, openprofit=z.openprofit,
                         position_size=z.position.quantity_signed if z.position else 0,
                         position_avg_price=z.position.entry_price if z.position else None)
            if observer:
                plots = dict(tick.plots)
                values.update({k: bool(plots[v]) if k in {"buy", "sell"} else plots[v]
                               for k, v in PLOTS.items()})
            for key, value in values.items():
                want = native[b.time][key]
                require(matches(want,value), f"{'observer' if observer else 'original'} at {b.time} {key}: {want!r} != {value!r}")
            compared += len(values)
            observations.append(dict(time=b.time, expected=dict((k,native[b.time][k]) for k in values), local=values))
    require(compared == 297*(9 if observer else 5), f"observation count: {compared}")
    return dict(source_sha256=sha256(observed_source.encode()).hexdigest(),
        bars=engine.count, seconds=perf_counter()-start, fields=compared,
        closes=trades, fills=fills, margin=margins, observations=observations, state=state)


def run(root, original, mode):
    require(mode in {"original", "observer"}, "mode must identify source")
    source = checked_bytes(original, "source").decode("utf-8")
    data = {k:checked_bytes(root/k,k) for k in PIN if k != "source"}
    inputs = native_inputs(data["Native_AHV10_Official_Strategy_Report.xlsx"],source)
    def joined(key):
        return combine_batches([read_native_batch(data[f"warmup/{key}_{p}.csv"],
                                                  source_sha256=CAPTURE_FAMILY) for p in "ABC"])
    g,s = joined("gold"),joined("silver")
    require((len(g.chart),len(g.requested),len(s.chart)) == (11298,5895,11298), "locked dataset cardinality")
    require(g.indexed_origin_verified and g.chart[0].start == ORIGIN and s.chart[0].start == ORIGIN, "warm-up origin changed")
    def barseq(values):
        return tuple(Bar(v.start,v.end,*map(float,(v.open,v.high,v.low,v.close,v.volume))) for v in values)
    chart,higher,peer = map(barseq,(g.chart,g.requested,s.chart))
    target = read_native_strategy_logs(data["Native_AHV10_Observer_297.csv"],
                 expected_edges=[(b.time,b.time_close) for b in chart[5913:6210]])
    require(target.origin_ms == ORIGIN and target.first_index == 5913, "observer origin/index changed")
    require(inputs["فريم التأكيد (أكبر من فريم الشارت)"] == target.confirmation_input, "confirmation input changed")
    raw = read_trade_list(data["Native_AHV10_List_Of_Trades.csv"], chart_timezone="UTC")
    require(raw.currency == "USD", "unexpected native trade report currency")
    native = [t for t in raw.trades if ORIGIN <= t.exit_ms < chart[-1].time_close]
    report = replay(source,chart,higher,peer,target,inputs,observer=mode=="observer")
    compare_closes(native, report["closes"])
    compare_margins(native, report["margin"])
    if mode == "original":
        report["strategy_tester_scopes"] = diagnostic(
            raw.trades, report["closes"], report["state"], data["Native_AHV10_Official_Strategy_Report.xlsx"])
    return report | {"mode":mode, "inputs":inputs, "feed_counts":[11298,5895,11298],
                    "evidence_sha256": PIN, "native_workbook_scope_equals_replay":False}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--fixture-dir", type=Path, required=True)
    p.add_argument("--source", type=Path, required=True)
    p.add_argument("--mode", choices=["original","observer"], required=True)
    p.add_argument("--private-output", type=Path, required=True)
    a=p.parse_args()
    # Do not store market data or full execution receipts in the checkout.
    destination=a.private_output.resolve()
    repo=Path(__file__).resolve().parents[1]
    if destination.is_relative_to(repo) or destination.is_relative_to(a.fixture_dir.resolve()) or destination.exists():
        p.error("choose a new output file outside the Git checkout and fixture directory")
    report=run(a.fixture_dir, a.source, a.mode)
    payload=(json.dumps(report,default=str,sort_keys=True,ensure_ascii=False)+"\n").encode()
    with os.fdopen(os.open(destination, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
        f.write(payload)
    print(json.dumps({k:report[k] for k in ("mode","bars","seconds","fields","source_sha256")}
          | {"closes":len(report["closes"]),"margin":len(report["margin"]),"sha256":sha256(payload).hexdigest()}))


if __name__ == "__main__":
    main()
