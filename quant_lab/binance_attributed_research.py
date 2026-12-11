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
from binance_stability import SnapshotProxyRefusal, _provider_restriction, probe_parameters, summarize
from spot_feed import SpotDepthGate
from binance_snapshot_batch import SnapshotBatch, paired_depth


# Both options retain the same 11 s DNS/TCP/tunnel/TLS cap. The
# diagnostic-only split allows a bounded response window after setup rather
# than treating a near-deadline but established tunnel exactly like no tunnel.
REST_DEADLINES = {"legacy": (11, 11), "split": (11, 15)}
# Internal policy: tighten the setup deadline on the first attempt only;
# preserve the ordinary response budget and approved route.
_FIRST_SETUP_PROBE = {"legacy": (7, 11), "split": (7, 15)}


def rest_deadline(policy, *, fast_first=False):
    if type(policy) is not str or policy not in REST_DEADLINES:
        raise ValueError("unrecognized REST deadline policy")
    return (_FIRST_SETUP_PROBE if fast_first else REST_DEADLINES)[policy]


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


def parse_depth_response(row, body, symbol, depth, connect_seconds, total_seconds):
    """Same restriction, byte, and JSON gate for isolated and paired curl."""
    url = f"https://data-api.binance.vision/api/v3/depth?symbol={symbol}&limit={depth}"
    code = row["curl_exit"]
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
    decode_started = monotonic()
    try:
        snapshot = json.loads(payload, object_pairs_hook=_strict_keys)
        if type(snapshot) is not dict:
            raise ValueError("invalid snapshot envelope")
    except (ValueError, RecursionError) as exc:
        row["snapshot_body"] = "invalid_json_object"
        raise ValueError("invalid official snapshot JSON object") from exc
    row["snapshot_body"] = "unique_json_object"
    row["json_decode_wall_ms"] = round((monotonic()-decode_started)*1000, 3)
    # The quote synchronizer, not this transport, validates the
    # depth schema, book coverage, sequence continuity and staleness.
    return snapshot


async def attributed_snapshot(symbol, depth, audit, *, runner=run_curl, deadline_policy="legacy",
                              fast_first=False):
    """Observe the exact official request used by the live order-book gate."""
    subscription_names((symbol,))
    if type(depth) is not int or depth not in (100,500,1000):
        raise ValueError("unsupported diagnostic depth")
    url = f"https://data-api.binance.vision/api/v3/depth?symbol={symbol}&limit={depth}"
    connect_seconds, total_seconds = rest_deadline(deadline_policy, fast_first=fast_first)
    before = ms_now()
    started = monotonic()
    row = {"symbol": symbol, "started_utc_ms": before, "deadline_policy": deadline_policy,
           "snapshot_body": "unverified",
           "configured_budget_ms": {"setup": connect_seconds * 1000, "total": total_seconds * 1000},
           "fast_first_setup": fast_first}
    try:
        with tempfile.TemporaryDirectory(prefix="tl-binance-depth-") as work:
            body = Path(work) / "body"
            args = ["curl", "-q", "--silent", "--show-error", "--verbose", "--trace-time",
                    "--proto", "=https", "--max-filesize", str(MAX_BYTES),
                    "--connect-timeout", str(connect_seconds), "--max-time", str(total_seconds),
                    "--output", str(body),
                    "--write-out", "%{json}\n%header{retry-after}", url]
            process_started = monotonic()
            code, out, trace = await runner(args)
            row["subprocess_wall_ms"] = round((monotonic()-process_started)*1000, 3)
            row |= project_curl(code, out, trace)
            return parse_depth_response(row, body, symbol, depth, connect_seconds, total_seconds)
    except asyncio.CancelledError:
        row["cancelled"] = True
        raise
    finally:
        audit.append(row | {"completed_utc_ms": ms_now(),
                            "local_total_wall_ms": round((monotonic()-started)*1000, 3)})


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


_TRANSIENT_NETWORK = {"timeout", "ConnectionClosedError", "ConnectionResetError",
                      "CombinedServerShutdown"}
_RESYNCHRONIZE = {"sequence_gap", "snapshot_sequence_regression", "unexpected_silence",
                  "bootstrap_catchup_timeout", "stale_or_inconsistent_clock"}


def _recoverable_shared_hold(hold, count):
    """Only an explicitly transient failure warrants another official connection.

    Do not interrupt a healthy peer, use a fallback, or hide a protocol failure.
    Any malformed/integrity failure in a completed peer vetoes the retry.
    """
    symbols = tuple(hold["symbols"].values())
    if hold.get("provider_restriction_observed") or any(
            symbol.get("provider_restriction_observed")
            or symbol.get("quote_safety_violations", 0)
            or symbol.get("nonmonotonic_accepted_sequence", 0)
            or symbol.get("status") == "verified_hold" for symbol in symbols):
        return False

    def transient(failure):
        code = failure.get("error")
        return code in _TRANSIENT_NETWORK or (
            code == "http_error" and failure.get("status") in (408, 500, 502, 503, 504))

    def recoverable_symbol(symbol):
        status = symbol.get("status")
        if status in _RESYNCHRONIZE:
            return True
        if status != "transport_or_gate_blocked":
            return False
        e = symbol.get("error", {})
        return transient(e) or (symbol.get("phase") == "rest_snapshot"
                                and e.get("error") == "SnapshotBehindStream")

    if not all(map(recoverable_symbol, symbols)):
        return False
    if hold.get("error"):
        if hold["error"].get("error") == "ConnectionClosedOK":
            # A peer's normal WebSocket close code is still an unexpected
            # outage when it ends an unfinished hold. Our scheduled local exit
            # cancels the reader without recording this receive failure fence.
            fence = hold.get("wire_failure_fence") or {}
            return (hold.get("phase") == "stream_processing"
                    and fence.get("all_quotes_revoked") is True
                    and all(hold["no_quotes_after_disconnect"].values()))
        return transient(hold["error"])
    return len(symbols) == count and all(hold["no_quotes_after_disconnect"].values())


def _immediate_reconnect_eligible(hold):
    """Do not accelerate a setup failure, access refusal, shutdown notice or bad frame."""
    fence = hold.get("wire_failure_fence") or {}
    error = hold.get("error", {}).get("error")
    close_code = fence.get("remote_close_code")
    # Explicit policy/overload/protocol close codes are not transport resets.
    close_is_fast = (error == "ConnectionResetError"
                     or error == "ConnectionClosedOK" and close_code in (1000, 1001)
                     or error == "ConnectionClosedError" and close_code is None
                     and fence.get("local_close_code") in (None, 1006))
    return (hold.get("phase") == "stream_processing"
            and close_is_fast
            and fence.get("all_quotes_revoked") is True
            and any(fence.get("published_this_wire", {}).values())
            and all(hold.get("no_quotes_after_disconnect", {}).values()))


def _recovery_phases(hold, *, cleanup_ms, backoff_ms):
    """Decompose only independently witnessed successful-generation boundaries."""
    rows = {}
    for symbol, session in hold["symbols"].items():
        wire_ms = session.get("whole_wire_bootstrap_ms")
        if wire_ms is None or not session.get("accepted_diffs", 0):
            continue
        phases = session.get("local_publication_phases_ms", {})
        rows[symbol] = {
            "failure_observed_to_old_wire_exit_ms": round(cleanup_ms, 3)
                if cleanup_ms is not None else None,
            "retry_backoff_and_dispatch_ms": round(backoff_ms, 3),
            "new_websocket_open_ms": hold.get("websocket_open_ms"),
            "first_depth_frame_wait_ms": phases.get("first_depth_frame_wait"),
            "first_depth_frame_validation_ms": phases.get("first_depth_frame_validation"),
            "rest_snapshot_retries_and_buffering_ms": phases.get("snapshot_fetch_retries_and_buffering"),
            "snapshot_book_validation_ms": phases.get("snapshot_book_validation"),
            "sequence_bridge_and_private_catchup_ms": phases.get("sequence_bridge_and_private_catchup"),
            "new_wire_start_to_fresh_ms": wire_ms,
            "observed_wire_loss_to_fresh_ms": round(cleanup_ms + backoff_ms + wire_ms, 3)
                if cleanup_ms is not None else None,
        }
    return rows


async def attributed_run(symbols, holds, blackout, *, depth=1000, connect=None,
                         runner=run_curl, pause=asyncio.sleep, deadline_policy="legacy",
                         recover_once=False, repair_gap_once=False, repair_rest_once=False,
                         repair_coverage_once=False, fast_first_rest=False, paired_snapshot=False,
                         immediate_confirmed_close=False, repair_overflow_once=False,
                         overlap_snapshot_setup=False):
    if immediate_confirmed_close and not recover_once:
        raise ValueError("immediate confirmed close requires the one-ticket recovery mode")
    if paired_snapshot and fast_first_rest:
        raise ValueError("paired snapshots require the unchanged REST setup cap")
    if overlap_snapshot_setup and (paired_snapshot or fast_first_rest):
        raise ValueError("overlapped setup requires separate REST requests and the unchanged setup cap")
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
    recovered = False
    symbol_repair_taken = False

    def take_symbol_repair():
        nonlocal symbol_repair_taken
        if symbol_repair_taken or blocked.is_set():
            return False
        symbol_repair_taken = True
        return True

    clock = asyncio.get_running_loop().time
    for i, seconds in enumerate(holds):
        if blocked.is_set():
            break
        before_blackout = None
        if i:
            before_blackout = clock()
            await pause(blackout)
            blackouts.append({"origin": "scheduled_local_blackout", "observed_seconds": round(clock()-before_blackout, 3),
                              "requested_seconds": blackout,
                              "pre_reconnect_no_quote": {s:g.quote(now_ms=ms_now()) is None
                                                        for s,g in gates.items()}})
        async def one_attempt():
            audit, wire = [], []
            first_budget_used = set()
            connection = connect if connect is not None else lambda: witnessed_websocket(symbols, wire)

            async def fetch_snapshot(symbol):
                if blocked.is_set():
                    raise RuntimeError("shared route restricted")
                try:
                    fast = fast_first_rest and symbol not in first_budget_used
                    first_budget_used.add(symbol)
                    return await attributed_snapshot(symbol, depth, audit, runner=runner,
                        deadline_policy=deadline_policy, **({"fast_first": True} if fast else {}))
                except HTTPError as e:
                    if _provider_restriction(e):
                        blocked.set()
                        if overlap_snapshot_setup:
                            # A response can arrive before either consumer starts.
                            # Fence all generations synchronously at observation.
                            for gate in gates.values():
                                gate.disconnect()
                    raise

            # Race only setup on the same official endpoints, never plaintext or
            # alternate routing. A captured result goes through the ordinary first
            # sequence floor and live bridge; a stale response uses the existing
            # second-attempt allowance rather than an extra request.
            eager = ({s: asyncio.create_task(fetch_snapshot(s)) for s in gates}
                     if overlap_snapshot_setup else {})
            all_eager = tuple(eager.values())
            overlap_started = clock()
            claimed = {}

            async def snapshot(symbol):
                task = eager.pop(symbol, None)
                if task is None:
                    return await fetch_snapshot(symbol)
                claimed[symbol] = round((clock() - overlap_started) * 1000, 3)
                return await task

            options = {"catch_up": True} if recover_once else {}
            if repair_gap_once or repair_rest_once or repair_coverage_once or repair_overflow_once:
                options["take_symbol_repair"] = take_symbol_repair
            if repair_rest_once:
                options["repair_rest"] = True
            if repair_coverage_once:
                options["repair_coverage"] = True
            if repair_overflow_once:
                options["repair_overflow"] = True
            batch = None
            if paired_snapshot and len(symbols) == 2:
                async def pair(joined):
                    if blocked.is_set():
                        raise RuntimeError("shared route restricted")
                    limits = rest_deadline(deadline_policy)
                    outcomes = await paired_depth(joined, depth, audit, runner=runner,
                                                   project=project_curl, parse=parse_depth_response,
                                                   validate=subscription_names, ms_now=ms_now,
                                                   max_bytes=MAX_BYTES, connect_seconds=limits[0],
                                                   total_seconds=limits[1], policy=deadline_policy)
                    for outcome in outcomes.values():
                        if isinstance(outcome, Exception) and _provider_restriction(outcome):
                            blocked.set()
                            # One observed refusal fences the entire batch,
                            # including a successful peer result.
                            return dict.fromkeys(joined, outcome)
                    return outcomes
                batch = SnapshotBatch(symbols, snapshot, pair)
            try:
                hold = await combined_hold(gates, seconds, connect=connection,
                                           snapshot=batch.get if batch else snapshot,
                                           blocked=blocked, **options)
            finally:
                if batch:
                    await batch.close()
                for task in all_eager:
                    if not task.done():
                        task.cancel()
                if all_eager:
                    await asyncio.gather(*all_eager, return_exceptions=True)
            boundary = last_websocket_boundary(wire)
            if boundary == "websocket_redirect_refused":
                blocked.set()
            return hold | {"actual_rest_transports": sorted(audit, key=lambda a: a["started_utc_ms"]),
                           "actual_websocket_milestones": wire,
                           "actual_websocket_last_boundary": boundary,
                           "requested_hold_seconds": seconds,
                           **({"overlapped_snapshot_setup": {
                               "claim_after_wire_start_ms": claimed,
                               "unclaimed_symbols": len(eager),
                           }} if overlap_snapshot_setup else {})}

        attempt_started = clock()
        hold = await one_attempt()
        if before_blackout is not None:
            # This starts at the scheduled blackout, not at any earlier
            # remote outage; a retry is accounted for separately below.
            blackouts[-1]["fresh_quote_first_attempt_phases_ms"] = _recovery_phases(
                hold, cleanup_ms=None, backoff_ms=(attempt_started-before_blackout)*1000)
        if (recover_once and not recovered and not blocked.is_set()
                and _recoverable_shared_hold(hold, len(symbols))):
            # One additional wire in the entire experiment, after all
            # children exit and every gate is revoked. Preserve the failure.
            recovered = True
            watermarks = {symbol: gate.last_published_sequence for symbol, gate in gates.items()}
            recovery_started = asyncio.get_running_loop().time()
            fence = hold.get("wire_failure_fence") or {}
            observed_loss_ms = fence.get("offset_ms")
            cleanup_ms = max(0, hold["elapsed_ms"] - observed_loss_ms) if observed_loss_ms is not None else None
            immediate = immediate_confirmed_close and _immediate_reconnect_eligible(hold)
            if not immediate:
                await pause(1)
            if not blocked.is_set() and all(gate.quote(now_ms=ms_now()) is None for gate in gates.values()):
                reacquisition_started = asyncio.get_running_loop().time()
                second = await one_attempt()
                wait_ms = round((reacquisition_started - recovery_started) * 1000, 3)
                phases = _recovery_phases(second, cleanup_ms=cleanup_ms, backoff_ms=wait_ms)
                hold = second | {"recovery_attempt": {"first": hold,
                    "origin": ("unplanned_shared_wire_failure" if observed_loss_ms is not None
                               else "setup_or_synchronization_failure"),
                    "transport_scope": "official_public" if connect is None else "injected_adapter",
                    "no_quote_before_reacquisition": True, "prior_watermarks": watermarks,
                    "retry_backoff_ms": wait_ms, "used_immediate_confirmed_close": immediate,
                    "fresh_quote_phase_breakdown_ms": phases,
                    "observed_wire_loss_to_fresh_quote_ms": {
                        s: p["observed_wire_loss_to_fresh_ms"] for s, p in phases.items()
                        if p["observed_wire_loss_to_fresh_ms"] is not None}}}
        reports.append(hold)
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
            **({"overlapped_snapshot_setup_probe": True} if overlap_snapshot_setup else {}),
            "rest_deadline_policy": deadline_policy,
            "first_rest_setup_probe": "7s_setup_same_route" if fast_first_rest else "disabled",
            "paired_rest_probe": "bounded_first_attempt" if paired_snapshot else "disabled",
            "immediate_confirmed_close_probe": immediate_confirmed_close,
            "subscription_overflow_repair_probe": repair_overflow_once,
            **({"recovery_policy": "private_catchup_and_one_same_route_reacquisition",
                "reacquisitions_attempted": sum("recovery_attempt" in r for r in reports),
                "all_wire_attempts_passed": (not recovered and
                    not symbol_repair_taken and
                    all(g["all_sessions_passed"] for g in gates_ok.values()))}
               if recover_once else {}),
            **({"symbol_repair_policy": (
                "one_shared_same_wire_repair_ticket_including_isolated_queue_overflow"
                if repair_overflow_once else
                "one_gap_or_opted_in_snapshot_repair_per_experiment_on_existing_wire"
                if repair_coverage_once else
                "one_gap_or_transient_rest_repair_per_experiment_on_existing_wire" if repair_rest_once
                else "one_gap_repair_per_experiment_on_existing_wire"),
                "same_wire_symbol_repairs_started": int(symbol_repair_taken)} if repair_gap_once or repair_rest_once or repair_coverage_once or repair_overflow_once else {}),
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
    parser.add_argument("--recover-once", action="store_true",
                        help="opt-in private catch-up and at most one new official wire per run")
    parser.add_argument("--repair-gap-once", action="store_true",
                        help="opt-in one affected-symbol REST bootstrap after a sequence gap")
    parser.add_argument("--repair-transient-rest-once", action="store_true",
                        help="opt-in one shared gap/REST repair ticket on the same official wire")
    parser.add_argument("--repair-snapshot-coverage-once", action="store_true",
                        help="opt-in shared repair ticket after safe snapshot coverage fencing")
    parser.add_argument("--fast-first-rest", action="store_true",
                        help="experiment: 7s setup on the first per-symbol attempt only")
    parser.add_argument("--repair-subscription-overflow-once", action="store_true",
                        help="experiment: isolate one overloaded symbol and REST-rebootstrap once on the same wire")
    parser.add_argument("--immediate-confirmed-close", action="store_true",
                        help="experiment: skip the one-second pause only after a fenced, previously live close")
    parser.add_argument("--paired-rest-probe", action="store_true",
                        help="opt-in curl multi bootstrap after both first Spot events")
    parser.add_argument("--overlap-snapshot-setup", action="store_true",
                        help="opt-in start the first bounded official REST snapshot alongside WSS setup")
    a = parser.parse_args()
    if a.receipt.exists():
        parser.error("receipt must not already exist")
    try:
        result = asyncio.run(attributed_run(a.symbols, a.hold_seconds, a.disconnect_seconds,
                                            depth=a.snapshot_depth, deadline_policy=a.rest_deadline,
                                            recover_once=a.recover_once, repair_gap_once=a.repair_gap_once,
                                            repair_rest_once=a.repair_transient_rest_once,
                                            repair_coverage_once=a.repair_snapshot_coverage_once,
                                            fast_first_rest=a.fast_first_rest,
                                            paired_snapshot=a.paired_rest_probe,
                                            immediate_confirmed_close=a.immediate_confirmed_close,
                                            repair_overflow_once=a.repair_subscription_overflow_once,
                                            overlap_snapshot_setup=a.overlap_snapshot_setup))
    except ValueError as exc:
        parser.error(str(exc))
    data = json.dumps(result, indent=2)
    with a.receipt.open("x", encoding="utf-8") as output:
        output.write(data+"\n")
    print(data)
    return not result["all_sessions_passed"]


if __name__ == "__main__":
    raise SystemExit(main())
