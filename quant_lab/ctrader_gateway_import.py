"""Import exact historical bars from TradeLab's existing read-only cTrader gateway."""
import argparse
import csv
from datetime import timedelta,datetime,timezone
from decimal import Decimal
from hashlib import sha256
import json
import os
from pathlib import Path
import re
from tempfile import TemporaryDirectory
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener

from market_data import COLUMNS, EPOCH, FRAMES, NORMALIZED_FORMAT, load_dataset

GATEWAY="https://tradelab-vercel-gateway.vercel.app"
CLOCK=timezone.utc
PATHS=frozenset({"/v1/session","/v1/accounts","/v1/symbols","/v1/symbol-detail","/v1/candles"})
PERIODS={"1m":"M1","2m":"M2","3m":"M3","5m":"M5","15m":"M15","30m":"M30","1h":"H1","4h":"H4"}
PUBLIC_SYMBOLS=frozenset({"XAUUSD","XAGUSD","NASDAQ","EURUSD","GBPUSD","USDJPY"})
ACCOUNT=re.compile(r"[1-9][0-9]{0,17}\Z")
SEALED=re.compile(r"[A-Za-z0-9_.-]{32,6144}\Z")


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self,*a,**k):
        return None


def gateway_client(token):
    if not isinstance(token,str) or SEALED.fullmatch(token) is None:
        raise ValueError("An existing owner-authorized read-only gateway session is required")
    opener=build_opener(NoRedirect(),ProxyHandler({}))
    def get(path,query):
        nonlocal token
        if path not in PATHS:
            raise ValueError("not an allowed read-only gateway route")
        uri=GATEWAY+path+("?"+urlencode(query) if query else "")
        try:
            req=Request(uri,headers={"Accept":"application/json","Authorization":"Bearer "+token},method="GET")
            with opener.open(req,timeout=10) as r:
                if r.geturl()!=uri or r.status!=200:
                    raise ValueError("gateway redirected or refused request")
                raw=r.read(8*1024*1024+1)
                if len(raw)>8*1024*1024:
                    raise ValueError("gateway reply exceeds size limit")
                renewed=r.headers.get("X-TradeLab-Session")
                if renewed:
                    if SEALED.fullmatch(renewed) is None:
                        raise ValueError("invalid gateway session refresh")
                    token=renewed  # Memory only. Never send to CI or logs.
                return json.loads(raw,parse_float=Decimal)
        except (HTTPError,URLError,TimeoutError) as exc:
            code=getattr(exc,"code",None)
            raise ValueError(f"read-only gateway unavailable ({code or 'transport error'})") from None
    return get


def when(text):
    t=datetime.fromisoformat(text)
    if t.utcoffset() is None:
        raise ValueError("timezone required")
    return t.astimezone(CLOCK)


def epoch_ms(t):
    return (t-EPOCH)//timedelta(milliseconds=1)


def exact_id(x):
    if type(x) not in (str,int) or not ACCOUNT.fullmatch(str(x)):
        raise ValueError("invalid gateway identifier")
    return str(x)


def export(get, *, account, spec, output, now=None):
    """Trust boundary: owner-provided contract evidence and session calendar."""
    now=now or datetime.now(CLOCK)
    if not now.utcoffset()==timedelta(0):
        raise ValueError("closed cutoff must be UTC")
    account=exact_id(account)
    fields={"symbol","broker_symbol","account_scope","server","timeframe","tick_size","contract_size","price_basis","sessions"}
    if not isinstance(spec,dict) or spec.keys()!=fields or spec["symbol"] not in PUBLIC_SYMBOLS:
        raise ValueError("verified broker symbol and contract specification are required")
    if (not isinstance(spec["broker_symbol"],str) or len(spec["broker_symbol"])>80
            or not isinstance(spec["tick_size"],str) or not isinstance(spec["contract_size"],str)
            or spec["price_basis"] not in ("bid","ask","mid")):
        raise ValueError("broker specification must use exact decimal strings")
    frame=spec["timeframe"]
    if frame not in PERIODS:
        raise ValueError("only fixed intraday cTrader frames supported")
    period=PERIODS[frame]
    step=timedelta(seconds=FRAMES[frame])
    declared=spec["sessions"]
    if not isinstance(declared,list) or not 1<=len(declared)<=64:
        raise ValueError("between 1 and 64 owner-verified session ranges required")
    slots=[]
    for pair in declared:
        a,b=map(when,pair)
        if (a>=b or b>now or a<EPOCH or a.second or a.microsecond
                or (b-a)%step or slots and a<slots[-1][1]):
            raise ValueError("invalid declared closed session interval")
        slots.append((a,b))
    if sum((b-a)//step for a,b in slots)>12000:
        raise ValueError("request covers too many bars")
    if get("/v1/session",{})!={"linked":True,"scope":"accounts"}:
        raise ValueError("the TradeLab gateway did not confirm read-only accounts scope")
    accounts=get("/v1/accounts",{}).get("accounts")
    if not isinstance(accounts,list) or sum(1 for a in accounts if isinstance(a,dict)
            and str(a.get("accountId"))==account)!=1:
        raise ValueError("requested account not authorized")
    catalog=get("/v1/symbols",{"accountId":account})
    if str(catalog.get("accountId"))!=account or not isinstance(catalog.get("symbols"),list):
        raise ValueError("symbol catalog account mismatch")
    matches=[exact_id(row["symbolId"]) for row in catalog["symbols"] if isinstance(row,dict)
          and row.get("archived") is not True
          and row.get("symbolName",row.get("name"))==spec["broker_symbol"]]
    if len(matches)!=1:
        raise ValueError("broker symbol missing or ambiguous")
    symbol_id=matches[0]
    instrument={"accountId":account,"symbolId":symbol_id}
    detail=get("/v1/symbol-detail",instrument)
    if (str(detail.get("accountId"))!=account or str(detail.get("symbolId"))!=symbol_id
            or detail.get("source")!="ctrader" or type(detail.get("digits")) is not int
            or not 0<=detail["digits"]<=10):
        raise ValueError("broker instrument metadata mismatch")
    out=Path(output)
    if os.path.lexists(out):
        raise ValueError("output already exists")
    with TemporaryDirectory(dir=out.parent,prefix=".ctrader-audit-") as sandbox:
        work=Path(sandbox)/"capture"
        work.mkdir(mode=0o700)
        rows,seen=[],set()
        for a,b in slots:
            while a<b:
                end=min(a+step*800,b)
                if end-a>timedelta(days=89):
                    raise ValueError("requested page exceeds gateway window")
                page=get("/v1/candles",{**instrument,"period":period,
                    "from":epoch_ms(a),"to":epoch_ms(end)-1,"count":900})
                if ((page.get("source"),str(page.get("accountId")),str(page.get("symbolId")),
                        page.get("period"))!=("ctrader",account,symbol_id,period)
                        or page.get("hasMore") is not False or page.get("queryMode") not in (None,"count_back")):
                    raise ValueError("unauthenticated, incomplete or mismatched cTrader page")
                raw=page.get("candles")
                if not isinstance(raw,list):
                    raise ValueError("candles missing")
                for row in raw:
                    ms=row["timestamp"]
                    if type(ms) is not int or ms%60000:
                        raise ValueError("invalid broker candle timestamp")
                    if ms<epoch_ms(a) and page.get("queryMode")=="count_back":
                        continue  # gateway-documented older history, never fill any missing bars
                    t=EPOCH+timedelta(milliseconds=ms)
                    if not a<=t<end or ms in seen:
                        raise ValueError("overlapping or out-of-window cTrader candle")
                    seen.add(ms)
                    vals=[row[x] for x in COLUMNS[2:]]
                    if any(type(x) not in (int,Decimal) for x in vals):
                        raise ValueError("missing or invalid broker OHLC/tick volume")
                    rows.append([t.isoformat(),(t+step).isoformat(),*[str(v) if type(v) is int else format(v,"f") for v in vals]])
                a=end
        data=work/"market.csv"
        with data.open("x",encoding="utf-8",newline="") as f:
            writer=csv.writer(f); writer.writerow(COLUMNS);writer.writerows(rows)
        manifest=work/"market.manifest.json"
        inputs={"provider":"ctrader","symbol":spec["symbol"],"timeframe":frame,
            "sha256":sha256(data.read_bytes()).hexdigest(),"format":NORMALIZED_FORMAT,
            "source_uri":GATEWAY+"/v1/candles","account_scope":spec["account_scope"],
            "server":spec["server"],"symbol_id":symbol_id,"price_basis":spec["price_basis"],
            "tick_size":spec["tick_size"],"contract_size":spec["contract_size"],
            "sessions":declared,"extracted_at":now.isoformat()}
        manifest.write_text(json.dumps(inputs,indent=2),encoding="utf-8")
        receipt=load_dataset(data,manifest).receipt
        receipt["gateway_price_digits"]=detail["digits"]
        receipt["contract_origin"]="owner_verified_broker_spec"
        (work/"receipt.json").write_text(json.dumps(receipt,indent=2),encoding="utf-8")
        # mkdir(exclusive) before any visible copied files; do not replace an existing capture.
        out.mkdir(mode=0o700,exist_ok=False)
        for name in ("market.csv","market.manifest.json","receipt.json"):
            os.replace(work/name,out/name)
    return receipt


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("spec",type=Path)
    p.add_argument("output",type=Path)
    try:
        a=p.parse_args()
        client=gateway_client(os.environ.get("TRADELAB_CTRADER_READ_SESSION"))
        r=export(client,account=os.environ.get("TRADELAB_CTRADER_READ_ACCOUNT"),
                 spec=json.loads(a.spec.read_text(encoding="utf-8")),output=a.output)
        print(json.dumps({k:r[k] for k in ("provider","symbol","timeframe","bar_count","sha256")}))
    except (ValueError,LookupError,OSError,TypeError) as e:
        p.error(str(e))


if __name__=="__main__":
    main()
