"""Parse the per-leg TradingView Strategy Report's List of Trades export.

The two CSV rows represent components of one realized trade, not two trades.
Displayed P&L/commission have export precision, unlike Pine Logs decimals.
This does not reinterpret requested orders, infer full coverage, or compare
runs with different initial history or effective strategy properties.
"""
from __future__ import annotations

import csv
from dataclasses import dataclass
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation
from hashlib import sha256
from io import StringIO
from zoneinfo import ZoneInfo


FIELDS = {"Trade number", "Type", "Date and time", "Signal", "Size (qty)", "Duration (bars)"}


@dataclass(frozen=True)
class NativeTrade:
    number: int
    side: str
    entry_ms: int
    exit_ms: int
    entry_id: str
    exit_id: str
    entry_price: Decimal
    exit_price: Decimal
    size: Decimal
    net_profit_displayed: Decimal
    commission_displayed: Decimal
    duration_bars: int


@dataclass(frozen=True)
class NativeTradeList:
    raw_sha256: str
    chart_timezone: str
    currency: str
    trades: tuple[NativeTrade, ...]


def _number(s):
    if not s or len(s) > 64:
        raise ValueError("missing or oversized number")
    try:
        value=Decimal(s)
    except InvalidOperation as err:
        raise ValueError("malformed decimal") from err
    if not value.is_finite() or (value and abs(value.adjusted()) > 30):
        raise ValueError("nonfinite or oversized number")
    return value


def _int(s):
    if not s or not s.isascii() or not s.isdecimal() or len(s)>16:
        raise ValueError("expected nonnegative integer")
    return int(s)


def _timestamp(s, zone):
    local=datetime.strptime(s,"%Y-%m-%d %H:%M")
    choices={x for fold in (0,1) if (x:=local.replace(tzinfo=zone,fold=fold).astimezone(timezone.utc))
             .astimezone(zone).replace(tzinfo=None)==local}
    if len(choices)!=1:
        raise ValueError("ambiguous or nonexistent displayed local time; export with chart set to UTC")
    return int(next(iter(choices)).timestamp())*1000


def read_trade_list(raw: bytes, *, chart_timezone: str, expected_sha256: str | None = None):
    zone=ZoneInfo(chart_timezone)
    digest=sha256(raw).hexdigest()
    if expected_sha256 is not None and digest!=expected_sha256:
        raise ValueError("native List of Trades hash mismatch")
    reader=csv.DictReader(StringIO(raw.decode("utf-8-sig"),newline=""))
    header=reader.fieldnames or []
    quotes=[f for f in header if f.startswith("Price ")]
    if len(set(header))!=len(header) or len(quotes)!=1 or not FIELDS <= set(header):
        raise ValueError("expected TradingView List of Trades header")
    price=quotes[0]
    unit=price.removeprefix("Price ").strip()
    profit,commission=f"Net PnL {unit}",f"Commission {unit}"
    if not unit or not {profit,commission} <= set(header):
        raise ValueError("currency header mismatch")
    pairs={}
    for row in reader:
        if set(row)!=set(header) or any(row[f] is None for f in header):
            raise ValueError("malformed native trade row")
        trade_no=_int(row["Trade number"])
        kind=row["Type"].split(" ")
        if len(kind)!=2 or kind[0] not in {"Entry","Exit"} or kind[1] not in {"long","short"}:
            raise ValueError("unsupported row type, including unclosed reports")
        slot=pairs.setdefault(trade_no,{})
        if kind[0] in slot:
            raise ValueError("duplicate trade leg")
        slot[kind[0]]=row
    trades=[]
    if sorted(pairs)!=list(range(1,len(pairs)+1)):
        raise ValueError("native trade numbers are not contiguous from one")
    for i,pair in sorted(pairs.items()):
        if set(pair)!={"Entry","Exit"}:
            raise ValueError("missing native trade leg")
        a,b=pair["Entry"],pair["Exit"]
        side=a["Type"].split()[1]
        opened,closed=(_timestamp(r["Date and time"],zone) for r in (a,b))
        size, pnl, fee=(_number(a[f]) for f in ("Size (qty)",profit,commission))
        duration=_int(a["Duration (bars)"])
        if (b["Type"]!="Exit "+side or closed<opened or size<=0 or fee<0
                or size!=_number(b["Size (qty)"]) or pnl!=_number(b[profit])
                or fee!=_number(b[commission]) or duration!=_int(b["Duration (bars)"])
                or not a["Signal"] or not b["Signal"]):
            raise ValueError(f"inconsistent legs for trade {i}")
        trades.append(NativeTrade(i,side,opened,closed,a["Signal"],b["Signal"],
                                  _number(a[price]),_number(b[price]),size,pnl,fee,duration))
    return NativeTradeList(digest,chart_timezone,unit,tuple(trades))
