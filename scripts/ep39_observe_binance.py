"""Bounded BTCUSDT public diagnostic. Requires optional websockets. Never stores raw data."""
import asyncio
from collections import Counter
import json
from pathlib import Path
import sys
import time
from urllib.request import HTTPRedirectHandler, build_opener

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"quant_lab"))
from spot_feed import SpotDepthGate


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def now():
    return time.time_ns()//1_000_000


def snapshot():
    with build_opener(NoRedirect).open(
            "https://data-api.binance.vision/api/v3/depth?symbol=BTCUSDT&limit=1000",
            timeout=12) as response:
        data = response.read(256001)
        if len(data)>256000:
            raise ValueError("oversized snapshot")
        return json.loads(data), now()


def admit(gate, gen, events, observed):
    stats = Counter()
    for event, received in events:
        status = gate.update(gen, event, received_at_ms=received)
        stats[status] += 1
        if status not in ("old_update","duplicate","applied"):
            return None, stats
    if not gate.release_bootstrap(gen, now_ms=observed):
        return None, stats
    if not gate.sample_liquidity(now_ms=observed):
        return None, stats
    frame = gate.depth(now_ms=observed, levels=20)
    q = frame["quote"]
    return dict(sequence=q.sequence, event=q.event_at_ms, received=q.observed_at_ms,
                available=observed, complete=frame["complete"]), stats


async def next_event(queue, reader, timeout=4):
    """Give reader termination priority over queued or simultaneously arriving data."""
    pending = asyncio.create_task(queue.get())
    try:
        await asyncio.wait((reader, pending), timeout=timeout,
                           return_when=asyncio.FIRST_COMPLETED)
        if reader.done():
            reader.result()
            raise ConnectionError()
        if not pending.done():
            raise TimeoutError()
        return pending.result()
    finally:
        pending.cancel()
        await asyncio.gather(pending, return_exceptions=True)


async def observe(gate):
    from websockets.asyncio.client import connect
    gen = gate.begin(hold_publication=True)
    rows, counts = [], Counter()
    report = dict(start=now(), frames=rows, qualified=False, counts=counts)
    try:
        async with asyncio.timeout(40):
            async with connect("wss://data-stream.binance.vision/ws/btcusdt@depth",
                               open_timeout=10,close_timeout=2,compression=None,
                               max_size=256000,max_queue=32) as stream:
                # Buffer on the socket reader while REST is pending.
                queue = asyncio.Queue(maxsize=64)
                async def pump():
                    async for message in stream:
                        received = now()
                        queue.put_nowait((json.loads(message),received))
                task = asyncio.create_task(pump())
                try:
                    report["requested"] = now()
                    data, received = await asyncio.to_thread(snapshot)
                    report["snapshot_received"] = received
                    if not gate.snapshot(gen,data,received_at_ms=received):
                        report["reason"] = gate.reason
                        return report
                    until = time.monotonic()+20
                    while time.monotonic()<until:
                        events = [await next_event(queue, task)]
                        if task.done():
                            task.result()
                            raise ConnectionError()
                        while not queue.empty():
                            events.append(queue.get_nowait())
                        row, stats = admit(gate,gen,events,now())
                        counts.update(stats)
                        if row:
                            rows.append(row)
                        if gen != gate.generation:
                            report["reason"] = gate.reason
                            return report
                    # Duplicate traffic must not keep an old final sample qualified.
                    checked = now()
                    latest = gate.quote(now_ms=checked)
                    report["checked"] = checked
                    report["qualified"] = (len(rows)>=10
                        and latest is not None and latest.sequence == rows[-1]["sequence"]
                        and 0 <= checked - rows[-1]["available"] < 4000 and rows[-1]["available"]-rows[0]["available"]>=15000
                        and all(r["complete"] for r in rows)
                        and all(0<=b["available"]-a["available"]<4000 for a,b in zip(rows,rows[1:])))
                    report["reason"] = "complete" if report["qualified"] else "insufficient"
                finally:
                    task.cancel()
                    await asyncio.gather(task,return_exceptions=True)
    except Exception as e:
        report["qualified"] = False
        report["reason"]=type(e).__name__
    finally:
        gate.disconnect()
        report["end"]=now()
    return report


def reconnect_summary(first, second):
    """A new sequence must not conceal overlapping capture clocks."""
    if not all(r["qualified"] and r["frames"] for r in (first, second)):
        return dict(qualified=False, reason="incomplete_window")
    a, b = first["frames"][-1], second["frames"][0]
    if not a["available"] <= first["checked"] <= first["end"] <= second["start"] <= b["available"]:
        return dict(qualified=False, reason="clock_discontinuity")
    if b["sequence"] <= a["sequence"]:
        return dict(qualified=False, reason="sequence_not_advanced")
    return dict(qualified=True, reason="fresh_reconnect",
                observation_gap_ms=b["available"] - a["available"])


async def main():
    gate = SpotDepthGate("BTCUSDT")
    reports=[await observe(gate),await observe(gate)]
    print(json.dumps(dict(source="binance_spot_diff_depth", windows=reports,
        **reconnect_summary(*reports)),indent=2))


if __name__=="__main__":
    asyncio.run(main())
