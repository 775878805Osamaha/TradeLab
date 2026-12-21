"""Generate an independently identified Engineering Preview host and verified payload."""
import argparse
import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET
import zipfile

ID = "com.tradelab.engineeringpreview33"
LABEL = "TradeLab Engineering Preview 33"
FULL_REPLAY_ID = "com.tradelab.engineeringpreview34"
FULL_REPLAY_LABEL = "TradeLab Engineering Preview 34"
_DEVICE_TEST_ID = "com.tradelab.engineeringpreview34.replayqa39"
_DEVICE_TEST_CLASS = "PreviewReplayDirectoryInstrumentation"
ALLOWED_NATIVE = ("libpython3.14.so", "libcrypto_python.so", "libssl_python.so")
OFFICIAL = "7d4ee7897a964d7045a4f0938d19491583a5e747165d69ad25dfa038189e8ab4"


def host(app, *, full_replay=False, device_policy_test=False, research=False):
    if research and (not full_replay or device_policy_test):
        raise ValueError("research requires the full Replay app host without directory instrumentation")
    if device_policy_test and (not full_replay or FULL_REPLAY_ID != _DEVICE_TEST_ID):
        raise ValueError("directory instrumentation requires its own authorized Android fixture identity")
    android = app / "android/app"
    manifest = android / "src/main/AndroidManifest.xml"
    tag = "{http://schemas.android.com/apk/res/android}"
    ET.register_namespace("android", tag[1:-1])
    tree = ET.parse(manifest)
    root = tree.getroot()
    permission = ET.Element("uses-permission", {tag + "name": "android.permission.INTERNET"})
    root.insert(0, permission)
    application = root.find("application")
    label = FULL_REPLAY_LABEL if full_replay else LABEL
    app_id = FULL_REPLAY_ID if full_replay else ID
    application.attrib.update({tag + "label": label, tag + "allowBackup": "false",
                               tag + "usesCleartextTraffic": "false", tag + "extractNativeLibs": "true"})
    for intent in application.findall(".//intent-filter"):
        if intent.find("data") is not None:
            raise ValueError("preview must not claim an existing OAuth scheme")
    if full_replay:
        ET.SubElement(application, "service", {tag + "name":
            "com.example.tradelab_flutter.PreviewFullReplayService",
            tag + "exported": "false", tag + "process": ":full_replay"})
    if research:
        ET.SubElement(application, "service", {tag + "name":
            "com.example.tradelab_flutter.PreviewQuantResearchService",
            tag + "exported": "false", tag + "process": ":quant_research"})
    tree.write(manifest, encoding="utf-8", xml_declaration=True)
    target = android / "build.gradle.kts"
    data = target.read_text()
    data, n = re.subn(r'applicationId\s*=\s*"com\.example\.tradelab_flutter"', f'applicationId = "{app_id}"', data)
    data, m = re.subn(r'minSdk\s*=\s*flutter\.minSdkVersion', 'minSdk = 24', data)
    if n != 1 or m != 1 or data.count("android {") != 1:
        raise ValueError("unexpected generated Flutter Gradle template")
    data = data.replace("android {", "android {\n    packaging { jniLibs { useLegacyPackaging = true } }\n", 1)
    if device_policy_test:
        if data.count("defaultConfig {") != 1 or re.search(r"\b(testBuildType|testInstrumentationRunner)\b", data):
            raise ValueError("unexpected generated instrumentation configuration")
        data = data.replace("android {", 'android {\n    testBuildType = "profile"', 1)
        data = data.replace("defaultConfig {", "defaultConfig {\n"
            f'        testInstrumentationRunner = "com.example.tradelab_flutter.{_DEVICE_TEST_CLASS}"', 1)
        test = android / "src/androidTest/kotlin/com/example/tradelab_flutter" / f"{_DEVICE_TEST_CLASS}.kt"
        test.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(Path(__file__).parent / "android_device_test" / test.name, test)
    target.write_text(data)
    kt = android / "src/main/kotlin/com/example/tradelab_flutter/MainActivity.kt"
    if not kt.is_file():
        raise ValueError("unexpected generated Flutter namespace")
    shutil.copyfile(Path(__file__).with_name("MainActivity.kt"), kt)
    for name in ("PreviewFullReplayService.kt", "PreviewFullReplayTransport.kt", "PreviewReplayDirectory.kt"):
        shutil.copyfile(Path(__file__).with_name(name), kt.with_name(name))

    java = (android / "src/main/java/com/example/tradelab_flutter/PreviewHistoryAdmission.java")
    java.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(Path(__file__).with_name(java.name), java)
    # No production key by default. Only an owner-approved public trust anchor
    # checked into the isolated build configuration can enable the import.
    trust_key = Path(__file__).with_name("tl_history_owner_spki.der")
    if full_replay and trust_key.is_file():
        key_bytes = trust_key.read_bytes()
        if not 0 < len(key_bytes) <= 256:
            raise ValueError("invalid history owner trust key")
        assets = android / "src/main/assets"
        assets.mkdir(parents=True, exist_ok=True)
        (assets / trust_key.name).write_bytes(key_bytes)


def binary(prefix, products, android, repo, *, full_replay=False, research=False):
    if research and not full_replay:
        raise ValueError("research requires the full Replay app host")
    sys.path.insert(0, str(repo / "quant_lab"))
    from runtime_probe.android_stage12_bundle import local_sources, elf_abi
    from runtime_probe.android_stage15_package import inspect
    from runtime_probe.android_quant_payload import (SQLITE_EXTENSION, SQLITE_EXTENSION_SHA,
        SQLITE_LIBRARY, SQLITE_LIBRARY_SHA, clean_upstream_runpath, research_sources, verify_sqlite_bytes)
    lib = android / "src/main/jniLibs/arm64-v8a"
    lib.mkdir(parents=True, exist_ok=True)
    assets = android / "src/main/assets"
    assets.mkdir(exist_ok=True)
    paths = {name: prefix / "lib" / name for name in ALLOWED_NATIVE}
    paths["libtradelab_pine.so"] = products / "libtradelab_pine.so"
    if research:
        sqlite = prefix / "lib" / SQLITE_LIBRARY
        extension = prefix / "lib/python3.14" / SQLITE_EXTENSION
        verify_sqlite_bytes(extension, SQLITE_EXTENSION_SHA, extension=True)
        with TemporaryDirectory(prefix="tl-sqlite-lib-") as temp:
            staged = Path(temp) / SQLITE_LIBRARY
            staged.write_bytes(clean_upstream_runpath(sqlite))
            verify_sqlite_bytes(staged, SQLITE_LIBRARY_SHA, extension=False)
            shutil.copyfile(staged, lib / SQLITE_LIBRARY)
    if full_replay:
        paths["libtl_full_replay_jni.so"] = products / "libtl_full_replay_jni.so"
    # Extra engine-specific C is allowed only from the NDK build, never from owner data.
    for name in ("libtl_replay_tape.so", "libtl_checkpoint_bind.so"):
        if (products / name).is_file():
            paths[name] = products / name
    allowed = set(paths) | ({SQLITE_LIBRARY} if research else set()) | {"libc.so", "libm.so", "libdl.so", "liblog.so", "libz.so", "libandroid.so", "libmediandk.so"}
    for name, source in paths.items():
        if elf_abi(source) != "arm64-v8a":
            raise ValueError("unexpected native library ABI")
        report = inspect(subprocess.check_output(["readelf", "-h", "-lW", "-n", "-d", "--wide", source],
            text=True), "arm64-v8a")
        if set(report["needed"]) - allowed:
            raise ValueError("unresolved preview native dependency")
        shutil.copyfile(source, lib / name)
    mapping = {}
    root = prefix / "lib/python3.14"
    for path in sorted(root.rglob("*")):
        rel = path.relative_to(root)
        if path.is_symlink():
            raise ValueError("symlink in approved standard library")
        # Embedded offline runtime has no installer. Never bundle pip wheels.
        if (not path.is_file() or rel.parts[0] in ("test", "site-packages", "ensurepip") or
                "__pycache__" in rel.parts or path.suffix == ".pyc" or
                (path.suffix == ".so" and (path.name.startswith(("_test", "xx", "_xx", "_ctypes_test.", "_remote_debugging.", "_sqlite3")) and
                 not (research and rel.as_posix() == SQLITE_EXTENSION)))):
            continue
        if path.suffix == ".so":
            report = inspect(subprocess.check_output(["readelf", "-h", "-lW", "-n", "-d", "--wide", path],
                text=True), "arm64-v8a")
            if set(report["needed"]) - allowed:
                raise ValueError("unresolved approved extension dependency: " + path.name)
        mapping["python/lib/python3.14/" + rel.as_posix()] = path.read_bytes()
    q = repo / "quant_lab"
    for module in local_sources(q):
        mapping["modules/" + module] = (q / module).read_bytes()
    # Fixed in-repo Replay modules only. No indicator sources, data or receipts.
    for module in ("replay_worker.py", "android_preview_replay.py"):
        file = q / "runtime_probe" / module
        if file.is_file():
            mapping["modules/runtime_probe/" + module] = file.read_bytes()
    if full_replay:
        mapping["modules/full_replay_runtime/ahv10_state_receipt.py"] = (
            Path(__file__).with_name("full_replay_runtime_fingerprint.py").read_bytes()
        )
        for module in ("full_context_ipc.py", "full_context_android.py", "full_context_synthetic.py"):
            mapping["modules/replay_lab/" + module] = (q / "replay_lab" / module).read_bytes()
        # Read-only sealed history uses hashlib/HMAC/zlib, not the excluded
        # upstream Android SQLite binary. Source only: no database, secret,
        # archive, strategy fixture, or owner provisioning is embedded.
        for module in ("__init__.py", "schema.py", "sealed.py", "backtest.py", "preview.py", "strategy_replay.py",
                   "android_public.py", "android_resume.py", "binance_archive.py", "binance_reviewed_1m.py", "on_demand.py"):
            mapping["modules/history_engine/" + module] = (q / "history_engine" / module).read_bytes()
        trust_key = assets / "tl_history_owner_spki.der"
        if trust_key.is_file():
            mapping["modules/runtime_probe/tl_history_owner_sha256"] = hashlib.sha256(trust_key.read_bytes()).digest()
    if research:
        for key, source in research_sources(q).items():
            mapping[key] = source.read_bytes()
    for path in sorted(q.glob("pine_*.py")):
        if not any(label in path.name for label in ("acceptance", "native_sources")) and path.is_file():
            mapping["modules/" + path.name] = path.read_bytes()
    for name in ("UTC", "Etc/UTC", "America/New_York", "Asia/Aden", "Europe/London"):
        parent = "modules/tzdata/zoneinfo"
        mapping["modules/tzdata/__init__.py"] = b""
        for part in name.split("/")[:-1]:
            mapping[parent + "/__init__.py"] = b""
            parent += "/" + part
        mapping[parent + "/__init__.py"] = b""
        mapping[parent + "/" + name.split("/")[-1]] = (Path("/usr/share/zoneinfo") / name).read_bytes()
    if len(mapping) > 3200 or sum(map(len, mapping.values())) > 96 << 20:
        raise ValueError("preview runtime budget exceeded")
    archive = assets / "tl_runtime.zip"
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as zipped:
        for name, contents in sorted(mapping.items()):
            if not re.fullmatch(r"(?:python|modules)(?:/[a-zA-Z0-9_.+@-]+)+", name):
                raise ValueError("unsafe packaged runtime member: " + name)
            item = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            zipped.writestr(item, contents, compress_type=zipfile.ZIP_DEFLATED)
    if archive.stat().st_size > 32 << 20:
        raise ValueError("preview compressed runtime budget exceeded")
    (assets / "tl_runtime.sha256").write_text(hashlib.sha256(archive.read_bytes()).hexdigest() + "\n")
    print(f"Audited {len(paths) + int(research)} ARM64 libraries and {len(mapping)} runtime files.")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--repo", required=True, type=Path)
    p.add_argument("--prefix", required=True, type=Path)
    p.add_argument("--products", required=True, type=Path)
    p.add_argument("--full-replay", action="store_true", help="synthetic Preview route only")
    p.add_argument("--device-policy-test", action="store_true",
                   help="generate separate Replay QA instrumented test sources; does not build")
    p.add_argument("--research", action="store_true", help="opt-in fixed Android Quant worker and pinned SQLite payload")
    args = p.parse_args()
    app = args.repo.resolve() / "flutter_app"
    host(app, full_replay=args.full_replay, device_policy_test=args.device_policy_test, research=args.research)
    binary(args.prefix.resolve(), args.products.resolve(), app / "android/app", args.repo.resolve(),
        full_replay=args.full_replay, research=args.research)


if __name__ == "__main__":
    main()
