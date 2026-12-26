"""Bounded opt-in Binance Spot stability probe; no orders or account access."""
import argparse
from contextlib import asynccontextmanager
from dataclasses import dataclass
import asyncio, json, math, statistics, time
from urllib.error import HTTPError, URLError
from datetime import datetime, timezone
from pathlib import Path

from binance_live_smoke import issue, ms_now, rest_public, websocket_public
from spot_feed import SpotDepthGate, validate_symbol

def quantiles(samples):
    if not samples: return None
    return {"p50":round(statistics.median(samples),3),
            "p95":round(sorted(samples)[math.ceil(len(samples)*.95)-1],3),
            "max":round(max(samples),3)}

class SnapshotProxyRefusal(HTTPError):
    """Explicit CONNECT refusal, not a retryable origin HTTP response."""


def _provider_restriction(exc):
    if isinstance(exc, SnapshotProxyRefusal):
        return True
    if isinstance(exc, HTTPError):
        code, headers = exc.code, exc.headers
    elif type(exc).__name__ in ("InvalidStatus", "InvalidProxyStatus"):
        response = getattr(exc, "response", None)
        code, headers = getattr(response, "status_code", None), getattr(response, "headers", None)
        if type(exc).__name__ == "InvalidProxyStatus":
            # Explicit CONNECT rejection is a route restriction; unlike a
            # timeout it must not trigger repeated attempts or a fallback.
            return True
    else:
        return False
    return (code in (401, 403, 418, 429, 451)
            or headers is not None and "Retry-After" in headers)


class SnapshotBufferBytes(RuntimeError):
    """Frames exceeded the bounded bootstrap wire-equivalent budget."""


class SnapshotBehindStream(RuntimeError):
    """Public REST responded, but its sequence cannot bridge the captured stream."""


def _bounded_sequence(value):
    if type(value) is not int or not 0 <= value <= 2**63-1:
        raise ValueError("invalid Binance sequence")
    return value


@dataclass(frozen=True, slots=True)
class WireDepth:
    """Decoded public diff paired with the size recorded by its sole wire reader."""
    data: dict
    size_bytes: int


def _payload(raw):
    return raw.data if type(raw) is WireDepth else json.loads(raw)


def _buffer_byte_size(raw):
    if type(raw) is WireDepth:
        return raw.size_bytes
    return len(raw.encode("utf-8")) if type(raw) is str else len(raw)


def _snapshot_sequence_floor(first, gate):
    payload = _payload(first)
    if (not isinstance(payload, dict) or payload.get("e") != "depthUpdate"
            or payload.get("s") != gate.symbol or "pu" in payload):
        raise ValueError("unexpected initial Binance diff envelope")
    low = _bounded_sequence(payload.get("U"))
    if _bounded_sequence(payload.get("u")) < low:
        raise ValueError("unexpected initial Binance diff sequence interval")
    return max(0, low-1, gate.last_published_sequence or 0)


def _retry_snapshot_error(exc):
    """Ignore neither provider limits nor permanent transport/protocol errors."""
    if _provider_restriction(exc):
        return False
    if isinstance(exc, SnapshotBehindStream):
        return True
    if isinstance(exc, HTTPError):
        return (exc.code in (408, 500, 502, 503, 504)
                and (exc.headers is None or "Retry-After" not in exc.headers))
    if isinstance(exc, URLError):
        exc = exc.reason
    return isinstance(exc, (TimeoutError, ConnectionError))


async def _read_timestamped(stream, clock):
    # A bounded fan-out owns the receive timestamp. Restamping at consumer
    # dequeue could turn a backlogged frame into a superficially fresh quote.
    shared_read = getattr(stream, "recv_timestamped", None)
    if shared_read is not None:
        return await shared_read()
    return await stream.recv(), clock()


async def fetch_snapshot_buffered(stream, first, attempts, *, snapshot=None,
                                  clock=ms_now, pause=asyncio.sleep, buffer_limit=512,
                                  buffer_bytes=8*1024*1024,
                                  sequence_floor=None, buffer_stats=None):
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
            started_utc_ms = ms_now()
            try:
                raw = await snapshot()
                if sequence_floor is not None:
                    if not isinstance(raw, dict):
                        raise ValueError("invalid Binance snapshot envelope")
                    sequence = _bounded_sequence(raw.get("lastUpdateId"))
                    if sequence < sequence_floor:
                        raise SnapshotBehindStream()
            except Exception as exc:
                attempts.append({"attempt": n+1, "started_utc_ms": started_utc_ms,
                                 "elapsed_ms": (time.monotonic()-start)*1000,
                                 "status": "failed", "failure": issue(exc)})
                if n or not _retry_snapshot_error(exc):
                    raise
                await pause(.25)
            else:
                attempts.append({"attempt": n+1, "started_utc_ms": started_utc_ms,
                                 "elapsed_ms": (time.monotonic()-start)*1000,
                                 "status": "received"})
                return raw

    buffered_bytes = _buffer_byte_size(first[0])
    if buffered_bytes > buffer_bytes:
        raise SnapshotBufferBytes()
    task = asyncio.create_task(request())
    buffered = [first]
    reader = None

    try:
        while not task.done() and len(buffered) < buffer_limit:
            reader = asyncio.create_task(_read_timestamped(stream, clock))
            await asyncio.wait((task, reader), return_when=asyncio.FIRST_COMPLETED)
            if reader.done():
                entry = reader.result()
                buffered_bytes += _buffer_byte_size(entry[0])
                if buffered_bytes > buffer_bytes:
                    raise SnapshotBufferBytes()
                buffered.append(entry)
            else:
                # websockets.recv() is cancellation-safe. Never discard a
                # completed read if both tasks become ready in the same turn.
                reader.cancel()
                await asyncio.gather(reader, return_exceptions=True)
            reader = None
        if not task.done():
            raise RuntimeError("bootstrap buffer limit")
        return await task, buffered
    finally:
        if buffer_stats is not None:
            buffer_stats["buffered_diffs"] = len(buffered)
            buffer_stats["buffered_wire_bytes"] = buffered_bytes
        pending = (task,) if reader is None else (task, reader)
        for child in pending:
            if not child.done():
                child.cancel()
        await asyncio.gather(*pending, return_exceptions=True)


@asynccontextmanager
async def _close_quote_before_transport_exit(connect, gate, record):
    async with connect() as stream:
        try:
            yield stream
        finally:
            # A WebSocket close handshake may block. Invalidate synchronously
            # before the provider transport gets control of that handshake.
            gate.disconnect()
            record("quote_revoked_before_transport_exit")


async def session(gate, hold, *, snapshot=None, connect=None, depth_limit=1000, catch_up=False,
                  repair_floor=None):
    if connect is None:
        connect = lambda: websocket_public(23, symbol=gate.symbol)
    if snapshot is None:
        async def snapshot():
            return await asyncio.to_thread(
                rest_public, 11, symbol=gate.symbol, depth_limit=depth_limit)
    gen = gate.begin(hold_publication=True) if catch_up else gate.begin()
    phase = "ws_handshake"
    started=time.monotonic()
    report={"generation":gen,"hold_requested_seconds":hold,"wire_diffs":0,
            "accepted_diffs":0,"ignored_old_diffs":0,"quote_safety_violations":0,
            "nonmonotonic_accepted_sequence":0,"forced_close_started":False}
    report["timeline"] = []
    def record(step):
        report["timeline"].append({"step": step, "utc_ms": ms_now(),
                                   "offset_ms": round((time.monotonic()-started)*1e3,3)})
    lag=[]; gaps=[]; last_accept=None; last_sequence=None; synced_at=None
    record("connect_start")
    try:
        async with asyncio.timeout(2*23+hold+10):
            async with _close_quote_before_transport_exit(connect, gate, record) as stream:
                report["handshake_ms"]=(time.monotonic()-started)*1000
                record("websocket_open")
                phase="first_diff"
                first, first_received = await asyncio.wait_for(
                    _read_timestamped(stream, ms_now), timeout=5)
                record("first_websocket_diff")
                phase="first_diff_validate"
                minimum_snapshot = _snapshot_sequence_floor(first, gate)
                if repair_floor is not None:
                    minimum_snapshot = max(minimum_snapshot, _bounded_sequence(repair_floor))
                report["snapshot_sequence_floor"] = minimum_snapshot
                phase="rest_snapshot"
                record("rest_snapshot_start")
                before=time.monotonic()
                report["snapshot_attempts"] = []
                raw, buffered = await fetch_snapshot_buffered(
                    stream, (first, first_received), report["snapshot_attempts"],
                    snapshot=snapshot, sequence_floor=minimum_snapshot,
                    buffer_stats=report)
                record("rest_snapshot_received")
                # The FIFO now owns the first frame. Release the extra local
                # reference so draining it actually retires the payload.
                del first
                report["snapshot_ms"]=(time.monotonic()-before)*1000
                report["snapshot_sequence"]=raw["lastUpdateId"]
                if not gate.snapshot(gen,raw,received_at_ms=ms_now()):
                    raise RuntimeError(gate.reason)
                # The gate owns validated numeric levels, not the raw REST
                # payload. Don't carry a second full book into monitoring.
                del raw
                record("snapshot_book_validated")
                phase="snapshot_bridge"
                idx, buffered_count = 0, len(buffered)
                warm_deadline = time.monotonic() + 5
                first_applied = False
                if catch_up:
                    report["private_bootstrap_diffs"] = 0
                while True:
                    if synced_at is not None and time.monotonic()-synced_at>=hold:
                        if gate.quote(now_ms=ms_now()) is None:
                            report["status"]=gate.reason
                        else:
                            report["status"]="verified_hold"
                            report["forced_close_started"]=True
                        break
                    if catch_up and synced_at is None and time.monotonic() >= warm_deadline:
                        report["status"] = "bootstrap_catchup_timeout"
                        break
                    if idx < buffered_count:
                        wire, recv = buffered[idx]
                        buffered[idx] = None  # retire in constant time; keep receive order
                        idx += 1
                        if idx == buffered_count:
                            buffered.clear()
                    else:
                        try:
                            wire, recv = await asyncio.wait_for(
                                _read_timestamped(stream, ms_now),
                                timeout=max(0, warm_deadline-time.monotonic())
                                if catch_up and synced_at is None else 5)
                        except TimeoutError:
                            gate.quote(now_ms=ms_now())
                            report["status"] = ("bootstrap_catchup_timeout"
                                                if catch_up and synced_at is None
                                                else "unexpected_silence")
                            break
                    event=_payload(wire)
                    del wire  # gate sees the parsed event only
                    report["wire_diffs"]+=1
                    initial = {"bootstrap_replay_age_ms": max(25_000, gate.max_age_ms)} if (
                        catch_up and not first_applied and gate.max_age_ms <= 30_000) else {}
                    result = gate.update(gen, event, received_at_ms=recv, **initial)
                    if result in ("duplicate","old_update"):
                        del event
                        report["ignored_old_diffs"]+=1
                        if synced_at is not None and gate.quote(now_ms=ms_now()) is None:
                            report["status"]=gate.reason
                            break
                        continue
                    if result!="applied":
                        report["status"]=result
                        if (result == "sequence_gap" or
                                (result == "invalid_or_exhausted_book"
                                 and gate.reason_detail == "outside_snapshot_coverage")):
                            report["failed_diff_sequence"] = _bounded_sequence(event["u"])
                        if gate.reason_detail is not None:
                            report["gate_detail"]=gate.reason_detail
                        break
                    del event
                    first_applied = True
                    now = ms_now()
                    if catch_up and synced_at is None and (
                            idx < buffered_count or not gate.release_bootstrap(gen, now_ms=now)):
                        report["private_bootstrap_diffs"] += 1
                        continue
                    q = gate.quote(now_ms=now)
                    if q is None or not q.ask>q.bid>0:
                        report["quote_safety_violations"]+=1
                        report["status"]="quote_safety_hold"
                        break
                    if synced_at is None:
                        report["first_valid_sequence"]=q.sequence
                        report["bootstrap_ms"]=(time.monotonic()-started)*1000
                        synced_at=time.monotonic()
                        phase="monitoring"
                        record("bridge_synced")
                    elif q.sequence<=last_sequence:
                        report["nonmonotonic_accepted_sequence"]+=1
                    if last_accept is not None: gaps.append(recv-last_accept)
                    last_accept=recv
                    last_sequence=q.sequence
                    lag.append(q.observed_at_ms-q.event_at_ms)
                    report["accepted_diffs"]+=1
    except Exception as exc:
        report.update(status="transport_or_gate_blocked", phase=phase, error=issue(exc))
        if _provider_restriction(exc):
            report["provider_restriction_observed"]=True
    finally:
        if gate.reason != "disconnected":
            gate.disconnect()
        record("session_finished")
    offsets = {mark["step"]: mark["offset_ms"] for mark in report["timeline"]}

    def elapsed(a, b):
        return round(offsets[b]-offsets[a], 3) if a in offsets and b in offsets else None

    report["local_publication_phases_ms"] = {
        "websocket_connect": elapsed("connect_start", "websocket_open"),
        "first_depth_frame_wait": elapsed("websocket_open", "first_websocket_diff"),
        "first_depth_frame_validation": elapsed("first_websocket_diff", "rest_snapshot_start"),
        "snapshot_fetch_retries_and_buffering": elapsed("rest_snapshot_start", "rest_snapshot_received"),
        "snapshot_book_validation": elapsed("rest_snapshot_received", "snapshot_book_validated"),
        "sequence_bridge_and_private_catchup": elapsed("snapshot_book_validated", "bridge_synced"),
        "connect_to_fresh_quote": elapsed("connect_start", "bridge_synced"),
    }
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
        if rs[-1].get("provider_restriction_observed"):
            break
    receipt={"start_utc":started.isoformat(),"end_utc":datetime.now(timezone.utc).isoformat(),
             "library":"websockets","provider":"Binance Spot","symbol":"BTCUSDT","live_trading":False,
             "scope":"bounded_public_read_only_session_stability",
             "sessions":rs, "disconnect_interval":blackout,
             **summarize(rs, blackout_quote_blocked=blackout and blackout["no_quote_before_reconnect"])}
    if len(rs) != len(holds):
        receipt["all_sessions_passed"] = False
    with Path(dest).open("x") as out: json.dump(receipt,out,indent=2)
    print(json.dumps(receipt,indent=2))
    return not receipt["all_sessions_passed"]


def probe_parameters(symbols, holds, between, depth_limit):
    symbols = tuple(validate_symbol(s) for s in symbols)
    if not 1 <= len(symbols) <= 2 or len(set(symbols)) != len(symbols):
        raise ValueError("request one or two unique Binance Spot symbols")
    if not 1 <= len(holds) <= 2 or any(type(n) is not int or not 10 <= n <= 300 for n in holds):
        raise ValueError("request one or two holds, each between 10 and 300 seconds")
    if (type(between) is not int or not 0 <= between <= 30
            or (len(holds) == 1 and between)):
        raise ValueError("disconnect duration must be 0–30 seconds and require a second hold")
    if type(depth_limit) is not int or depth_limit not in (100, 500, 1000):
        raise ValueError("snapshot depth must be 100, 500, or 1000")
    return symbols


def _bounded_new_connection_allowed(report):
    """Never reconnect after provider refusal or evidence of malformed book data."""
    if report.get("provider_restriction_observed"):
        return False
    if report.get("status") in ("sequence_gap", "heartbeat_expired", "unexpected_silence"):
        return True
    if report.get("status") != "transport_or_gate_blocked":
        return False
    phase = report.get("phase")
    failure = report.get("error") or {}
    if phase not in ("ws_handshake", "first_diff", "rest_snapshot", "snapshot_bridge", "monitoring"):
        return False
    if failure.get("error") in ("timeout", "ConnectionResetError", "ConnectionAbortedError"):
        return True
    return failure.get("error") == "url_error" and failure.get("detail") in (
        "TimeoutError", "ConnectionResetError", "ConnectionAbortedError"
    )


async def run_bounded_recovery(gate, hold, *, snapshot, run_session=session,
                               pause=asyncio.sleep, provider_blocked=lambda: False):
    """One optional new-generation retry, without suppressing the failed attempt."""
    first_started = time.monotonic()
    first = await run_session(gate, hold, snapshot=snapshot)
    may_recover = _bounded_new_connection_allowed(first)
    if not may_recover or provider_blocked():
        return first
    # Refuse to start another socket if an implementation error left a quote
    # accessible after disconnect. Never overwrite that evidence with success.
    if gate.quote(now_ms=ms_now()) is not None:
        gate.disconnect("unsafe_failed_generation")
        return first | {"recovery_denied": "quote_visible_after_failed_generation"}
    await pause(1.0)
    if provider_blocked():
        return first | {"recovery_denied": "provider_restricted_during_backoff"}
    first_elapsed_before_retry_ms = (time.monotonic()-first_started)*1e3
    second = await run_session(gate, hold, snapshot=snapshot)
    # A passing hold in a new generation is not uninterrupted continuity.
    # Report both attempts, and reject an incorrectly reused generation.
    independent = type(first.get("generation")) is int and (
        type(second.get("generation")) is int and second["generation"] > first["generation"])
    if not independent:
        gate.disconnect("invalid_recovery_generation")
        return first | {"recovery_denied": "generation_not_advanced", "recovery_attempt": second}
    old_tail, new_head = first.get("last_valid_sequence"), second.get("first_valid_sequence")
    if type(old_tail) is int and type(new_head) is int and new_head < old_tail:
        gate.disconnect("sequence_regression_after_recovery")
        return first | {"recovery_denied": "sequence_regressed", "recovery_attempt": second}
    bootstrap = second.get("bootstrap_ms")
    extra = {"recovery_attempt": first, "recovery_new_generation": True,
             "hold_was_not_continuous": True,
             "elapsed_before_new_connection_ms": round(first_elapsed_before_retry_ms,3)}
    if type(bootstrap) in (int, float):
        extra["total_ms_to_recovered_quote"] = round(first_elapsed_before_retry_ms+bootstrap,3)
    return second | extra


async def multi_main(dest, symbols, holds, between, *, depth_limit=1000, run_session=None,
                     recover_transient=False):
    """Monitor explicitly separated symbol/sequence domains, with bounded recovery."""
    symbols = probe_parameters(symbols, holds, between, depth_limit)
    if type(recover_transient) is not bool:
        raise TypeError("recover_transient must be boolean")
    if run_session is None:
        run_session = session
    started = datetime.now(timezone.utc)
    gates = {symbol: SpotDepthGate(symbol) for symbol in symbols}
    receipts = {symbol: [] for symbol in symbols}
    blocked = asyncio.Event()

    async def snapshot(symbol):
        if blocked.is_set():
            raise RuntimeError("provider restriction shared across symbols")
        try:
            return await asyncio.to_thread(rest_public, 11, symbol=symbol, depth_limit=depth_limit)
        except HTTPError as exc:
            if _provider_restriction(exc):
                blocked.set()
            raise

    blackout = None
    for index, hold in enumerate(holds):
        if blocked.is_set():
            break
        if index:
            start = time.monotonic()
            await asyncio.sleep(between)
            blackout = {
                "requested_seconds": between,
                "observed_seconds": round(time.monotonic()-start, 3),
                "no_quotes_by_symbol": {
                    symbol: gate.quote(now_ms=ms_now()) is None
                    for symbol, gate in gates.items()
                }
            }
        async def one(symbol):
            if recover_transient:
                receipt = await run_bounded_recovery(
                    gates[symbol], hold, snapshot=lambda: snapshot(symbol),
                    run_session=run_session, provider_blocked=blocked.is_set)
            else:
                receipt = await run_session(gates[symbol], hold, snapshot=lambda: snapshot(symbol))
            if receipt.get("provider_restriction_observed"):
                blocked.set()
            return symbol, receipt
        for symbol, receipt in await asyncio.gather(*(one(symbol) for symbol in symbols)):
            receipts[symbol].append(receipt)

    results = {}
    for symbol, sessions in receipts.items():
        audit = summarize(sessions, blackout_quote_blocked=(
            blackout and blackout["no_quotes_by_symbol"][symbol]))
        complete = len(sessions) == len(holds)
        results[symbol] = {"sessions": sessions, **audit, "requested_holds_completed": complete,
                           "all_sessions_passed": complete and audit["all_sessions_passed"],
                           "all_planned_holds_without_extra_reconnect": (
                               complete and audit["all_sessions_passed"]
                               and not any("recovery_attempt" in row for row in sessions))}
    result = {
        "start_utc": started.isoformat(),
        "end_utc": datetime.now(timezone.utc).isoformat(),
        "scope": "bounded_public_read_only_multi_symbol",
        "provider": "Binance Spot",
        "snapshot_depth_limit": depth_limit,
        "transient_recovery_enabled": recover_transient,
        "live_trading": False,
        "provider_restriction_observed": blocked.is_set(),
        "disconnect_interval": blackout,
        "symbols": results,
        "all_sessions_passed": all(r["all_sessions_passed"] for r in results.values())
    }
    with Path(dest).open("x", encoding="utf-8") as out:
        json.dump(result, out, indent=2)
    print(json.dumps(result, indent=2))
    return not result["all_sessions_passed"]

def cli():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output",type=Path)
    parser.add_argument("--hold-seconds",type=int,nargs="+",default=[35,35])
    parser.add_argument("--disconnect-seconds",type=int,default=0,
                        help="intentional offline interval before second hold, 0 to 30 seconds")
    parser.add_argument("--symbols", nargs="+", default=["BTCUSDT"])
    parser.add_argument("--snapshot-depth", type=int, choices=(100, 500, 1000), default=1000)
    parser.add_argument("--recover-transient", action="store_true",
                        help="opt in to one extra generation for documented transient failures")
    args=parser.parse_args()
    try:
        symbols = probe_parameters(args.symbols, args.hold_seconds, args.disconnect_seconds,
                                   args.snapshot_depth)
    except ValueError as exc:
        parser.error(str(exc))
    if args.output.exists():
        parser.error("output must not exist")
    if symbols == ("BTCUSDT",) and args.snapshot_depth == 1000 and not args.recover_transient:
        return asyncio.run(main(args.output,args.hold_seconds,args.disconnect_seconds))
    return asyncio.run(multi_main(args.output, symbols, args.hold_seconds,
                                  args.disconnect_seconds, depth_limit=args.snapshot_depth,
                                  recover_transient=args.recover_transient))


if __name__=="__main__":
    raise SystemExit(cli())
