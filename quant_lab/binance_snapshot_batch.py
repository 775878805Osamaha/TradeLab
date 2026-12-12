"""Opt-in two-symbol Binance REST bootstrap on one curl multi handle."""

import asyncio
import json
from pathlib import Path
import re
import tempfile
from time import monotonic
from urllib.error import HTTPError

# Avoid import cycle: this module receives the existing receipt and limit helpers.
class SnapshotBatch:
    """Rendezvous first requests only; retry and publication remain in the gate.

    Each caller has already witnessed its own first depth event. Neither a
    missing peer nor same-wire repair can initiate a speculative REST request.
    The default curl multi strategy waits for multiplexing when available; a
    second connection remains possible and is reported, never assumed reused.
    """

    def __init__(self, symbols, single, pair, *, wait_seconds=.080):
        self.symbols = frozenset(symbols)
        self.single, self.pair = single, pair
        self.wait_seconds = wait_seconds
        self.first = {}
        self.task = None

    async def get(self, symbol):
        if symbol not in self.symbols:
            raise ValueError("unknown REST snapshot symbol")
        if len(self.symbols) != 2 or symbol in self.first:
            return await self.single(symbol)
        ready = asyncio.get_running_loop().create_future()
        self.first[symbol] = ready
        if len(self.first) == 2:
            if any(request.done() for request in self.first.values()):
                ready.cancel()
                return await self.single(symbol)
            self.task = asyncio.create_task(self._batch())
            for request in self.first.values():
                request.set_result(self.task)
        try:
            # A missing/silent peer never makes the other symbol wait for
            # its full first-frame deadline. Do not reset a waiting symbol.
            async with asyncio.timeout(self.wait_seconds):
                task = await ready
        except TimeoutError:
            if self.task is None:
                return await self.single(symbol)
            # Both timers can fire in the loop turn where the peer joins.
            # Once a batch owns this first attempt, never issue a duplicate.
            task = self.task
        result = (await asyncio.shield(task))[symbol]
        if isinstance(result, Exception):
            raise result
        return result

    async def _batch(self):
        return await self.pair(tuple(sorted(self.symbols)))

    async def close(self):
        if self.task is not None:
            if not self.task.done():
                self.task.cancel()
            await asyncio.gather(self.task, return_exceptions=True)


# curl --trace-ids annotates each record with [transfer-connection]; keep
# transfer ID separate during redaction. Unknown spellings record no phase.
_ID = re.compile(rb"^(\d{2}:\d{2}:\d{2}\.\d{6} )\[(\d+)-(?:\d+|x)\] (.*)$")


def _trace_for_transfer(trace, index):
    return b"\n".join(m[1] + m[3] for line in trace.splitlines()
                      if (m := _ID.match(line)) and int(m[2]) == index)


async def paired_depth(symbols, depth, audit, *, runner, project, parse, validate,
                       ms_now, max_bytes, connect_seconds, total_seconds, policy):
    """Issue only the two exact official depth GETs with their original budgets."""
    if len(symbols) != 2 or len(set(symbols)) != 2:
        raise ValueError("expected two distinct Spot symbols")
    for symbol in symbols:
        validate((symbol,))
    if type(depth) is not int or depth not in (100, 500, 1000):
        raise ValueError("unsupported diagnostic depth")
    start = monotonic()
    unix_start = ms_now()
    with tempfile.TemporaryDirectory(prefix="tl-binance-paired-depth-") as work:
        args = ["curl", "-q", "--parallel", "--parallel-max", "2"]
        bodies, urls = [], []
        for i, symbol in enumerate(symbols):
            if i:
                args.append("--next")
            body = Path(work) / f"body-{i}"
            bodies.append(body)
            url = f"https://data-api.binance.vision/api/v3/depth?symbol={symbol}&limit={depth}"
            urls.append(url)
            args.extend(["--silent", "--show-error", "--verbose", "--trace-time", "--trace-ids", "--proto", "=https",
                         "--max-filesize", str(max_bytes), "--connect-timeout", str(connect_seconds),
                         "--max-time", str(total_seconds), "--output", str(body),
                         "--write-out", "%{json}\t%header{retry-after}\n", url])
        try:
            code, output, trace = await runner(args)
        except asyncio.CancelledError:
            for symbol in symbols:
                audit.append({"symbol": symbol, "started_utc_ms": unix_start,
                              "completed_utc_ms": ms_now(), "paired_transport": True,
                              "snapshot_body": "unverified", "cancelled": True,
                              "local_total_wall_ms": round((monotonic() - start) * 1000, 3)})
            raise
        by_transfer = {}
        for line in output.splitlines():
            raw, sep, retry = line.partition(b"\t")
            try:
                meta = json.loads(raw)
                idx = meta["urlnum"]
                if (type(idx) is not int or idx not in (0, 1) or idx in by_transfer or not sep
                        or type(meta["exitcode"]) is not int or meta["url_effective"] != urls[idx]):
                    raise ValueError()
            except (KeyError, TypeError, ValueError):
                # Can't disambiguate per-symbol outcomes. Fail both rather
                # than pair a receipt, error or data body with the wrong feed.
                by_transfer.clear()
                break
            by_transfer[idx] = (meta, raw + b"\n" + retry)
        results = {}
        batch_ms = round((monotonic() - start) * 1000, 3)
        for i, symbol in enumerate(symbols):
            row = {"symbol": symbol, "started_utc_ms": unix_start,
                   "deadline_policy": policy, "fast_first_setup": False,
                   "snapshot_body": "unverified", "paired_transport": True,
                   "configured_budget_ms": {"setup": connect_seconds * 1000,
                                            "total": total_seconds * 1000},
                   "paired_batch_wall_ms": batch_ms,
                   "completed_utc_ms": ms_now(), "local_total_wall_ms": batch_ms}
            try:
                if set(by_transfer) != {0, 1}:
                    raise ValueError("missing per-transfer curl receipt")
                meta, raw = by_transfer[i]
                row |= project(meta["exitcode"], raw, _trace_for_transfer(trace, i))
                row["batch_process_exit"] = code
                for k in ("conn_id", "num_connects"):
                    if type(meta.get(k)) is int and meta[k] >= 0:
                        row[k] = meta[k]
                if meta.get("http_version") in ("1", "1.1", "2", "3"):
                    row["http_version"] = meta["http_version"]
                if (meta["exitcode"] == 28 and row.get("num_connects") == 0
                        and "conn_id" not in row and not row["phase_events"]):
                    row["paired_transport_boundary"] = "deadline_without_connection_assignment_observed"
                results[symbol] = parse(row, bodies[i], symbol, depth, connect_seconds, total_seconds)
            except (OSError, HTTPError, ValueError) as exc:
                results[symbol] = exc
            finally:
                audit.append(row)
        return results
