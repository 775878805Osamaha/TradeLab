"""Attribute sampled Replay work on an authorized development dataset only.

This profiler verifies output against a frozen continuous oracle. It never
opens the holdout. Instrumented exclusive CPU and ordinary end-to-end wall
time are kept separate. The remainder is explicit, not assigned to AST.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
from resource import RUSAGE_SELF, getrusage
import sys
from time import perf_counter, process_time

from pine_replay_acceptance import load_ahv
from pine_replay_durable_acceptance import state_sha
from pine_replay_segment_acceptance import _layout
from pine_replay_session import PineReplaySession, ReplayFrame


_TAGS = {
    "pine_replay_checkpoint_segments": {
        "_read_at": "disk_read", "_mac": "authentication", "_inflate": "decompression",
        "_read_record": "authentication", "_manifest": "authentication",
    },
    "pine_replay_checkpoint_delta": {"restore_delta": "delta_apply"},
    "pine_replay_checkpoint_binary": {"decode_binary": "binary_decode"},
    "pine_replay_checkpoint_codec": {
        "decode_graph": "object_reconstruction", "read": "reference_binding",
        "extend_sequence": "object_reconstruction",
    },
    "pine_replay_checkpoint": {
        "_apply": "session_state_binding", "_restore_calculated": "mtf_restore",
    },
    "pine_runtime": {
        "evaluate": "ast_execution", "block": "ast_execution",
        "local_binding": "scope_binding", "observe_binding": "scope_binding",
        "ta_call": "ta_and_series_history", "request": "mtf_lookup",
        "invoke_drawing": "drawing_output", "invoke_table": "drawing_output",
        "invoke_method": "object_methods",
    },
    "pine_broker_snapshot": {"snapshot_broker_for_bar": "broker_state"},
    "pine_replay_session": {"_best": "checkpoint_selection", "seek": "replay_control_and_frame"},
}
_MODULE_TAGS = {
    "pine_strategy": "broker_state", "pine_margin": "broker_state",
    "pine_equity_sizing": "broker_state", "pine_price_orders": "broker_state",
    "pine_session_feed": "mtf_lookup", "pine_mtf": "mtf_lookup",
    "pine_drawings": "drawing_output", "pine_table_point": "drawing_output",
    "pine_ta_snapshot": "ta_and_series_history",
}
_CODE_NAME_CACHE = {}


def category(code):
    if code not in _CODE_NAME_CACHE:
        module = code.co_filename.rsplit("/", 1)[-1].removesuffix(".py")
        _CODE_NAME_CACHE[code] = _TAGS.get(module, {}).get(code.co_name, _MODULE_TAGS.get(module))
    return _CODE_NAME_CACHE[code]


def profile_call(call):
    stack = ["remainder"]
    accrued = Counter()
    at = process_time()

    def trace(frame, event, arg):
        nonlocal at
        now = process_time()
        active = stack[-1]
        accrued[active] += now-at
        if event == "call":
            parent = frame.f_back
            # A direct deepcopy from seek is the published frame copy, not
            # the checkpoint clone or TA snapshot. ReplayFrame.__init__ is
            # generated; identify its exact class and direct caller.
            constructor = frame.f_code.co_name == "__init__" and type(frame.f_locals.get("self")) is ReplayFrame
            copy_frame = (frame.f_code.co_name == "deepcopy"
                          and frame.f_code.co_filename.rsplit("/", 1)[-1] == "copy.py")
            final = (constructor or copy_frame) and parent is not None and parent.f_code is PineReplaySession.seek.__code__
            stack.append("final_frame_construction" if final else category(frame.f_code) or active)
        elif event == "return":
            stack.pop()
        # Python/C library calls inherit their current exclusive domain.
        at = process_time()

    try:
        sys.setprofile(trace)
        result = call()
    finally:
        sys.setprofile(None)
    return result, accrued


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ("fixtures", "extension", "source", "store", "oracle"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--sample-count", type=int, default=8)
    parser.add_argument("--no-instrument", action="store_true")
    args = parser.parse_args()
    bars, script, symbol, timeframe, pin = load_ahv(args.fixtures, args.extension, args.source)
    oracle=json.loads(args.oracle.read_text())
    if oracle["source_sha"] != pin or oracle["bars"] != len(bars):
        raise ValueError("unexpected oracle provenance/scope")
    pairs=[]
    with _layout(args.store,len(bars),"binary-delta") as store:
        def session():
            return PineReplaySession(bars,[script],symbol=symbol,timeframe=timeframe,
                                     checkpoint_store=store,max_checkpoints=0)
        normal=session()
        instrumented=None if args.no_instrument else session()
        anchors=set(store.candidates(normal._provenance_digest(None),len(bars)))
        if len(anchors)!=359:
            raise ValueError("expected all 359 approved stride-32 anchors")
        for target in oracle["targets"][:args.sample_count]:
            expected=oracle["expected"][str(target)]
            start, cpu=perf_counter(),process_time()
            frame=normal.seek(target)
            wall=perf_counter()-start
            cpu=process_time()-cpu
            if state_sha(normal,frame,script.key)!=expected:
                raise ValueError(f"ordinary output mismatch at {target}")
            row={"target":target,"processed":frame.processed_bars,"tier":normal.checkpoint_restore_status[0],
                 "wall_seconds":wall,"cpu_seconds":cpu,"output_sha256":expected}
            if instrumented is not None:
                at=process_time()
                prof, exclusive=profile_call(lambda:instrumented.seek(target))
                total=process_time()-at
                if state_sha(instrumented,prof,script.key)!=expected or prof!=frame:
                    raise ValueError(f"instrumentation changed output at {target}")
                exclusive["profiler_unassigned_overhead"] += max(0.0,total-sum(exclusive.values()))
                row["instrumented_cpu_seconds"]=total
                row["exclusive_profile_seconds"]=dict(exclusive)
                row["percent_of_instrumented_cpu"]={k:100*v/total for k,v in exclusive.items()}
            pairs.append(row)
    print(json.dumps({"peak_rss_kib":getrusage(RUSAGE_SELF).ru_maxrss,"samples":pairs},sort_keys=True))


if __name__=="__main__":
    main()
