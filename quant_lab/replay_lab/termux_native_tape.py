"""Build and verify the opt-in native Replay tape on one local device.

The acceptance set is synthetic, and a fresh key is generated locally by the
existing authenticated checkpoint store. No R2 input or persisted store is read.
"""
from __future__ import annotations

import argparse
from contextlib import contextmanager
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
from random import Random
import os
import platform
import re
import resource
import shutil
import stat
import statistics
import subprocess
import sys
import sysconfig
import tempfile
import time
import unittest

NATIVE_MODULE = "_tradelab_replay_tape"
MAX_SOURCE = 4 * 1024 * 1024
ABI = "arm64-v8a"
SCOPE = "synthetic authenticated TLRBN002 decoder; no original market data, Android app, Dart, or APK"


def checksum(data):
    return sha256(data).hexdigest()


def _owner_directory(path):
    info = path.stat(follow_symlinks=False)
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o077:
        raise ValueError("use a private owner-only directory (mode 700), not Downloads")
    return path.resolve(strict=True)


def _bounded_regular(path, limit=MAX_SOURCE):
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or not 0 < info.st_size <= limit:
        raise ValueError("expected a bounded regular source")
    with path.open("rb") as stream:
        raw = stream.read(limit + 1)
    if len(raw) != info.st_size:
        raise ValueError("source size changed")
    return raw


def stage_sources(deck, manifest_sha, destination):
    # No import or compiler invocation from staged input before every copied
    # byte matches the independently supplied receipt. No binaries in the deck.
    if not re.fullmatch(r"[0-9a-f]{64}", manifest_sha):
        raise ValueError("supply an independent manifest SHA-256")
    manifest = _bounded_regular(deck / "manifest.json", 256 * 1024)
    if checksum(manifest) != manifest_sha:
        raise ValueError("source manifest SHA-256 mismatch")
    record = json.loads(manifest)
    if set(record) != {"schema", "files"} or record["schema"] != 1 or not isinstance(record["files"], dict):
        raise ValueError("unexpected source manifest schema")
    files = record["files"]
    required = {"replay_lab/native_tape.c", "replay_lab/verify_native_tape.py",
                "pine_replay_checkpoint_segments.py", "pine_replay_checkpoint_binary.py"}
    if not required <= set(files) or not 4 <= len(files) <= 250:
        raise ValueError("incomplete or oversized source manifest")
    total = 0
    for rel, pin in files.items():
        if (not re.fullmatch(r"(?:pine_[a-z0-9_]+\.py|replay_lab/(?:verify_native_tape\.py|native_tape\.c))", rel)
                or not isinstance(pin, str) or not re.fullmatch(r"[0-9a-f]{64}", pin)):
            raise ValueError("source manifest contains unsupported member")
        path = deck / "src" / rel
        if path.resolve(strict=True) != deck / "src" / rel:
            raise ValueError("source links are not allowed")
        content = _bounded_regular(path)
        total += len(content)
        if total > 16 * MAX_SOURCE or checksum(content) != pin:
            raise ValueError(f"source SHA-256 mismatch or deck too large: {rel}")
        target = destination / rel
        target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        target.write_bytes(content)
        target.chmod(0o600)
    return files


def _android_info(host_smoke):
    os_api = getattr(sys, "getandroidapilevel", lambda: None)()
    getprop = Path("/system/bin/getprop")
    # Termux can expose its platform as linux to CPython; Android's real
    # system tools, ABI, and the Termux prefix are the separate device gates.
    is_android = sys.platform == "android" or os_api is not None or getprop.is_file()
    page = os.sysconf("SC_PAGE_SIZE")
    machine = platform.machine()
    if host_smoke:
        if is_android or sys.platform != "linux":
            raise ValueError("--host-smoke is Linux-only; it supplies no Android evidence")
        return {"execution": "linux_host_smoke_not_android", "machine": machine, "page_bytes": page}
    if not is_android or machine != "aarch64" or sys.implementation.name != "cpython":
        raise ValueError("requires ARM64 Termux CPython; Linux is not an Android test")
    prefix = Path(sys.prefix).resolve(strict=True)
    if not prefix.as_posix().startswith(("/data/data/com.termux/", "/data/user/0/com.termux/")):
        raise ValueError("requires the official Termux app private Python prefix")
    api = int(subprocess.check_output([str(getprop), "ro.build.version.sdk"], text=True, timeout=5).strip())
    abi = subprocess.check_output([str(getprop), "ro.product.cpu.abilist"], text=True, timeout=5).strip().split(",")
    if api < 24 or ABI not in abi or page not in (4096, 16384):
        raise ValueError("device does not meet the ARM64/Android/page-size prerequisites")
    return {"execution": "termux_arm64_device", "machine": machine,
            "android_api": api, "abi": ABI, "page_bytes": page}


def _compile(source, dest, *, host_smoke, module_name=NATIVE_MODULE):
    if module_name not in (NATIVE_MODULE, "_tl_checkpoint_bind", "_tl_broker_snapshot", "_tl_ta_extrema", "_tl_pine_scalar"):
        raise ValueError("unsupported local extension")
    suffix = sysconfig.get_config_var("EXT_SUFFIX")
    include = Path(sysconfig.get_path("include") or "")
    library = Path(sysconfig.get_config_var("LIBDIR") or "")
    if not isinstance(suffix, str) or not re.fullmatch(r"\.[A-Za-z0-9_.-]+\.so|\.so", suffix):
        raise ValueError("unexpected CPython ELF extension suffix")
    if not (include / "Python.h").is_file():
        raise ValueError("matching installed CPython headers are unavailable")
    compiler = shutil.which("cc" if host_smoke else "clang")
    if not compiler:
        raise ValueError("Termux clang missing; optionally install it with pkg install clang")
    output = dest / (module_name + suffix)
    libs = []
    if not host_smoke:
        name = sysconfig.get_config_var("LDLIBRARY")
        if (not isinstance(name, str) or not re.fullmatch(r"libpython[0-9][0-9.tm]*\.so", name)
                or not (library / name).is_file()):
            raise ValueError("matching Termux CPython shared library unavailable")
        libs = ["-Wl,--no-undefined", "-Wl,-z,max-page-size=16384", str(library / name)]
    subprocess.run([compiler, "-O3", "-std=c11", "-Wall", "-Wextra", "-Werror",
                    "-fPIC", "-shared", "-I", str(include), str(source),
                    "-o", str(output), *libs], timeout=90, check=True)
    output.chmod(0o500)
    # Exact private build-path load. No PATH lookup, auto-format registration or
    # checkpoint-selected code. Android still enforces its normal linker policy.
    spec = importlib.util.spec_from_file_location(module_name, output)
    native = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(native)
    return native


def _read_graphs(native):
    import pine_replay_checkpoint_segments as segments
    from pine_replay_checkpoint_codec import CheckpointCancelled, CheckpointError, check_cancelled, decode_graph, encode_graph

    route = "c" * 64
    rng = Random(27104)
    large = [rng.randrange(2**20) for _ in range(16000)]
    shared, equal = [large], [large[:]]
    loop = []
    graph = [shared, shared, equal, loop, -0.0, "مؤشر"]
    loop.append(graph)
    base = encode_graph(graph)
    large[1100:1109] = range(50, 59)
    equal[0][1100:1109] = range(50, 59)
    later = encode_graph(graph)
    adapter_calls = {"native": 0, "native_graph_tape": 0}
    python = segments.decode_binary

    def adapter(raw, *, cancelled=None):
        adapter_calls["native"] += 1
        return native.decode(raw if type(raw) is bytes else bytes(raw), CheckpointError,
                             None if cancelled is None else lambda: check_cancelled(cancelled))

    def graph_tape_adapter(raw, *, cancelled=None):
        adapter_calls["native_graph_tape"] += 1
        return native.decode_graph_tape(raw if type(raw) is bytes else bytes(raw), CheckpointError,
                                        None if cancelled is None else lambda: check_cancelled(cancelled))

    @contextmanager
    def replace(mode):
        old = segments.decode_binary
        segments.decode_binary = {"native": adapter, "native_graph_tape": graph_tape_adapter,
                                  "python": python}[mode]
        try:
            yield
        finally:
            segments.decode_binary = old

    def check_restore(state, expected):
        restored = decode_graph(state)
        restored_wire = json.dumps(encode_graph(restored), ensure_ascii=True, separators=(",", ":"))
        expected_wire = json.dumps(expected, ensure_ascii=True, separators=(",", ":"))
        if not (restored[0] is restored[1] and restored[0] is not restored[2]
                and restored[0][0] is not restored[2][0] and restored[3][0] is restored
                and restored_wire == expected_wire):
            raise RuntimeError("authenticated restore changed graph identity or state")

    with tempfile.TemporaryDirectory(prefix="pack-", dir=Path.cwd()) as scratch:
        options = {"segment_span": 64, "binary_payload": True, "compact_binary_delta": True}
        with segments.ReplayCheckpointSegmentStore(scratch, **options) as store:
            store.put(route, 16, base)
            store.put(route, 32, later)
            if not store.last_put["copied_bytes"] > 0:
                raise RuntimeError("expected an authenticated one-hop delta")
            store_ms = {"copied_delta_bytes": store.last_put["copied_bytes"]}
        # A new instance reloads key and pack; identical input for ABBA. Wall
        # includes auth, decode and graph construction, not just crossing FFI.
        observations = {"python": [], "native": []}
        expected = {16: base, 32: later}
        for group in ("python", "native", "native", "python") * 3:
            with segments.ReplayCheckpointSegmentStore(scratch, **options) as store, replace(group):
                start = time.perf_counter_ns()
                for cursor in (16, 32) * 4:
                    check_restore(store.get(route, cursor), expected[cursor])
                observations[group].append(round((time.perf_counter_ns() - start) / 8 / 1e6, 6))
        # Separate assertion on the new Stage27 opt-in path, still behind
        # the real authenticated store and immediately calling graph restore.
        with segments.ReplayCheckpointSegmentStore(scratch, **options) as store, replace("native_graph_tape"):
            for cursor in (16, 32) * 8:
                tape = store.get(route, cursor)
                if tape[1][0][1][0] is not tape[1][0][1][1]:
                    raise RuntimeError("expected a shared read-only reference token")
                if tape[1][0][1][0] is tape[1][0][1][2]:
                    raise RuntimeError("distinct reference indices were unified")
                check_restore(tape, expected[cursor])
        path, = Path(scratch).glob("*.tlp")
        data = path.read_bytes()
        path.write_bytes(data[:-1] + bytes([data[-1] ^ 1]))
        calls_before = adapter_calls.copy()
        # Reopen separately for each opt-in route: no data goes to either C
        # API on a bad MAC or on a request cancelled before checkpoint access.
        for group in ("native", "native_graph_tape"):
            with segments.ReplayCheckpointSegmentStore(scratch, **options) as store, replace(group):
                for error, callback in ((CheckpointCancelled, lambda: True), (CheckpointError, None)):
                    try:
                        store.get(route, 32, cancelled=callback)
                    except error as exc:
                        if error is CheckpointError and "unauthenticated" not in str(exc):
                            raise RuntimeError("did not reach required auth rejection") from exc
                    else:
                        raise RuntimeError("expected failed checkpoint restore")
        if adapter_calls != calls_before:
            raise RuntimeError("unauthenticated or cancelled state reached C")
        encoded = json.dumps([base, later], ensure_ascii=True, separators=(",", ":")).encode("ascii")
        return {
            **store_ms, "authenticated_python_restores": 48, "authenticated_native_restores": adapter_calls["native"],
            "authenticated_native_graph_tape_restores": adapter_calls["native_graph_tape"],
            "shared_token_did_not_unify_runtime_objects": True,
            "graph_projection_sha256": checksum(encoded),
            "bad_mac_rejected_before_c": True, "pre_cancelled_rejected_before_c": True,
            "mean_within_batch_ms": observations,
            "median_batch_mean_ms": {label: statistics.median(values) for label, values in observations.items()},
        }


def _publish(out, summary):
    # Same no-hard-link transaction used in the corrected R2 receipt path.
    with tempfile.TemporaryDirectory(prefix=".stage27-receipt-", dir=out.parent) as temp:
        temp = Path(temp)
        stage = temp / "done"
        stage.mkdir(mode=0o700)
        path = stage / out.name
        with path.open("x", encoding="utf8") as w:
            w.write(json.dumps(summary, indent=2, sort_keys=True) + "\n")
            w.flush()
            os.fsync(w.fileno())
        path.chmod(0o600)
        fd = os.open(stage, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
        # Nonempty published destination cannot be replaced atomically on POSIX.
        os.rename(stage, out)
        fd = os.open(out.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)


def _work(args):
    root = _owner_directory(args.work)
    if not args.host_smoke and not root.is_relative_to(Path.home().resolve(strict=True)):
        raise ValueError("private Termux home is required")
    deck = _owner_directory(args.deck)
    context = _android_info(args.host_smoke)
    name = "native-tape-linux-host.json" if args.host_smoke else "native-tape-android-receipt.json"
    output = root / name
    if output.exists() or output.is_symlink():
        raise ValueError("existing receipt will not be overwritten; use a new private work directory")
    if shutil.disk_usage(root).free < 64 * 1024 * 1024:
        raise ValueError("need at least 64 MiB of free private storage")
    with tempfile.TemporaryDirectory(prefix=".stage27-audit-", dir=root) as tmp:
        tmp = Path(tmp)
        source = tmp / "src"
        source.mkdir(mode=0o700)
        files = stage_sources(deck, args.manifest_sha256, source)
        sys.path.insert(0, str(source))
        sys.path.insert(1, str(source / "replay_lab"))
        cpu, wall = time.process_time_ns(), time.perf_counter_ns()
        try:
            os.chdir(tmp)
            built = time.perf_counter_ns()
            native = _compile(source / "replay_lab" / "native_tape.c", tmp, host_smoke=args.host_smoke)
            compile_import_ms = (time.perf_counter_ns() - built) / 1e6
            from verify_native_tape import DeltaTapeTests
            DeltaTapeTests.native = native
            suite = unittest.defaultTestLoader.loadTestsFromTestCase(DeltaTapeTests)
            tests = unittest.TextTestRunner(verbosity=2).run(suite)
            if not tests.wasSuccessful():
                raise RuntimeError("native/Python differential failed")
            report = _read_graphs(native)
        finally:
            os.chdir(root)
            del sys.path[:2]
        summary = {
            "receipt_version": 1, "scope": SCOPE, "platform": context,
            "manifest_sha256": args.manifest_sha256, "source_files_verified": len(files),
            "decoder_source_sha256": files["replay_lab/native_tape.c"],
            "python_version": platform.python_version(), "differential_tests_passed": tests.testsRun,
            "compile_import_ms": round(compile_import_ms, 6),
            "in_process_cpu_ms_excluding_compiler": round((time.process_time_ns() - cpu) / 1e6, 6),
            "overall_wall_ms": round((time.perf_counter_ns() - wall) / 1e6, 6),
            "peak_process_rss_kib": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
            "authenticated_store": report,
        }
    _publish(output, summary)
    print(output / name)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--deck", required=True, type=Path)
    p.add_argument("--manifest-sha256", required=True)
    p.add_argument("--work", required=True, type=Path)
    p.add_argument("--host-smoke", action="store_true")
    args = p.parse_args()
    _work(args)


if __name__ == "__main__":
    main()
