"""Bounded public transport diagnostics; never changes network policy or trades."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
from math import isfinite
import re
from pathlib import Path
import secrets
import subprocess
import urllib.request


TARGETS = {
    "binance_rest": "https://data-api.binance.vision/api/v3/ping",
    "btc_depth_1000": "https://data-api.binance.vision/api/v3/depth?symbol=BTCUSDT&limit=1000",
    "eth_depth_1000": "https://data-api.binance.vision/api/v3/depth?symbol=ETHUSDT&limit=1000",
    "binance_ws": "https://data-stream.binance.vision/ws/btcusdt@depth@100ms",
    "binance_ws_combined": "https://data-stream.binance.vision/stream?streams=btcusdt@depth@100ms/ethusdt@depth@100ms",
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
        if not 200 <= code < 300:
            return "https_http_failure"
        return "https_response_ok" if x in (0,-1) else "https_headers_body_unverified"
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


_TRACE_TIME = re.compile(r"^(\d{2}):(\d{2}):(\d{2})\.(\d{6}) (.*)$")
_HTTP_STATUS = re.compile(r"^< HTTP/[0-9.]+ (\d{3})(?: |$)")


def redact_phase_trace(stderr):
    """Emit only fixed milestones, relative times and numeric HTTP statuses.

    No request, response, TLS, proxy or host header values leave this function.
    An absent milestone is not evidence that the phase never occurred.
    """
    events = {}
    origin = None
    awaiting_proxy_reply = False
    for line in stderr.splitlines():
        match = _TRACE_TIME.match(line)
        if match is None:
            continue
        hour, minute, sec, micros = map(int, match.groups()[:4])
        if hour >= 24 or minute >= 60 or sec >= 60:
            continue
        now = (hour*3600+minute*60+sec)*1000000+micros
        if origin is None:
            origin = now
        offset = (now-origin) % (24*3600*1000000)
        if offset > 120*1000000:
            continue
        text = match[5]
        kind, status = None, None
        if text.startswith("* Host ") and "was resolved." in text:
            kind = "resolver_reported"
        elif text.startswith("*   Trying ") or text.startswith("* Trying "):
            kind = "tcp_attempt_reported"
        elif text.startswith("* Connected to "):
            kind = "socket_connected_reported"
        elif text.startswith("> CONNECT "):
            kind = "proxy_connect_request"
            awaiting_proxy_reply = True
        elif (reply := _HTTP_STATUS.match(text)) is not None:
            status = int(reply[1])
            if status < 200 and status != 101:
                continue
            kind = "proxy_connect_response" if awaiting_proxy_reply else "target_http_headers"
            awaiting_proxy_reply = False
        elif text.startswith("* TLS") and "Client hello" in text:
            kind = "tls_client_hello_reported"
        elif text.startswith("* SSL connection using "):
            kind = "tls_negotiated_reported"
        elif text.startswith("> GET "):
            kind = "target_get_request"
        elif text.startswith(("* Operation timed out after ",
                              "* Connection timed out after ",
                              "* Proxy CONNECT aborted due to timeout")):
            kind = "curl_deadline_reported"
        if kind is not None and kind not in events:
            event = {"step":kind, "offset_ms":round(offset/1000,3)}
            if status is not None:
                event["status"]=status
            events[kind]=event
    return list(events.values())


def observed_phase_durations(events, timers, *, proxied, websocket=False):
    """Count only independently observed boundaries; leave other phases null.

    libcurl timers are since operation start and may be unavailable during a
    proxy tunnel timeout. Never treat absent/zero markers as evidence of a
    fast phase, and never label elapsed DNS/TCP/TLS time as origin latency.
    """
    offsets = {}
    for row in events:
        timestamp = row.get("offset_ms")
        if type(timestamp) in (int, float) and isfinite(timestamp) and 0 <= timestamp <= 120_000:
            offsets.setdefault(row.get("step"), timestamp)

    def delta(start, finish):
        left, right = offsets.get(start), offsets.get(finish)
        return round(right-left, 3) if left is not None and right is not None and right >= left else None

    resolver = timers.get("time_namelookup")
    observed_dns = (
        resolver if type(resolver) in (int, float) and isfinite(resolver)
        and 0 < resolver <= 120_000 and "resolver_reported" in offsets else None
    )
    # curl can emit its generic "Connected to" line only after the CONNECT
    # response and TLS finish. Such a line is not a TCP-connect timestamp.
    tcp_witness = offsets.get("socket_connected_reported")
    tcp_cutoffs = [offsets[key] for key in ("proxy_connect_request", "tls_client_hello_reported")
                   if key in offsets]
    tcp = delta("tcp_attempt_reported", "socket_connected_reported")
    if (tcp_witness is None or not tcp_cutoffs or tcp_witness > min(tcp_cutoffs)):
        tcp = None
    return {
        "resolver_report_ms": observed_dns,
        "resolver_scope": ("proxy" if proxied else "target") if observed_dns is not None else None,
        "tcp_attempt_to_connected_ms": tcp,
        "proxy_connect_request_to_reply_ms": delta("proxy_connect_request", "proxy_connect_response"),
        "tls_client_hello_to_negotiated_ms": delta("tls_client_hello_reported", "tls_negotiated_reported"),
        "target_get_to_headers_ms": delta("target_get_request", "target_http_headers") if not websocket else None,
        "websocket_get_to_headers_ms": delta("target_get_request", "target_http_headers") if websocket else None,
    }


def _probe(name, seconds, runner=subprocess.run, *, phase_events=False):
    url=TARGETS[name]
    started=datetime.now(timezone.utc).isoformat()
    ws=name in ("binance_ws", "binance_ws_combined")
    proxied=_proxy_configured(url.split("/")[2])
    args=["curl","-q","--silent","--output","/dev/null","--proto","=https",
          "--max-filesize","2000000","--connect-timeout",str(seconds),"--max-time",str(seconds+2),
          "--write-out","%{json}\n%header{retry-after}"]
    if phase_events:
        args += ["--verbose", "--trace-time"]
    if ws:
        # HTTP 101 confirms the upgrade only. This never verifies payload
        # delivery, sequencing or reconnect; use binance_live_smoke for that.
        import base64
        key=base64.b64encode(secrets.token_bytes(16)).decode("ascii")
        args+=["--http1.1","--header","Connection: Upgrade","--header","Upgrade: websocket",
               "--header","Sec-WebSocket-Version: 13","--header","Sec-WebSocket-Key: "+key]
    args.append(url)
    meta={}
    retry_after=False
    milestones=[]
    try:
        result=runner(args,capture_output=True,text=True,timeout=seconds+4,check=False)
        metadata_row,_,retry_after_raw=result.stdout.partition("\n")
        retry_after=bool(retry_after_raw.strip())
        meta=json.loads(metadata_row)
        if phase_events:
            milestones=redact_phase_trace(result.stderr)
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
    timing = {k:round(number(k)*1000,3) for k in _TIMERS}
    return {"target":name,"started_utc":started,"finished_utc":datetime.now(timezone.utc).isoformat(),
            "proxy_configured":proxied,"phase":phase,"received_bytes":number("size_download"),
            "retry_after_observed":retry_after,"http_status":number("response_code"),"connect_status":number("http_connect"),
            "curl_exit":number("exitcode",-1),
            "timing_ms":timing} | (
                {"phase_events":milestones, "phase_durations_ms":observed_phase_durations(
                    milestones, timing, proxied=proxied, websocket=ws)} if phase_events else {})


def diagnose(seconds=10, *, phase_events=False):
    if type(seconds) is not int or not 3<=seconds<=30:
        raise ValueError("timeout must be 3 to 30 seconds")
    with ThreadPoolExecutor(max_workers=3) as executor:
        probes=list(executor.map(lambda name:_probe(name,seconds,phase_events=phase_events),
                                 ("binance_rest","binance_ws","https_control")))
    return {"checked_utc":datetime.now(timezone.utc).isoformat(),
            "scope":"public_read_only_transport_phases",
            "probes":probes,"no_network_policy_changed":True,
            "provider_live_data_verified":False,
            "note":"Control success cannot identify the cause of a Binance-specific route failure. "
                   "Neither a tunnel response nor HTTP 101 verifies market data."}


def diagnose_binance_routes(seconds=10, *, probe=_probe):
    """Use only official public Spot routes, sequentially; never a control host."""
    if type(seconds) is not int or not 3 <= seconds <= 30:
        raise ValueError("timeout must be 3 to 30 seconds")
    names = ("binance_rest", "binance_ws", "binance_ws_combined", "btc_depth_1000",
             "eth_depth_1000")
    checks = []
    for name in names:
        row = probe(name, seconds, phase_events=True)
        checks.append(row)
        if (row.get("retry_after_observed") or row["http_status"] in (401,403,418,429,451)
                or row["connect_status"] and not 200 <= row["connect_status"] < 300):
            break
    return {"checked_utc": datetime.now(timezone.utc).isoformat(),
            "scope": "official_public_binance_spot_transport_phases",
            "probes": checks, "provider_live_data_verified": False,
            "stopped_on_provider_or_proxy_restriction": len(checks) != len(names) or bool(
                checks[-1].get("retry_after_observed") or
                checks[-1]["http_status"] in (401,403,418,429,451) or
                checks[-1]["connect_status"] and not 200 <= checks[-1]["connect_status"] < 300
            )}


def diagnose_depths(seconds=11, rounds=2, *, probe=_probe):
    """Small sequential comparison of official depth endpoints; no body retained."""
    if type(seconds) is not int or not 3<=seconds<=30:
        raise ValueError("timeout must be 3 to 30 seconds")
    if type(rounds) is not int or not 1<=rounds<=4:
        raise ValueError("round count must be 1 to 4")
    checks=[]
    names=("btc_depth_1000","eth_depth_1000")
    # Alternate which symbol goes first to limit order confounding.
    for index in range(rounds):
        for name in names[::(-1 if index % 2 else 1)]:
            row=probe(name,seconds)
            checks.append({"round":index+1, **row})
            if (row.get("retry_after_observed")
                    or row["http_status"] in (401,403,418,429,451)
                    or row["connect_status"] and not 200 <= row["connect_status"] < 300):
                return {"scope":"public_binance_depth_transport_only", "probes":checks,
                        "stopped_on_provider_or_proxy_restriction":True}
    return {"scope":"public_binance_depth_transport_only", "probes":checks,
            "stopped_on_provider_or_proxy_restriction":False}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("receipt",type=Path)
    p.add_argument("--seconds",type=int,default=10)
    mode = p.add_mutually_exclusive_group()
    mode.add_argument("--binance-only", action="store_true",
                      help="probe only official Binance REST, raw WS, combined WS and depth paths")
    mode.add_argument("--depth-rounds",type=int,choices=range(1,5),
                   help="compare the actual BTC and ETH 1000-depth URLs sequentially")
    p.add_argument("--phase-events",action="store_true",
                   help="retain only sanitized curl transport milestones (no headers, IPs, hosts, or bodies)")
    a=p.parse_args()
    if a.receipt.exists():
        p.error("receipt already exists")
    if a.binance_only:
        result = diagnose_binance_routes(a.seconds)
    elif a.depth_rounds is not None:
        result = diagnose_depths(a.seconds,a.depth_rounds,
            probe=lambda name,timeout:_probe(name,timeout,phase_events=a.phase_events))
    else:
        result = diagnose(a.seconds,phase_events=a.phase_events)
    payload=json.dumps(result,indent=2)
    with a.receipt.open("x",encoding="utf-8") as out:
        out.write(payload+"\n")
    print(payload)


if __name__=="__main__":
    main()
