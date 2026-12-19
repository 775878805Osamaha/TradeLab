"""Fixed allowlist for the opt-in Android Quant worker payload."""
import hashlib
from pathlib import Path
import re
import struct
import subprocess

from .android_stage15_package import SYSTEM, inspect

SQLITE_LIBRARY = "libsqlite3_python.so"
SQLITE_EXTENSION = "lib-dynload/_sqlite3.cpython-314-aarch64-linux-android.so"
SQLITE_LIBRARY_UPSTREAM_SHA = "e8c9c26012244a175013d17188a65300abedb946bd959b5b59fc19b63dfb92b9"
SQLITE_LIBRARY_SHA = "98c90ba78877efc1a68c686351a3940b8296e09cc15cc529840093d72bf86b9c"
SQLITE_EXTENSION_SHA = "ff25f1861f75a388d31dce6ccfba06e8e2ffef770dd37db0ef5f0ac8444091bc"
# Pure source only, in addition to the verified Pine and Replay inventory.
RESEARCH_MODULES = (
    "access_policy.py", "desk_agent_ablation.py", "desk_agent_android.py", "desk_agent_bridge.py",
    "desk_agent_journey.py", "desk_agent_session.py", "desk_cash_comparison.py", "desk_provider_controls.py", "desk_research_analytics.py",
    "experiment_identity.py", "intent_backtest.py", "intent_risk_review.py",
    "intent_validation.py", "jobs.py", "lab.py", "local_worker.py", "market_data.py",
    "phase1_capabilities.py", "pipeline.py", "quant_desk_evidence.py", "research_families.py",
    "research_model_adapters.py", "research_model_router.py", "research_walkforward_stage14.py", "research_worker_lease.py", "role_market_scout.py",
    "role_risk_followup.py", "role_runtime.py", "solana_mint_evidence.py", "strategy_registry.py",
    "history_engine/long_run_plan.py", "history_engine/monthly_risk.py",
)


def research_sources(root: Path) -> dict[str, Path]:
    files = {}
    for rel in RESEARCH_MODULES:
        path = root / rel
        if path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size <= 8 << 20:
            raise ValueError("missing or unapproved Android research source")
        files["modules/" + rel] = path
    tool = root.parent / "flutter_app/tool/engineering_preview"
    adapter = tool / "quant_research_runtime_fingerprint.py"
    if adapter.is_symlink() or not adapter.is_file():
        raise ValueError("unavailable Android research fingerprint adapter")
    files["modules/ahv10_state_receipt.py"] = adapter
    return files


def _bounded_sqlite_file(path, expected):
    path = Path(path)
    if path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size < 2 << 20:
        raise ValueError("missing or unsafe pinned Android SQLite file")
    blob = path.read_bytes()
    if hashlib.sha256(blob).hexdigest() != expected:
        raise ValueError("Android SQLite bytes differ from approved CPython distribution")
    return blob


def clean_upstream_runpath(source):
    """Normalize only the pinned upstream ELF; never accept arbitrary binaries.

    Remove one DT_RUNPATH entry naming a build-host path. The existing
    DT_NULL is retained and the segment does not change size or address.
    """
    blob = _bounded_sqlite_file(source, SQLITE_LIBRARY_UPSTREAM_SHA)
    report = subprocess.check_output(["readelf", "-d", "--wide", source],
                                     timeout=15, text=True)
    if re.findall(r"\(RUNPATH\).*?\[([^\]]+)\]", report) != ["/usr/local/lib"]:
        raise ValueError("unexpected upstream Android SQLite linker metadata")
    phoff = struct.unpack_from("<Q", blob, 32)[0]
    entsize, count = struct.unpack_from("<HH", blob, 54)
    if entsize != 56 or not 1 <= count <= 32 or phoff + count * entsize > len(blob):
        raise ValueError("unexpected pinned SQLite program table")
    tables = []
    for pos in range(phoff, phoff + count * entsize, entsize):
        ptype, _, offset, _, _, size, _, _ = struct.unpack_from("<II6Q", blob, pos)
        if ptype == 2:  # PT_DYNAMIC
            tables.append((offset, size))
    if len(tables) != 1:
        raise ValueError("unexpected pinned SQLite dynamic segment")
    offset, size = tables[0]
    if not 16 <= size <= 4096 or size % 16 or offset + size > len(blob):
        raise ValueError("unexpected pinned SQLite dynamic bounds")
    tags = [struct.unpack_from("<q", blob, pos)[0] for pos in range(offset, offset + size, 16)]
    if tags.count(29) != 1 or 15 in tags or 22 in tags or 0 not in tags:
        raise ValueError("unexpected pinned SQLite dynamic tags")
    index, stop = tags.index(29), tags.index(0)
    if index >= stop or any(tags[stop:]):
        raise ValueError("unexpected pinned SQLite dynamic terminator")
    cut = offset + 16 * index
    terminal = offset + 16 * stop
    normalized = blob[:cut] + blob[cut + 16:terminal + 16] + bytes(16) + blob[terminal + 16:]
    if len(normalized) != len(blob):
        raise ValueError("unexpected normalized SQLite size")
    return normalized


def verify_sqlite_bytes(path, expected, *, extension):
    _bounded_sqlite_file(path, expected)
    report = subprocess.check_output(
        ["readelf", "-h", "-lW", "-n", "-d", "--dyn-syms", "--wide", path],
        timeout=15, text=True)
    elf = inspect(report, "arm64-v8a")
    needed = set(elf["needed"])
    non_system = needed - SYSTEM
    if extension:
        if non_system != {SQLITE_LIBRARY, "libpython3.14.so"} or elf["soname"] is not None:
            raise ValueError("unexpected _sqlite3 loader contract")
        names = {"PyInit__sqlite3"}
    else:
        if non_system or elf["soname"] != SQLITE_LIBRARY:
            raise ValueError("SQLite must not use Android's private system library")
        names = {"sqlite3_open_v2", "sqlite3_prepare_v2", "sqlite3_step", "sqlite3_libversion"}
    exports = set(re.findall(r"^\s*\d+:\s+[0-9a-f]+\s+\d+\s+FUNC\s+GLOBAL\s+DEFAULT\s+\d+\s+([a-zA-Z0-9_]+)\s*$",
                             report, re.M))
    if not names <= exports:
        raise ValueError("missing Android SQLite native symbols")
    return {"sha256": expected, "elf": elf, "verified_symbols": sorted(names)}
