"""Validate native Replay availability evidence without emitting session IDs."""
from collections import Counter
from datetime import datetime
from hashlib import sha256
import json
from pathlib import Path

from ict_htf_context_probe import QUERY, _read_native_csv, capture


def audit(path, *, chart, pair, start, end):
    path=Path(path)
    identity=None
    cleaned=[]
    for original in _read_native_csv(path):
        if not original.startswith("OMXHTF1|"):
            continue
        words=original.split("|")
        if len(words)!=16 or words[1]!="native-replay" or not words[2].startswith("={"):
            raise ValueError("expected a native wrapped replay feed identity")
        wrapped=json.loads(words[2][1:])
        if type(wrapped) is not dict or set(wrapped)!={"replay","symbol"} or wrapped["symbol"]!=chart:
            raise ValueError("unexpected replay feed symbol or schema")
        run_id=wrapped["replay"]
        if not isinstance(run_id,str) or not run_id.startswith("replay-feed.") or (identity is not None and identity!=run_id):
            raise ValueError("missing or changed replay feed identity")
        identity=run_id
        words[2]=chart
        cleaned.append("|".join(words))

    loaded,bars=capture(cleaned,mode="native-replay",chart=chart,pair=pair,start=start,end=end)
    events=[x for rs in bars.values() for x in rs]
    if not all(x.realtime and not x.historical for x in events):
        raise ValueError("not a native replay realtime-path capture")
    missing=Counter()
    for name,i in zip(QUERY,range(len(QUERY)),strict=True):
        missing[name]=sum(x.reads[i] is None for x in events)
    return dict(raw_sha256=sha256(path.read_bytes()).hexdigest(),chart=chart,pair=pair,
        start=start,end=end,first_loaded=loaded,bars=len(bars),updates=len(events),
        confirmed=sum(x.confirmed for x in events),unconfirmed=sum(not x.confirmed for x in events),
        missing_by_query=dict(missing),read_tuples=len(events)*len(QUERY),
        absence_is_scoped_to_observed_run=True,forever_causality_established=False)


def main():
    import argparse
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("log",type=Path)
    p.add_argument("--start",default="2025-11-26T14:00:00+00:00")
    p.add_argument("--end",default="2025-11-26T18:00:00+00:00")
    a=p.parse_args()
    def ms(s):
        d=datetime.fromisoformat(s)
        if d.tzinfo is None:
            p.error("explicit time zone required")
        return int(d.timestamp()*1000)
    print(json.dumps(audit(a.log,chart="BINANCE:BTCUSDT",pair="BINANCE:ETHUSDT",
                           start=ms(a.start),end=ms(a.end)),indent=2))


if __name__=="__main__":
    main()
