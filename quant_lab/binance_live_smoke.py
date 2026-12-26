"""Opt-in Binance public-only liveness and forced reconnect evidence.

No credentials, production service, cross-provider fallback, or order routes.
Install the optional 'websockets' client separately for this read-only probe.
"""
import argparse
import asyncio
import json
from pathlib import Path
import time
import urllib.error
import urllib.request

from spot_feed import SpotDepthGate, validate_symbol


REST = "https://data-api.binance.vision/api/v3/depth?symbol=BTCUSDT&limit=1000"
WS = "wss://data-stream.binance.vision/ws/btcusdt@depth@100ms"
MAX_BYTES = 2_000_000


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def rest_public(timeout=5, *, symbol="BTCUSDT", depth_limit=1000):
    symbol = validate_symbol(symbol)
    if type(depth_limit) is not int or depth_limit not in (100, 500, 1000):
        raise ValueError("public probe depth must be 100, 500, or 1000")
    url = f"https://data-api.binance.vision/api/v3/depth?symbol={symbol}&limit={depth_limit}"
    opener = urllib.request.build_opener(NoRedirect())
    with opener.open(url, timeout=timeout) as response:
        raw = response.read(MAX_BYTES+1)
    if len(raw)>MAX_BYTES:
        raise ValueError("snapshot too large")
    return json.loads(raw)


def websocket_public(timeout=6, *, symbol="BTCUSDT"):
    import websockets
    url = f"wss://data-stream.binance.vision/ws/{validate_symbol(symbol).lower()}@depth@100ms"
    return websockets.connect(url,open_timeout=timeout,close_timeout=1,
                              max_size=MAX_BYTES,max_queue=16)


def ms_now():
    return time.time_ns()//1_000_000


def issue(exc):
    if isinstance(exc,urllib.error.HTTPError):
        return {"error":"http_error","status":exc.code}
    if type(exc).__name__ in ("InvalidStatus", "InvalidProxyStatus"):
        kind = "ws_proxy_http_error" if type(exc).__name__ == "InvalidProxyStatus" else "ws_http_error"
        return {"error":kind,"status":exc.response.status_code}
    if isinstance(exc,TimeoutError):
        return {"error":"timeout"}
    if isinstance(exc,urllib.error.URLError):
        return {"error":"url_error","detail":type(exc.reason).__name__}
    return {"error":type(exc).__name__}


async def attempt(gate, connect, snapshot, clock, *, timeout):
    generation=gate.begin()
    stage="ws_handshake"
    try:
        async with asyncio.timeout(timeout):
            async with connect() as stream:
                stage="first_diff"
                initial=await stream.recv()
                initial_at=clock()
                stage="rest_snapshot"
                raw=await snapshot()
                if not gate.snapshot(generation,raw,received_at_ms=clock()):
                    return {"status":"blocked","stage":stage,"error":gate.reason}
                stage="snapshot_bridge"
                payload, received=initial, initial_at
                for _ in range(128):
                    result=gate.update(generation,json.loads(payload),received_at_ms=received)
                    if result=="applied":
                        q=gate.quote(now_ms=clock())
                        if q is not None:
                            return {"status":"verified","stage":"synced_quote",
                                    "generation":generation,"sequence":q.sequence,
                                    "snapshot_sequence":raw["lastUpdateId"],
                                    "provider_latency_ms_observed":q.observed_at_ms-q.event_at_ms,
                                    "bid":str(q.bid),"ask":str(q.ask)}
                        return {"status":"blocked","stage":stage,"error":gate.reason}
                    if result not in ("duplicate","old_update"):
                        return {"status":"blocked","stage":stage,"error":result}
                    payload=await stream.recv()
                    received=clock()
                return {"status":"blocked","stage":stage,"error":"bridge_event_limit"}
    except Exception as exc:
        return {"status":"blocked","stage":stage,**issue(exc)}
    finally:
        gate.disconnect("forced_after_probe")


async def probe(*, connect=None, snapshot=None, clock=ms_now, timeout=9, transport_timeout=None):
    """A forced close must revoke the old quote and the next session re-sync."""
    if connect is None:
        connect = lambda: websocket_public(transport_timeout or 6)
    if snapshot is None:
        async def snapshot():
            return await asyncio.to_thread(rest_public,transport_timeout or 5)
    gate=SpotDepthGate("BTCUSDT")
    first=await attempt(gate,connect,snapshot,clock,timeout=timeout)
    closed_quote_blocked=gate.quote(now_ms=clock()) is None
    second=None
    independent_rest=None
    if first["status"]=="verified" and closed_quote_blocked:
        second=await attempt(gate,connect,snapshot,clock,timeout=timeout)
    elif first["stage"] in ("ws_handshake","first_diff"):
        try:
            async with asyncio.timeout((transport_timeout+1) if transport_timeout else 6):
                data=await snapshot()
            boot=SpotDepthGate("BTCUSDT")
            independent_rest={"status":"verified" if boot.snapshot(boot.begin(),data,received_at_ms=clock()) else "invalid"}
        except Exception as exc:
            independent_rest={"status":"blocked",**issue(exc)}
    resynced=bool(second and second["status"]=="verified" and
                  first["generation"]!=second["generation"] and
                  second["sequence"]>=first["sequence"])
    return {"observed_at_ms":clock(),"provider":"binance","market":"spot",
            "scope":"opt_in_public_read_only_smoke","symbol":"BTCUSDT",
            "first":first,"probe_ended_without_quote":closed_quote_blocked,
            "after_forced_close_quote_blocked":(closed_quote_blocked if first["status"]=="verified" else None),
            "reconnect":second,"rest_independent":independent_rest,
            "reconnect_verified":resynced,"live_trading":False}


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("receipt",type=Path)
    cli.add_argument("--transport-timeout",type=int,default=6,
                     help="one-layer handshake or socket timeout, 3 to 25 seconds")
    args=cli.parse_args()
    if not 3<=args.transport_timeout<=25:
        cli.error("transport timeout must be 3 to 25 seconds")
    if args.receipt.exists():
        cli.error("receipt already exists; choose a new path")
    result=asyncio.run(probe(timeout=2*args.transport_timeout+7,
                             transport_timeout=args.transport_timeout))
    encoded=json.dumps(result,indent=2)
    with args.receipt.open("x",encoding="utf-8") as out:
        out.write(encoded+"\n")
    print(encoded)
    return 0 if result["reconnect_verified"] else 2


if __name__=="__main__":
    raise SystemExit(main())
