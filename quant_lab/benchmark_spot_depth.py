"""CPU-only public-book gate benchmark with deterministic synthetic depth."""
import argparse
from hashlib import sha256
import json
import random
import resource
import time

from spot_feed import SpotDepthGate


def run(levels=1000, events=20000):
    gate = SpotDepthGate("BTCUSDT")
    gen = gate.begin()
    start_at = 1000
    if not gate.snapshot(gen, {
        "lastUpdateId":0,
        "bids":[[str(i),"1"] for i in range(1000,1000+levels)],
        "asks":[[str(i),"1"] for i in range(4000,4000+levels)],
    }, received_at_ms=start_at):
        raise AssertionError("snapshot")
    rng = random.Random(20261210)
    payloads=[]
    for seq in range(1,events+1):
        bids = [[str(1001+rng.randrange(levels-1)), str(rng.randrange(3))]]
        asks = [[str(4000+rng.randrange(levels-1)), str(rng.randrange(3))]]
        payloads.append({"e":"depthUpdate","s":"BTCUSDT","U":seq,"u":seq,"E":start_at+seq,
                         "b":bids, "a":asks})
    h=sha256()
    cpu = time.process_time_ns()
    wall = time.perf_counter_ns()
    for p in payloads:
        if gate.update(gen,p,received_at_ms=p["E"]) != "applied":
            raise AssertionError(gate.reason)
        q=gate.quote(now_ms=p["E"])
        h.update(f"{q.sequence}:{q.bid}:{q.ask}\n".encode())
    wall = (time.perf_counter_ns()-wall)/1e9
    cpu = (time.process_time_ns()-cpu)/1e9
    return {"events":events,"snapshot_depth":levels,"output_sha256":h.hexdigest(),
            "wall_seconds":round(wall,6),"cpu_seconds":round(cpu,6),
            "peak_rss_kib_linux":resource.getrusage(resource.RUSAGE_SELF).ru_maxrss}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--events",type=int,default=20000)
    p.add_argument("--levels",type=int,default=1000)
    a=p.parse_args()
    if not 10<=a.events<=200000 or not 2<=a.levels<=1000:
        p.error("events: 10–200,000; snapshot levels per side: 2–1,000")
    print(json.dumps(run(a.levels,a.events),sort_keys=True))


if __name__ == "__main__":
    main()
