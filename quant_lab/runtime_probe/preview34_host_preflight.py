"""Read-only preflight for a generated Preview 34 Android host, not an APK."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import zipfile
from xml.etree import ElementTree as ET

from .android_stage15_package import inspect

_TAG = "{http://schemas.android.com/apk/res/android}"
_ID = "com.tradelab.engineeringpreview34"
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
_SHA = re.compile(r"^[a-f0-9]{64}$")
_NAME = re.compile(r"(?:python|modules)(?:/[a-zA-Z0-9_.+@-]+)+")


def _file(path, limit):
    if path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size <= limit:
        raise ValueError("missing, symbolic or oversized generated file")
    return path


def _sha_file(path):
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def _manifest(root):
    xml = _file(root / "src/main/AndroidManifest.xml", 64 << 10)
    app = ET.parse(xml).getroot().find("application")
    if app is None or app.get(_TAG + "allowBackup") != "false" or app.get(_TAG + "usesCleartextTraffic") != "false":
        raise ValueError("unsafe Preview manifest attributes")
    if app.findall(".//intent-filter/data"):
        raise ValueError("Preview must not claim a broker deep link")
    services = app.findall("service")
    if len(services) != 1:
        raise ValueError("expected exactly one declared Preview worker")
    service = services[0]
    if any(service.get(_TAG + key) != val for key, val in {
        "name": _SERVICE, "exported": "false", "process": ":full_replay",
    }.items()) or service.findall("intent-filter") or service.get(_TAG + "isolatedProcess") not in (None, "false"):
        raise ValueError("wrong Preview replay service contract")
    gradle = _file(root / "build.gradle.kts", 64 << 10).read_text(encoding="utf-8")
    if re.findall(r'applicationId\s*=\s*"([^"]+)"', gradle) != [_ID]:
        raise ValueError("Preview 34 must have its own application ID")


def _archive(root):
    assets = root / "src/main/assets"
    bundle = _file(assets / "tl_runtime.zip", 32 << 20)
    receipt = _file(assets / "tl_runtime.sha256", 66).read_text(encoding="ascii").strip()
    if not _SHA.fullmatch(receipt) or _sha_file(bundle) != receipt:
        raise ValueError("Preview runtime package digest mismatch")
    with zipfile.ZipFile(bundle) as archive:
        members = archive.infolist()
        names = frozenset(member.filename for member in members)
        if (len(members) != len(names) or not 1 <= len(names) <= 3200
                or sum(m.file_size for m in members) > 96 << 20 or not _SYNTHETIC <= names):
            raise ValueError("invalid Preview runtime manifest")
        for member in members:
            name = member.filename
            parts = PurePosixPath(name).parts
            if (not _NAME.fullmatch(name) or "." in parts or ".." in parts
                    or PurePosixPath(name).as_posix() != name or member.is_dir()
                    or member.flag_bits & 1
                    or stat.S_IFMT(member.external_attr >> 16) not in (0, stat.S_IFREG)
                    or any(part.casefold() in {"private", "holdout", "fixtures", "secrets"}
                           for part in parts)
                    or name.casefold().endswith((".pine", ".apk", ".receipt.json"))):
                raise ValueError("unexpected member in Preview runtime")
        if archive.testzip() is not None:
            raise ValueError("Preview runtime CRC failure")
    return receipt, len(names)


def _native(root):
    jni = root / "src/main/jniLibs"
    if jni.is_symlink() or {p.name for p in jni.iterdir()} != {"arm64-v8a"}:
        raise ValueError("mixed or absent Preview ABI directory")
    arm = jni / "arm64-v8a"
    if arm.is_symlink() or not arm.is_dir():
        raise ValueError("unexpected Preview ABI directory")
    names = frozenset(p.name for p in arm.iterdir())
    if not _REQUIRED <= names <= (_REQUIRED | _OPTIONAL):
        raise ValueError("Preview JNI library inventory mismatch")
    for name in sorted(names):
        library = _file(arm / name, 48 << 20)
        elf = inspect(subprocess.check_output(
            ["readelf", "-h", "-lW", "-n", "-d", "--wide", library], text=True),
            "arm64-v8a")
        if frozenset(elf["needed"]) - names - _SYSTEM:
            raise ValueError("missing Preview JNI dependency")
    return len(names)


def audit(root):
    root = Path(root)
    _manifest(root)
    digest, members = _archive(root)
    libs = _native(root)
    return {"scope": "generated_android_host_only", "application_id": _ID, "abi": "arm64-v8a",
            "runtime_sha256": digest, "runtime_members": members, "arm64_libraries": libs,
            "apk_built": False, "installed": False, "android_runtime_tested": False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("generated_android_app", type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(audit(args.generated_android_app), sort_keys=True))
    except (OSError, ValueError, ET.ParseError, zipfile.BadZipFile, subprocess.CalledProcessError):
        parser.exit(1, "Preview 34 host preflight rejected\n")


if __name__ == "__main__":
    main()
