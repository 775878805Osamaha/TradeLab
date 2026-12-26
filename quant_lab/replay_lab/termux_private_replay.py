"""Owner-only Stage27 causal AHV10 Replay witness. No APK, ADB or network."""
from __future__ import annotations

import argparse
from contextlib import contextmanager, ExitStack, nullcontext
import fcntl
from hashlib import sha256
import json
import importlib.util
import os
from pathlib import Path
import re
from resource import RUSAGE_SELF, getrusage
import shutil
import stat
import sys
import tempfile
from time import perf_counter, process_time
from types import SimpleNamespace
from zoneinfo import ZoneInfo, reset_tzpath

# -I intentionally excludes the working directory. The archive SHA is verified
# before extraction, and this exact sibling is the packaged runner helper.
def _load_runner_helper():
    global _android_info, _compile, _owner_directory, _publish
    _helper = Path(__file__).resolve(strict=True).with_name("termux_native_tape.py")
    if not _helper.is_file() or _helper.is_symlink():
        raise ValueError("PACKAGED_HELPER_REQUIRED")
    _spec = importlib.util.spec_from_file_location("_bundled_termux_native_tape", _helper)
    _module = importlib.util.module_from_spec(_spec)
    _spec.loader.exec_module(_module)
    _android_info, _compile, _owner_directory, _publish = (
        _module._android_info, _module._compile, _module._owner_directory, _module._publish,
    )

PINE_DIGEST = "c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7"
SEEK_DIGEST = "23d83b6d5177c21683f0f86ddebc98326d80fe7a2185bd59f6053f480168f3ba"
ROWS, STRIDE, ACTIONS = 11481, 18, 4170
COLD_TARGET = 6000
EXPECTED = (*range(STRIDE, ROWS, STRIDE), ROWS)
LIMIT_BYTES, LIMIT_PACKS, LIMIT_PACK_BYTES = 64 << 20, 24, 8 << 20
HEX = re.compile(r"[0-9a-f]{64}")
TREE = re.compile(r"[0-9a-f]{40}")
EXTRA_NAMES = ("Native_AHV10_Gold_Dec.csv", "Native_AHV10_Silver_Dec.csv")
PRIVATE = {
    "private/ahv.pine", "private/ahv-pinned-inputs.json",
    "private/ahv/Native_AHV10_Observer_297.csv",
    "private/ahv/Native_AHV10_Official_Strategy_Report.xlsx",
    *(f"private/ahv/warmup/{c}_{label}.csv" for c in ("gold", "silver") for label in "ABC"),
    *("private/ahv-extra/" + s for s in EXTRA_NAMES),
    *(f"private/oracle{n}.json" for n in range(1, 5)),
}


def _relative_allowed(rel):
    return rel in PRIVATE or rel in {
        "engine/_tz/America/New_York", "engine/_tz/Etc/UTC", "engine/_tz/UTC",
        "engine/ahv10_native_extension.pine", "engine/replay_lab/native_tape.c",
        "engine/replay_lab/native_graph_bind.c", "engine/pine_replay_tail_profile.py",
        "engine/replay_lab/native_broker_snapshot.c",
        "engine/replay_lab/native_ta_extrema.c",
        "engine/replay_lab/native_pine_scalar.c",
        "engine/runtime_probe/__init__.py", "engine/runtime_probe/contract.py",
    } or re.fullmatch(r"engine/(?:pine|ahv10|ict)_[a-z0-9_]+\.py", rel)


def _local_bytes(path, limit, *, allow_empty=False):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
        info = os.fstat(f.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or not (0 if allow_empty else 1) <= info.st_size <= limit:
            raise ValueError("DECK_MEMBER_SIZE_OR_TYPE_INVALID")
        raw = f.read(limit + 1)
    if len(raw) != info.st_size:
        raise ValueError("DECK_MEMBER_CHANGED")
    return raw


def _compute(value):
    return sha256(value).hexdigest()


def _stage(deck, stage, pin):
    raw = _local_bytes(deck / "manifest.json", 64 << 10)
    if not HEX.fullmatch(pin) or _compute(raw) != pin:
        raise ValueError("INDEPENDENT_DECK_MANIFEST_SHA256_MISMATCH")
    meta = json.loads(raw)
    if (set(meta) != {"schema", "git_tree", "files", "r2_archive_sha256"} or meta["schema"] != 1
            or not TREE.fullmatch(meta["git_tree"]) or not HEX.fullmatch(meta["r2_archive_sha256"])):
        raise ValueError("DECK_MANIFEST_SCHEMA_INVALID")
    files = meta["files"]
    if not isinstance(files, dict) or not PRIVATE <= set(files) or not 30 <= len(files) <= 200:
        raise ValueError("DECK_MANIFEST_INVENTORY_INVALID")
    total = 0
    for rel, hashed in files.items():
        if not _relative_allowed(rel) or not HEX.fullmatch(hashed):
            raise ValueError("DECK_MANIFEST_MEMBER_INVALID")
        source = deck / rel
        if source.resolve(strict=True) != source:
            raise ValueError("DECK_LINK_REJECTED")
        member = _local_bytes(source, 8 << 20, allow_empty=rel == "engine/runtime_probe/__init__.py")
        total += len(member)
        if total > 32 << 20 or _compute(member) != hashed:
            raise ValueError("DECK_MEMBER_SHA256_MISMATCH")
        target = stage / rel
        target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        target.write_bytes(member)
    return meta


@contextmanager
def _lock(work):
    fd = os.open(work / ".owner-run.lock", os.O_RDWR | os.O_NOFOLLOW | os.O_CREAT, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield
    finally:
        os.close(fd)


def _settings(stage, store):
    p = stage / "private"
    inputs = json.loads((p / "ahv-pinned-inputs.json").read_bytes())
    if not isinstance(inputs, dict) or len(inputs) != 87:
        raise ValueError("AHV_PINNED_INPUTS_INVALID")
    def ordered_inputs(_workbook, source):
        from pine_frontend import compile_pine
        ordered = {}
        for stmt in compile_pine(source).statements:
            e = stmt.expr
            if e.tag == "call" and str(e.value).startswith("input."):
                name = e.args[1].value
                ordered[name] = inputs[name]
        if len(ordered) != 87:
            raise ValueError("AHV_PINNED_INPUT_ORDER_INVALID")
        return ordered
    # Hand-curated R2 inputs already matched the pinned workbook on Linux.
    # load_ahv checks the workbook itself against the immutable upstream pin.
    return SimpleNamespace(fixtures=p / "ahv", extension=p / "ahv-extra", source=p / "ahv.pine",
                           input_resolver=ordered_inputs,
                           mode="binary-dense", memory=0, stride=STRIDE,
                           oracle=p / "oracle1.json", new_oracle=p / "oracle2.json",
                           additional_oracle=(p / "oracle3.json", p / "oracle4.json"),
                           additional=1000, store=store)


def _independent_sequence(settings):
    from pine_replay_durable_acceptance import targets
    from pine_replay_segment_acceptance import _additional_cohorts
    first, second = (json.loads(p.read_bytes()) for p in (settings.oracle, settings.new_oracle))
    for x in (first, second):
        if x["source_sha"] != PINE_DIGEST or x["bars"] != ROWS:
            raise ValueError("ORACLE_SOURCE_MISMATCH")
    if len(second["targets"]) != 1000 or any(
        second["expected"][k] != v for k, v in first["expected"].items() if k in second["expected"]
    ):
        raise ValueError("ORACLE_COHORT_MISMATCH")
    requested = [(t, first) for t in (*targets(ROWS), *first["targets"][:1000])]
    requested.extend((t, second) for t in second["targets"])
    requested.extend((t, item) for t, _cohort, item in _additional_cohorts(
        settings.additional_oracle, first, pin=PINE_DIGEST, length=ROWS, previous=second))
    h = sha256()
    for target, oracle in requested:
        expected = oracle["expected"][str(target)]
        if not HEX.fullmatch(expected):
            raise ValueError("ORACLE_HASH_INVALID")
        h.update(expected.encode("ascii"))
    if len(requested) != ACTIONS or h.hexdigest() != SEEK_DIGEST:
        raise ValueError("ORACLE_SEQUENCE_MISMATCH")
    return {"ordered_oracle_actions": len(requested), "oracle_projection_sha256": h.hexdigest()}


def _build(settings, work, pin):
    from pine_replay_segment_acceptance import build
    final = settings.store
    if final.exists() or final.is_symlink():
        raise ValueError("REPLAY_INDEX_ALREADY_EXISTS")
    with tempfile.TemporaryDirectory(prefix=".build-", dir=work) as tmp:
        settings.store = Path(tmp) / "index"
        report = build(settings)
        if (tuple(sorted(report["positions"])) != EXPECTED
                or (report["retained_anchors"], report["bars"], report["closed"], report["fills"],
                    report["rejections"], report["evictions"], report["source_sha"])
                != (len(EXPECTED), ROWS, 238, 461, 0, 0, PINE_DIGEST)):
            raise ValueError("FULL_INDEX_PARITY_FAILED")
        fields = ("retained_anchors", "bars", "closed", "fills", "rejections", "evictions",
                  "exact_disk_bytes", "budget_bytes", "max_pack_bytes", "pack_budget",
                  "wall_seconds", "cpu_seconds", "peak_rss_kib", "route", "build_phases")
        result = {k: report[k] for k in fields}
        result["intermediate_output_omitted"] = getattr(settings, "omit_intermediate_output", False)
        _budget(settings.store, result)
        published = settings.store / ".stage28-private-binding.json"
        with published.open("x", encoding="utf8") as f:
            json.dump({"deck_manifest_sha256": pin, "index": result}, f, sort_keys=True)
            f.flush()
            os.fsync(f.fileno())
        for folder in (settings.store, work):
            fd = os.open(folder, os.O_RDONLY | os.O_DIRECTORY)
            try:
                os.fsync(fd)
            finally:
                os.close(fd)
        os.rename(settings.store, final)
        fd = os.open(work, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
        return {k: v for k, v in result.items() if k != "route"}


def _budget(store, result):
    _owner_directory(store)
    shapes = tuple(p.stat(follow_symlinks=False) for p in store.glob("*.tlp"))
    if (len(shapes) != LIMIT_PACKS
            or any(not stat.S_ISREG(s.st_mode) or s.st_nlink != 1 or s.st_mode & 0o077
                   or not 0 < s.st_size <= LIMIT_PACK_BYTES for s in shapes)
            or sum(s.st_size for s in shapes) != result["exact_disk_bytes"]
            or result["exact_disk_bytes"] > LIMIT_BYTES
            or (result["budget_bytes"], result["pack_budget"], result["max_pack_bytes"])
            != (LIMIT_BYTES, LIMIT_PACKS, LIMIT_PACK_BYTES)):
        raise ValueError("REPLAY_STORAGE_BUDGET_MISMATCH")


def _install_graph_binding(directory, *, host_smoke):
    """Private caller opt-in, only after staging hash-pinned sources."""
    from pine_replay_checkpoint_codec import _native_bind_prevalidated
    import pine_replay_checkpoint_codec as codec

    if _native_bind_prevalidated is not None:
        raise ValueError("GRAPH_BINDING_ALREADY_ACTIVE")
    native = _compile(directory / "engine" / "replay_lab" / "native_graph_bind.c", directory,
                      host_smoke=host_smoke, module_name="_tl_checkpoint_bind")
    calls = [0]

    def bound(*args):
        calls[0] += 1
        return native.bind(*args)

    codec._native_bind_prevalidated = bound
    return codec, calls


def _seek(settings, directory, pin, context, *, native_graph=False, profile_tail=False):
    from pine_replay_segment_acceptance import _layout, seek
    from pine_replay_checkpoint_codec import CheckpointError, check_cancelled
    import pine_replay_checkpoint_segments as segments

    index = _owner_directory(settings.store)
    marker = json.loads(_local_bytes(index / ".stage28-private-binding.json", 16 << 10))
    if marker["deck_manifest_sha256"] != pin:
        raise ValueError("REPLAY_INDEX_OTHER_DECK")
    meta = marker["index"]
    _budget(index, meta)
    with _layout(index, ROWS, settings.mode) as store:
        if tuple(sorted(store.candidates(meta["route"], ROWS))) != EXPECTED:
            raise ValueError("REPLAY_INDEX_ANCHORS_MISMATCH")

    print("Compiling the review-pinned plain C decoder. No package install or network.", flush=True)
    native = _compile(directory / "engine" / "replay_lab" / "native_tape.c", directory,
                      host_smoke=context["execution"] == "linux_host_smoke_not_android")
    calls = 0
    def decode(raw, *, cancelled=None):
        nonlocal calls
        calls += 1
        return native.decode(raw if type(raw) is bytes else bytes(raw), CheckpointError,
                             None if cancelled is None else lambda: check_cancelled(cancelled))

    codec, graph_calls = (None, [0])
    native_delta_calls = 0
    def native_delta(base, data, raw_size, error):
        nonlocal native_delta_calls
        native_delta_calls += 1
        return native.restore_delta(base, data, raw_size, error)
    old_delta = segments._native_restore_delta
    if old_delta is not None:
        raise ValueError("DELTA_RESTORE_ALREADY_ACTIVE")
    if native_graph:
        codec, graph_calls = _install_graph_binding(
            directory, host_smoke=context["execution"] == "linux_host_smoke_not_android")
    old = segments.decode_binary
    segments.decode_binary = decode
    if native_graph:
        segments._native_restore_delta = native_delta
    try:
        with ExitStack() as stack:
            if profile_tail:
                from pine_replay_tail_profile import TailProbe
                probe = stack.enter_context(TailProbe().install())
                settings.measure_transition = probe.measure
                stack.callback(delattr, settings, "measure_transition")
            result = seek(settings)
    finally:
        segments.decode_binary = old
        segments._native_restore_delta = old_delta
        if codec is not None:
            codec._native_bind_prevalidated = None
    if native_graph and graph_calls[0] != calls:
        raise ValueError("GRAPH_BINDING_COVERAGE_MISMATCH")
    if ((result["actions"], result["matched"], result["output_sha256"], result["provenance"],
         result["index_anchors"], result["source_sha"]) !=
        (ACTIONS, ACTIONS, SEEK_DIGEST, meta["route"], len(EXPECTED), PINE_DIGEST)
            or calls <= 0):
        raise ValueError("FULL_SEEK_PARITY_FAILED")
    fields = ("actions", "matched", "output_sha256", "index_anchors", "max_seconds",
              "reevaluated_bars", "latency", "groups", "tiers", "wall_seconds", "cpu_seconds", "peak_rss_kib", "tail")
    return {k: result[k] for k in fields} | {
        "plain_c_decoder_calls": calls,
        "native_graph_bind_calls": graph_calls[0],
        "native_delta_restore_calls": native_delta_calls,
        "graph_binding": "opt_in_c" if native_graph else "reference_python",
        "profiled_tail": profile_tail,
        "intermediate_output_omitted": getattr(settings, "omit_intermediate_output", False),
    }


def _parse_pss_rollup(raw):
    # Only the total Pss field, not private mappings, paths or pid content.
    if len(raw) > 16 << 10:
        return None
    matches = re.findall(rb"^Pss:[ \t]+([0-9]{1,9})[ \t]+kB[ \t]*$", raw, re.MULTILINE)
    if len(matches) != 1:
        return None
    value = int(matches[0])
    return value if 0 < value <= (16 << 20) else None


def _self_pss_kib():
    """One bounded, best-effort sample of this process; no external probe."""
    try:
        with open("/proc/self/smaps_rollup", "rb") as source:
            return _parse_pss_rollup(source.read((16 << 10) + 1))
    except OSError:
        return None


def _cold(settings, *, profile=False, variance=False):
    from pine_replay_durable_acceptance import state_sha
    from pine_replay_segment_acceptance import _load_dataset
    from pine_replay_session import PineReplaySession

    load_start, load_cpu = perf_counter(), process_time()
    bars, script, symbol, timeframe, pin = _load_dataset(settings)
    oracle = json.loads(settings.oracle.read_bytes())
    expected = oracle["expected"].get(str(COLD_TARGET))
    if (pin != PINE_DIGEST or oracle.get("source_sha") != pin
            or len(bars) != ROWS or oracle.get("bars") != ROWS
            or type(expected) is not str or not HEX.fullmatch(expected)):
        raise ValueError("COLD_ORACLE_MISMATCH")
    load = _clock_pair(load_start, load_cpu)
    profile = profile or variance
    pss_before = _self_pss_kib() if profile else None
    with ExitStack() as stack:
        measured_init = measured_seek = None
        probe = None
        if profile:
            from pine_replay_tail_profile import TailProbe
            probe = stack.enter_context(TailProbe(cold_window_bars=500 if variance else None).install(cold=True))
        start, cpu = perf_counter(), process_time()
        # No disk store, no memory checkpoints and no prior step. Keep
        # default output, and include fresh construction in acceptance.
        with probe.measure() if probe is not None else nullcontext() as measured_init:
            session = PineReplaySession(bars, [script], symbol=symbol, timeframe=timeframe,
                                        stride=STRIDE, max_checkpoints=0,
                                        checkpoint_cache_bytes=0, checkpoint_store=None)
        if session.cursor != 0:
            raise ValueError("COLD_SESSION_NOT_FRESH")
        with probe.measure(capture_windows=variance) if probe is not None else nullcontext() as measured_seek:
            frame = session.seek(COLD_TARGET)
        elapsed = _clock_pair(start, cpu)
    pss_after = _self_pss_kib() if profile else None
    check_start, check_cpu = perf_counter(), process_time()
    if (frame.cursor != COLD_TARGET or frame.processed_bars != COLD_TARGET
            or frame.checkpoint_cursor not in (None, 0)
            or session.checkpoint_restore_status not in (("origin", 0), ("active", 0))
            or state_sha(session, frame, script.key) != expected):
        raise ValueError("COLD_SEEK_PARITY_FAILED")
    result = {"target": COLD_TARGET, "processed_bars": frame.processed_bars,
              "disk_index": False, "memory_checkpoints": 0,
              "oracle_match": True, "engine_and_seek_wall_seconds": elapsed["wall_seconds"],
              "engine_and_seek_cpu_seconds": elapsed["cpu_seconds"]}
    if profile:
        # Excluded from both measured phases and the acceptance receipt. These
        # samples are NOT peak memory or a verification of allocator release.
        result["diagnostic_memory"] = {
            "scope": "local_cpython_process_pss_not_flutter_or_peak",
            "before_engine_init_kib": pss_before,
            "after_unindexed_seek_kib": pss_after,
        }
        result["diagnostics"] = {
            "dataset_and_oracle": load,
            "session_initialization": measured_init,
            "unindexed_seek": measured_seek,
            "oracle_verification": _clock_pair(check_start, check_cpu),
        }
    return result


def _clock_pair(start, cpu):
    return {"wall_seconds": perf_counter() - start, "cpu_seconds": process_time() - cpu}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("case", choices=("build", "seek", "cold", "cold-profile", "cold-variance-default", "cold-variance-watched", "cold-native", "cold-native-watched-broker", "cold-native-ta", "cold-native-scalar", "cold-native-batch", "cold-native-flow", "cold-native-scope", "host-check"))
    ap.add_argument("--pin", required=True)
    ap.add_argument("--work", type=Path, required=True)
    ap.add_argument("--native-graph", action="store_true", help="explicit lab-only native graph binding")
    ap.add_argument("--quiet-intermediate", action="store_true", help="lab-only omission of unpublished intermediate output")
    ap.add_argument("--profile-tail", action="store_true", help="instrument diagnostic seeks; not a performance acceptance run")
    ap.add_argument("--linux-reference", action="store_true", help=argparse.SUPPRESS)
    args = ap.parse_args()
    if args.native_graph and args.case not in ("seek", "host-check"):
        ap.error("--native-graph only applies to seek or host-check")
    if args.case.startswith("cold") and args.quiet_intermediate:
        ap.error("cold replay requires the reference output path")
    if args.profile_tail and args.case != "seek":
        ap.error("--profile-tail only applies to seek")
    start, cpu = perf_counter(), process_time()
    os.umask(0o077)
    try:
        _load_runner_helper()
        if not sys.flags.isolated:
            raise ValueError("RUN_WITH_PYTHON_ISOLATED_MODE")
        deck = _owner_directory(Path.cwd())
        work = args.work.expanduser()
        work.mkdir(mode=0o700, exist_ok=True)
        work = _owner_directory(work)
        context = _android_info(args.case == "host-check" or args.linux_reference)
        if args.case != "host-check" and not args.linux_reference:
            home = Path.home().resolve(strict=True)
            if not deck.is_relative_to(home) or not work.is_relative_to(home):
                raise ValueError("USE_PRIVATE_TERMUX_HOME")
        if args.case == "build" and shutil.disk_usage(work).free < 96 << 20:
            raise ValueError("PRIVATE_DISK_SPACE_LOW_NEED_96_MIB")
        out = work / ("seek-tail-receipt.json" if args.profile_tail else args.case + "-receipt.json")
        print(f"Starting {args.case}. Ctrl+C cancels. Progress may take several seconds.", flush=True)
        with _lock(work):
            if out.exists() or out.is_symlink():
                raise ValueError("RECEIPT_ALREADY_EXISTS")
            with tempfile.TemporaryDirectory(dir=work, prefix=".verified-") as tmp:
                tmp = Path(tmp)
                meta = _stage(deck, tmp, args.pin)
                reset_tzpath([str(tmp / "engine" / "_tz")])
                ZoneInfo.clear_cache()
                for name in ("America/New_York", "Etc/UTC", "UTC"):
                    ZoneInfo(name)
                sys.path.insert(0, str(tmp / "engine"))
                sys.dont_write_bytecode = True
                try:
                    settings = _settings(tmp, work / "replay-index")
                    settings.omit_intermediate_output = args.quiet_intermediate
                    oracle = _independent_sequence(settings)
                    if args.case == "host-check":
                        from pine_replay_segment_acceptance import _load_dataset
                        bars, script, _, _, pin = _load_dataset(settings)
                        if len(bars) != ROWS or pin != PINE_DIGEST or len(script.options["inputs"]) != 87:
                            raise ValueError("HOST_DATASET_MISMATCH")
                        _compile(tmp / "engine" / "replay_lab" / "native_tape.c", tmp, host_smoke=True)
                        if args.native_graph:
                            codec, _calls = _install_graph_binding(tmp, host_smoke=True)
                            try:
                                assert codec.decode_graph([0, []]) == 0
                                if _calls != [1]:
                                    raise ValueError("GRAPH_BINDING_HOST_CHECK_FAILED")
                            finally:
                                codec._native_bind_prevalidated = None
                        result = oracle | {"loaded_bars": len(bars), "detached_inputs": len(script.options["inputs"]),
                                           "compiled_plain_c": True, "compiled_native_graph": args.native_graph,
                                           "full_index_or_seek_executed": False}
                    elif args.case in ("cold-native", "cold-native-watched-broker", "cold-variance-watched"):
                        from pine_broker_snapshot_experiment import broker_snapshot_experiment
                        native = _compile(tmp / "engine" / "replay_lab" / "native_broker_snapshot.c", tmp,
                                          host_smoke=context["execution"] == "linux_host_smoke_not_android",
                                          module_name="_tl_broker_snapshot")
                        watched = args.case != "cold-native"
                        watched_stats = {}
                        with broker_snapshot_experiment(
                            native, reuse_watched=watched,
                            diagnostics=watched_stats if watched else None,
                        ) as calls:
                            result = _cold(settings, variance=args.case == "cold-variance-watched")
                        if calls[0] != COLD_TARGET:
                            raise ValueError("COLD_NATIVE_BROKER_COVERAGE_MISMATCH")
                        result.update(native_broker_snapshot_calls=calls[0],
                                      native_broker_snapshot_prefix_cache=True, experimental=True)
                        if watched:
                            result.update(native_broker_watched=watched_stats)
                    elif args.case == "cold-native-ta":
                        from pine_ta_extrema_experiment import native_extrema_experiment
                        native = _compile(tmp / "engine" / "replay_lab" / "native_ta_extrema.c", tmp,
                                          host_smoke=context["execution"] == "linux_host_smoke_not_android",
                                          module_name="_tl_ta_extrema")
                        with native_extrema_experiment(native) as counts:
                            result = _cold(settings)
                        result.update(native_ta_extrema=counts, experimental=True)
                    elif args.case in ("cold-native-scalar", "cold-native-batch", "cold-native-flow", "cold-native-scope"):
                        from pine_scalar_experiment import native_scalar_experiment
                        native = _compile(tmp / "engine" / "replay_lab" / "native_pine_scalar.c", tmp,
                                          host_smoke=context["execution"] == "linux_host_smoke_not_android",
                                          module_name="_tl_pine_scalar")
                        with native_scalar_experiment(
                            native, use_batches=args.case != "cold-native-scalar",
                            use_control_flow=args.case in ("cold-native-flow", "cold-native-scope"),
                            use_local_batches=args.case == "cold-native-scope",
                        ) as counts:
                            result = _cold(settings)
                        if args.case == "cold-native-scalar":
                            counts = {key: counts[key] for key in (
                                "plans", "native_blocks", "native_operations",
                                "value_fallbacks", "uncompiled_shapes",
                            )}
                        result.update(native_scalar=counts, experimental=True)
                    elif args.case in ("cold", "cold-profile", "cold-variance-default"):
                        result = _cold(settings, profile=args.case == "cold-profile",
                                       variance=args.case == "cold-variance-default")
                    else:
                        result = (_build(settings, work, args.pin) if args.case == "build"
                                  else _seek(settings, tmp, args.pin, context, native_graph=args.native_graph,
                                             profile_tail=args.profile_tail))
                finally:
                    sys.path.pop(0)
            receipt = {"schema": 1, "case": args.case, "platform": context, "git_tree": meta["git_tree"],
                       "deck_manifest_sha256": args.pin, "scope": "private AHV10 Replay on CPython; Android only if explicitly noted in platform; no Flutter",
                       "result": result, "wall_seconds": perf_counter() - start,
                       "cpu_seconds": process_time() - cpu,
                       "peak_rss_kib": getrusage(RUSAGE_SELF).ru_maxrss}
            _publish(out, receipt)
        print("Receipt ready:", out / out.name)
    except KeyboardInterrupt:
        ap.exit(130, "CANCELLED: public success receipt not written. Private scratch cleaned if possible.\n")
    except Exception as error:
        code = str(error)
        if args.case == "host-check" or args.linux_reference:
            raise
        if not re.fullmatch(r"[A-Z_0-9]+", code):
            code = "PRIVATE_RUN_FAILED_CHECK_TERMUX_COMPILER_STORAGE_OR_DEVICE"
        ap.exit(2, code + "\n")


if __name__ == "__main__":
    main()
