"""Private optional AHV10 extension to the archived Strategy Tester cutoff.

Exact overlapping rows and native absolute bar indices are mandatory. The
Stage 9 corpus is read-only; independently exported December files are used
only for appended rows, never to replace a bar in the pinned reference.
"""
from decimal import Decimal
from hashlib import sha256
import argparse
import json
import os
from pathlib import Path

from ahv10_acceptance import (
    CAPTURE_FAMILY, ORIGIN, Bar, checked_bytes, compare_closes, compare_margins,
    native_inputs, read_native_strategy_logs, read_trade_list, replay, require,
)
from ahv10_acceptance_metrics import diagnostic
from pine_context_archive import combine_batches, read_native_batch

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


def run(root,extra,src):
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
    result=replay(source,chart,higher,peer,observer,inputs,observer=False)
    baseline_end=chart[11297].time_close
    native_previous=[t for t in reference if t.exit_ms<baseline_end]
    local_previous=[t for t in result["closes"] if t["exit_time"]<baseline_end]
    compare_closes(native_previous,local_previous)
    compare_margins(native_previous,[m for m in result["margin"] if m["time"]<baseline_end])
    differences=[]
    for a,b in zip(reference,result["closes"]):
        if diff:=row_difference(a,b):
            differences.append(dict(trade_number=a.number,differences=diff))
    matches=sum(not row_difference(a,b) for a,b in zip(reference,result["closes"]))
    return result | {"mode":"original-extended","native_count":len(reference),
        "market_feed_counts":[len(chart),len(higher),len(peer)],"locked_original_closes":len(local_previous),
        "matched_rows":matches, "observational_differences":differences, "extension_sha256":FILES,
        "last_bar":chart[-1].time,"last_close":chart[-1].time_close,
        "closed_ledger_all_match":not differences and len(result["closes"])==len(reference),
        "strategy_tester_summary":diagnostic(reference,result["closes"],result["state"],wk)}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for f in ("fixtures","extension","source","private-output"):
        p.add_argument("--"+f,type=Path,required=True)
    a=p.parse_args()
    dest=a.private_output.resolve()
    if any(dest.is_relative_to(d) for d in (Path(__file__).resolve().parents[1],a.fixtures.resolve(),a.extension.resolve())) or dest.exists():
        p.error("select a new receipt path outside the checkout and reference folders")
    result=run(a.fixtures,a.extension,a.source)
    with os.fdopen(os.open(dest,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600),"w") as w:
        json.dump(result,w,default=str,sort_keys=True)
        w.write("\n")
    print(json.dumps({k:result[k] for k in ("bars","market_feed_counts","native_count","locked_original_closes",
                   "matched_rows","closed_ledger_all_match","observational_differences","seconds")},default=str))
    raise SystemExit(0 if result["closed_ledger_all_match"] else 1)


if __name__=="__main__":
    main()
