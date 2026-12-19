"""Create an append-only, indexed native AHV10 state probe (private source only).

Capture one log chunk at a time on the same 60m TVC:GOLD chart, with the same
strategy Properties and Inputs, without changing the leftmost loaded bar.
Log rows are snapshots during Pine evaluation, not post-execution broker ticks.
"""
from __future__ import annotations

import argparse
import csv
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation
from hashlib import sha256
from io import StringIO
import json
import os
from pathlib import Path
from typing import Iterable

from ahv10_acceptance import AcceptanceError, ORIGIN, PIN, checked_bytes, require
from ahv10_acceptance_metrics import close_equity_drawdown

EXTENDED_BARS = 11481
MAX_CHUNK = 4000
MARKER = "AHV11STATE"
FIELDS = (
    "buy", "sell", "raw_stop", "target", "position_size", "position_avg_price",
    "equity", "netprofit", "openprofit", "open_trades", "closed_trades",
    "liquidation_price", "capital_held", "native_max_drawdown",
    "evaluation_equity_drawdown", "derived_margin_at_close", "derived_funds_at_close",
    "exit_update_requested",
)
BOOLS = {"buy", "sell", "exit_update_requested"}
INTEGER = {"open_trades", "closed_trades"}
UNOBSERVABLE = ("effective_stop_threshold", "pending_order_book", "intrabar_equity_path")
PHASE = "confirmed_bar_during_script_evaluation"
TOLERANCE = Decimal("1e-8")
FEED_FIELDS = ("open", "high", "low", "close", "volume")


@dataclass(frozen=True)
class StateRow:
    index: int
    open_ms: int
    close_ms: int
    values: dict[str, Decimal | bool | None]
    feed: tuple[Decimal, ...] | None = None


@dataclass(frozen=True)
class StateChunk:
    start: int
    end: int
    rows: tuple[StateRow, ...]
    sha256: str


def capture_bounds(start: int, end: int, *, packed_pairs=False):
    require(type(start) is int and type(end) is int and
            0 <= start < end <= EXTENDED_BARS and (packed_pairs or end - start <= MAX_CHUNK),
            "invalid half-open archive bar-index interval")
    return start, end


def observer(source: bytes, start: int, end: int, *, packed_pairs=False, include_ohlcv=False) -> bytes:
    require(sha256(source).hexdigest() == PIN["source"], "observer requires the pinned original source")
    capture_bounds(start, end, packed_pairs=packed_pairs)
    appendix = f'''
// AHV11 diagnostic suffix only. Do not save over or publish the original.
var int ahv11Origin = time
var float ahv11Peak = strategy.initial_capital
ahv11Fmt(float amount) => na(amount) ? "na" : str.tostring(amount, "0.################")
if barstate.isconfirmed
    ahv11Peak := math.max(ahv11Peak, strategy.equity)
    if bar_index >= {start} and bar_index < {end}
        if bar_index == {start}
            log.info("{MARKER}|META|{start}|{end}|" + str.tostring(ahv11Origin) + "|" + syminfo.tickerid + "|" + timeframe.period + "|" + syminfo.timezone + "|" + ahv11Fmt(strategy.initial_capital) + "|" + ahv11Fmt(syminfo.mintick) + "|" + htfTf)
        // Diagnostic close mark only: AHV10's archived margin is 100% for both sides.
        // This is not the broker's intrabar margin ledger or pending order book.
        float ahv11Margin = math.abs(strategy.position_size) * close * syminfo.pointvalue
        float ahv11Funds = strategy.equity - ahv11Margin
        log.info("{MARKER}|BAR|" + str.tostring(bar_index) + "|" + str.tostring(time) + "|" + str.tostring(time_close) + "|" + (buy ? "1" : "0") + "|" + (sell ? "1" : "0") + "|" + ahv11Fmt(curStop) + "|" + ahv11Fmt(targetLine) + "|" + ahv11Fmt(strategy.position_size) + "|" + ahv11Fmt(strategy.position_avg_price) + "|" + ahv11Fmt(strategy.equity) + "|" + ahv11Fmt(strategy.netprofit) + "|" + ahv11Fmt(strategy.openprofit) + "|" + str.tostring(strategy.opentrades) + "|" + str.tostring(strategy.closedtrades) + "|" + ahv11Fmt(strategy.margin_liquidation_price) + "|" + ahv11Fmt(strategy.opentrades.capital_held) + "|" + ahv11Fmt(strategy.max_drawdown) + "|" + ahv11Fmt(ahv11Peak - strategy.equity) + "|" + ahv11Fmt(ahv11Margin) + "|" + ahv11Fmt(ahv11Funds) + "|" + ((tradeNow or inPos) ? "1" : "0"))
        if bar_index == {end - 1}
            log.info("{MARKER}|END|{start}|{end}|" + str.tostring(time_close))
'''
    if packed_pairs:
        # 11,481 archived bars use 5,743 log events including metadata and
        # footer (TradingView keeps the 10,000 latest historical log events).
        appendix=appendix.replace("var float ahv11Peak", 'var string ahv11Deferred = ""\nvar float ahv11Peak',1)
        appendix=appendix.replace(' + htfTf)', ' + htfTf + "|PACK2")',1)
        lines=appendix.splitlines()
        barline=next(i for i,line in enumerate(lines) if f'log.info("{MARKER}|BAR|' in line)
        lines[barline]=lines[barline].replace("log.info(", "string ahv11Row = ",1)[:-1]
        lines[barline+1:barline+1]=[
            '        if ahv11Deferred == ""',
            '            ahv11Deferred := ahv11Row',
            '        else',
            '            log.info(ahv11Deferred + "\\n" + ahv11Row)',
            '            ahv11Deferred := ""',
        ]
        footer=next(i for i,line in enumerate(lines) if f'log.info("{MARKER}|END|' in line)
        lines[footer:footer]=[
            '            if ahv11Deferred != ""',
            '                log.info(ahv11Deferred)',
            '                ahv11Deferred := ""',
        ]
        appendix="\n".join(lines)+"\n"
    if include_ohlcv:
        lines=appendix.splitlines()
        meta=next(i for i,line in enumerate(lines) if f'{MARKER}|META|' in line)
        lines[meta]=lines[meta][:-1]+' + "|OHLCV")'
        bar=next(i for i,line in enumerate(lines) if f'{MARKER}|BAR|' in line)
        suffix=''.join(f' + "|" + ahv11Fmt({field})' for field in FEED_FIELDS)
        lines[bar]=(lines[bar]+suffix if packed_pairs else lines[bar][:-1]+suffix+")")
        appendix="\n".join(lines)+"\n"
    return source + appendix.encode("utf-8")


def _integer(value: str) -> int:
    require(len(value)<=18 and value.isascii() and value.isdigit(), "invalid unsigned integer in state row")
    return int(value)


def _value(field: str, value: str):
    if field in BOOLS:
        require(value in {"0", "1"}, f"invalid boolean {field}")
        return value == "1"
    if field in INTEGER:
        return Decimal(_integer(value))
    if value == "na":
        return None
    require(0<len(value)<=64, f"empty or oversized decimal {field}")
    try:
        decoded = Decimal(value)
    except InvalidOperation as exc:
        raise AcceptanceError(f"invalid decimal {field}") from exc
    require(decoded.is_finite() and (not decoded or abs(decoded.adjusted()) <= 30),
            f"nonfinite or oversized {field}; use literal na for missing")
    return decoded


def _state_messages(reader):
    """Accept single-line historical exports or pairs in a quoted CSV cell."""
    for record in reader:
        message=record["Message"] or ""
        if not message.startswith(MARKER+"|"):
            continue
        lines=message.rstrip("\r\n").splitlines()
        require(len(lines)==1 or (len(lines)==2 and
                all(line.startswith(MARKER+"|BAR|") for line in lines)),
                "malformed multiline Pine Logs state record")
        yield from lines


def load_chunk(raw: bytes) -> StateChunk:
    reader = csv.DictReader(StringIO(raw.decode("utf-8-sig")))
    require(reader.fieldnames is not None and "Message" in reader.fieldnames,
            "expected native Pine Logs CSV with Message column")
    meta = end = None
    feed = False
    rows = []
    for message in _state_messages(reader):
        p = message.rstrip("\r\n").split("|")
        kind = p[1]
        if kind == "META":
            require(meta is None and not rows and end is None and 11 <= len(p) <= 13, "malformed/repeated capture header")
            modes=p[11:]
            require(modes in ([],["PACK2"],["OHLCV"],["PACK2","OHLCV"]),
                    "unknown native state packing")
            packed,feed="PACK2" in modes,"OHLCV" in modes
            start, stop = capture_bounds(_integer(p[2]), _integer(p[3]),packed_pairs=packed)
            require((_integer(p[4]), p[5], p[6], p[7], _value("capital", p[8]),
                     _value("mintick", p[9]), p[10]) ==
                    (ORIGIN, "TVC:GOLD", "60", "America/New_York", Decimal("10000"), Decimal(".001"), "60"),
                    "native observation origin, chart, strategy capital, tick size or HTF changed")
            meta = start, stop
        elif kind == "BAR":
            require(meta is not None and end is None and len(p) == 5 + len(FIELDS) + (len(FEED_FIELDS) if feed else 0), "orphan or malformed state row")
            idx, opened, closed = map(_integer, p[2:5])
            require(idx == meta[0] + len(rows) and idx < meta[1] and opened < closed and
                    (not rows or opened >= rows[-1].close_ms), "state rows not consecutive on the same native timeline")
            prices=tuple(_value(f,v) for f,v in zip(FEED_FIELDS,p[5+len(FIELDS):])) if feed else None
            if prices is not None:
                require(all(v is not None for v in prices),"native OHLCV candle has missing value")
                o,h,low,c,volume=prices
                require(h>=max(o,c) and low<=min(o,c) and volume>=0,"invalid native OHLCV candle")
            rows.append(StateRow(idx, opened, closed,
                                 {f: _value(f, v) for f,v in zip(FIELDS,p[5:])},prices))
        elif kind == "END":
            require(meta is not None and end is None and len(p) == 5 and len(rows) == meta[1] - meta[0],
                    "truncated or duplicate capture footer")
            start, stop, last_close = map(_integer,p[2:])
            require((start,stop) == meta and last_close == rows[-1].close_ms, "capture footer does not match")
            end = last_close
        else:
            require(False, "unknown native state record")
    require(meta is not None and end is not None, "capture header/footer missing or logs truncated")
    return StateChunk(*meta, tuple(rows), sha256(raw).hexdigest())


def bind_chunks(chunks: Iterable[StateChunk], edges: Iterable[tuple[int, int]], *, start=0):
    """Require exact coverage and exact locked candle edges; reject duplicate days and missing chunks."""
    edges = tuple(edges)
    rows = tuple(r for c in sorted(chunks, key=lambda c: c.start) for r in c.rows)
    require(bool(rows) and len(rows) == len(edges), "native state coverage differs from requested archive")
    for i, (row, edge) in enumerate(zip(rows,edges),start):
        require(row.index == i and (row.open_ms,row.close_ms) == edge, f"state bar index/edge differs at {i}")
    return rows


def compare_state(native, local):
    """Compare only like phases and overlapping explicit fields; never credit omitted fields."""
    require(len(native) == len(local) and bool(native), "empty or inconsistent native/local state row count")
    matched = {}
    differing = {}
    first = None
    coverage = dict.fromkeys(FIELDS,0)
    for n,l in zip(native,local):
        require((n.open_ms,n.close_ms) == (l["time"],l["time_close"]), f"local state edges differ at {n.index}")
        vals = l["evaluation"]
        for k in FIELDS:
            if k not in vals:
                continue
            coverage[k] += 1
            tv, lv = n.values[k], vals[k]
            if tv is None or lv is None or type(tv) is bool or type(lv) is bool:
                equal = type(tv) is type(lv) and tv == lv
            else:
                lv = Decimal(str(lv))
                equal = lv.is_finite() and abs(tv-lv) <= TOLERANCE
            target = matched if equal else differing
            target[k] = target.get(k,0) + 1
            if not equal and first is None:
                first = {"index": n.index, "time": n.open_ms, "field": k, "native": tv, "local": lv}
    require(bool(matched or differing), "no common evaluation-phase observations")
    # Equal phase and complete per-bar equity is distinct from Strategy Tester's
    # native maximum or an actual intrabar path. Do not silently mix these.
    drawdown = None
    if native[0].index == 0 and coverage["equity"] == len(native) and all(
            n.values["equity"] is not None and
            l["evaluation"]["equity"] is not None for n,l in zip(native,local)):
        drawdown={"native_evaluation_equity_peak_to_trough":close_equity_drawdown(
                      (n.values["equity"] for n in native),10000),
                  "local_evaluation_equity_peak_to_trough":close_equity_drawdown(
                      (l["evaluation"]["equity"] for l in local),10000),
                  "native_strategy_max_drawdown_at_final_evaluation":native[-1].values["native_max_drawdown"],
                  "intrabar_comparable":False}
    return {"phase":PHASE, "compared_bars":len(native), "matched":matched,
            "coverage_by_field":coverage, "differing":differing, "first_difference":first,
            "local_unavailable":sorted(f for f,n in coverage.items() if not n),
            "native_unobservable":UNOBSERVABLE,"drawdown":drawdown}


def write_private(path, data, *extra_roots):
    path = Path(path).resolve()
    roots = (Path(__file__).resolve().parents[1], *(Path(p).resolve() for p in extra_roots))
    require(not any(path.is_relative_to(p) for p in roots) and not path.exists(),
            "new private output must be outside checkout and fixture roots")
    with os.fdopen(os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600),"wb") as f:
        f.write(data)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--source",type=Path,required=True)
    p.add_argument("--private-output",type=Path,required=True)
    p.add_argument("--start",type=int,required=True)
    p.add_argument("--end",type=int,required=True)
    p.add_argument("--pack-pairs",action="store_true",
                   help="merge two consecutive row messages per historical log event")
    p.add_argument("--include-ohlcv",action="store_true",
                   help="include chart candle values to verify exact data vintage")
    a=p.parse_args()
    payload=observer(checked_bytes(a.source,"source"),a.start,a.end,
                     packed_pairs=a.pack_pairs,include_ohlcv=a.include_ohlcv)
    write_private(a.private_output,payload)
    print(json.dumps({"start":a.start,"end_exclusive":a.end,"source_sha256":PIN["source"],
                      "observer_sha256":sha256(payload).hexdigest(),"phase":PHASE}))


if __name__ == "__main__":
    main()
