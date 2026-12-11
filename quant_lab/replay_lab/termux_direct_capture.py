"""Owner-only build and authenticated byte audit; no seek or device data upload."""
from __future__ import annotations

import argparse
from collections import deque
from decimal import Decimal
from hashlib import sha256
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import struct
import sys
import tempfile
from time import perf_counter, process_time
from types import MappingProxyType
from unittest.mock import patch
from zoneinfo import ZoneInfo, reset_tzpath

BASE = "9ce914abc829a2f3e47d9901439e685fd7282159"
DECK_PIN = "4b65be894a5ec31dd880eeedce2e56cc599a738c10f89bf6d5d4bce995d9b05e"
CANONICAL = "3a4925be85a47f1df56bab0c741e58cb822908a61679b57f04619f8851ad75c6"
CANONICAL_BYTES = 966_557_537
INDEX_BYTES = 61_753_566
HEX = re.compile(r"[0-9a-f]{64}")


def _helper(bundle):
    path = bundle / "termux_private_replay.py"
    if not path.is_file() or path.is_symlink():
        raise ValueError("PACKAGED_HELPER_REQUIRED")
    spec = importlib.util.spec_from_file_location("_stage33_private", path)
    runner = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(runner)
    runner._load_runner_helper()
    return runner


def _stage_engine(bundle, destination, pin, runner):
    raw = runner._local_bytes(bundle / "engine-manifest.json", 64 << 10)
    if not HEX.fullmatch(pin) or sha256(raw).hexdigest() != pin:
        raise ValueError("ENGINE_MANIFEST_SHA256_MISMATCH")
    meta = json.loads(raw)
    if (set(meta) != {"schema", "source_base", "git_tree", "files"} or meta["schema"] != 1
            or meta["source_base"] != BASE or not runner.TREE.fullmatch(meta["git_tree"])
            or not isinstance(meta["files"], dict) or not 30 <= len(meta["files"]) <= 200):
        raise ValueError("ENGINE_MANIFEST_SCHEMA_INVALID")
    if not {"engine/pine_replay_segment_acceptance.py", "engine/replay_lab/native_tape.c",
            "engine/replay_lab/native_graph_bind.c"} <= set(meta["files"]):
        raise ValueError("REQUIRED_NATIVE_SOURCES_MISSING")
    size = 0
    for name, expected in meta["files"].items():
        source = bundle / name
        if (not name.startswith("engine/") or name.startswith("engine/_tz/")
                or not runner._relative_allowed(name) or not HEX.fullmatch(expected)
                or source.resolve(strict=True) != source):
            raise ValueError("ENGINE_MEMBER_INVALID")
        contents = runner._local_bytes(source, 2 << 20, allow_empty=name.endswith("/__init__.py"))
        size += len(contents)
        if size > 16 << 20 or sha256(contents).hexdigest() != expected:
            raise ValueError("ENGINE_MEMBER_SHA256_MISMATCH")
        target = destination / name
        target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        with target.open("xb") as stream:
            stream.write(contents)
    return meta


def _audit(path, report, native, *, expected_positions, digest=CANONICAL, raw_bytes=CANONICAL_BYTES):
    import pine_replay_checkpoint_segments as segments
    from pine_replay_checkpoint_codec import CheckpointError, check_cancelled
    from pine_replay_segment_acceptance import _layout

    start, cpu = perf_counter(), process_time()
    total, record = 0, []
    ordered = sha256()
    def decode(raw, *, cancelled=None):
        record.append((len(raw), sha256(raw).digest()))
        return native.decode(raw if type(raw) is bytes else bytes(raw), CheckpointError,
                             None if cancelled is None else lambda: check_cancelled(cancelled))

    def no_write(*_args, **_kwargs):
        raise ValueError("AUDIT_CANNOT_WRITE")

    def inventory():
        result = {}
        for member in path.glob("*.tlp"):
            st = member.stat(follow_symlinks=False)
            result[member.name] = (st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns)
        return result

    before = inventory()
    # Audit the normal authenticated reader, one retained bounded record at a
    # time. No unauthenticated bytes reach the pinned decoder.
    with (patch.object(segments, "decode_binary", decode),
          patch.object(segments.ReplayCheckpointSegmentStore, "_write_atomic", no_write),
          _layout(path, report["bars"], report.get("mode", "binary-dense")) as pack):
        if tuple(sorted(pack.candidates(report["route"], report["bars"]))) != expected_positions:
            raise ValueError("AUTHENTICATED_ANCHORS_MISMATCH")
        for ordinal, point in enumerate(expected_positions, 1):
            record.clear()
            if pack.get(report["route"], point) is None or len(record) != 1:
                raise ValueError("AUTHENTICATED_RECORD_MISSING")
            count, witness = record[0]
            total += count
            ordered.update(struct.pack(">II", point, count))
            ordered.update(witness)
            if ordinal % 100 == 0 or ordinal == len(expected_positions):
                print(f"Authenticated {ordinal}/{len(expected_positions)} checkpoints.", flush=True)
    if before != inventory() or ordered.hexdigest() != digest or total != raw_bytes:
        raise ValueError("CANONICAL_CHECKPOINT_BYTES_MISMATCH")
    return {"authenticated_records": len(expected_positions), "canonical_raw_bytes": total,
            "ordered_checkpoint_sha256": ordered.hexdigest(),
            "audit_wall_seconds": perf_counter() - start, "audit_cpu_seconds": process_time() - cpu}


def _isolate_deck(prior, stage, runner):
    # Stage the former owner deck using its original independent hash pin, but
    # do not import its old engine. Only private inputs and pinned timezone
    # files are moved into the new staging directory.
    with tempfile.TemporaryDirectory(dir=stage, prefix=".old-deck-") as temp:
        old = Path(temp)
        runner._stage(prior, old, DECK_PIN)
        (old / "private").rename(stage / "private")
        (stage / "engine").mkdir(mode=0o700)
        (old / "engine" / "_tz").rename(stage / "engine" / "_tz")


def _sync(directory):
    fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def _run(args):
    if not sys.flags.isolated:
        raise ValueError("RUN_WITH_PYTHON_ISOLATED_MODE")
    os.umask(0o077)
    bundle = Path(__file__).resolve(strict=True).parent
    runner = _helper(bundle)
    context = runner._android_info(args.linux_reference)
    prior = runner._owner_directory(args.private_deck.expanduser())
    args.work.expanduser().mkdir(mode=0o700, exist_ok=True)
    work = runner._owner_directory(args.work.expanduser())
    if not args.linux_reference:
        home = Path.home().resolve(strict=True)
        if not all(p.is_relative_to(home) for p in (bundle, prior, work)):
            raise ValueError("USE_PRIVATE_TERMUX_HOME")
    if shutil.disk_usage(work).free < 128 << 20:
        raise ValueError("PRIVATE_DISK_SPACE_LOW_NEED_128_MIB")
    outcome = work / "stage33-build"
    started, started_cpu = perf_counter(), process_time()
    with runner._lock(work):
        if outcome.exists() or outcome.is_symlink():
            raise ValueError("BUILD_OUTCOME_ALREADY_EXISTS")
        with (tempfile.TemporaryDirectory(dir=work, prefix=".stage33-verified-") as stage_dir,
              tempfile.TemporaryDirectory(dir=work, prefix=".stage33-build-") as job_dir):
            stage = Path(stage_dir)
            _isolate_deck(prior, stage, runner)
            meta = _stage_engine(bundle, stage, args.pin, runner)
            reset_tzpath([str(stage / "engine" / "_tz")])
            ZoneInfo.clear_cache()
            sys.path.insert(0, str(stage / "engine"))
            try:
                from pine_replay_checkpoint_codec import _BY_CLASS, _decimal, ref_type, CheckpointError, check_cancelled
                from pine_replay_segment_acceptance import build
                from pine_ta_window import TAScalarWindow
                print("Compiling the verified C source against local CPython.", flush=True)
                native = runner._compile(stage / "engine" / "replay_lab" / "native_tape.c", stage,
                                         host_smoke=args.linux_reference)
                opts = (MappingProxyType, deque, TAScalarWindow, Decimal)
                calls = 0
                def capture(root, limit, *, cancelled=None):
                    nonlocal calls
                    calls += 1
                    return native.capture_binary(root, limit, CheckpointError,
                        None if cancelled is None else lambda: check_cancelled(cancelled),
                        _BY_CLASS, opts, _decimal, ref_type)
                # Compilation alone is not a successful witness: exercise
                # alias/cycle behavior in the exact loaded ABI before build.
                from pine_replay_checkpoint_codec import encode_graph
                from pine_replay_checkpoint_binary import encode_binary
                cycle = []
                cycle.append((cycle, cycle, -(1 << 63), -0.0))
                if capture(cycle, 8 << 20) != encode_binary(encode_graph(cycle), 8 << 20):
                    raise ValueError("NATIVE_CAPTURE_SMOKE_MISMATCH")
                calls = 0
                destination = Path(job_dir) / "done"
                destination.mkdir(mode=0o700)
                settings = runner._settings(stage, destination / "replay-index")
                settings.binary_capture = capture
                print("Building the 638-checkpoint causal index. Ctrl+C cancels safely.", flush=True)
                report = build(settings)
                runner._budget(settings.store, report)
                if ((tuple(sorted(report["positions"])), report["bars"], report["closed"],
                        report["fills"], report["evictions"], report["rejections"],
                        report["exact_disk_bytes"], report["source_sha"], calls)
                        != (runner.EXPECTED, runner.ROWS, 238, 461, 0, 0, INDEX_BYTES,
                            runner.PINE_DIGEST, len(runner.EXPECTED))):
                    raise ValueError("FULL_DIRECT_CAPTURE_PARITY_FAILED")
                print("Checking authenticated bytes against the frozen Linux reference.", flush=True)
                verified = _audit(settings.store, report, native, expected_positions=runner.EXPECTED)
                receipt = {"schema": 1, "scope": "native direct capture build only; no seeks and no Flutter",
                           "platform": context, "python": list(sys.version_info[:3]),
                           "engine_manifest_sha256": args.pin, "git_tree": meta["git_tree"],
                           "source_base": BASE, "capture_calls": calls, "result": verified | {
                               k: report[k] for k in ("retained_anchors", "bars", "closed", "fills",
                                   "exact_disk_bytes", "budget_bytes", "max_pack_bytes", "pack_budget",
                                   "wall_seconds", "cpu_seconds", "peak_rss_kib", "build_phases")},
                           "wall_with_audit_seconds": perf_counter() - started,
                           "cpu_with_audit_seconds": process_time() - started_cpu}
                with (destination / "build-direct-receipt.json").open("x", encoding="utf8") as stream:
                    json.dump(receipt, stream, indent=2, sort_keys=True)
                    stream.write("\n")
                    stream.flush()
                    os.fsync(stream.fileno())
                _sync(settings.store)
                _sync(destination)
                # Index and receipt are one publication; rename never clobbers
                # a prior nonempty successful outcome, without hard links.
                os.rename(destination, outcome)
                _sync(work)
            finally:
                sys.path.pop(0)
    print("Receipt ready: stage33-build/build-direct-receipt.json", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pin", required=True)
    parser.add_argument("--private-deck", required=True, type=Path)
    parser.add_argument("--work", required=True, type=Path)
    parser.add_argument("--linux-reference", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    try:
        _run(args)
    except KeyboardInterrupt:
        parser.exit(130, "CANCELLED: no incomplete result was published.\n")
    except Exception as error:
        if args.linux_reference:
            raise
        code = str(error)
        parser.exit(2, (code if re.fullmatch(r"[A-Z_0-9]+", code)
                        else "PRIVATE_BUILD_FAILED_CHECK_COMPILER_STORAGE_OR_RUNTIME") + "\n")


if __name__ == "__main__":
    main()
