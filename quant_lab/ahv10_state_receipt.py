"""Freeze one extended local AHV10 observer replay, then compare late native chunks offline."""
from __future__ import annotations

import argparse
import ast
from hashlib import sha256
import json
from pathlib import Path

from ahv10_acceptance import (
    APPENDIX, FULL_STATE_APPENDIX, ORIGIN, PIN, Bar, checked_bytes, native_inputs,
    read_native_strategy_logs, replay, require,
)
from ahv10_native_extension import assert_extended_receipt, ledger_digest, load_extension
from ahv10_native_state import EXTENDED_BARS, FIELDS, PHASE, bind_chunks, compare_state, load_chunk, write_private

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


def compare(receipt, original, chunks, *, start=0, end=EXTENDED_BARS):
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
    return compare_state(native,selected) | dict(
        archive_indices=[start,end],full_archive=(start,end)==(0,len(rows)),
        native_receipts=[c.sha256 for c in sorted(chunks,key=lambda c:c.start)],
        local_rows_sha256=receipt["rows_sha256"],
        local_ledger_sha256=receipt["ledger_sha256"])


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
    check.add_argument("--window",type=int,nargs=2,metavar=("START","END"))
    for sub in (phase,check):
        sub.add_argument("--private-output",type=Path,required=True)
    a=parser.parse_args()
    if a.mode=="prepare":
        result=prepare(a.fixtures,a.extension,a.source)
        extra_roots=(a.fixtures,a.extension,a.source.parent)
        summary={k:result[k] for k in ("legacy_native_values","ledger_counts","seconds","rows_sha256")}
    else:
        start,end=a.window or (0,EXTENDED_BARS)
        result=compare(json.loads(a.observer.read_bytes()),json.loads(a.original.read_bytes()),
                       [load_chunk(p.read_bytes()) for p in a.native],start=start,end=end)
        extra_roots=()
        summary={k:result[k] for k in ("archive_indices","compared_bars","matched","differing","full_archive")}
    write_private(a.private_output,(json.dumps(result,default=str,sort_keys=True)+"\n").encode(),*extra_roots)
    print(json.dumps(summary,default=str))
    if a.mode=="compare" and result["differing"]:
        raise SystemExit("native state mismatch: inspect the private first-difference receipt")


if __name__=="__main__":
    main()
