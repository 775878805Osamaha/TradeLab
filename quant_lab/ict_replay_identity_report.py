"""Validate and summarize native OMXID1/OMXID2 Pine logs without replay credentials."""
import argparse
import csv
import hashlib
import io
import json
from collections import Counter
from decimal import Decimal
from pathlib import Path

BOOL = {"true": True, "false": False}
MISSING = "NaN"


def receipt(data, chart, peer, *, operator_mode="single"):
    if operator_mode not in {"single", "all-charts"}:
        raise ValueError("operator mode must be single or all-charts")
    rows = list(csv.DictReader(io.StringIO(data.decode("utf-8-sig"))))
    if not rows or "Message" not in rows[0]:
        raise ValueError("required Pine Logs CSV Message column is missing")
    pairs = []
    previous = None
    for row in rows:
        fields = row["Message"].split("|")
        if fields[0] == "OMXID1":
            if previous is not None or len(fields) != 30:
                raise ValueError("incomplete identity update")
            previous = fields
        elif fields[0] == "OMXID2":
            if previous is None or len(fields) != 7 or fields[1] != previous[1] or fields[2] != previous[5]:
                raise ValueError("unpaired dynamic-request update")
            pairs.append((previous, fields))
            previous = None
    if previous is not None or not pairs:
        raise ValueError("no complete native update sequence")
    counts = Counter()
    begin = set()
    closes = set()
    timestamps = set()

    def value(text):
        if text == MISSING:
            return None
        numeric = Decimal(text.replace(",", ""))
        if not numeric.is_finite():
            raise ValueError("non-finite price other than native NaN")
        return numeric

    last = -1
    for f, d in pairs:
        stamp = int(f[1])
        if stamp < last or int(f[2]) - stamp != 300_000 or f[6:8] != [chart, peer]:
            raise ValueError("wrong chart, pair, timeframe or timestamp order")
        last = stamp
        history, live, confirmed = (BOOL[x] for x in f[3:6])
        if history and live:
            raise ValueError("conflicting execution flags")
        begin.add(int(f[8]))
        if not live:
            counts["non_replay_rows"] += 1
            continue
        timestamps.add(stamp)
        if confirmed:
            closes.add(stamp)
        counts["replay_updates"] += 1
        counts["confirmed_rows_including_duplicates"] += int(confirmed)
        counts["unconfirmed_rows_including_duplicates"] += int(not confirmed)
        close = value(f[9])
        for group, i in (("empty_self", 10), ("tickerid_self", 12), ("plain_self", 14)):
            counts[group+"_exact"] += int(BOOL[f[i]] and close is not None and value(f[i+1]) == close)
        peer_close = value(f[17])
        counts["peer_same_tf_missing"] += int(peer_close is None and not BOOL[f[16]])
        counts["self_htf_pair_present"] += int(all(value(x) is not None for x in f[18:20]))
        for group, i in (("peer_htf_on", 20), ("peer_htf_off", 22), ("peer_htf_gaps", 24), ("peer_htf_previous", 26)):
            counts[group+"_pair_missing"] += int(all(value(x) is None for x in f[i:i+2]))
        for symbol, i in (("self", 28), ("peer", 29)):
            n = int(f[i])
            if not 0 <= n <= 5:
                raise ValueError("invalid 1m sample count on a 5m chart")
            counts[symbol+"_ltf_empty"] += int(n == 0)
        uses_peer = BOOL[d[3]]
        counts["dynamic_peer" if uses_peer else "dynamic_self"] += 1
        expected = peer_close if uses_peer else value(f[15])
        counts["dynamic_matches_selected_static_request"] += int(BOOL[d[4]] == BOOL[f[16 if uses_peer else 14]] and value(d[5]) == expected)
        counts["replay_identity_differs_from_plain"] += int(not BOOL[d[6]])
    if not closes or len(begin) != 1:
        raise ValueError("no confirmed Replay bars or inconsistent first-loaded origins")
    return {
        "schema": "native-replay-identity-v1",
        "native_csv_sha256": hashlib.sha256(data).hexdigest(),
        "chart": chart, "peer": peer, "first_loaded_ms": next(iter(begin)),
        "first_replay_bar_open_ms": min(timestamps), "last_replay_bar_open_ms": max(timestamps),
        "distinct_replay_bars": len(timestamps), "distinct_confirmed_replay_bars": len(closes),
        "counts": dict(counts),
        "operator_mode": operator_mode,
        "scope": "5m Native Replay at observed origin; not an original-indicator run",
    }


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("csv", type=Path)
    p.add_argument("chart", choices=("BTC", "ETH"))
    p.add_argument("--operator-mode", choices=("single", "all-charts"), default="single")
    a = p.parse_args()
    print(json.dumps(receipt(a.csv.read_bytes(), "BINANCE:"+a.chart+"USDT",
                             "BINANCE:"+("ETH" if a.chart == "BTC" else "BTC")+"USDT", operator_mode=a.operator_mode), indent=2))
