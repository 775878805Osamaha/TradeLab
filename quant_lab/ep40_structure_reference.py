"""Rebuild independent, synthetic EP40 closed-study expectations. No market access."""
from collections import Counter
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import subprocess

from ict_research import Spec, _scan
from indicator_reference import native_indicator
from market_data import MarketBar
from scenario_history import aggregate


def reference():
    start = datetime(2025, 1, 1, tzinfo=timezone.utc)
    bars = []
    for i in range(160):
        t = start + timedelta(minutes=i*3)
        x = 100 + abs(i % 16 - 8)*2 + i//20
        bars.append(MarketBar(t, x, x+2, x-2, x+i%3-1, 50+i%7, t + timedelta(minutes=3)))
    rows = tuple(bars)
    events = _scan(rows, rows, Spec())
    frames = [{name: native_indicator(group, name, 14)[-1].value for name in ('ATR', 'EMA', 'RSI')}
              for group in (rows, tuple(aggregate(rows, 5)))]
    payload = [dict(open=b.open, high=b.high, low=b.low, close=b.close, volume=b.volume,
                    time=int(b.time.timestamp()*1000), closed=True) for b in rows]
    script = ("import {snapshot} from './chan/structure.mjs';"
              "import {readFileSync} from 'node:fs';"
              "console.log(JSON.stringify(snapshot(JSON.parse(readFileSync(0,'utf8')))))")
    chan = subprocess.run(['node','--input-type=module','-e',script],
                          input=json.dumps(payload), cwd=Path(__file__).parent,
                          capture_output=True, text=True, check=True, timeout=10)
    return dict(frames=frames, chan=json.loads(chan.stdout), events=Counter(e.feature for e in events),
                rvol=rows[-1].volume*20/sum(x.volume for x in rows[-21:-1]))


if __name__ == '__main__':
    print(json.dumps(reference(), sort_keys=True))
