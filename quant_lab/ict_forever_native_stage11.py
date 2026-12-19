"""Observer-only native repeat around the original Forever divergence.

Generate a temporary unsaved source from the pinned capture and check private
TradingView CSVs. No source is published and no alert or order is requested.
"""
import argparse
from collections import Counter
import csv
from datetime import datetime, timezone
import hashlib
import io
import json
from pathlib import Path

SOURCE_SHA = "0b6994007d46d7c76bda86bd88efd715aad5afeef9a0ba2c77581958d4373e33"
BINDINGS = (
    ('input.string("Auto",      "Timeframe Alignment"', 'input.string("5m-1H",      "Timeframe Alignment"'),
    ('input.bool(true,        "Auto Detect SMT Pair"', 'input.bool(false,        "Auto Detect SMT Pair"'),
    ('input.symbol("ES1!",    "Manual Pair 1"', 'input.symbol("BINANCE:ETHUSDT",    "Manual Pair 1"'),
)
APPENDIX = '''
// Stage11 temporary observer only: no changes to calculations or order state.
int a11Start = timestamp("26 Nov 2025 14:55 +0000")
int a11End = timestamp("26 Nov 2025 17:10 +0000")
int d11Start = timestamp("01 Dec 2025 00:00 +0000")
int d11End = timestamp("01 Dec 2025 00:15 +0000")
int r11Start = timestamp("02 Dec 2025 17:00 +0000")
int r11End = timestamp("02 Dec 2025 17:30 +0000")
if omxForeverVisible and ((time >= a11Start and time < a11End) or (time >= d11Start and time < d11End) or (time >= r11Start and time < r11End))
    string summary11 = ""
    for ev in omxForeverEvents
        summary11 += str.tostring(ev.slot) + "," + str.tostring(ev.anchor) + "," + str.tostring(ev.bottom, "0.########") + "," + str.tostring(ev.top, "0.########") + ";"
    log.info("OMXF11|" + str.tostring(time) + "|" + str.tostring(omxForeverFirstBar) + "|" + ticker.standard(syminfo.tickerid) + "|" + resolvedSmtPair + "|" + resolvedHTF + "|" + str.tostring(barstate.ishistory) + "|" + str.tostring(barstate.isrealtime) + "|" + str.tostring(smt1H_raw, "0.########") + "|" + str.tostring(smt1L_raw, "0.########") + "|" + str.tostring(fvgs.size()) + "|" + summary11)
    if time >= d11Start
        for f11 in fvgs
            for aa11 in f11.anchors
                if (aa11.startTime >= a11Start and aa11.startTime <= a11End) or aa11.anchorH == 91374.31 or aa11.anchorL == 91374.31
                    log.info("OMXA11|" + str.tostring(time) + "|" + str.tostring(f11.bull) + "|" + str.tostring(aa11.startTime) + "|" + str.tostring(aa11.anchorH, "0.########") + "|" + str.tostring(aa11.anchorL, "0.########") + "|" + str.tostring(aa11.p1.anchorH, "0.########") + "|" + str.tostring(aa11.p1.anchorL, "0.########") + "|" + str.tostring(aa11.p1.bucketH, "0.########") + "|" + str.tostring(aa11.p1.bucketL, "0.########") + "|" + str.tostring(aa11.p1.foundBull) + "|" + str.tostring(aa11.p1.foundBear))
'''


def build(source):
    if hashlib.sha256(source).hexdigest() != SOURCE_SHA:
        raise ValueError("Forever capture differs from the pinned source")
    text = source.decode().replace("\r\n", "\n")
    for old, new in BINDINGS:
        if text.count(old) != 1:
            raise ValueError("ambiguous native input binding")
        text = text.replace(old, new, 1)
    return text + APPENDIX


def compare_repeat(left, right):
    def inspect(data):
        marks = {}
        anchors = []
        for row in csv.DictReader(io.StringIO(data.decode("utf-8-sig"))):
            fields = row["Message"].split("|")
            if fields[0] == "OMXF11":
                if len(fields) != 12 or fields[3:6] != ["BINANCE:BTCUSDT", "BINANCE:ETHUSDT", "60"]:
                    raise ValueError("wrong native symbol, comparison pair or requested resolution")
                stamp = int(fields[1])
                if int(datetime.fromisoformat(row["Date"]).timestamp()*1000) != stamp:
                    raise ValueError("wrong native chart timestamp")
                if stamp in marks and fields != marks[stamp]:
                    raise ValueError("conflicting repeated update")
                marks[stamp] = fields
            elif fields[0] == "OMXA11":
                if len(fields) != 12:
                    raise ValueError("wrong anchor state shape")
                anchors.append(fields)
        if {x[2] for x in marks.values()} != {"1761523200000"}:
            raise ValueError("run origin not pinned to October 27 UTC")
        replay = {k: x for k,x in marks.items() if x[6:8] == ["false","true"]}
        if set(replay) != set(range(1764694800000,1764696600000,300000)):
            raise ValueError("incomplete six-bar Dec 2 native replay window")
        fixture = {"1764176400000", "1764172800000", "1764169200000"}
        if {x[3] for x in anchors if x[1] == "1764547200000"} != fixture:
            raise ValueError("expected three Dec 1 storage anchors")
        return marks, anchors
    a, av = inspect(left)
    b, bv = inspect(right)
    differences = sorted(k for k in a.keys()|b.keys() if a.get(k) != b.get(k))
    target = "7,1764535500000,91374.31,91374.31"
    return {"native_export_sha256": [hashlib.sha256(x).hexdigest() for x in (left,right)],
            "byte_identical_exports": left == right,
            "unique_confirmed_chart_bars": [len(a),len(b)],
            "native_replay_dec2_confirmed_bars": 6,
            "same_timestamp_state_differences": differences,
            "same_anchor_log_multiset": Counter(map(tuple,av)) == Counter(map(tuple,bv)),
            "dec_1_open_anchors_have_missing_peer_levels": [
                all(x[6:10] == ["NaN"]*4 and x[10:12] == ["false"]*2 for x in events if x[1] == "1764547200000")
                for events in (av,bv)],
            "dec_2_1715_bearish_sweep_91374_31": [target in marks[1764695700000][-1].split(";") for marks in (a,b)],
            "scope": "same UI replay start and observed origin; no claim for old 14 discrepancies or all drawing state"}


if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("files", nargs="+", type=Path)
    args=p.parse_args()
    if len(args.files) == 1:
        print(build(args.files[0].read_bytes()), end="")
    elif len(args.files) == 2:
        print(json.dumps(compare_repeat(*(x.read_bytes() for x in args.files)), indent=2))
    else:
        p.error("pass either source or two Pine Logs CSV files")
