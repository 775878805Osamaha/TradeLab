"""Auditable offline Spot execution parity, separate from every trading policy.

Scope is a single long-only asset, fixed quote stake, next open fills,
downward lot rounding, explicit quote-currency fee, and liquidation at the
last available candle open. Neither this profile nor its result can activate
a strategy, and it never calls an exchange or broker.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation, ROUND_DOWN, localcontext
from pathlib import Path

from freqtrade_lab_export import _decode, _read
from lab import Idea, signals
from market_data import BINANCE_FRAMES, FRAMES, load_dataset

UTC = timezone.utc
D = Decimal
_EPOCH = datetime(1970, 1, 1, tzinfo=UTC)
PROFILE_ID = "tradelab.freqtrade_spot_fixed_v1"
_FIELDS = ("at", "price", "quantity", "fee", "reason", "net")


def _dec(val, *, allow_negative=False):
    if isinstance(val, bool) or not isinstance(val, (str, int, float, Decimal)):
        raise ValueError("invalid decimal field")
    try:
        if len(str(val)) > 96:
            raise ValueError("decimal input too long")
        out = D(str(val))
    except InvalidOperation as e:
        raise ValueError("invalid decimal field") from e
    if not out.is_finite() or (out and abs(out.adjusted()) > 30) or (not allow_negative and out < 0):
        raise ValueError("decimal field outside research limits")
    return out


def _dt(stamp):
    if not isinstance(stamp, str) or len(stamp)>40:
        raise ValueError("invalid trade time")
    t = datetime.fromisoformat(stamp)
    if t.utcoffset() is None:
        raise ValueError("UTC offset required")
    return t.astimezone(UTC)


def _iso(t):
    return t.astimezone(UTC).isoformat().replace("+00:00", "Z")


def _ts(milliseconds):
    if type(milliseconds) is not int or milliseconds < 0:
        raise ValueError("expected integer epoch milliseconds")
    return _EPOCH + timedelta(milliseconds=milliseconds)


def _text(value):
    return None if value is None else format(value, "f")


@dataclass(frozen=True)
class SpotProfile:
    initial_cash: Decimal
    stake: Decimal
    lot_step: Decimal
    price_tick: Decimal
    fee_rate: Decimal
    min_notional: Decimal

    def __post_init__(self):
        for key in self.__dataclass_fields__:
            object.__setattr__(self,key,_dec(getattr(self,key)))
        if (min(self.stake,self.lot_step,self.price_tick,self.min_notional) <= 0
                or self.initial_cash <= self.stake*(1+self.fee_rate)
                or not 0 <= self.fee_rate < D(".1")):
            raise ValueError("invalid offline Spot profile")

    def identity(self):
        return {"profile_id":PROFILE_ID, **{k:_text(getattr(self,k)) for k in self.__dataclass_fields__},
                "slippage_rate":"0","terminal_exit":"last_open","max_positions":1,"shorts":False,
                "sizing":"fixed_quote_then_floor_to_lot_step","entry_fee_in_stake":False}


def simulate_profile(dataset, idea: Idea, profile: SpotProfile):
    """Replay eligible closed-cutoff signals as standalone research, no risk privileges."""
    meta,bars=dataset.receipt,dataset.bars
    if (meta.get("provider")!="binance" or meta.get("scope",{}).get("market")!="spot"
            or meta.get("price_basis")!="last_trade" or not meta.get("symbol","").endswith("USDT")):
        raise ValueError("expected audited Binance Spot USDT source")
    frame=meta.get("timeframe")
    if frame not in BINANCE_FRAMES or len(bars)<5 or len(bars)!=meta.get("bar_count"):
        raise ValueError("invalid Binance Spot window")
    if (type(idea.fast) is not int or type(idea.slow) is not int or
            not 1<=idea.fast<idea.slow<=512 or not 0<=_dec(idea.edge)<1):
        raise ValueError("invalid SMA rule")
    step=timedelta(seconds=FRAMES[frame])
    if (any(b.close_time-b.time != step for b in bars) or
            any(n.time!=b.close_time for b,n in zip(bars,bars[1:]))):
        raise ValueError("candle coverage must be contiguous")
    active=signals(bars,idea)
    cash=profile.initial_cash
    events=[]
    qty=buy=buyfee=None
    with localcontext() as context:
        context.prec=56
        for i,bar in enumerate(bars[1:],1):
            p=_dec(bar.open)
            if p <= 0 or p % profile.price_tick:
                raise ValueError("historical open is invalid under declared price tick")
            final=i==len(bars)-1
            if qty is not None and (final or not active[i-1]):
                fee=qty*p*profile.fee_rate
                net=qty*p-fee-qty*buy-buyfee
                cash+=qty*p-fee
                events.append(dict(at=_iso(bar.time),price=p,quantity=qty,fee=fee,
                                   reason="exit_signal" if not active[i-1] else "force_exit",net=net))
                qty=buy=buyfee=None
            if qty is None and not final and active[i-1]:
                q=(profile.stake/p/profile.lot_step).to_integral_value(rounding=ROUND_DOWN)*profile.lot_step
                n=q*p
                fee=n*profile.fee_rate
                if not q or n<profile.min_notional or n+fee>cash:
                    raise ValueError("binding wallet or min-notional constraint outside this parity profile")
                cash-=n+fee
                qty,buy,buyfee=q,p,fee
                events.append(dict(at=_iso(bar.time),price=p,quantity=q,fee=fee,reason="entry",net=None))
    return events


def _extract(dataset, rows, profile):
    pair=dataset.receipt["symbol"][:-4]+"/USDT"
    bars={b.time:b for b in dataset.bars}
    terminal=dataset.bars[-1].time
    events=[]
    previous=None
    if not isinstance(rows,list) or len(rows)>len(bars)//2:
        raise ValueError("expected bounded Freqtrade backtest trade rows")
    with localcontext() as context:
        context.prec=56
        for row in rows:
            if (not isinstance(row,dict) or row.get("pair")!=pair or row.get("is_short") is not False
                    or row.get("is_open") is not False or _dec(row["leverage"])!=1):
                raise ValueError("non-Spot, open, or wrong-instrument external result")
            t0,t1=_dt(row["open_date"]),_dt(row["close_date"])
            if _ts(row["open_timestamp"])!=t0 or _ts(row["close_timestamp"])!=t1:
                raise ValueError("inconsistent external timestamps")
            if t0 not in bars or t1 not in bars or t0>=t1 or (previous is not None and previous>=t0):
                raise ValueError("external result is out of window or order")
            previous=t1
            qty,p0,p1=(_dec(row[k]) for k in ("amount","open_rate","close_rate"))
            r0,r1=(_dec(row[k]) for k in ("fee_open","fee_close"))
            why=row["exit_reason"]
            if (min(qty,p0,p1)<=0 or why not in {"exit_signal","force_exit"}
                    or (why=="force_exit" and t1!=terminal)):
                raise ValueError("external trade outside research execution profile")
            if qty % profile.lot_step or p0 % profile.price_tick or p1 % profile.price_tick:
                raise ValueError("external price or quantity is off declared precision")
            if r0!=profile.fee_rate or r1!=profile.fee_rate:
                raise ValueError("external per-side fee does not match the frozen contract")
            f0,f1=qty*p0*r0,qty*p1*r1
            # Freqtrade publishes rounded P&L for each trade. Keep that directly
            # observed figure; costs are derived from observed rate, qty and fee.
            net=_dec(row["profit_abs"],allow_negative=True)
            events.extend([dict(at=_iso(t0),price=p0,quantity=qty,fee=f0,reason="entry",net=None),
                           dict(at=_iso(t1),price=p1,quantity=qty,fee=f1,reason=why,net=net)])
    return events


def audit(dataset, idea, profile, external_results_path, *, expected_result_sha256):
    """Compare each fill. Only net tolerates published decimal rounding (1e-8)."""
    import re
    if not isinstance(expected_result_sha256,str) or not re.fullmatch(r"[a-f0-9]{64}",expected_result_sha256):
        raise ValueError("expected lowercase external result SHA-256")
    payload=_read(Path(external_results_path))
    if hashlib.sha256(payload).hexdigest()!=expected_result_sha256:
        raise ValueError("external result SHA-256 mismatch")
    a=simulate_profile(dataset,idea,profile)
    b=_extract(dataset,_decode(payload),profile)
    mismatch=None
    matched=0
    for index,(x,y) in enumerate(zip(a,b)):
        for key in _FIELDS:
            eq=(abs(x[key]-y[key])<=D("0.00000001")) if key=="net" and x[key] is not None and y[key] is not None else x[key]==y[key]
            if not eq:
                mismatch={"index":index,"field":key,"left":_text(x[key]) if isinstance(x[key],Decimal) else x[key],
                          "right":_text(y[key]) if isinstance(y[key],Decimal) else y[key],"left_at":x["at"],"right_at":y["at"]}
                break
        if mismatch:
            break
        matched+=1
    if not mismatch and len(a)!=len(b):
        mismatch={"index":matched,"field":"event_count","left":len(a),"right":len(b)}
    return {"mode":"single_asset_historical_execution_fixture","dataset_sha256":dataset.receipt["sha256"],
            "external_result_sha256":expected_result_sha256,"profile":profile.identity(),
            "idea":{"fast":idea.fast,"slow":idea.slow,"edge":str(idea.edge)},
            "observed_left_count":len(a),"observed_right_count":len(b),"matched_prefix":matched,
            "first_mismatch":mismatch,"fixture_execution_match":bool(matched and not mismatch),
            "full_parity_certified":False,"paper_or_live_activation":False}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for f in ("csv","manifest","external_results"):
        p.add_argument(f,type=Path)
    p.add_argument("--external-sha256",required=True)
    p.add_argument("--profile",required=True,type=Path)
    p.add_argument("--fast",required=True,type=int)
    p.add_argument("--slow",required=True,type=int)
    p.add_argument("--edge",type=float,default=0.)
    args=p.parse_args()
    try:
        result=audit(load_dataset(args.csv,args.manifest),Idea(args.fast,args.slow,args.edge),
                     SpotProfile(**_decode(_read(args.profile,4096))),args.external_results,
                     expected_result_sha256=args.external_sha256)
    except (ValueError,TypeError,OSError,KeyError) as e:
        p.error(str(e))
    print(json.dumps(result,indent=2))
    return 0 if result["fixture_execution_match"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
