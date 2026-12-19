"""Import independently exported TV7 strategy-evaluation Pine Logs.

The display date is not used as fill time; epoch fields come directly from
Pine. This importer checks internal counters + the caller's independent
expected chart edges. It does not certify effective properties or run parity.
"""
from collections import defaultdict
from dataclasses import dataclass
from hashlib import sha256
from io import StringIO
import csv

from pine_strategy_evidence import Observation, _numeric, _timestamp


@dataclass(frozen=True)
class NativeStrategyLogs:
    raw_sha256: str
    origin_ms: int
    first_index: int
    symbol: str
    timeframe: str
    tick_size: str
    point_value: str
    session: str
    exchange_timezone: str
    confirmation_input: str
    prior_closed_count: int
    quantity_step: str
    terminal_log_ms: int
    observations: tuple[Observation, ...]
    close_by_bar: tuple
    default_qty_by_bar: tuple


def _int(s):
    if not s or not s.isascii() or not s.isdecimal() or len(s)>16:
        raise ValueError("invalid TV7 index, count or time")
    return int(s)


def _maybe(s):
    return None if s=="na" else _numeric(s)


def _bool(s):
    if s not in {"0","1"}:
        raise ValueError("invalid native boolean")
    return s=="1"


def read_native_strategy_logs(raw: bytes, *, expected_edges, expected_raw_sha256: str | None = None):
    digest=sha256(raw).hexdigest()
    if expected_raw_sha256 is not None and digest!=expected_raw_sha256:
        raise ValueError("native strategy log hash mismatch")
    edges=tuple(expected_edges)
    if not edges or any(not (_timestamp(a) and _timestamp(b) and a<b) for a,b in edges):
        raise ValueError("a nonempty independent timeline is required")
    if any(b[0]<a[1] for a,b in zip(edges,edges[1:])):
        raise ValueError("expected timeline overlaps")
    inp=csv.DictReader(StringIO(raw.decode("utf-8-sig"),newline=""))
    if inp.fieldnames!=["Date","Message"]:
        raise ValueError("expected Pine Logs Date,Message format")
    meta=terminal=None
    bars=[]; close_prices=[]; qty=[]; finished=[]; open_by_bar=defaultdict(list)
    for row in inp:
        if set(row)!={"Date","Message"} or not all(row.values()):
            raise ValueError("malformed CSV row")
        rec=row["Message"].split("|")
        if len(rec)<2 or rec[0]!="TV7":
            continue
        if terminal is not None:
            raise ValueError("TV7 rows after terminal marker")
        kind, p=rec[1],rec[2:]
        if kind=="META" and not bars and meta is None and len(p)==11:
            origin,i,sy,tf,tick,pv,sess,zone,htf,prior,step=p
            if not all(p) or min(map(_numeric,(tick,pv,step)))<=0:
                raise ValueError("invalid symbol metadata")
            meta=(_int(origin), _int(i), sy,tf,tick,pv,sess,zone,htf,_int(prior),step)
        elif kind=="BAR" and meta is not None and len(p)==17:
            anchor,i,t,tc,pos,eq,net,closed,opened,buy,sell,stop,target,avg,op,price,order_qty=p
            t,tc=_int(t),_int(tc)
            if _int(anchor)!=meta[0] or _int(i)!=meta[1]+len(bars):
                raise ValueError("history origin or chart bar index inconsistent")
            bars.append(Observation(t,"bar",0,dict(time_close=tc, position_size=pos, equity=eq, netprofit=net,
                  closed_count=_int(closed),open_count=_int(opened),buy=_bool(buy),sell=_bool(sell),
                  raw_stop=_maybe(stop),target=_maybe(target),position_avg_price=_maybe(avg),openprofit=op)))
            close_prices.append(_numeric(price))
            qty.append(_numeric(order_qty))
        elif kind=="TRADE" and bars and len(p)==11:
            i,entry,exit_id,size,a,b,ep,xp,fees,profit,observed=p
            t=_int(observed)
            if t!=bars[-1].timestamp_ms:
                raise ValueError("unmatched TRADE observation bar")
            finished.append((_int(i),t,dict(entry_time=_int(a),exit_time=_int(b),entry_id=entry,exit_id=exit_id,
                         size=size,entry_price=ep,exit_price=xp,commission=fees,profit=profit)))
        elif kind=="OPEN" and bars and len(p)==8:
            observed,i,entry,size,a,ep,fees,profit=p
            t=_int(observed)
            if t!=bars[-1].timestamp_ms:
                raise ValueError("unmatched OPEN observation bar")
            open_by_bar[t].append(Observation(t,"open",_int(i),dict(entry_time=_int(a),entry_id=entry,
                size=size,entry_price=ep,commission=fees,profit=profit)))
        elif kind=="END" and bars and len(p)==4:
            terminal=tuple(map(_int,p))
        else:
            raise ValueError("unknown or malformed TV7 row")
    if meta is None or terminal is None or not bars:
        raise ValueError("incomplete TV7, origin or end not captured")
    chart=tuple((b.timestamp_ms,b.fields["time_close"]) for b in bars)
    if chart!=edges or meta[0]>edges[0][0]:
        raise ValueError("native rows do not cover the independent timeline")
    if (terminal[0]!=len(bars) or terminal[1]<edges[-1][1]
            or terminal[2:]!=(bars[-1].fields["closed_count"],bars[-1].fields["open_count"])):
        raise ValueError("terminal marker does not match last observed state")
    closing_by_bar=defaultdict(list)
    prior=meta[9]
    if any(i!=prior+j for j,(i,_,_) in enumerate(finished)):
        raise ValueError("native trade indices are duplicated or incomplete")
    for _,t,fields in finished:
        closing_by_bar[t].append(Observation(t,"closed",len(closing_by_bar[t]),fields))
    observations=[]
    for b in bars:
        t=b.timestamp_ms
        obs_open=open_by_bar[t]
        obs_closed=closing_by_bar[t]
        n=b.fields["closed_count"]
        if len(obs_closed)!=n-prior or [x.ordinal for x in obs_open]!=list(range(b.fields["open_count"])):
            raise ValueError("missing same-bar trade/open-state logs")
        prior=n
        observations.extend([b,*obs_closed,*obs_open])
    return NativeStrategyLogs(digest,*meta,terminal[1],tuple(observations),tuple(close_prices),tuple(qty))
