"""Opt-in official Spot multi-reconnect audit; synchronized, sanitized REST phase evidence."""

import argparse
import asyncio
from datetime import datetime, timezone
import json
from pathlib import Path
from time import monotonic
import tempfile
from urllib.error import HTTPError

from binance_combined_research import _strict_keys, combined_hold, subscription_names, websocket_combined
from binance_live_smoke import MAX_BYTES, ms_now
from binance_network_diagnostics import classify, observed_phase_durations, redact_phase_trace
from binance_stability import _provider_restriction, probe_parameters, summarize
from spot_feed import SpotDepthGate


# Both options retain the same 11 s DNS/TCP/tunnel/TLS cap. The
# diagnostic-only split allows a bounded response window after setup rather
# than treating a near-deadline but established tunnel exactly like no tunnel.
REST_DEADLINES = {"legacy": (11, 11), "split": (11, 15)}


def rest_deadline(policy):
    if type(policy) is not str or policy not in REST_DEADLINES:
        raise ValueError("unrecognized REST deadline policy")
    return REST_DEADLINES[policy]


def deadline_evidence(row, connect_seconds, total_seconds):
    if row.get("curl_exit") != 28:
        return None
    marks = {event["step"] for event in row["phase_events"]}
    if "target_http_headers" in marks:
        boundary = "headers_observed_body_unverified"
    elif "target_get_request" in marks:
        boundary = "request_sent_no_headers_observed"
    elif "tls_negotiated_reported" in marks:
        boundary = "tls_observed_request_unobserved"
    elif "proxy_connect_response" in marks:
        boundary = "connect_reply_observed_tls_unobserved"
    elif "proxy_connect_request" in marks:
        boundary = "connect_request_observed_reply_unobserved"
    else:
        boundary = "setup_unlocalized"
    setup = row.get("timing_ms", {}).get("time_appconnect")
    return {"last_observed_boundary": boundary, "setup_budget_ms": connect_seconds * 1000,
            "total_budget_ms": total_seconds * 1000, "tls_setup_ms": setup or None,
            "remaining_total_budget_after_tls_ms": round(max(0, total_seconds*1000-setup),3)
                if setup else None}


async def run_curl(args):
    async with asyncio.timeout(16):
        proc = await asyncio.create_subprocess_exec(*args, stdout=asyncio.subprocess.PIPE,
                                                    stderr=asyncio.subprocess.PIPE)
        try:
            out, err = await proc.communicate()
            return proc.returncode, out, err
        except BaseException:
            # A cancelled quote generation cannot leave a pending curl child.
            if proc.returncode is None:
                try:
                    proc.kill()
                except ProcessLookupError:
                    pass
            await proc.communicate()
            raise


class SnapshotProxyRefusal(HTTPError):
    """The shared proxy explicitly refused CONNECT, not a retryable provider 5xx."""


def project_curl(code, out, trace):
    """Retain only allowlisted numeric curl data and an observed milestone trace."""
    try:
        line, _, retry_after = out.partition(b"\n")
        meta = json.loads(line)
        if not isinstance(meta, dict):
            raise ValueError("not a curl record")
    except (ValueError, TypeError):
        return {"phase": "curl_receipt_unavailable", "curl_exit": code, "phase_events": [],
                "http_status": 0, "connect_status": 0, "retry_after_observed": False}
    keys = ("time_namelookup", "time_connect", "time_appconnect", "time_starttransfer", "time_total")
    events = redact_phase_trace(trace.decode("utf-8", errors="replace"))
    numeric = {k: (meta[k] if type(meta.get(k)) in (int, float) else 0) for k in keys}
    status = meta.get("response_code")
    tunnel = meta.get("http_connect")
    status = status if type(status) is int and 100 <= status <= 599 else 0
    tunnel = tunnel if type(tunnel) is int and 100 <= tunnel <= 599 else 0
    proxied = bool(tunnel or any(e["step"] == "proxy_connect_request" for e in events)
                   or type(meta.get("proxy_used")) is int and meta["proxy_used"] == 1
                   or code == 5)
    timing = {k: round(v*1000, 3) for k, v in numeric.items()}
    return {
        "phase": classify(numeric | {"response_code": status, "http_connect": tunnel,
                                    "exitcode": code}, proxied=proxied),
        "curl_exit": code, "http_status": status, "connect_status": tunnel,
        "proxy_observed": proxied, "retry_after_observed": bool(retry_after.strip()),
        "phase_events": events, "timing_ms": timing,
        "phase_durations_ms": observed_phase_durations(events, timing, proxied=proxied),
    }


async def attributed_snapshot(symbol, depth, audit, *, runner=run_curl, deadline_policy="legacy"):
    """Observe the exact official request used by the live order-book gate."""
    subscription_names((symbol,))
    if type(depth) is not int or depth not in (100,500,1000):
        raise ValueError("unsupported diagnostic depth")
    url = f"https://data-api.binance.vision/api/v3/depth?symbol={symbol}&limit={depth}"
    connect_seconds, total_seconds = rest_deadline(deadline_policy)
    before = ms_now()
    row = {"symbol": symbol, "started_utc_ms": before, "deadline_policy": deadline_policy,
           "snapshot_body": "unverified"}
    try:
        with tempfile.TemporaryDirectory(prefix="tl-binance-depth-") as work:
            body = Path(work) / "body"
            args = ["curl", "-q", "--silent", "--show-error", "--verbose", "--trace-time",
                    "--proto", "=https", "--max-filesize", str(MAX_BYTES),
                    "--connect-timeout", str(connect_seconds), "--max-time", str(total_seconds),
                    "--output", str(body),
                    "--write-out", "%{json}\n%header{retry-after}", url]
            code, out, trace = await runner(args)
            row |= project_curl(code, out, trace)
            row["deadline_evidence"] = deadline_evidence(row, connect_seconds, total_seconds)
            http, tunnel = row["http_status"], row["connect_status"]
            retry_after = {"Retry-After": "observed"} if row["retry_after_observed"] else {}
            if tunnel and not 200 <= tunnel < 300:
                # Treat any explicit proxy refusal as a restriction. Use
                # the original tunnel status for reporting, never reroute.
                raise SnapshotProxyRefusal(url, tunnel, "proxy refused", retry_after, None)
            if http and (not 200 <= http < 300 or retry_after):
                raise HTTPError(url, http, "snapshot response refused", retry_after, None)
            if code == 28:
                raise TimeoutError("official snapshot deadline")
            if code != 0 or http != 200 or row["phase"] != "https_response_ok":
                raise ValueError("official snapshot transport failed")
            with body.open("rb") as data:
                payload = data.read(MAX_BYTES+1)
            if len(payload) > MAX_BYTES:
                raise ValueError("official snapshot exceeded body limit")
            try:
                snapshot = json.loads(payload, object_pairs_hook=_strict_keys)
                if type(snapshot) is not dict:
                    raise ValueError("invalid snapshot envelope")
            except (ValueError, RecursionError) as exc:
                row["snapshot_body"] = "invalid_json_object"
                raise ValueError("invalid official snapshot JSON object") from exc
            row["snapshot_body"] = "unique_json_object"
            # The quote synchronizer, not this transport, validates the
            # depth schema, book coverage, sequence continuity and staleness.
            return snapshot
    except asyncio.CancelledError:
        row["cancelled"] = True
        raise
    finally:
        audit.append(row | {"completed_utc_ms": ms_now()})


class OfficialWebSocketRedirect(ValueError):
    """The experimental client may never follow an off-route redirect."""


def witnessed_websocket(symbols, events):
    """Distinguish origin transport readiness from the actual WebSocket upgrade.

    A timeout before origin transport is *not* proof of DNS/TCP/proxy/TLS
    individually. Only the REST libcurl milestones identify those phases.
    """
    from websockets.asyncio.client import ClientConnection
    from websockets.exceptions import InvalidStatus

    start = monotonic()

    def mark(name, **details):
        events.append({"step":name,"offset_ms":round((monotonic()-start)*1000, 3)} | details)

    class WitnessConnection(ClientConnection):
        def connection_made(self, transport):
            mark("origin_transport_ready")
            return super().connection_made(transport)

        async def handshake(self, *args, **kwargs):
            mark("websocket_upgrade_started")
            try:
                result = await super().handshake(*args, **kwargs)
            except InvalidStatus as exc:
                status = exc.response.status_code
                if 300 <= status < 400:
                    # The library follows InvalidStatus redirects by default.
                    # Convert to a terminal sanitized error before it can
                    # inspect Location or attempt a second host.
                    mark("websocket_redirect_refused", status=status)
                    raise OfficialWebSocketRedirect("redirect disallowed on official route") from None
                raise
            mark("websocket_upgrade_accepted")
            return result

    mark("wire_start")
    return websocket_combined(symbols, connection_factory=WitnessConnection)


def last_websocket_boundary(events):
    names = {e["step"] for e in events}
    if not names:
        return "not_instrumented"
    for name in ("websocket_redirect_refused", "websocket_upgrade_accepted",
                 "websocket_upgrade_started", "origin_transport_ready"):
        if name in names:
            return name
    return "before_origin_transport_unlocalized"


async def attributed_run(symbols, holds, blackout, *, depth=1000, connect=None,
                         runner=run_curl, pause=asyncio.sleep, deadline_policy="legacy"):
    # Preserve Stage19 thresholds. Accept up to four independent holds in
    # this opt-in experiment only; no baseline default or source changes.
    rest_deadline(deadline_policy)
    symbols = probe_parameters(symbols, holds[:2], blackout, depth)
    if not 1 <= len(holds) <= 4:
        raise ValueError("request one to four declared holds")
    for n in holds:
        probe_parameters(symbols, (n,), 0, depth)
    started = datetime.now(timezone.utc)
    gates = {s: SpotDepthGate(s) for s in symbols}
    blocked = asyncio.Event()
    reports, blackouts = [], []
    for i, seconds in enumerate(holds):
        if blocked.is_set():
            break
        if i:
            clock = asyncio.get_running_loop().time
            before = clock()
            await pause(blackout)
            blackouts.append({"observed_seconds": round(clock()-before, 3),
                              "requested_seconds": blackout,
                              "pre_reconnect_no_quote": {s:g.quote(now_ms=ms_now()) is None
                                                        for s,g in gates.items()}})
        audit, wire = [], []
        connection = connect if connect is not None else lambda: witnessed_websocket(symbols, wire)

        async def snapshot(symbol):
            if blocked.is_set():
                raise RuntimeError("shared route restricted")
            try:
                return await attributed_snapshot(symbol, depth, audit, runner=runner, deadline_policy=deadline_policy)
            except HTTPError as e:
                if isinstance(e, SnapshotProxyRefusal) or _provider_restriction(e):
                    blocked.set()
                raise

        hold = await combined_hold(gates, seconds, connect=connection, snapshot=snapshot, blocked=blocked)
        boundary = last_websocket_boundary(wire)
        if boundary == "websocket_redirect_refused":
            blocked.set()
        reports.append(hold | {"actual_rest_transports": sorted(audit, key=lambda a: a["started_utc_ms"]),
                               "actual_websocket_milestones": wire,
                               "actual_websocket_last_boundary": boundary,
                               "requested_hold_seconds": seconds})
    gates_ok = {}
    for symbol in symbols:
        by_hold = [r["symbols"].get(symbol) for r in reports]
        transitions = []
        for i, blackout_receipt in enumerate(blackouts):
            a,b = by_hold[i:i+2]
            transitions.append(bool(a and b and reports[i]["status"] == reports[i+1]["status"] == "finished"
                                    and summarize([a,b], blackout_quote_blocked=blackout_receipt[
                                        "pre_reconnect_no_quote"][symbol])["reconnect_verified"]))
        all_passed = (len(by_hold)==len(holds) and all(r and summarize([r])["all_sessions_passed"] for r in by_hold)
                      and all(r["status"]=="finished" for r in reports) and all(transitions))
        gates_ok[symbol] = {"all_sessions_passed": all_passed, "receipts": sum(r is not None for r in by_hold),
                            "adjacent_reconnects_verified": sum(transitions)}
    return {"scope": "official_binance_combined_reconnect_attributed_rest",
            "started_utc": started.isoformat(), "finished_utc": datetime.now(timezone.utc).isoformat(),
            "ordered_holds": reports, "forced_blackouts": blackouts, "symbols": gates_ok,
            "provider_or_proxy_restricted": blocked.is_set(), "live_trading": False,
            "rest_deadline_policy": deadline_policy,
            "all_sessions_passed": all(g["all_sessions_passed"] for g in gates_ok.values())}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("receipt", type=Path)
    parser.add_argument("--symbols", nargs="+", default=["BTCUSDT","ETHUSDT"])
    parser.add_argument("--hold-seconds", type=int, nargs="+", default=[120,120,120])
    parser.add_argument("--disconnect-seconds", type=int, default=10)
    parser.add_argument("--snapshot-depth", type=int, choices=(100,500,1000), default=1000)
    parser.add_argument("--rest-deadline", choices=tuple(REST_DEADLINES), default="legacy",
                        help="opt-in response budget trial; default and setup cap unchanged")
    a = parser.parse_args()
    if a.receipt.exists():
        parser.error("receipt must not already exist")
    try:
        result = asyncio.run(attributed_run(a.symbols, a.hold_seconds, a.disconnect_seconds,
                                            depth=a.snapshot_depth, deadline_policy=a.rest_deadline))
    except ValueError as exc:
        parser.error(str(exc))
    data = json.dumps(result, indent=2)
    with a.receipt.open("x", encoding="utf-8") as output:
        output.write(data+"\n")
    print(data)
    return not result["all_sessions_passed"]


if __name__ == "__main__":
    raise SystemExit(main())
