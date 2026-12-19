"""Private optional AHV10 extension to the archived Strategy Tester cutoff.

Exact overlapping rows and native absolute bar indices are mandatory. The
Stage 9 corpus is read-only; independently exported December files are used
only for appended rows, never to replace a bar in the pinned reference.
"""
from datetime import timezone
from decimal import Decimal
from hashlib import sha256
from io import BytesIO
from itertools import accumulate
import argparse
import json
import os
from pathlib import Path

from ahv10_acceptance import (
    CAPTURE_FAMILY, ORIGIN, PIN, Bar, checked_bytes, compare_closes, compare_margins,
    native_inputs, read_native_strategy_logs, read_trade_list, replay, require,
)
from ahv10_acceptance_metrics import close_equity_drawdown, diagnostic, ledger_metrics
from ahv10_drawdown import compare_intrabar_drawdown
from pine_context_archive import combine_batches, read_native_batch

PREFIX_SHA256 = {
    # Canonical private Stage 10 original execution receipt, SHA-256 only.
    "closes": "a932df34a9b83d66d467bbc7d23cdef18dbe00d5840e795c4d2802af1ef96e40",
    "fills": "44f4d58828063e25a92407536e3655f0b942cc781d555459de17dab67801d4ac",
    "margin": "4a54b04706ca121bc65a35d2faefce4191b0a577f937f35e28fc747137c412f1",
}


def ledger_digest(rows):
    return sha256(json.dumps(rows,default=str,ensure_ascii=False,sort_keys=True,
                             separators=(",",":")).encode("utf-8")).hexdigest()


FILES = {
    "Gold": "f7434ae1cba7d4e3be9e6f72ea35352825e5ca2a5293fccc4dd9ec7387765f66",
    "Silver": "adf31d3d08b9fd59e9a1ee10dd24ed4bb359aeffe6e3da1fa6a0b5ad0103235d",
}


def append_verified(previous, candidate, expected_overlap):
    require(bool(previous) == bool(candidate), "context availability changed")
    if not previous:
        require(expected_overlap == 0, "empty context with claimed overlap")
        return ()
    actual = next((i for i,b in enumerate(previous) if b.start==candidate[0].start), None)
    require(actual is not None, "candidate lacks exact leading anchor in archived context")
    overlap = len(previous)-actual
    require(overlap==expected_overlap and len(candidate)>overlap, "unexpected overlap or empty tail")
    for a,b in zip(previous[actual:],candidate[:overlap]):
        require(a==b,f"upstream revision at {a.start}; immutable archive kept")
    require(candidate[overlap].start >= previous[-1].end,"extension overlaps end of frozen corpus")
    return previous+candidate[overlap:]


def load_extension(archive_dir, extra, *, gold):
    name="Gold" if gold else "Silver"
    parts=combine_batches([
        read_native_batch(checked_bytes(archive_dir/f"warmup/{name.lower()}_{x}.csv",
                                        f"warmup/{name.lower()}_{x}.csv"), source_sha256=CAPTURE_FAMILY)
        for x in "ABC"
    ])
    source_sha=sha256(Path(__file__).with_suffix(".pine").read_bytes()).hexdigest()
    fresh=read_native_batch((extra/f"Native_AHV10_{name}_Dec.csv").read_bytes(),
                            source_sha256=source_sha,expected_raw_sha256=FILES[name])
    require(parts.indexed_origin_verified and fresh.origin==(ORIGIN,11278,4),
            "independent native replay origin or bar index changed")
    require(parts.metadata==fresh.metadata and fresh.chart[-1].end==1796850000000,
            "symbol properties or official statement cutoff changed")
    candles=append_verified(parts.chart,fresh.chart,20)
    requested=append_verified(parts.requested,fresh.requested,11 if gold else 0)
    require(len(candles)==11481 and len(requested)==(5990 if gold else 0),"extended counts differ")
    return candles, requested


def row_difference(a,b):
    expected=dict(entry_time=a.entry_ms,exit_time=a.exit_ms,direction=a.side,entry_id=a.entry_id,
                  exit_id="Close position order" if a.exit_id=="Margin call" else a.exit_id,
                  entry_price=a.entry_price,exit_price=a.exit_price,quantity=a.size)
    wrong={k:{"native":v,"local":b[k]} for k,v in expected.items() if v!=b[k]}
    for key,value in (("fee",a.commission_displayed),("net_profit",a.net_profit_displayed)):
        if abs(b[key]-value)>Decimal(".005"):
            wrong[key]={"native":value,"local":b[key]}
    return wrong


WORKBOOK_LEDGER_TOLERANCES = {
    "closes": Decimal(0), "net": Decimal(".005"),
    "gross_profit": Decimal(".005"), "gross_loss": Decimal(".005"),
    "profit_factor": Decimal(".0005"), "win_rate": Decimal(".005"),
    "average_trade": Decimal(".005"),
}


def compare_full_workbook(closes, raw):
    """Direct local vs official displays, not a comparison against a rounded list."""
    from openpyxl import load_workbook
    book=load_workbook(BytesIO(raw),read_only=True,data_only=True)
    try:
        perf={r[0]:r[1:] for r in book["Performance"].values}
        trade={r[0]:r[1:] for r in book["Trades analysis"].values}
        risk={r[0]:r[1:] for r in book["Risk-adjusted performance"].values}
        out={}
        for side,col in (("all",0),("long",2),("short",4)):
            values=ledger_metrics(t["net_profit"] for t in closes if side=="all" or t["direction"]==side)
            display=dict(closes=trade["Total trades"][col],net=perf["Net profit"][col],
                gross_profit=perf["Gross profit"][col],gross_loss=perf["Gross loss"][col],
                profit_factor=risk["Profit factor"][col],win_rate=trade["Percent profitable"][col+1],
                average_trade=trade["Expectancy"][col])
            differences={k:values[k]-Decimal(str(v)) for k,v in display.items()}
            out[side]={"local_exact":values,"native_display":display,"difference":differences,
                "match":{k:abs(d) <= WORKBOOK_LEDGER_TOLERANCES[k] for k,d in differences.items()}}
        return out
    finally:
        book.close()


def compare_realized_curve(closes, raw):
    """Compare all native cumulative-P&L points without summing rounded native legs."""
    from openpyxl import load_workbook
    workbook=load_workbook(BytesIO(raw),read_only=True,data_only=True)
    try:
        rows=iter(workbook["Trades"].values)
        header=next(rows)
        index={k:header.index(k) for k in ("Trade number","Type","Date and time","Cumulative PnL USD")}
        expected=[r for r in rows if str(r[index["Type"]]).startswith("Exit ")]
        require(len(closes)==len(expected) and closes,"realized curve scope differs from workbook")
        latest=Decimal(0)
        maximum_delta=Decimal(0)
        matched=0
        first=None
        samples=[]
        for count,(local,ref) in enumerate(zip(closes,expected),1):
            ts=ref[index["Date and time"]]
            require(ts.tzinfo is None,"workbook unexpected date storage format")
            native_exit_time=int(ts.replace(tzinfo=timezone.utc).timestamp())*1000
            require(ref[index["Trade number"]]==count and ref[index["Type"]]=="Exit "+local["direction"]
                    and native_exit_time==local["exit_time"], "realized curve row identity mismatch")
            native=Decimal(str(ref[index["Cumulative PnL USD"]]))
            require(native.is_finite(),"nonfinite native cumulative-P&L")
            latest+=Decimal(str(local["net_profit"]))
            diff=latest-native
            maximum_delta=max(maximum_delta,abs(diff))
            sample={"close":count,"exit_time":native_exit_time,"native_cumulative_pnl":native,
                    "local_cumulative_pnl":latest,"difference":diff}
            if abs(diff)<=Decimal(".005"):
                matched+=1
            elif first is None:
                first=sample
            samples.append(sample)
        capital=Decimal(10000)
        return {"scope":"realized_closed_trade_legs_only","points":len(expected),"matched":matched,
                "max_absolute_difference":maximum_delta,"first_difference":first,
                "local_terminal_realized_equity":capital+latest,
                "native_terminal_realized_equity_display":capital+native,"samples":samples}
    finally:
        workbook.close()


def compare_closed_equity_drawdown(result):
    """Scoped close-to-close: consecutive realized cash equity at each closed leg."""
    start=Decimal(10000)
    closed_equity=accumulate((Decimal(str(t["net_profit"])) for t in result["closes"]),initial=start)
    value=close_equity_drawdown(closed_equity,start)
    display=Decimal(str(result["strategy_tester_summary"]["full_strategy_tester_max_drawdown_close"]))
    return {"method":"realized_equity_at_each_closed_trade_leg",
            "local":value,"native_workbook":display,"difference":value-display,
            "match_within_display":abs(value-display)<=Decimal(".005"),
            "intrabar_included":False}


def run(root,extra,src,*,native_state_paths=(),native_state_window=None):
    source=checked_bytes(src,"source").decode()
    def checked(k):
        return checked_bytes(root/k,k)
    wk=checked("Native_AHV10_Official_Strategy_Report.xlsx")
    inputs=native_inputs(wk,source)
    chart,higher=load_extension(root,extra,gold=True)
    peer,_=load_extension(root,extra,gold=False)
    def bars(seq):
        return tuple(Bar(v.start,v.end,*map(float,(v.open,v.high,v.low,v.close,v.volume))) for v in seq)
    chart,higher,peer=map(bars,(chart,higher,peer))
    observer=read_native_strategy_logs(checked("Native_AHV10_Observer_297.csv"),
                 expected_edges=[(b.time,b.time_close) for b in chart[5913:6210]])
    reference=read_trade_list(checked("Native_AHV10_List_Of_Trades.csv"),chart_timezone="UTC").trades
    require(len(reference)==238 and max(t.exit_ms for t in reference)<chart[-1].time_close,
            "complete workbook native trade list not covered")
    require(native_state_paths or native_state_window is None, "native state window needs native log files")
    state_result = {}
    if native_state_paths:
        from ahv10_native_state import bind_chunks, compare_state, load_chunk
        start,end=native_state_window or (0,len(chart))
        require(type(start) is int and type(end) is int and 0 <= start < end <= len(chart),
                "invalid native archive state window")
        chunks=tuple(load_chunk(p.read_bytes()) for p in native_state_paths)
        native_state=bind_chunks(chunks, ((b.time,b.time_close) for b in chart[start:end]),start=start)
    result=replay(source,chart,higher,peer,observer,inputs,observer=False)
    if native_state_paths:
        local_observer=replay(source,chart,higher,peer,observer,inputs,observer=True,full_state=True)
        require(all(result[k]==local_observer[k] for k in ("closes","fills","margin")),
                "local observer changed execution ledger")
        state_result={"native_state":compare_state(native_state,local_observer["state"][start:end]),
                      "native_state_scope":{"start_index":start,"end_index_exclusive":end,
                                            "full_archive":(start,end)==(0,len(chart))},
                      "native_state_sha256":[c.sha256 for c in sorted(chunks,key=lambda c:c.start)],
                      "local_observer_source_sha256":local_observer["source_sha256"]}
    baseline_end=chart[11297].time_close
    native_previous=[t for t in reference if t.exit_ms<baseline_end]
    local_previous=[t for t in result["closes"] if t["exit_time"]<baseline_end]
    local_previous_fills=[t for t in result["fills"] if t["filled_time"]<baseline_end]
    local_previous_margin=[m for m in result["margin"] if m["time"]<baseline_end]
    compare_closes(native_previous,local_previous)
    compare_margins(native_previous,local_previous_margin)
    locked_digest={key:ledger_digest(rows) for key,rows in
                   zip(("closes","fills","margin"),(local_previous,local_previous_fills,local_previous_margin))}
    differences=[]
    for a,b in zip(reference,result["closes"]):
        if diff:=row_difference(a,b):
            differences.append(dict(trade_number=a.number,differences=diff))
    matches=sum(not row_difference(a,b) for a,b in zip(reference,result["closes"]))
    result=result | state_result | {"mode":"original-extended","native_count":len(reference),
        "market_feed_counts":[len(chart),len(higher),len(peer)],"locked_original_closes":len(local_previous),
        "matched_rows":matches, "inputs_count":len(inputs),
        "locked_original_fills":len(local_previous_fills),"original_prefix_sha256":locked_digest, "observational_differences":differences, "extension_sha256":FILES,
        "last_bar":chart[-1].time,"last_close":chart[-1].time_close,
        "closed_ledger_all_match":not differences and len(result["closes"])==len(reference),
        "strategy_tester_summary":diagnostic(reference,result["closes"],result["state"],wk),
        "direct_workbook_ledger_metrics":compare_full_workbook(result["closes"],wk),
        "realized_equity_curve":compare_realized_curve(result["closes"],wk)}
    return result | {"closed_equity_drawdown":compare_closed_equity_drawdown(result),
                     "ohlc_intrabar_drawdown":compare_intrabar_drawdown(chart,result,
                                                                        point_value=observer.point_value)}


def assert_extended_receipt(result):
    """Keep the extended proof strict, independent of the original-window gate."""
    require(result["mode"] == "original-extended" and result["source_sha256"] == PIN["source"],
            "not the pinned original extended execution")
    require(result["market_feed_counts"] == [11481,5990,11481] and result["bars"] == 11481
            and result["inputs_count"] == 87, "extended reference/feed/inputs cardinality differs")
    require(result["last_close"] == 1796850000000 and result["locked_original_closes"] == 234
            and result["locked_original_fills"] == 453
            and result["original_prefix_sha256"] == PREFIX_SHA256,
            "extended end or original execution ledger prefix differs")
    require(result["closed_ledger_all_match"] and not result["observational_differences"]
            and result["matched_rows"] == result["native_count"] == len(result["closes"]) == 238,
            "not all 238 native closes match")
    require(len(result["fills"]) == 461 and len(result["margin"]) == 15 and
            len(result["state"]) == 11481 and result["fields"] == 1485,
            "extended execution/observation counts differ")
    # Only workbook-derived aggregates in matching scope. No drawdown equivalence is implied.
    groups=result["strategy_tester_summary"]["groups"]
    require(set(groups) == {"all","long","short"} and all(
            set(group["within_display_rounding"]) == {"net","gross_profit","gross_loss","profit_factor","win_rate"}
            and all(group["within_display_rounding"].values()) for group in groups.values()),
            "native List of Trades and Strategy Tester aggregates diverge")
    direct=result["direct_workbook_ledger_metrics"]
    require(set(direct)=={"all","long","short"} and all(
            set(group["match"])==set(WORKBOOK_LEDGER_TOLERANCES) and all(group["match"].values())
            for group in direct.values()), "local ledger and official workbook metrics diverge")
    require(result["realized_equity_curve"]["matched"]==result["realized_equity_curve"]["points"]==238,
            "cumulative realized equity curve differs")
    require(result["closed_equity_drawdown"]["match_within_display"],
            "realized closed-leg equity and workbook close-to-close drawdown diverge")
    require(result["ohlc_intrabar_drawdown"]["match_within_display"],
            "scoped reconstructed intrabar drawdown and official workbook diverge")
    return result


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for f in ("fixtures","extension","source","private-output"):
        p.add_argument("--"+f,type=Path,required=True)
    p.add_argument("--native-state", type=Path, nargs="+", default=(),
                   help="complete chronological 11481-row append-only capture, if available")
    p.add_argument("--native-state-window", type=int, nargs=2, metavar=("START","END"),
                   help="explicit partial window instead of the full archive; coverage is reported")
    a=p.parse_args()
    dest=a.private_output.resolve()
    if any(dest.is_relative_to(d) for d in (Path(__file__).resolve().parents[1],a.fixtures.resolve(),a.extension.resolve())) or dest.exists():
        p.error("select a new receipt path outside the checkout and reference folders")
    result=run(a.fixtures,a.extension,a.source,native_state_paths=a.native_state,
               native_state_window=a.native_state_window)
    with os.fdopen(os.open(dest,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600),"w") as w:
        json.dump(result,w,default=str,sort_keys=True)
        w.write("\n")
    summary={k:result[k] for k in ("bars","market_feed_counts","native_count","locked_original_closes",
                                    "matched_rows","closed_ledger_all_match","seconds")}
    summary["realized_equity_curve_points"]=result["realized_equity_curve"]["matched"]
    for label in ("closed_equity_drawdown","ohlc_intrabar_drawdown"):
        summary[label]={k:result[label][k] for k in ("local","native_workbook","match_within_display")}
    if state:=result.get("native_state"):
        summary["native_state"]={"scope":result["native_state_scope"],"matched":state["matched"],
                                 "differing":state["differing"]}
    print(json.dumps(summary,default=str))
    assert_extended_receipt(result)
    if state and state["differing"]:
        raise SystemExit("explicit native state data differs; see private first-difference receipt")


if __name__=="__main__":
    main()
