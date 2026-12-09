"""Bounded public transport diagnostics; never changes network policy or trades."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
from pathlib import Path
import secrets
import subprocess
import urllib.request


TARGETS = {
    "binance_rest": "https://data-api.binance.vision/api/v3/ping",
    "binance_ws": "https://data-stream.binance.vision/ws/btcusdt@depth@100ms",
    "https_control": "https://example.com/",
}
_TIMERS = ("time_namelookup", "time_connect", "time_appconnect",
           "time_starttransfer", "time_total")


def classify(m, *, proxied, websocket=False):
    code=m.get("response_code", m.get("http_code",0))
    tunnel=m.get("http_connect",0)
    x=m.get("exitcode",-1)
    if proxied and tunnel and not 200<=tunnel<300:
        return "proxy_connect_http_failure"
    if code:
        if websocket:
            return "ws_upgrade_101" if code==101 else "ws_upgrade_not_accepted"
        return "https_response_ok" if 200<=code<300 else "https_http_failure"
    if x in (5,6):
        return "proxy_name_resolution_failure" if x==5 else "target_name_resolution_failure"
    if x in (35,51,60,77):
        return "tls_or_certificate_failure"
    if m.get("time_appconnect",0)>0:
        return "after_tls_before_http_response"
    if proxied:
        if 200<=tunnel<300:
            return "after_proxy_connect_before_tls"
        if m.get("time_connect",0)>0:
            return "proxy_tcp_before_connect_response"
        # Some libcurl builds don't report a TCP timer before proxy CONNECT
        # finishes. An absent timer cannot prove TCP never established.
        return "proxy_route_before_connect_response_unlocalized"
    if m.get("time_connect",0)>0:
        return "after_target_tcp_before_tls"
    return "before_target_tcp_unlocalized"


def _proxy_configured(host):
    return bool(urllib.request.getproxies().get("https")
                and not urllib.request.proxy_bypass(host))


def _probe(name, seconds, runner=subprocess.run):
    url=TARGETS[name]
    ws=name=="binance_ws"
    proxied=_proxy_configured(url.split("/")[2])
    args=["curl","-q","--silent","--output","/dev/null","--proto","=https",
          "--connect-timeout",str(seconds),"--max-time",str(seconds+2),
          "--write-out","%{json}"]
    if ws:
        # HTTP 101 confirms the upgrade only. This never verifies payload
        # delivery, sequencing or reconnect; use binance_live_smoke for that.
        import base64
        key=base64.b64encode(secrets.token_bytes(16)).decode("ascii")
        args+=["--http1.1","--header","Connection: Upgrade","--header","Upgrade: websocket",
               "--header","Sec-WebSocket-Version: 13","--header","Sec-WebSocket-Key: "+key]
    args.append(url)
    meta={}
    try:
        result=runner(args,capture_output=True,text=True,timeout=seconds+4,check=False)
        meta=json.loads(result.stdout)
        if not isinstance(meta,dict):
            raise ValueError("curl diagnostic output not a record")
        meta.setdefault("exitcode",result.returncode)
        phase=classify(meta,proxied=proxied,websocket=ws)
    except FileNotFoundError:
        phase="curl_missing"
    except subprocess.TimeoutExpired:
        phase="probe_process_timeout"
    except (ValueError,TypeError):
        phase="diagnostic_output_unavailable"
    def number(k,default=0):
        v=meta.get(k,default)
        return v if type(v) in (int,float) else default
    return {"target":name,"proxy_configured":proxied,"phase":phase,
            "http_status":number("response_code"),"connect_status":number("http_connect"),
            "curl_exit":number("exitcode",-1),
            "timing_ms":{k:round(number(k)*1000,3) for k in _TIMERS}}


def diagnose(seconds=10):
    if type(seconds) is not int or not 3<=seconds<=30:
        raise ValueError("timeout must be 3 to 30 seconds")
    with ThreadPoolExecutor(max_workers=3) as executor:
        probes=list(executor.map(lambda name:_probe(name,seconds),TARGETS))
    return {"checked_utc":datetime.now(timezone.utc).isoformat(),
            "scope":"public_read_only_transport_phases",
            "probes":probes,"no_network_policy_changed":True,
            "provider_live_data_verified":False,
            "note":"Control success cannot identify the cause of a Binance-specific route failure. "
                   "Neither a tunnel response nor HTTP 101 verifies market data."}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("receipt",type=Path)
    p.add_argument("--seconds",type=int,default=10)
    a=p.parse_args()
    if a.receipt.exists():
        p.error("receipt already exists")
    result=diagnose(a.seconds)
    payload=json.dumps(result,indent=2)
    with a.receipt.open("x",encoding="utf-8") as out:
        out.write(payload+"\n")
    print(payload)


if __name__=="__main__":
    main()
