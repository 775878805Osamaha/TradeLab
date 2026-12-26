"""Read-only preflight for a generated Preview 34 Android host, not an APK."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
from tempfile import TemporaryDirectory
import zipfile
from xml.etree import ElementTree as ET

from .android_stage12_bundle import local_sources
from .android_stage15_package import inspect
from .android_quant_payload import (SQLITE_EXTENSION, SQLITE_EXTENSION_SHA, SQLITE_LIBRARY,
    SQLITE_LIBRARY_SHA, research_sources, verify_sqlite_bytes)

_TAG = "{http://schemas.android.com/apk/res/android}"
_ID = "com.tradelab.engineeringpreview34"
_HOST_SOURCES = ("MainActivity.kt", "PreviewFullReplayService.kt", "PreviewFullReplayTransport.kt", "PreviewReplayDirectory.kt")
_HOST_SOURCE_DIR = "src/main/kotlin/com/example/tradelab_flutter"
_SERVICE = "com.example.tradelab_flutter.PreviewFullReplayService"
_REQUIRED = frozenset({
    "libpython3.14.so", "libcrypto_python.so", "libssl_python.so",
    "libtradelab_pine.so", "libtl_full_replay_jni.so",
})
_OPTIONAL = frozenset({"libtl_replay_tape.so", "libtl_checkpoint_bind.so"})
_SYSTEM = frozenset({"libc.so", "libm.so", "libdl.so", "liblog.so", "libz.so",
                     "libandroid.so", "libmediandk.so"})
_SYNTHETIC = frozenset({
    "modules/full_replay_runtime/ahv10_state_receipt.py",
    "modules/replay_lab/full_context_ipc.py",
    "modules/replay_lab/full_context_android.py",
    "modules/replay_lab/full_context_synthetic.py",
})
_ZONES = ("UTC", "Etc/UTC", "America/New_York", "Asia/Aden", "Europe/London")
_REPO = Path(__file__).resolve().parents[2]
_STDLIB = "python/lib/python3.14/"
_SHA = re.compile(r"^[a-f0-9]{64}$")
_NAME = re.compile(r"(?:python|modules)(?:/[a-zA-Z0-9_.+@-]+)+")


def _file(path, limit):
    if path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size <= limit:
        raise ValueError("missing, symbolic or oversized generated file")
    return path


def _sha_file(path):
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def _manifest(root, *, research=False):
    xml = _file(root / "src/main/AndroidManifest.xml", 64 << 10)
    manifest = ET.parse(xml).getroot()
    if manifest.get(_TAG + "sharedUserId") is not None:
        raise ValueError("Preview must not share an Android user ID")
    if any(node.get(_TAG + "name") != "android.permission.INTERNET"
           for node in manifest if node.tag.startswith("uses-permission")):
        raise ValueError("unexpected Preview host permission")
    app = manifest.find("application")
    if app is None or app.get(_TAG + "allowBackup") != "false" or app.get(_TAG + "usesCleartextTraffic") != "false":
        raise ValueError("unsafe Preview manifest attributes")
    if any(app.get(_TAG + key) is not None
           for key in ("backupAgent", "manageSpaceActivity", "sharedUserId")):
        raise ValueError("unexpected Preview host data integration")
    if app.findall(".//intent-filter/data"):
        raise ValueError("Preview must not claim a broker deep link")
    services = app.findall("service")
    expected = {_SERVICE: ":full_replay"}
    if research:
        expected["com.example.tradelab_flutter.PreviewQuantResearchService"] = ":quant_research"
    seen = set()
    for service in services:
        name = service.get(_TAG + "name")
        if (name not in expected or name in seen or service.get(_TAG + "process") != expected[name]
                or service.get(_TAG + "exported") != "false" or service.findall("intent-filter")
                or service.get(_TAG + "isolatedProcess") not in (None, "false")):
            raise ValueError("wrong Preview worker service contract")
        seen.add(name)
    if seen != expected.keys():
        raise ValueError("unexpected declared Preview worker inventory")
    gradle = _file(root / "build.gradle.kts", 64 << 10).read_text(encoding="utf-8")
    if re.findall(r'applicationId\s*=\s*"([^"]+)"', gradle) != [_ID]:
        raise ValueError("Preview 34 must have its own application ID")
    if (re.findall(r"\bminSdk\s*=\s*([^\s}]+)", gradle) != ["24"]
            or re.search(r"\b(applicationIdSuffix|productFlavors)\b", gradle)):
        raise ValueError("unexpected Preview SDK or identity variant")


def _source_digest(path):
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 8 << 20:
        raise ValueError("unexpected Preview checkout module")
    return _sha_file(path)


def _expected_modules(*, research=False):
    """Bind project modules to this audited checkout, not a self-set ZIP digest."""
    q = _REPO / "quant_lab"
    sources = {f"modules/{name}": q / name for name in local_sources(q)}
    for name in ("replay_worker.py", "android_preview_replay.py"):
        sources[f"modules/runtime_probe/{name}"] = q / "runtime_probe" / name
    for name in ("__init__.py", "schema.py", "sealed.py", "backtest.py", "preview.py", "strategy_replay.py",
                   "android_public.py", "android_resume.py", "binance_archive.py", "binance_reviewed_1m.py", "on_demand.py"):
        sources[f"modules/history_engine/{name}"] = q / "history_engine" / name
    for path in sorted(q.glob("pine_*.py")):
        if not any(label in path.name for label in ("acceptance", "native_sources")) and path.is_file():
            sources[f"modules/{path.name}"] = path
    for name in _SYNTHETIC:
        sources[name] = (q / name.removeprefix("modules/") if name.startswith("modules/replay_lab/") else
                         _REPO / "flutter_app/tool/engineering_preview/full_replay_runtime_fingerprint.py")
    if research:
        sources.update(research_sources(q))
    modules = {name: _source_digest(path) for name, path in sources.items()}
    anchor = _REPO / "flutter_app/tool/engineering_preview/tl_history_owner_spki.der"
    if anchor.is_file():
        key = _file(anchor, 256).read_bytes()
        modules["modules/runtime_probe/tl_history_owner_sha256"] = hashlib.sha256(hashlib.sha256(key).digest()).hexdigest()
    modules["modules/tzdata/__init__.py"] = hashlib.sha256(b"").hexdigest()
    for zone in _ZONES:
        parent = PurePosixPath("modules/tzdata/zoneinfo") / zone
        # System tzdata aliases (not ZIP members) can be trusted host symlinks.
        zonefile = (Path("/usr/share/zoneinfo") / zone).resolve(strict=True)
        if not zonefile.is_relative_to(Path("/usr/share/zoneinfo").resolve()):
            raise ValueError("unexpected system zoneinfo location")
        modules[parent.as_posix()] = _sha_file(_file(zonefile, 128 << 10))
        for prefix in parent.parents:
            if prefix == PurePosixPath("modules/tzdata"):
                break
            modules[(prefix / "__init__.py").as_posix()] = modules["modules/tzdata/__init__.py"]
    return modules


def _host_sources(root):
    approved = _REPO / "flutter_app/tool/engineering_preview"
    generated = root / _HOST_SOURCE_DIR
    if generated.is_symlink() or set(p.name for p in generated.iterdir()) != set(_HOST_SOURCES):
        raise ValueError("unexpected generated Preview Activity or worker inventory")
    for name in _HOST_SOURCES:
        if _sha_file(_file(generated / name, 512 << 10)) != _source_digest(approved / name):
            raise ValueError("Preview native host source differs from audited checkout")

    java = root / "src/main/java/com/example/tradelab_flutter/PreviewHistoryAdmission.java"
    if _sha_file(_file(java, 512 << 10)) != _source_digest(approved / java.name):
        raise ValueError("Preview native host source differs from audited checkout")
    pinned = approved / "tl_history_owner_spki.der"
    staged = root / "src/main/assets" / pinned.name
    if pinned.is_file():
        if _sha_file(_file(pinned, 256)) != _sha_file(_file(staged, 256)):
            raise ValueError("Preview history trust anchor differs from audited source")
    elif staged.exists() or staged.is_symlink():
        raise ValueError("unexpected Preview history trust anchor")


def _archive(root, *, research=False):
    assets = root / "src/main/assets"
    bundle = _file(assets / "tl_runtime.zip", 32 << 20)
    receipt = _file(assets / "tl_runtime.sha256", 66).read_text(encoding="ascii").strip()
    if not _SHA.fullmatch(receipt) or _sha_file(bundle) != receipt:
        raise ValueError("Preview runtime package digest mismatch")
    expected = _expected_modules(research=research)
    with zipfile.ZipFile(bundle) as archive:
        members = archive.infolist()
        names = frozenset(member.filename for member in members)
        if (len(members) != len(names) or not 1 <= len(names) <= 3200
                or sum(m.file_size for m in members) > 96 << 20 or not _SYNTHETIC <= names):
            raise ValueError("invalid Preview runtime manifest")
        if {n for n in names if n.startswith("modules/")} != expected.keys():
            raise ValueError("Preview project runtime module inventory mismatch")
        if not {_STDLIB + "os.py", _STDLIB + "encodings/__init__.py"} <= names:
            raise ValueError("Preview Python standard library is incomplete")
        sqlite = {name for name in names if PurePosixPath(name).name.startswith("_sqlite3")
                  and name.endswith(".so")}
        if sqlite != ({_STDLIB + SQLITE_EXTENSION} if research else set()):
            raise ValueError("unexpected CPython SQLite extension inventory")
        if research:
            member = archive.getinfo(_STDLIB + SQLITE_EXTENSION)
            if not 0 < member.file_size < 2 << 20:
                raise ValueError("SQLite extension exceeds budget")
            with TemporaryDirectory(prefix="tl-quant-elf-") as folder:
                staged = Path(folder) / "_sqlite3.so"
                staged.write_bytes(archive.read(member))
                verify_sqlite_bytes(staged, SQLITE_EXTENSION_SHA, extension=True)
        folded = set()
        for member in members:
            name = member.filename
            parts = PurePosixPath(name).parts
            if (not _NAME.fullmatch(name) or "." in parts or ".." in parts
                    or PurePosixPath(name).as_posix() != name or member.is_dir()
                    or member.flag_bits & 1
                    or stat.S_IFMT(member.external_attr >> 16) not in (0, stat.S_IFREG)
                    or any(part.casefold() in {"private", "holdout", "fixtures", "secrets"}
                           for part in parts)
                    or name.casefold().endswith((".pine", ".apk", ".receipt.json"))
                    or (name not in expected and not name.startswith(_STDLIB))
                    or name.casefold() in folded):
                raise ValueError("unexpected member in Preview runtime")
            folded.add(name.casefold())
            with archive.open(member) as handle:
                actual = hashlib.file_digest(handle, "sha256").hexdigest()
            if name in expected and actual != expected[name]:
                raise ValueError("Preview project runtime module differs from audited source")
    return receipt, len(names)


def _native(root, *, research=False):
    jni = root / "src/main/jniLibs"
    if jni.is_symlink() or {p.name for p in jni.iterdir()} != {"arm64-v8a"}:
        raise ValueError("mixed or absent Preview ABI directory")
    arm = jni / "arm64-v8a"
    if arm.is_symlink() or not arm.is_dir():
        raise ValueError("unexpected Preview ABI directory")
    names = frozenset(p.name for p in arm.iterdir())
    required = _REQUIRED | ({SQLITE_LIBRARY} if research else set())
    if not required <= names <= (required | _OPTIONAL):
        raise ValueError("Preview JNI library inventory mismatch")
    library_digests = {}
    for name in sorted(names):
        library = _file(arm / name, 48 << 20)
        if name == SQLITE_LIBRARY:
            verify_sqlite_bytes(library, SQLITE_LIBRARY_SHA, extension=False)
        elf = inspect(subprocess.check_output(
            ["readelf", "-h", "-lW", "-n", "-d", "--wide", library], text=True),
            "arm64-v8a")
        if frozenset(elf["needed"]) - names - _SYSTEM:
            raise ValueError("missing Preview JNI dependency")
        library_digests[name] = _sha_file(library)
    return library_digests


def audit(root, *, research=False):
    root = Path(root)
    _manifest(root, research=research)
    _host_sources(root)
    digest, members = _archive(root, research=research)
    libs = _native(root, research=research)
    return {"scope": "generated_android_host_only", "application_id": _ID, "abi": "arm64-v8a",
            "runtime_sha256": digest, "runtime_members": members, "arm64_libraries": len(libs),
            "arm64_library_sha256": libs, "project_modules_source_bound": True,
            "native_host_source_bound": True, "android_research_payload": research,
            "apk_built": False, "installed": False, "android_runtime_tested": False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("generated_android_app", type=Path)
    parser.add_argument("--research", action="store_true")
    args = parser.parse_args()
    try:
        print(json.dumps(audit(args.generated_android_app, research=args.research), sort_keys=True))
    except (OSError, ValueError, ET.ParseError, zipfile.BadZipFile, subprocess.CalledProcessError):
        parser.exit(1, "Preview 34 host preflight rejected\n")


if __name__ == "__main__":
    main()
