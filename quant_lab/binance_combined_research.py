"""Opt-in Binance Spot combined-stream audit. Public diagnostics; no production wiring."""

import argparse
import asyncio
from contextlib import asynccontextmanager
from datetime import datetime, timezone
import json
from pathlib import Path
from urllib.error import HTTPError

from binance_live_smoke import MAX_BYTES, issue, ms_now, rest_public
from binance_stability import (WireDepth, _bounded_sequence, _provider_restriction,
                               probe_parameters, session, summarize)
from spot_feed import SpotDepthGate, validate_symbol

_QUEUE_CAP = 32
_QUEUE_BYTES = 2*1024*1024
_SYMBOL_OVERFLOW = object()


class CombinedProtocolError(ValueError):
    """Unexpected envelope; do not guess the symbol or retry this feed."""


class CombinedServerShutdown(ConnectionError):
    """Provider announced shutdown; the shared wire is no longer usable."""


class CombinedBackpressure(RuntimeError):
    """A consumer queue overflowed; a gap-free book is no longer established."""


def subscription_names(symbols):
    symbols = tuple(validate_symbol(symbol) for symbol in symbols)
    if not 1 <= len(symbols) <= 2 or len(set(symbols)) != len(symbols):
        raise ValueError("require one or two distinct explicit Spot symbols")
    return {f"{symbol.lower()}@depth@100ms": symbol for symbol in symbols}


def websocket_combined(symbols, *, connection_factory=None):
    import websockets
    names = subscription_names(symbols)
    url = "wss://data-stream.binance.vision/stream?streams=" + "/".join(names)
    factory = {} if connection_factory is None else {"create_connection": connection_factory}
    return websockets.connect(url, open_timeout=23, close_timeout=1, max_size=MAX_BYTES,
                              max_queue=16, **factory)


def _strict_keys(pairs):
    values = dict(pairs)
    if len(values) != len(pairs):
        raise ValueError("duplicate JSON key")
    return values


def decode_frame(raw, names):
    try:
        # The websocket client also enforces this limit on reassembled frames.
        if type(raw) not in (str, bytes) or len(raw) > MAX_BYTES:
            raise ValueError("invalid frame size or type")
        wrapper = json.loads(raw, object_pairs_hook=_strict_keys)
        if type(wrapper) is not dict or set(wrapper) != {"stream", "data"}:
            raise ValueError("unexpected wrapper keys")
        data = wrapper["data"]
        if (wrapper["stream"] == "!serverShutdown" and type(data) is dict
                and data.get("e") == "serverShutdown" and type(data.get("E")) is int
                and type(data.get("T")) is int and 0 <= data["E"] <= data["T"] <= 2**63-1):
            raise CombinedServerShutdown("provider announced combined stream shutdown")
        if type(data) is not dict or data.get("e") != "depthUpdate" or "pu" in data:
            raise ValueError("not a Spot depth event")
        symbol = names[wrapper["stream"]]
        if data.get("s") != symbol:
            raise ValueError("envelope and payload symbol disagree")
        return symbol, data
    except (KeyError, TypeError, ValueError, RecursionError) as exc:
        # Do not put symbols or incoming payload fragments in diagnostics.
        raise CombinedProtocolError("invalid combined Binance Spot depth frame") from exc


class _Subscription:
    def __init__(self):
        self.pending = asyncio.Queue(maxsize=_QUEUE_CAP)
        self.active = True
        self.high_water = 0
        self.bytes_pending = 0
        self.high_water_bytes = 0
        self.retired_frames = self.retired_bytes = 0
        self.overflow_fence = None
        self.highest_received_sequence = None

    def enqueue(self, frame, timestamp):
        if self.bytes_pending + frame.size_bytes > _QUEUE_BYTES:
            raise CombinedBackpressure("combined subscription byte limit")
        try:
            self.pending.put_nowait((frame, timestamp))
        except asyncio.QueueFull as exc:
            raise CombinedBackpressure("combined subscription queue full") from exc
        self.bytes_pending += frame.size_bytes
        self.high_water = max(self.high_water, self.pending.qsize())
        self.high_water_bytes = max(self.high_water_bytes, self.bytes_pending)

    async def recv_timestamped(self):
        item = await self.pending.get()
        self.pending.task_done()  # this queue owns delivery, not downstream processing
        if item is _SYMBOL_OVERFLOW:
            raise CombinedBackpressure("combined symbol isolated after overflow")
        frame, timestamp = item
        self.bytes_pending -= frame.size_bytes
        return frame, timestamp

    def discard_pending(self):
        frames, size = 0, self.bytes_pending
        while not self.pending.empty():
            item = self.pending.get_nowait()
            self.pending.task_done()
            frames += item is not _SYMBOL_OVERFLOW
        self.bytes_pending = 0
        return frames, size

    def retire(self):
        # Called without an await by the sole consumer. The pump observes
        # inactive before its next enqueue; a healthy peer is unaffected.
        self.active = False
        frames, size = self.discard_pending()
        self.retired_frames += frames
        self.retired_bytes += size

    def observe_sequence(self, data):
        # Cover even the events already buffered by a canceled REST task.
        # Do not assume the last received interval is the highest one.
        first, last = _bounded_sequence(data.get("U")), _bounded_sequence(data.get("u"))
        if first > last:
            raise CombinedProtocolError("invalid depth interval in overflow repair")
        previous = self.highest_received_sequence
        self.highest_received_sequence = last if previous is None else max(previous, last)

    def fenced_drop(self, data):
        # A skipped event cannot safely be patched onto a live book.
        self.observe_sequence(data)
        self.overflow_fence["snapshot_floor"] = self.highest_received_sequence
        self.overflow_fence["discarded_wire_diffs"] += 1

    def isolate_overflow(self, *, offset_ms):
        self.overflow_fence = {
            "offset_ms": offset_ms, "snapshot_floor": self.highest_received_sequence,
            "discarded_wire_diffs": self.pending.qsize() + 1,
        }
        self.retire()
        # Wake a pending REST buffer reader or live consumer immediately.
        # An old REST completion still cannot apply to the revoked generation.
        self.pending.put_nowait(_SYMBOL_OVERFLOW)

    def take_overflow_fence(self):
        fence, self.overflow_fence = self.overflow_fence, None
        if fence is not None:
            self.discard_pending()
        return fence

    @asynccontextmanager
    async def connect(self):
        yield self


def _rest_repair_trigger(result):
    """Only exhausted transient snapshot attempts merit a new bootstrap."""
    return (result.get("status") == "transport_or_gate_blocked"
            and result.get("phase") == "rest_snapshot"
            and len(result.get("snapshot_attempts", ())) == 2
            and all(attempt["status"] == "failed" for attempt in result["snapshot_attempts"])
            and (result["error"]["error"] in (
                "timeout", "ConnectionError", "ConnectionResetError", "ConnectionRefusedError",
                "BrokenPipeError", "SnapshotBehindStream",
            ) or (result["error"]["error"] == "http_error"
                  and result["error"].get("status") in (408, 500, 502, 503, 504))))


async def combined_hold(gates, seconds, *, connect, snapshot, blocked, clock=ms_now, catch_up=False,
                        take_symbol_repair=None, repair_rest=False, repair_coverage=False,
                        repair_overflow=False):
    """Each symbol has its own REST bootstrap/book/sequence gate over one wire.

    A sequence gap revokes that symbol. Opt-in repair can bootstrap a new
    generation on the same uninterrupted and bounded wire. Failure of the
    shared wire or a provider restriction revokes every quote synchronously.
    Never silently drop frames or switch routes on failure.
    """
    names = subscription_names(gates)
    pipes = {symbol: _Subscription() for symbol in gates}
    seen = {symbol: 0 for symbol in gates}
    phase, failure, restricted = "ws_handshake", None, False
    results = {}
    started = asyncio.get_running_loop().time()
    opened = None
    wire_failure_fence = None
    overflow_receipts = {s: [] for s in gates}
    initial_watermarks = {s: g.last_published_sequence for s, g in gates.items()}

    def revoke_all():
        for gate in gates.values():
            if gate.reason != "disconnected":
                gate.disconnect()

    async def pump_frames(wire):
        while True:
            raw = await wire.recv()
            got = clock()
            symbol, data = decode_frame(raw, names)
            seen[symbol] += 1
            pipe = pipes[symbol]
            if not pipe.active:
                if pipe.overflow_fence is not None:
                    pipe.fenced_drop(data)
                # An ignored-symbol burst must not starve healthy consumers.
                await asyncio.sleep(0)
                continue
            size = len(raw.encode("utf-8")) if type(raw) is str else len(raw)
            if repair_overflow:
                pipe.observe_sequence(data)
            try:
                pipe.enqueue(WireDepth(data, size), got)
            except CombinedBackpressure:
                if not repair_overflow or not any(
                        p.active for s, p in pipes.items() if s != symbol):
                    raise
                gate = gates[symbol]
                # The shared reader is still valid. Fence only this symbol
                # synchronously, before yielding to any old snapshot/diff.
                gate.disconnect("symbol_queue_overflow")
                pipe.isolate_overflow(offset_ms=round(
                    (asyncio.get_running_loop().time() - started) * 1000, 3))
            # recv() may have an already-buffered frame and not suspend. Keep
            # the consumer scheduling fair even during a burst.
            await asyncio.sleep(0)

    async def pump(wire):
        nonlocal wire_failure_fence
        try:
            await pump_frames(wire)
        except Exception as exc:
            # There may be buffered receives ready in the same event-loop
            # turn. Neither they nor a new repair generation may publish
            # after we observe a terminal shared receive/protocol error.
            revoke_all()
            # Keep only the close code; reason strings may contain
            # unrelated/private transport text.
            def close_code(direction):
                code = getattr(getattr(exc, direction, None), "code", None)
                return int(code) if isinstance(code, int) and 1000 <= code <= 4999 else None
            wire_failure_fence = {
                "remote_close_code": close_code("rcvd"),
                "local_close_code": close_code("sent"),
                "offset_ms": round((asyncio.get_running_loop().time() - started) * 1000, 3),
                "watermarks": {s: g.last_published_sequence for s, g in gates.items()},
                "published_this_wire": {
                    s: g.last_published_sequence is not None
                    and g.last_published_sequence != initial_watermarks[s]
                    for s, g in gates.items()},
                "all_quotes_revoked": all(g.quote(now_ms=clock()) is None for g in gates.values()),
            }
            raise

    async def one(symbol):
        pipe = pipes[symbol]
        gate = gates[symbol]
        options = {"catch_up": True} if catch_up else {}

        async def consume(**overrides):
            return await session(gate, seconds, connect=pipe.connect,
                                 snapshot=lambda: snapshot(symbol), **(options | overrides))

        try:
            result = await consume()
            results[symbol] = result
            if result.get("provider_restriction_observed"):
                blocked.set()
            overflow = pipe.take_overflow_fence()
            if overflow is not None:
                overflow_receipts[symbol].append(overflow | {"rebootstrap_started": False})
            gap = result["status"] == "sequence_gap"
            rest_repair = (repair_rest and _rest_repair_trigger(result)
                           and any(p.active for s, p in pipes.items() if s != symbol))
            coverage = (repair_coverage and result["status"] == "invalid_or_exhausted_book"
                        and result.get("gate_detail") == "outside_snapshot_coverage")
            if (take_symbol_repair is not None
                    and (gap or rest_repair or coverage or (overflow is not None
                         and result["status"] != "verified_hold"))
                    and wire_failure_fence is None and not blocked.is_set()
                    and not result["quote_safety_violations"]
                    and not result["nonmonotonic_accepted_sequence"]
                    and result["no_quote_after_disconnect"] and take_symbol_repair()):
                # Don't publish during repair or trust the first frame after
                # the gap in isolation. Require the new snapshot to cover
                # the rejected update as well as the prior publication.
                # REST failure may occur before any accepted diff. Discard
                # queued pre-failure frames for that symbol only, then use a
                # later live frame as the official snapshot/bridge floor.
                # With no await, the pump cannot race this queue generation.
                if rest_repair:
                    pipe.discard_pending()
                floor = result.get("failed_diff_sequence")
                if overflow is not None:
                    floor = overflow["snapshot_floor"] if floor is None else max(
                        floor, overflow["snapshot_floor"])
                    overflow_receipts[symbol][-1]["rebootstrap_started"] = True
                    pipe.active = True
                repair_started = asyncio.get_running_loop().time()
                repaired = await consume(catch_up=True, repair_floor=floor)
                if overflow is not None and repaired.get("bootstrap_ms") is not None:
                    overflow_receipts[symbol][-1]["fence_to_fresh_quote_ms"] = round(
                        (repair_started-started)*1000 - overflow["offset_ms"]
                        + repaired["bootstrap_ms"], 3)
                results[symbol] = repaired | {"same_wire_repair": {
                    "first": result, "elapsed_ms": round(repaired["elapsed_seconds"] * 1000, 3),
                    "no_quote_before_repair": True,
                    **({"trigger": "exhausted_transient_rest_bootstrap"} if rest_repair else {}),
                    **({"trigger": "outside_snapshot_coverage"} if coverage else {}),
                    **({"trigger": "isolated_subscription_overflow"} if overflow is not None else {}),
                }}
                if repaired.get("provider_restriction_observed"):
                    blocked.set()
        finally:
            overflow = pipe.take_overflow_fence()
            if overflow is not None:
                overflow_receipts[symbol].append(overflow | {"rebootstrap_started": False})
            pipe.retire()

    try:
        async with connect() as wire:
            opened = asyncio.get_running_loop().time()
            phase = "stream_processing"
            if blocked.is_set():
                raise RuntimeError("shared route restricted before WebSocket consumers")
            receiver = asyncio.create_task(pump(wire))
            restriction = asyncio.create_task(blocked.wait())
            consumers = asyncio.gather(*(one(symbol) for symbol in gates))
            try:
                await asyncio.wait({receiver, restriction, consumers},
                                   return_when=asyncio.FIRST_COMPLETED)
                if receiver.done():
                    receiver.result()
                elif consumers.done():
                    consumers.result()
            finally:
                # Before a blocking WebSocket exit or cancellation of child
                # tasks. A REST worker thread cannot re-open the gates.
                revoke_all()
                for task in (receiver, restriction, consumers):
                    if not task.done():
                        task.cancel()
                await asyncio.gather(receiver, restriction, consumers, return_exceptions=True)
    except Exception as exc:
        failure = issue(exc)
        restricted = _provider_restriction(exc)
        if restricted:
            blocked.set()
    finally:
        revoke_all()

    elapsed = (asyncio.get_running_loop().time() - started) * 1000
    open_ms = None if opened is None else round((opened-started)*1000, 3)
    for report in results.values():
        if "same_wire_repair" in report:
            # Repair generation bootstrap time starts later; do not present
            # it as time measured since the wire opened.
            continue
        # Identify the in-process wrapper handshake separately so reports
        # cannot make a slow shared WebSocket look like a fast bootstrap.
        if report.get("bootstrap_ms") is not None:
            report["whole_wire_bootstrap_ms"] = round(open_ms + report["bootstrap_ms"], 3)
    receipt = {
        "status": "blocked" if failure is not None or blocked.is_set() else "finished",
        "phase": phase, "elapsed_ms": round(elapsed, 3),
        "websocket_open_ms": open_ms,
        "wire_diffs": seen, "queue_high_water": {s: p.high_water for s, p in pipes.items()},
        "queue_high_water_bytes": {s: p.high_water_bytes for s, p in pipes.items()},
        "retired_queue": {s: {"frames": p.retired_frames, "bytes": p.retired_bytes}
                          for s, p in pipes.items()},
        "no_quotes_after_disconnect": {s: g.quote(now_ms=clock()) is None for s, g in gates.items()},
        "symbols": results,
    }
    if repair_overflow:
        receipt["isolated_subscription_overflow"] = overflow_receipts
    if failure is not None:
        receipt["error"] = failure
    if wire_failure_fence is not None:
        receipt["wire_failure_fence"] = wire_failure_fence
    if restricted or blocked.is_set():
        receipt["provider_restriction_observed"] = True
    return receipt


async def combined_run(symbols, holds, blackout, *, depth=1000, connect=None, snapshot=None):
    symbols = probe_parameters(symbols, holds, blackout, depth)
    started = datetime.now(timezone.utc)
    gates = {symbol: SpotDepthGate(symbol) for symbol in symbols}
    blocked = asyncio.Event()
    if connect is None:
        connect = lambda: websocket_combined(symbols)
    if snapshot is None:
        async def snapshot(symbol):
            if blocked.is_set():
                raise RuntimeError("provider restriction shared across symbols")
            try:
                return await asyncio.to_thread(rest_public, 11, symbol=symbol, depth_limit=depth)
            except HTTPError as exc:
                if _provider_restriction(exc):
                    blocked.set()
                raise

    runs, offline = [], None
    for i, duration in enumerate(holds):
        if blocked.is_set():
            break
        if i:
            before = asyncio.get_running_loop().time()
            await asyncio.sleep(blackout)
            offline = {
                "requested_seconds": blackout,
                "actual_seconds": round(asyncio.get_running_loop().time()-before, 3),
                "no_quote_by_symbol": {s: g.quote(now_ms=ms_now()) is None for s, g in gates.items()},
            }
        runs.append(await combined_hold(gates, duration, connect=connect, snapshot=snapshot,
                                        blocked=blocked))
    audit = {}
    for symbol in gates:
        sessions = [run["symbols"][symbol] for run in runs if symbol in run["symbols"]]
        scope = summarize(sessions, blackout_quote_blocked=offline and
                          offline["no_quote_by_symbol"][symbol])
        pass_all = (len(sessions) == len(holds) and scope["all_sessions_passed"]
                    and all(run["status"] == "finished" and
                            run["no_quotes_after_disconnect"][symbol] for run in runs))
        audit[symbol] = scope | {"all_sessions_passed": pass_all,
                                 "reconnect_verified": None if len(holds) == 1 else
                                     bool(pass_all and scope["reconnect_verified"]),
                                 "completed_receipts": len(sessions)}
    return {
        "scope": "opt_in_public_read_only_combined_spot", "live_trading": False,
        "started_utc": started.isoformat(), "finished_utc": datetime.now(timezone.utc).isoformat(),
        "snapshot_depth_limit": depth, "planned_holds": list(holds), "shared_wire_holds": runs,
        "forced_blackout": offline, "audit": audit,
        "all_sessions_passed": all(a["all_sessions_passed"] for a in audit.values()),
        "provider_restriction_observed": blocked.is_set(),
    }


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("receipt", type=Path)
    p.add_argument("--symbols", nargs="+", default=["BTCUSDT", "ETHUSDT"])
    p.add_argument("--hold-seconds", type=int, nargs="+", default=[70, 70])
    p.add_argument("--disconnect-seconds", type=int, default=10)
    p.add_argument("--snapshot-depth", type=int, choices=(100, 500, 1000), default=1000)
    a = p.parse_args()
    if a.receipt.exists():
        p.error("receipt must not already exist")
    try:
        probe_parameters(a.symbols, a.hold_seconds, a.disconnect_seconds, a.snapshot_depth)
    except ValueError as exc:
        p.error(str(exc))
    report = asyncio.run(combined_run(a.symbols, a.hold_seconds, a.disconnect_seconds,
                                       depth=a.snapshot_depth))
    data = json.dumps(report, indent=2)
    with a.receipt.open("x", encoding="utf-8") as out:
        out.write(data + "\n")
    print(data)
    return not report["all_sessions_passed"]


if __name__ == "__main__":
    raise SystemExit(main())
