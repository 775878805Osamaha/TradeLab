#!/usr/bin/env bash
# Compile Android native libraries and inspect generated source/asset layout.
# No Gradle, packaging/signing of APKs, emulator, or ADB actions are used.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../../.." && pwd)"
ndk="$(realpath "$1")"
prefix="$(realpath "$2")"
out="$(realpath -m "$3")"
test ! -e "$out"
mkdir -m 700 "$out"
export PYTHONPATH="$repo/quant_lab"
export PYTHONDONTWRITEBYTECODE=1

bash "$repo/flutter_app/tool/engineering_preview/compile_native.sh" \
  "$ndk" "$prefix" "$out/native" --full-replay

python - "$repo" "$prefix" "$out" <<'PY'
from pathlib import Path
from tempfile import TemporaryDirectory
import importlib.util
import hashlib
import json
import os
import subprocess
import sys
import zipfile

from runtime_probe.android_quant_payload import (SQLITE_EXTENSION, SQLITE_LIBRARY,
    SQLITE_LIBRARY_UPSTREAM_SHA, clean_upstream_runpath)
from runtime_probe.preview34_host_preflight import audit

repo, prefix, out = map(Path, sys.argv[1:])
spec = importlib.util.spec_from_file_location("engineering_prepare",
        repo / "flutter_app/tool/engineering_preview/prepare.py")
prepare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prepare)
ctrader_spec = importlib.util.spec_from_file_location("ctrader_layout",
        repo / "flutter_app/tool/engineering_preview/preview_ctrader_android.py")
ctrader = importlib.util.module_from_spec(ctrader_spec)
ctrader_spec.loader.exec_module(ctrader)
check = importlib.util.spec_from_file_location("payload_inventory",
        repo / "flutter_app/tool/engineering_preview/ep39_payload.py")
payload_inventory = importlib.util.module_from_spec(check)
check.loader.exec_module(payload_inventory)

upstream = prefix / "lib" / SQLITE_LIBRARY
assert hashlib.sha256(upstream.read_bytes()).hexdigest() == SQLITE_LIBRARY_UPSTREAM_SHA
with TemporaryDirectory(prefix="reject-", dir=out) as tmp:
    tampered = Path(tmp) / SQLITE_LIBRARY
    data = bytearray(upstream.read_bytes())
    data[-1] ^= 1
    tampered.write_bytes(data)
    try:
        clean_upstream_runpath(tampered)
    except ValueError:
        pass
    else:
        raise AssertionError("normalizer accepted a modified upstream binary")

for mode in (False, True):
    with TemporaryDirectory(prefix="layout-", dir=out) as cwd:
        folder = Path(cwd)
        host = folder / "android/app"
        main = host / "src/main"
        kotlin = main / "kotlin/com/example/tradelab_flutter"
        kotlin.mkdir(parents=True)
        (kotlin / "MainActivity.kt").touch()
        (main / "AndroidManifest.xml").write_text(
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
            '<application><activity android:name=".MainActivity" android:exported="true"/>'
            '</application></manifest>', encoding="utf8")
        (host / "build.gradle.kts").write_text(
            'android {\n    defaultConfig {\n        applicationId = "com.example.tradelab_flutter"\n'
            '        minSdk = flutter.minSdkVersion\n    }\n'
            '    buildTypes { signingConfig = signingConfigs.getByName("debug") }\n}\n', encoding="utf8")
        prepare.host(folder, full_replay=True, research=mode)
        prepare.binary(prefix, out / "native", host, repo, full_replay=True, research=mode)
        inventory = payload_inventory.inventory(main / "assets/tl_runtime.zip")
        receipt = audit(host, research=mode)
        receipt.update(inventory)
        name = "research" if mode else "replay"
        # Inspect exactly what the generated host would package, not the whole NDK.
        import re
        rows = {}
        libraries = receipt["arm64_library_sha256"]
        platform = {"libc.so","libm.so","libdl.so","liblog.so","libandroid.so","libz.so"}
        with zipfile.ZipFile(main / "assets/tl_runtime.zip") as runtime:
            for member, pin in {**libraries, **receipt["extension_sha256"]}.items():
                if member in libraries:
                    path = main / "jniLibs/arm64-v8a" / member
                else:
                    path = folder / "inspect-extension.so"
                    path.write_bytes(runtime.read(member))
                if hashlib.sha256(path.read_bytes()).hexdigest() != pin:
                    raise ValueError("ELF source drift")
                output = subprocess.check_output(["readelf", "-dW", path], text=True, timeout=15)
                needed = sorted(re.findall(r"\(NEEDED\)[^\n]*?\[([^\]]+)\]", output))
                rows[member] = needed
        unknown = sorted({dep for deps in rows.values() for dep in deps} - set(libraries) - platform)
        (out / f"{name}-links.json").write_text(json.dumps(rows, indent=2, sort_keys=True)+"\n")
        print(name, "ELF linkage", len(rows), "unresolved", unknown)
        if unknown:
            raise ValueError("unreviewed native dependency")

        if not mode:
            assert not (main / "jniLibs/arm64-v8a" / SQLITE_LIBRARY).exists()
        else:
            with zipfile.ZipFile(main / "assets/tl_runtime.zip") as z:
                # Test the exact generated Python module closure on the Linux
                # host without pulling in repository cwd, user site, or system
                # packages. This is separate from the Android native ELF test.
                modules = folder / "python-project"
                for rel in z.namelist():
                    if rel.startswith("modules/"):
                        z.extract(rel, modules)
                code = (
                    "import sys; sys.path.insert(0, sys.argv[1]); "
                    "import desk_agent_android, desk_cash_comparison, desk_provider_controls, sqlite3; "
                    "assert len(desk_provider_controls.provider_status()['providers']) == 7; "
                    "print('packaged project module closure imported on host; sqlite:', sqlite3.sqlite_version)"
                )
                result = subprocess.check_output(
                    [sys.executable, "-I", "-S", "-B", "-c", code, str(modules / "modules")],
                    cwd=folder, env={"LANG": "C.UTF-8"}, timeout=15, text=True)
                receipt["host_project_module_import"] = result.strip()
                receipt["sqlite_extension_sha256"] = hashlib.sha256(
                    z.read("python/lib/python3.14/" + SQLITE_EXTENSION)).hexdigest()
                assert "python/lib/python3.14/" + SQLITE_EXTENSION in z.namelist()
            receipt["upstream_sqlite_mutation_rejected"] = True
            jni = main / "jniLibs/arm64-v8a/libtl_full_replay_jni.so"
            symbols = subprocess.check_output(["readelf", "--dyn-syms", "--wide", jni],
                                              timeout=15, text=True).split()
            stem = "Java_com_example_tradelab_1flutter_PreviewFullReplayService_"
            exports = [stem + key for key in ("bootstrapFixedSynthetic", "bootstrapResearch",
                                                "runFixedSynthetic")]
            assert all(key in symbols for key in exports)
            receipt["verified_jni_exports"] = exports

            # Exercise the existing cTrader identity/layout transform, with
            # fixed public metadata only. No gateway calls or signer secrets.
            from xml.etree import ElementTree as ET
            pos = main / "AndroidManifest.xml"
            before = ET.parse(pos).getroot().find("application")
            services = [x.attrib for x in before.findall("service")]
            public = ctrader.prepare(folder, "https://" + ctrader.REGISTERED_VERCEL_HOST,
                                     ctrader.REGISTERED_VERCEL_SIGNER)
            after = ET.parse(pos).getroot().find("application")
            assert [x.attrib for x in after.findall("service")] == services
            assert public["package"] == ctrader.PACKAGE and public["scope"] == "accounts"
            links = after.findall(".//intent-filter/data")
            assert len(links) == 1 and links[0].get(ctrader.TAG + "path") == ctrader.RETURN_PATH
            assert ('applicationId = "' + ctrader.PACKAGE + '"') in (host / "build.gradle.kts").read_text()
            receipt["integrated_application_id"] = public["package"]
            receipt["integrated_broker_scope"] = public["scope"]
        (out / f"{name}-abi-evidence.json").write_text(json.dumps(receipt, indent=2) + "\n",
                                                         encoding="utf8")
        subprocess.run([sys.executable, repo / "flutter_app/tool/engineering_preview/ep39_owner.py",
                        out, main / "assets/tl_runtime.zip", name], check=True)
        if os.environ.get("TL_EP39_PUBLIC_DER"):
            anchor = Path(os.environ["TL_EP39_PUBLIC_DER"]).read_bytes()
            projected = out / f"{name}-owner.json"
            expected = json.loads(projected.read_text())
            if hashlib.sha256(anchor).hexdigest() != expected["anchor_sha256"]:
                raise ValueError("owner public identity drift")
            assets = main / "assets"
            (assets / "tl_history_owner_spki.der").write_bytes(anchor)
            prepare.binary(prefix, out / "native", host, repo, full_replay=True, research=mode)
            raw = assets / "tl_runtime.zip"
            if hashlib.sha256(raw.read_bytes()).hexdigest() != expected["runtime_sha256"]:
                raise ValueError("unexpected owner payload")
            with zipfile.ZipFile(raw) as bundle:
                if bundle.read("modules/runtime_probe/tl_history_owner_sha256") != hashlib.sha256(anchor).digest():
                    raise ValueError("owner binding missing")
            expected["scope"] = "generated with pinned EP38 public anchor, no APK"
            projected.write_text(json.dumps(expected, indent=2)+"\n")
        print(json.dumps(receipt, sort_keys=True))
PY
