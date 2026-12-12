"""Owner-only Android ARM64 Pine acceptance suite. No ADB, APK, or network."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import resource
import shutil
import sys
import tempfile
from time import perf_counter, process_time
from types import SimpleNamespace

CASES = ("check", "ahv", "fractal", "forever-replay", "forever-long", "replay-build", "replay-seek")
MAX_DECK = 64 << 20
HEX = re.compile(r"[0-9a-f]{64}")
TERMUX = re.compile(r"/data/(?:data|user/[0-9]+)/com\.termux/files/home")


def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify(root, pin):
    manifest = root / "manifest.json"
    if (not HEX.fullmatch(pin) or manifest.is_symlink() or not manifest.is_file()
            or manifest.stat().st_size > 65536 or sha(manifest) != pin):
        raise ValueError("PRIVATE_DECK_PIN_MISMATCH")
    data = json.loads(manifest.read_bytes())
    if (data.keys() != {"schema", "engine_tree", "files", "linux_reference"}
            or data["schema"] != 1 or not re.fullmatch(r"[0-9a-f]{40}", data["engine_tree"])):
        raise ValueError("PRIVATE_DECK_SCHEMA_INVALID")
    files = data["files"]
    total = 0
    expected_dirs = {"engine", "private"}
    for name, digest in files.items():
        rel = PurePosixPath(name)
        if (rel.is_absolute() or name != rel.as_posix() or len(rel.parts) < 2
                or rel.parts[0] not in expected_dirs or ".." in rel.parts or not HEX.fullmatch(digest)):
            raise ValueError("PRIVATE_DECK_SCHEMA_INVALID")
    seen = set()
    for base in expected_dirs:
        start = root / base
        if start.is_symlink() or not start.is_dir():
            raise ValueError("PRIVATE_DECK_MISSING")
        for f in start.rglob("*"):
            if f.is_symlink():
                raise ValueError("PRIVATE_DECK_CHANGED")
            if f.is_dir():
                continue
            name = f.relative_to(root).as_posix()
            if not f.is_file() or name not in files:
                raise ValueError("PRIVATE_DECK_CHANGED")
            total += f.stat().st_size
            if total > MAX_DECK or sha(f) != files[name]:
                raise ValueError("PRIVATE_DECK_CHANGED")
            seen.add(name)
    if seen != files.keys():
        raise ValueError("PRIVATE_DECK_MISSING")
    return data


def same(actual, expected):
    if type(actual) is not type(expected) or actual != expected:
        raise ValueError("PRIVATE_LINUX_PARITY_MISMATCH")
    return actual


def _sync_directory(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def receipt_exists(path):
    destination = path.with_suffix("")
    return (path.exists() or path.is_symlink()
            or destination.exists() or destination.is_symlink())


def atomic_json(path, value):
    """Publish a complete nonempty receipt directory without hard links.

    The stage and destination share a filesystem. POSIX rename refuses
    replacing a nonempty directory, including when two writers race after
    preflight. Existing flat receipts from the first launcher also stay intact.
    """
    destination = path.with_suffix("")
    if receipt_exists(path):
        raise FileExistsError
    with tempfile.TemporaryDirectory(prefix=".receipt-", dir=path.parent) as temp:
        staged = Path(temp) / "complete"
        staged.mkdir(mode=0o700)
        with (staged / path.name).open("x", encoding="utf-8", newline="\n") as stream:
            json.dump(value, stream, sort_keys=True, indent=2, allow_nan=False)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        _sync_directory(staged)
        # Recheck the older flat naming convention. The rename itself also
        # refuses every prior nonempty case directory, not just this check.
        if receipt_exists(path):
            raise FileExistsError
        try:
            os.rename(staged, destination)
        except OSError:
            if receipt_exists(path):
                raise FileExistsError from None
            raise
        _sync_directory(path.parent)
    return destination / path.name


def run_case(case, root, out, data):
    from zoneinfo import ZoneInfo, ZoneInfoNotFoundError, reset_tzpath
    reset_tzpath([str(root / "engine" / "_tz")])
    ZoneInfo.clear_cache()
    try:
        for name in ("America/New_York", "Etc/UTC", "UTC"):
            ZoneInfo(name)
    except ZoneInfoNotFoundError:
        raise ValueError("PRIVATE_TZDATA_INVALID") from None
    ref = data["linux_reference"]
    p = root / "private"
    if case == "check":
        if shutil.disk_usage(root).free < 96 << 20:
            raise ValueError("PRIVATE_DISK_SPACE_LOW")
        return {"manifest_files": len(data["files"]), "execution": "not_run"}
    if case in {"fractal", "forever-long"}:
        from ict_historical_stage13 import run
        model = "fractal" if case == "fractal" else "forever"
        kwargs = {} if model == "fractal" else {"graph_cell_budget": 250_000,
                  "graph_journal": True}
        r = run((p / "ict-market.csv").read_bytes(), (p / f"{model}-events.csv").read_bytes(), model, **kwargs)
        got = {k: r[k] for k in ("committed_bars", "exact", "extra", "missing", "order_only", "local_event_sha256", "passed")}
        same(got, ref[case])
        if model == "fractal":
            from ict_fractal_drawing_stage13 import run as drawings
            d = drawings((p / "ict-market.csv").read_bytes(), (p / "fractal-drawings.csv").read_bytes())
            got["drawings"] = same({k: d[k] for k in ("all_kinds_exact_bars", "native_snapshot_sha256", "passed")}, ref["drawings"])
        else:
            got["graph_cells"] = r["persistent_graph"]["peak_committed"]["cells"]
            got["graph_refs"] = r["persistent_graph"]["peak_committed"]["references"]
            same(got["graph_cells"], 185_017)
            same(got["graph_refs"], 53_502)
        return got
    if case == "forever-replay":
        from ict_forever_acceptance_stage12 import run
        r = run(p / "forever-reference.zip", p / "forever-supplement.zip", graph_journal=True)
        return same({k: r[k] for k in ("executed", "compared", "matched_events", "missing", "extra",
                                       "ordered_match", "local_log_sha256")}, ref[case])

    from pine_replay_acceptance import load_ahv
    from pine_replay_segment_acceptance import build, seek
    inputs = json.loads((p / "ahv-pinned-inputs.json").read_bytes())
    if len(inputs) != 87:
        raise ValueError("PRIVATE_AHV_INPUTS_INVALID")
    def resolved_inputs(workbook, source):
        # Extracted offline from exactly the already-checked workbook by the
        # Linux preparation command. Both workbook and extracted inputs are pinned.
        return inputs

    settings = SimpleNamespace(fixtures=p / "ahv", extension=p / "ahv-extra", source=p / "ahv.pine",
                               input_resolver=resolved_inputs, mode="binary-delta", memory=0,
                               stride=32, oracle=p / "replay-oracle.json", additional=0,
                               store=out / "replay-index")
    if case == "ahv":
        from ahv10_acceptance import PIN, checked_bytes, replay
        from ahv10_native_extension import ledger_digest
        from pine_native_strategy_logs import read_native_strategy_logs
        bars, script, symbol, tf, pin = load_ahv(settings.fixtures, settings.extension,
                                                  settings.source, input_resolver=resolved_inputs)
        high = script.options["observed_feeds"][(symbol, "120")]
        peer = script.options["observed_feeds"][("OANDA:XAGUSD", "60")]
        name = "Native_AHV10_Observer_297.csv"
        meta = read_native_strategy_logs(checked_bytes(settings.fixtures / name, name),
                    expected_edges=[(bar.time, bar.time_close) for bar in bars[5913:6210]])
        same(pin, PIN["source"])
        r = replay(script.source, bars, high, peer, meta, inputs, observer=True, full_state=True)
        got = {k: len(r[k]) for k in ("closes", "fills", "margin")}
        got |= {k + "_sha256": ledger_digest(r[k]) for k in ("closes", "fills", "margin")}
        got |= {"bars": r["bars"], "fields": r["fields"]}
        return same(got, ref[case])
    if case == "replay-build":
        final = settings.store
        if final.exists() or final.is_symlink():
            raise ValueError("PRIVATE_REPLAY_INDEX_EXISTS")
        with tempfile.TemporaryDirectory(dir=out, prefix=".index-") as tmp:
            settings.store = Path(tmp) / "index"
            r = build(settings)
            got = {k: r[k] for k in ("retained_anchors", "bars", "closed", "fills", "rejections", "evictions")}
            same(got, {"retained_anchors": 359, "bars": 11481, "closed": 238, "fills": 461, "rejections": 0, "evictions": 0})
            settings.store.rename(final)
        return got | {"index_bytes": r["exact_disk_bytes"], "index_wall_seconds": r["wall_seconds"]}
    if case != "replay-seek":
        raise ValueError("PRIVATE_CASE_INVALID")
    if not settings.store.is_dir() or settings.store.is_symlink():
        raise ValueError("PRIVATE_REPLAY_BUILD_REQUIRED")
    r = seek(settings)
    got = {k: r[k] for k in ("actions", "matched", "output_sha256")}
    return same(got, ref[case]) | {"p99_ms": r["latency"]["p99_ms"],
                                    "max_seconds": r["max_seconds"], "replayed_bars": r["reevaluated_bars"]}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pin", required=True)
    ap.add_argument("case", choices=CASES)
    args = ap.parse_args()
    start, cpu = perf_counter(), process_time()
    try:
        home = Path.home().resolve()
        root = Path.cwd().resolve()
        if (not sys.flags.isolated or not TERMUX.fullmatch(str(home)) or not root.is_relative_to(home)
                or root == home or os.geteuid() < 10000 or root.stat().st_uid != os.geteuid()
                or os.uname().machine != "aarch64"):
            raise ValueError("PRIVATE_TERMUX_ARM64_REQUIRED")
        import subprocess
        def prop(name):
            return subprocess.check_output(("/system/bin/getprop", name), text=True, timeout=5).strip()
        api, abi = int(prop("ro.build.version.sdk")), prop("ro.product.cpu.abi")
        page = os.sysconf("SC_PAGE_SIZE")
        if api < 30 or abi != "arm64-v8a" or page not in (4096, 16384):
            raise ValueError("PRIVATE_TERMUX_ARM64_REQUIRED")
        data = verify(root, args.pin)
        out = root / "receipts"
        out.mkdir(mode=0o700, exist_ok=True)
        if out.is_symlink() or out.stat().st_uid != os.geteuid() or out.stat().st_mode & 0o077:
            raise ValueError("PRIVATE_OUTPUT_NOT_PRIVATE")
        receipt = out / (args.case + ".json")
        if receipt_exists(receipt):
            raise ValueError("PRIVATE_RECEIPT_ALREADY_EXISTS")
        print("PRIVATE_CASE_STARTED " + args.case, file=sys.stderr, flush=True)
        with tempfile.TemporaryDirectory(prefix=".pycache-", dir=root) as cache:
            sys.pycache_prefix = cache
            sys.dont_write_bytecode = True
            sys.path.insert(0, str(root / "engine"))
            result = run_case(args.case, root, out, data)
        report = {"status": "passed" if args.case != "check" else "preflight_only",
                  "case": args.case, "runtime_scope": "Termux CPython; not full native C bridge or Flutter",
                  "engine_tree": data["engine_tree"], "deck_sha256": args.pin,
                  "android_api": api, "abi": abi, "page_bytes": page, "findings": result,
                  "wall_seconds": perf_counter() - start, "cpu_seconds": process_time() - cpu,
                  "peak_rss_kib": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss}
        receipt = atomic_json(receipt, report)
    except FileExistsError:
        ap.exit(2, "PRIVATE_RECEIPT_ALREADY_EXISTS\n")
    except KeyboardInterrupt:
        ap.exit(130, "PRIVATE_CANCELLED\n")
    except Exception as error:
        message = str(error)
        code = message if re.fullmatch(r"PRIVATE_[A-Z_]+", message) else "PRIVATE_RUN_OR_REFERENCE_FAILED"
        ap.exit(2, code + "\n")
    print("PRIVATE_RECEIPT_READY " + str(receipt.relative_to(root)))


if __name__ == "__main__":
    main()
