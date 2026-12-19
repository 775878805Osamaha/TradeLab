"""Convert supported CantoLab plot CSV events into the comparison contract.

The raw CSV remains the record of auxiliary state/targets. This conversion
is neither an authenticated TradingView export nor a reference approval.
"""
from __future__ import annotations

import argparse
import csv
from datetime import datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation
from hashlib import sha256
import io
import json
from pathlib import Path
import re

from engine_compare import TraceError, _nonfinite, _unique_pairs, _utc
from ict_pine_logs_import import MINUTES, PROTOCOL, _epoch, _read, normalize as normalize_logs
from ict_pine_parity import PINS

PLOT_HEAD = re.compile(r"\b(OMX_[A-Z0-9_]+)\s*$")
EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
EMPTY = {"", "na", "nan", "null"}
ALIASES = {"fractal":{"LIQUIDITY_SWEEP":"C2"}}


def _value(text):
    if text.strip().lower() in EMPTY:
        return None
    if len(text)>64:
        raise TraceError("oversized plot value")
    try:
        value=Decimal(text)
    except InvalidOperation as exc:
        raise TraceError("invalid plot value") from exc
    if not value.is_finite() or not -30 <= value.adjusted() <= 30:
        raise TraceError("nonfinite or unbounded plot value")
    return value


def _int(text):
    value=_value(text)
    if value is None or value!=value.to_integral_value():
        raise TraceError("expected integral plot value")
    return int(value)


def _chart_open(text):
    if re.fullmatch(r"[0-9]{10}",text):
        return EPOCH + timedelta(seconds=int(text))
    if re.fullmatch(r"[0-9]{13}",text):
        return datetime.fromisoformat(_epoch(text))
    # Use the envelope for UTC grid selection and cross-check the Pine millis.
    return datetime.fromisoformat(_utc(text,"chart CSV time"))


def normalize(raw, metadata):
    try:
        model, symbol, frame = (metadata[k] for k in ("model","symbol","timeframe"))
        start, stop = [datetime.fromisoformat(_utc(metadata[k],k))
                       for k in ("start_utc","end_utc_exclusive")]
        step = timedelta(minutes=MINUTES[frame])
        _,_,supported=PINS[model]
        selected=metadata["features"]
    except (KeyError,TypeError,ValueError) as exc:
        raise TraceError("invalid plot metadata/scope") from exc
    if not isinstance(selected,list) or not selected or selected != [x for x in supported if x in selected]:
        raise TraceError("invalid selected source-event features")
    stream=csv.reader(io.StringIO(raw.decode("utf-8-sig"),newline=""),strict=True)
    header=next(stream,[])
    if not header:
        raise TraceError("chart CSV missing header")
    offsets={}
    for index,name in enumerate(header):
        m=PLOT_HEAD.search(name.strip())
        key=m.group(1) if m else "time" if name.strip().lower()=="time" else None
        if key is None:
            continue
        if key in offsets:
            raise TraceError("duplicate plot name: open only one Capture script per export")
        offsets[key]=index

    groups={}
    required={"time","OMX_BAR_OPEN_MS","OMX_BAR_CLOSE_MS"}
    if model=="fractal":
        required.add("OMX_CAPTURE_ERROR_COUNT")
    for feature in supported:
        alias=ALIASES.get(model,{}).get(feature,feature)
        for direction in ("BULLISH","BEARISH"):
            prefix="OMX_"+alias+"_"+direction+"_"
            names=tuple(prefix+field for field in ("ANCHOR_MS","LOW","HIGH")+
                        (("COUNT",) if model=="forever" else ()))
            required.update(names)
            groups[feature,direction]=names
    if required-offsets.keys():
        raise TraceError("required plots missing in chart CSV: "+", ".join(sorted(required-offsets.keys())))

    collected=io.StringIO(newline="")
    out=csv.writer(collected,lineterminator="\n")
    out.writerow(("Date","Message"))
    for n,row in enumerate(stream,2):
        if len(row)!=len(header):
            raise TraceError(f"bad chart CSV row {n}")
        dt=_chart_open(row[offsets["time"]].strip())
        if not start <= dt < stop:
            continue
        opened,closed=(_int(row[offsets[key]]) for key in ("OMX_BAR_OPEN_MS","OMX_BAR_CLOSE_MS"))
        if datetime.fromisoformat(_epoch(str(opened)))!=dt or datetime.fromisoformat(_epoch(str(closed)))!=dt+step:
            raise TraceError(f"Pine/chart candle mismatch at line {n}")
        if "OMX_CAPTURE_ERROR_COUNT" in offsets and _int(row[offsets["OMX_CAPTURE_ERROR_COUNT"]])!=0:
            raise TraceError(f"capture overflow/error at line {n}; do not approve comparison")
        events=[]
        for (feature,direction),keys in groups.items():
            vals=[row[offsets[k]] for k in keys]
            anchor,low,high=map(_value,vals[:3])
            count=_int(vals[3]) if len(vals)==4 else int(anchor is not None)
            if count not in (0,1):
                raise TraceError(f"multiple/unrepresentable plot events at line {n}; use audited log capture")
            if (all(v is not None for v in (anchor,low,high)) if count else
                    all(v is None for v in (anchor,low,high))) is False:
                raise TraceError(f"incomplete event plot at line {n}")
            if count and feature in selected:
                events.append(",".join((feature,direction.lower(),str(_int(vals[0])),
                                        format(low,"f"),format(high,"f"))))
        out.writerow((_epoch(str(opened)),"|".join((PROTOCOL,model,symbol,frame,str(opened),str(closed),";".join(events)))))
    return normalize_logs(collected.getvalue().encode(),metadata)


def main(argv=None):
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("chart_csv","metadata_json","output_json"):
        p.add_argument(name,type=Path)
    args=p.parse_args(argv)
    try:
        raw,meta=_read(args.chart_csv),_read(args.metadata_json)
        trace=normalize(raw,json.loads(meta,object_pairs_hook=_unique_pairs,parse_constant=_nonfinite))
        data=(json.dumps(trace,indent=2,ensure_ascii=False,allow_nan=False)+"\n").encode()
        with args.output_json.open("xb") as f:
            f.write(data)
    except (OSError,ValueError,csv.Error) as exc:
        p.error(str(exc))
    print(json.dumps({"raw_sha256":sha256(raw).hexdigest(),"metadata_sha256":sha256(meta).hexdigest(),
                      "normalized_sha256":sha256(data).hexdigest(),"candles":len(trace["candles"]),
                      "status":"normalized_not_reviewed"}))


if __name__=="__main__":
    main()
