"""Freeze one extended local AHV10 observer replay, then compare late native chunks offline."""
from __future__ import annotations

import argparse
import ast
from dataclasses import asdict
from hashlib import sha256
import json
from pathlib import Path

from ahv10_acceptance import (
    APPENDIX, FULL_STATE_APPENDIX, ORIGIN, PIN, Bar, checked_bytes, native_inputs,
    read_native_strategy_logs, replay, require,
)
from ahv10_native_extension import assert_extended_receipt, ledger_digest, load_extension
from ahv10_native_state import (EXTENDED_BARS, FEED_FIELDS, FIELDS, PHASE, bind_chunks,
                                compare_state, load_chunk, write_private)

FORMAT = "AHV10_EXTENDED_LOCAL_EVAL_V1"
LEDGERS = ("closes", "fills", "margin")
LAST_CLOSE = 1796850000000
LOCAL_FIELDS = frozenset(FIELDS) - {"capital_held", "native_max_drawdown"}


def runtime_fingerprint():
    """Fingerprint current Python Pine implementation; fail closed on stale cached evidence."""
    base=Path(__file__).resolve().parent
    pending=["ahv10_acceptance","pine_runtime","pine_frontend","pine_strategy"]
    resolved={}
    while pending:
        name=pending.pop().partition(".")[0]
        path=base/(name+".py")
        if name in resolved or not path.is_file():
            continue
        source=path.read_bytes()
        resolved[name]=sha256(source).hexdigest()
        # Include lazy imports inside function bodies without including
        # unrelated helpers/tests merely because their names start with pine_.
        for node in ast.walk(ast.parse(source,filename=path.name)):
            if isinstance(node,ast.Import):
                pending.extend(x.name for x in node.names)
            elif isinstance(node,ast.ImportFrom) and node.module and node.level==0:
                pending.append(node.module)
    return sha256("".join(f"{name}:{digest}\n" for name,digest in sorted(resolved.items())).encode()).hexdigest()


def prepare(fixtures, extension, source_path):
    """Run the observer once, separately from original acceptance (safely parallel)."""
    source=checked_bytes(source_path,"source").decode()
    inputs=native_inputs(checked_bytes(fixtures/"Native_AHV10_Official_Strategy_Report.xlsx",
                                      "Native_AHV10_Official_Strategy_Report.xlsx"),source)
    gold,htf=load_extension(fixtures,extension,gold=True)
    silver,_=load_extension(fixtures,extension,gold=False)
    def sequence(data):
        return tuple(Bar(v.start,v.end,*map(float,(v.open,v.high,v.low,v.close,v.volume))) for v in data)
    bars,higher,peer=map(sequence,(gold,htf,silver))
    ref=read_native_strategy_logs(checked_bytes(fixtures/"Native_AHV10_Observer_297.csv",
                                               "Native_AHV10_Observer_297.csv"),
        expected_edges=[(b.time,b.time_close) for b in bars[5913:6210]])
    fingerprint=runtime_fingerprint()
    result=replay(source,bars,higher,peer,ref,inputs,observer=True,full_state=True)
    require(runtime_fingerprint()==fingerprint,"Pine implementation changed during observer replay")
    states=[{"time":r["time"],"time_close":r["time_close"],
             "evaluation":{k:r["evaluation"][k] for k in sorted(LOCAL_FIELDS)}} for r in result["state"]]
    observer_sha256=sha256((source+APPENDIX+FULL_STATE_APPENDIX).encode()).hexdigest()
    require(observer_sha256==result["source_sha256"],"local execution did not use the exact observer variant")
    return {"format":FORMAT,"phase":PHASE,"pinned_source_sha256":PIN["source"],
            "observer_source_sha256":observer_sha256,"runtime_sha256":fingerprint,
            "legacy_native_values":result["fields"],"inputs_count":len(inputs),
            "ledger_counts":{k:len(result[k]) for k in LEDGERS},
            "ledger_sha256":{k:ledger_digest(result[k]) for k in LEDGERS},
            "rows_sha256":ledger_digest(states),"rows":states,"seconds":result["seconds"]}


def compare_gold_feed(native, candles):
    """Separate exact archived price/volume checks from evaluator diagnostics."""
    require(len(native)==len(candles),"native OHLCV coverage differs from locked main feed")
    matching=dict.fromkeys(FEED_FIELDS,0)
    differing=dict.fromkeys(FEED_FIELDS,0)
    first=None
    differing_bars=0
    for row, candle in zip(native,candles):
        require((row.open_ms,row.close_ms)==(candle.start,candle.end),"native OHLCV edges changed")
        require(row.feed is not None,"native logs are missing archived main-feed evidence")
        bar_changed=False
        for field,value in zip(FEED_FIELDS,row.feed):
            expected=getattr(candle,field)
            if expected==value:
                matching[field]+=1
            else:
                differing[field]+=1
                bar_changed=True
                if first is None:
                    first={"index":row.index,"time":row.open_ms,"field":field,"native":value,
                           "archive":expected}
        differing_bars+=bar_changed
    return {"matching":matching,"differing":differing,"first_difference":first,
            "matching_bars":len(native)-differing_bars,"differing_bars":differing_bars,
            "archive_rows_sha256":ledger_digest([asdict(c) for c in candles]),
            "verified":first is None}


def compare(receipt, original, chunks, *, start=0, end=EXTENDED_BARS, gold_feed=None):
    require(receipt["format"]==FORMAT and receipt["phase"]==PHASE
            and receipt["runtime_sha256"]==runtime_fingerprint()
            and receipt["pinned_source_sha256"]==PIN["source"],
            "incompatible or stale local observer receipt")
    require(receipt["legacy_native_values"]==2673 and receipt["inputs_count"]==87,
            "local observer did not pass the existing 297-bar/87-input anchor")
    rows=receipt["rows"]
    require(len(rows)==EXTENDED_BARS and rows[0]["time"]==ORIGIN and rows[-1]["time_close"]==LAST_CLOSE,
            "local observer archive span differs")
    require(receipt["rows_sha256"]==ledger_digest(rows),"local observer state hash changed")
    assert_extended_receipt(original)
    require(receipt["ledger_counts"]=={k:len(original[k]) for k in LEDGERS}
            and receipt["ledger_sha256"]=={k:ledger_digest(original[k]) for k in LEDGERS},
            "observer changed the uninstrumented accepted execution")
    require(all(set(r["evaluation"])==LOCAL_FIELDS for r in rows),"local evaluation field coverage changed")
    require(0 <= start < end <= len(rows),"invalid requested native archive scope")
    selected=rows[start:end]
    native=bind_chunks(chunks,((r["time"],r["time_close"]) for r in selected),start=start)
    require(gold_feed is not None or not any(row.feed is not None for row in native),
            "OHLCV-tagged logs require both locked feed roots")
    gold_comparison=None if gold_feed is None else compare_gold_feed(native,gold_feed[start:end])
    return compare_state(native,selected) | dict(
        native_chart_ohlcv=gold_comparison,
        state_grade_blocked_by_chart_feed=gold_comparison is not None and not gold_comparison["verified"],
        archive_indices=[start,end],full_archive=(start,end)==(0,len(rows)),
        native_receipts=[c.sha256 for c in sorted(chunks,key=lambda c:c.start)],
        local_rows_sha256=receipt["rows_sha256"],
        local_ledger_sha256=receipt["ledger_sha256"])


def replay_with_native_main_feed(fixtures, extension, source_path, chunks):
    """Causal diagnostic: replace only main OHLCV in memory, not either locked fixture."""
    source=checked_bytes(source_path,"source").decode()
    inputs=native_inputs(checked_bytes(fixtures/"Native_AHV10_Official_Strategy_Report.xlsx",
                                      "Native_AHV10_Official_Strategy_Report.xlsx"),source)
    gold,htf=load_extension(fixtures,extension,gold=True)
    silver,_=load_extension(fixtures,extension,gold=False)
    native=bind_chunks(chunks,((v.start,v.end) for v in gold))
    feed=compare_gold_feed(native,gold)
    require(not feed["verified"],"identical main chart: no feed intervention to evaluate")
    fresh=tuple(Bar(r.open_ms,r.close_ms,*map(float,r.feed)) for r in native)
    def sequence(data):
        return tuple(Bar(v.start,v.end,*map(float,(v.open,v.high,v.low,v.close,v.volume))) for v in data)
    ref=read_native_strategy_logs(checked_bytes(fixtures/"Native_AHV10_Observer_297.csv",
                                               "Native_AHV10_Observer_297.csv"),
        expected_edges=[(v.start,v.end) for v in gold[5913:6210]])
    fingerprint=runtime_fingerprint()
    result=replay(source,fresh,sequence(htf),sequence(silver),ref,inputs,observer=True,full_state=True)
    require(runtime_fingerprint()==fingerprint,"Pine implementation changed during chart-only intervention")
    return compare_state(native,result["state"]) | {
        "runtime_sha256":fingerprint,"pinned_source_sha256":PIN["source"],
        "archive_main_candle_diff":feed,"seconds":result["seconds"],
        "vintage_intervention":"native main chart OHLCV only; archived requested feeds retained",
        "archive_locked":True,"graded_parity":False,"legacy_native_values":result["fields"],
        "ledger_counts":{k:len(result[k]) for k in LEDGERS},
        "ledger_sha256":{k:ledger_digest(result[k]) for k in LEDGERS}}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    subs=parser.add_subparsers(dest="mode",required=True)
    phase=subs.add_parser("prepare")
    for name in ("fixtures","extension","source"):
        phase.add_argument("--"+name,type=Path,required=True)
    check=subs.add_parser("compare")
    for name in ("observer","original"):
        check.add_argument("--"+name,type=Path,required=True)
    check.add_argument("--native",type=Path,nargs="+",required=True)
    check.add_argument("--feed-fixtures",type=Path,help="pinned original gold corpus for exact OHLCV comparison")
    check.add_argument("--feed-extension",type=Path,help="pinned native gold extension corpus")
    check.add_argument("--window",type=int,nargs=2,metavar=("START","END"))
    diagnostic=subs.add_parser("intervene-chart",help="diagnostic only: replace main OHLCV in memory")
    for name in ("fixtures","extension","source"):
        diagnostic.add_argument("--"+name,type=Path,required=True)
    diagnostic.add_argument("--native",type=Path,nargs="+",required=True)
    for sub in (phase,check,diagnostic):
        sub.add_argument("--private-output",type=Path,required=True)
    a=parser.parse_args()
    if a.mode=="prepare":
        result=prepare(a.fixtures,a.extension,a.source)
        extra_roots=(a.fixtures,a.extension,a.source.parent)
        summary={k:result[k] for k in ("legacy_native_values","ledger_counts","seconds","rows_sha256")}
    elif a.mode=="intervene-chart":
        result=replay_with_native_main_feed(a.fixtures,a.extension,a.source,
                                           [load_chunk(p.read_bytes()) for p in a.native])
        extra_roots=(a.fixtures,a.extension,a.source.parent)
        summary={k:result[k] for k in ("vintage_intervention","compared_bars","matched","differing","ledger_counts")}
    else:
        start,end=a.window or (0,EXTENDED_BARS)
        require(bool(a.feed_fixtures)==bool(a.feed_extension),"provide both gold feed fixture roots")
        feed=load_extension(a.feed_fixtures,a.feed_extension,gold=True)[0] if a.feed_fixtures else None
        result=compare(json.loads(a.observer.read_bytes()),json.loads(a.original.read_bytes()),
                       [load_chunk(p.read_bytes()) for p in a.native],start=start,end=end,gold_feed=feed)
        extra_roots=(a.feed_fixtures,a.feed_extension) if feed is not None else ()
        summary={k:result[k] for k in ("archive_indices","compared_bars","matched","differing","full_archive","native_chart_ohlcv","state_grade_blocked_by_chart_feed")}
    write_private(a.private_output,(json.dumps(result,default=str,sort_keys=True)+"\n").encode(),*extra_roots)
    print(json.dumps(summary,default=str))
    if a.mode=="compare" and result["state_grade_blocked_by_chart_feed"]:
        raise SystemExit("native chart OHLCV differs from the locked archive; state comparison is diagnostic")
    if a.mode=="compare" and result["differing"]:
        raise SystemExit("native state mismatch: inspect the private first-difference receipt")


if __name__=="__main__":
    main()
