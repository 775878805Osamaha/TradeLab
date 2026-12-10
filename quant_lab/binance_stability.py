"""Bounded opt-in Binance Spot stability probe; no orders or account access."""
import argparse
import asyncio, json, math, statistics, time
from urllib.error import HTTPError, URLError
from datetime import datetime, timezone
from pathlib import Path

from binance_live_smoke import issue, ms_now, rest_public, websocket_public
from spot_feed import SpotDepthGate

def quantiles(samples):
    if not samples: return None
    return {"p50":round(statistics.median(samples),3),
            "p95":round(sorted(samples)[math.ceil(len(samples)*.95)-1],3),
            "max":round(max(samples),3)}

def _retry_snapshot_error(exc):
    """Ignore neither provider limits nor permanent transport/protocol errors."""
    if isinstance(exc, HTTPError):
        return (exc.code in (408, 500, 502, 503, 504)
                and (exc.headers is None or "Retry-After" not in exc.headers))
    if isinstance(exc, URLError):
        exc = exc.reason
    return isinstance(exc, (TimeoutError, ConnectionError))


async def fetch_snapshot_buffered(stream, first, attempts, *, snapshot=None,
                                  clock=ms_now, pause=asyncio.sleep, buffer_limit=512):
    """Keep one ordered/timestamped queue while the same official REST route retries.

    The quote gate remains closed: this function never writes a snapshot into it.
    One thread performs one request at a time; the stream reader remains active
    during backoff. No retry for rate limits, auth/geo policy or malformed data.
    """
    if snapshot is None:
        async def snapshot():
            return await asyncio.to_thread(rest_public, 11)

    async def request():
        for n in range(2):
            start = time.monotonic()
            try:
                raw = await snapshot()
            except Exception as exc:
                attempts.append({"elapsed_ms": (time.monotonic()-start)*1000,
                                 "status": "failed", **issue(exc)})
                if n or not _retry_snapshot_error(exc):
                    raise
                await pause(.25)
            else:
                attempts.append({"elapsed_ms": (time.monotonic()-start)*1000,
                                 "status": "received"})
                return raw

    task = asyncio.create_task(request())
    buffered = [first]
    try:
        while not task.done() and len(buffered) < buffer_limit:
            try:
                buffered.append((await asyncio.wait_for(stream.recv(), timeout=.25), clock()))
            except TimeoutError:
                pass
        if not task.done():
            raise RuntimeError("bootstrap buffer limit")
        return await task, buffered
    finally:
        # Always retrieve the result/exception if the stream failed or if the
        # caller was cancelled before the response arrived.
        if not task.done():
            task.cancel()
        await asyncio.gather(task, return_exceptions=True)


async def session(gate, hold):
    gen = gate.begin()
    phase = "ws_handshake"
    started=time.monotonic()
    report={"generation":gen,"hold_requested_seconds":hold,"wire_diffs":0,
            "accepted_diffs":0,"ignored_old_diffs":0,"quote_safety_violations":0,
            "nonmonotonic_accepted_sequence":0,"forced_close_started":False}
    lag=[]; gaps=[]; last_accept=None; last_sequence=None; synced_at=None
    try:
        async with asyncio.timeout(2*23+hold+10):
            async with websocket_public(23) as stream:
                report["handshake_ms"]=(time.monotonic()-started)*1000
                phase="first_diff"
                first = await asyncio.wait_for(stream.recv(),timeout=5)
                first_received=ms_now()
                phase="rest_snapshot"
                before=time.monotonic()
                report["snapshot_attempts"] = []
                raw, buffered = await fetch_snapshot_buffered(
                    stream, (first, first_received), report["snapshot_attempts"])
                report["buffered_diffs"] = len(buffered)
                report["snapshot_ms"]=(time.monotonic()-before)*1000
                report["snapshot_sequence"]=raw["lastUpdateId"]
                if not gate.snapshot(gen,raw,received_at_ms=ms_now()):
                    raise RuntimeError(gate.reason)
                phase="snapshot_bridge"
                idx=0
                while True:
                    if synced_at is not None and time.monotonic()-synced_at>=hold:
                        report["status"]="verified_hold"
                        report["forced_close_started"]=True
                        break
                    if idx < len(buffered):
                        wire, recv = buffered[idx]
                        idx+=1
                    else:
                        try:
                            wire=await asyncio.wait_for(stream.recv(),timeout=5)
                            recv=ms_now()
                        except TimeoutError:
                            gate.quote(now_ms=ms_now())
                            report["status"]="unexpected_silence"
                            break
                    event=json.loads(wire)
                    report["wire_diffs"]+=1
                    result=gate.update(gen,event,received_at_ms=recv)
                    if result in ("duplicate","old_update"):
                        report["ignored_old_diffs"]+=1
                        continue
                    if result!="applied":
                        report["status"]=result
                        break
                    q=gate.quote(now_ms=ms_now())
                    if q is None or not q.ask>q.bid>0:
                        report["quote_safety_violations"]+=1
                        report["status"]="quote_safety_hold"
                        break
                    if synced_at is None:
                        report["first_valid_sequence"]=q.sequence
                        report["bootstrap_ms"]=(time.monotonic()-started)*1000
                        synced_at=time.monotonic()
                        phase="monitoring"
                    elif q.sequence<=last_sequence:
                        report["nonmonotonic_accepted_sequence"]+=1
                    if last_accept is not None: gaps.append(recv-last_accept)
                    last_accept=recv
                    last_sequence=q.sequence
                    lag.append(q.observed_at_ms-q.event_at_ms)
                    report["accepted_diffs"]+=1
    except Exception as exc:
        report.update(status="transport_or_gate_blocked", phase=phase, error=issue(exc))
    finally:
        gate.disconnect()
    report["last_valid_sequence"]=last_sequence
    report["observed_hold_seconds"]=round(time.monotonic()-synced_at,3) if synced_at else 0
    report["elapsed_seconds"]=round(time.monotonic()-started,3)
    report["market_event_to_client_ms"]=quantiles(lag)
    report["between_accepted_diffs_ms"]=quantiles(gaps)
    report["no_quote_after_disconnect"]=gate.quote(now_ms=ms_now()) is None
    return report

def summarize(sessions, *, blackout_quote_blocked=None):
    """Distinguish a healthy hold from a verified new stream after disconnect."""
    healthy = bool(sessions) and all(
        r["status"] == "verified_hold"
        and r["forced_close_started"]
        and r["no_quote_after_disconnect"]
        and r["accepted_diffs"] > 0
        and not r["quote_safety_violations"]
        and not r["nonmonotonic_accepted_sequence"]
        for r in sessions
    )
    reconnect = None
    if len(sessions) == 2:
        first, second = sessions
        prior = first.get("last_valid_sequence")
        current = second.get("first_valid_sequence")
        reconnect = bool(
            healthy and blackout_quote_blocked is True
            and first["generation"] != second["generation"]
            and type(prior) is int and type(current) is int
            and current >= prior
        )
    return {"all_sessions_passed": healthy and reconnect is not False,
            "reconnect_verified": reconnect}


async def main(dest,holds,between):
    gate=SpotDepthGate("BTCUSDT")
    started=datetime.now(timezone.utc)
    rs=[]
    blackout = None
    for index, hold in enumerate(holds):
        if index:
            start = time.monotonic()
            await asyncio.sleep(between)
            blackout = {"requested_seconds": between,
                        "observed_seconds": round(time.monotonic()-start,3),
                        "no_quote_before_reconnect": gate.quote(now_ms=ms_now()) is None}
        rs.append(await session(gate,hold))
    receipt={"start_utc":started.isoformat(),"end_utc":datetime.now(timezone.utc).isoformat(),
             "library":"websockets","provider":"Binance Spot","symbol":"BTCUSDT","live_trading":False,
             "scope":"bounded_public_read_only_session_stability",
             "sessions":rs, "disconnect_interval":blackout,
             **summarize(rs, blackout_quote_blocked=blackout and blackout["no_quote_before_reconnect"])}
    with Path(dest).open("x") as out: json.dump(receipt,out,indent=2)
    print(json.dumps(receipt,indent=2))
    return not receipt["all_sessions_passed"]

def cli():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output",type=Path)
    parser.add_argument("--hold-seconds",type=int,nargs="+",default=[35,35])
    parser.add_argument("--disconnect-seconds",type=int,default=0,
                        help="intentional offline interval before second hold, 0 to 30 seconds")
    args=parser.parse_args()
    if not 1<=len(args.hold_seconds)<=2 or any(not 10<=n<=60 for n in args.hold_seconds):
        parser.error("request one or two holds, each between 10 and 60 seconds")
    if not 0<=args.disconnect_seconds<=30 or (len(args.hold_seconds)==1 and args.disconnect_seconds):
        parser.error("disconnect duration must be 0–30 seconds and require a second hold")
    if args.output.exists():
        parser.error("output must not exist")
    return asyncio.run(main(args.output,args.hold_seconds,args.disconnect_seconds))


if __name__=="__main__":
    raise SystemExit(cli())
