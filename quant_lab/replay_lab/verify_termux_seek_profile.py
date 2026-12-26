"""Independently recompute the owner-provided, opt-in Stage 29 seek profile."""
from hashlib import sha256
import json
from pathlib import Path
from statistics import mean

MANIFEST = "4b65be894a5ec31dd880eeedce2e56cc599a738c10f89bf6d5d4bce995d9b05e"
TREE = "886dcfef16af76e3808e656e2e14a5ce671af5ef"
PROJECTION = "671b0c218dba635281ff98ef28f7d20de25678ca82b53d5779f595f43543975f"
ORDINALS = (155, 156, 157, 158, 181, 187, 188, 223, 401, 870, 1250, 1740,
            2230, 2750, 3250, 3780, 4150)
PHASES = (
    "object_graph_construct_and_bind", "step_including_output", "GC", "inflate",
    "plain_c_decode", "disk_read", "hmac", "copy_output",
)


def _check(condition, label):
    if not condition:
        raise ValueError("unexpected seek profile " + label)


def _unique(items):
    result = {}
    for key, value in items:
        _check(key not in result, "duplicate key")
        result[key] = value
    return result


def _int(value, lower=0):
    return type(value) is int and lower <= value <= (1 << 63) - 1


def verify(raw, expected_sha256):
    """Check a pinned receipt, not device attestation or a release benchmark."""
    digest = sha256(raw).hexdigest()
    _check(len(raw) <= 512 << 10 and digest == expected_sha256, "file identity")
    doc = json.loads(raw, object_pairs_hook=_unique)
    _check(doc["schema"] == 1 and doc["case"] == "seek-profile"
           and doc["deck_manifest_sha256"] == MANIFEST and doc["git_tree"] == TREE
           and doc["not_release_or_device_attestation"] is True, "source or scope")
    platform = doc["platform"]
    _check(platform["execution"] == "termux_arm64_device"
           and platform["abi"] == "arm64-v8a" and platform["machine"] == "aarch64"
           and _int(platform["android_api"], 24)
           and platform["page_bytes"] in (4096, 16384), "device scope")
    _check(_int(doc["peak_rss_kib"], 1), "RSS")
    r = doc["result"]
    _check(r["index_anchors"] == 638 and r["index_unchanged"] is True
           and r["matched_projection_sha256"] == PROJECTION
           and tuple(r["selected_ordinals"]) == ORDINALS
           and len(r["rows"]) == r["matched"] == 68, "coverage")
    indexed, detailed, slots = [], [], {}
    identity = ((arm, ordinal) for arm in range(1, 5) for ordinal in ORDINALS)
    for row, (arm, ordinal) in zip(r["rows"], identity, strict=True):
        is_profiled = arm in (2, 3)
        _check((row["arm"], row["ordinal"]) == (arm, ordinal)
               and row["profiled"] is is_profiled, "arm order")
        tier = row["tier"]
        signature = tier, row["processed_bars"], row["plain_c_calls"]
        _check((tier, signature[2]) in (("active", 0), ("disk", 1))
               and _int(signature[1]) and signature[1] <= 17
               and slots.setdefault(ordinal, signature) == signature, "path")
        _check(all(_int(row[k]) for k in ("thread_cpu_ns", "off_cpu_ns"))
               and _int(row["wall_ns"], 1)
               and (row["scheduler_runqueue_ns"] is None
                    or _int(row["scheduler_runqueue_ns"])), "clocks")
        _check(row["off_cpu_ns"] == max(0, row["wall_ns"] - row["thread_cpu_ns"]),
               "off-CPU accounting")
        _check(("exclusive_phases" in row) == is_profiled, "instrumentation")
        if is_profiled:
            phases = row["exclusive_phases"]
            for clock in ("wall_ns", "thread_cpu_ns"):
                # Nanosecond bookkeeping can produce a negative exclusive
                # remainder after subtracting independently read clocks.
                _check(all(_int(p[clock], -(1 << 63)) and _int(p["calls"], 1)
                           for p in phases.values())
                       and sum(p[clock] for p in phases.values())
                       + row["unattributed_" + clock] == row[clock], "phase accounting")
        if tier == "disk":
            indexed.append(row)
            if is_profiled:
                detailed.append(row)
    _check(len(indexed) == 64 and len(detailed) == 32, "indexed coverage")

    def value(row, name, clock):
        phases = row["exclusive_phases"]
        if name == "GC":
            return sum(v[clock] for k, v in phases.items() if k.startswith("gc_gen_"))
        return phases.get(name, {}).get(clock, 0)

    wait = [r["scheduler_runqueue_ns"] for r in indexed if r["scheduler_runqueue_ns"] is not None]
    return {
        "receipt_sha256": digest,
        "matched_sample": len(doc["result"]["rows"]),
        "anchors": 638,
        "indexed_sample": len(indexed),
        "profiled_indexed_sample": len(detailed),
        "platform": platform,
        "peak_rss_kib": doc["peak_rss_kib"],
        "indexed_cpu_fraction": sum(r["thread_cpu_ns"] for r in indexed) / sum(r["wall_ns"] for r in indexed),
        "mean_indexed_runqueue_ms_when_available": mean(wait) / 1e6 if wait else None,
        "phase_means": {name: {
            "wall_ms": mean(value(r, name, "wall_ns") for r in detailed) / 1e6,
            "cpu_ms": mean(value(r, name, "thread_cpu_ns") for r in detailed) / 1e6,
            "share_wall": sum(value(r, name, "wall_ns") for r in detailed) / sum(r["wall_ns"] for r in detailed),
        } for name in PHASES},
        "gen2_wall_ms": [value(r, "gc_gen_2", "wall_ns") / 1e6 for r in detailed
                         if "gc_gen_2" in r["exclusive_phases"]],
        "not_release_or_device_attestation": True,
    }


def main():
    from argparse import ArgumentParser
    p = ArgumentParser(description=__doc__)
    p.add_argument("receipt", type=Path)
    p.add_argument("--sha256", required=True)
    args = p.parse_args()
    with args.receipt.open("rb") as f:
        print(json.dumps(verify(f.read((512 << 10) + 1), args.sha256), indent=2))


if __name__ == "__main__":
    main()
