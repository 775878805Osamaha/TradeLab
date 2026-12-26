import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from . import preview34_host_preflight as gate


class HostPreflightTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        main = self.root / "src/main"
        self.manifest = main / "AndroidManifest.xml"
        self.arm = main / "jniLibs/arm64-v8a"
        self.arm.mkdir(parents=True)
        self.assets = main / "assets"
        self.assets.mkdir()
        self.manifest.write_text(
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
            '<application android:allowBackup="false" android:usesCleartextTraffic="false">'
            f'<service android:name="{gate._SERVICE}" android:exported="false" android:process=":full_replay"/>'
            '</application></manifest>')
        (self.root / "build.gradle.kts").write_text(f'applicationId = "{gate._ID}"\nminSdk = 24')
        for name in gate._REQUIRED:
            (self.arm / name).write_bytes(b"elf-test-input")
        self.expected = {name: hashlib.sha256(b"source").hexdigest() for name in gate._SYNTHETIC}
        self.enterContext(patch.object(gate, "_expected_modules", return_value=self.expected))
        self.kotlin = self.root / gate._HOST_SOURCE_DIR
        self.kotlin.mkdir(parents=True)
        for name in gate._HOST_SOURCES:
            source = gate._REPO / "flutter_app/tool/engineering_preview" / name
            (self.kotlin / name).write_bytes(source.read_bytes())
        self.java = self.root / "src/main/java/com/example/tradelab_flutter/PreviewHistoryAdmission.java"
        self.java.parent.mkdir(parents=True)
        self.java.write_bytes((gate._REPO / "flutter_app/tool/engineering_preview" / self.java.name).read_bytes())
        self._make_zip()

    def _make_zip(self, extra=(), exclude=(), replaced=()):
        path = self.assets / "tl_runtime.zip"
        with zipfile.ZipFile(path, "w") as archive:
            baseline = gate._SYNTHETIC | {gate._STDLIB + "os.py", gate._STDLIB + "encodings/__init__.py"}
            for name in (baseline - set(exclude)) | set(extra):
                archive.writestr(name, "replaced" if name in replaced else "source")
        (self.assets / "tl_runtime.sha256").write_text(hashlib.sha256(path.read_bytes()).hexdigest() + "\n")

    def test_preflight_is_not_device_or_build_evidence(self):
        with patch.object(gate.subprocess, "check_output", return_value="fixture"), \
                patch.object(gate, "inspect", return_value={"needed": ["libc.so"]}):
            receipt = gate.audit(self.root)
        self.assertEqual(receipt["arm64_libraries"], len(gate._REQUIRED))
        self.assertTrue(receipt["project_modules_source_bound"])
        self.assertTrue(receipt["native_host_source_bound"])
        self.assertEqual(set(receipt["arm64_library_sha256"]), gate._REQUIRED)
        self.assertFalse(receipt["apk_built"])
        self.assertFalse(receipt["installed"])
        self.assertFalse(receipt["android_runtime_tested"])

    def test_reject_broker_scheme_or_shared_identity(self):
        path = self.root / "build.gradle.kts"
        path.write_text('applicationId = "com.tradelab.engineeringpreview33"')
        with self.assertRaises(ValueError):
            gate.audit(self.root)
        path.write_text(f'applicationId = "{gate._ID}"\nminSdk = 24')
        self.manifest.write_text(self.manifest.read_text().replace("</application>",
            '<activity><intent-filter><data android:scheme="broker"/></intent-filter></activity></application>'))
        with self.assertRaises(ValueError):
            gate.audit(self.root)

    def test_reject_digest_private_members_and_missing_worker(self):
        (self.assets / "tl_runtime.sha256").write_text("0" * 64)
        with self.assertRaises(ValueError):
            gate.audit(self.root)
        for name in ("modules/../input", "modules/holdout/data.py", "modules/replay.pine"):
            self._make_zip(extra=[name])
            with self.assertRaises(ValueError):
                gate.audit(self.root)
        self._make_zip(exclude=["modules/replay_lab/full_context_android.py"])
        with self.assertRaises(ValueError):
            gate.audit(self.root)

    def test_reject_exported_service_and_mixed_abi(self):
        old = self.manifest.read_text()
        self.manifest.write_text(old.replace('exported="false"', 'exported="true"'))
        with self.assertRaises(ValueError):
            gate.audit(self.root)
        self.manifest.write_text(old)
        (self.arm.parent / "x86_64").mkdir()
        with self.assertRaises(ValueError):
            gate.audit(self.root)

    def test_reject_resealed_module_changes_and_unexpected_modules(self):
        self._make_zip(replaced=["modules/replay_lab/full_context_android.py"])
        with self.assertRaisesRegex(ValueError, "differs from audited source"):
            gate.audit(self.root)
        self._make_zip(extra=["modules/owner_strategy.py"])
        with self.assertRaisesRegex(ValueError, "module inventory"):
            gate.audit(self.root)
        self._make_zip(extra=[gate._STDLIB+"OS.py"])
        with self.assertRaisesRegex(ValueError, "unexpected member"):
            gate.audit(self.root)
        self._make_zip(exclude=[gate._STDLIB+"os.py"])
        with self.assertRaisesRegex(ValueError, "standard library"):
            gate.audit(self.root)

    def test_reject_unapproved_history_importer_or_trust_anchor(self):
        self.java.write_bytes(self.java.read_bytes() + b"// changed")
        with self.assertRaisesRegex(ValueError, "host source differs"):
            gate._host_sources(self.root)
        self.java.write_bytes((gate._REPO / "flutter_app/tool/engineering_preview" / self.java.name).read_bytes())
        (self.assets / "tl_history_owner_spki.der").write_bytes(b"unapproved")
        with self.assertRaisesRegex(ValueError, "unexpected Preview history trust anchor"):
            gate._host_sources(self.root)

    def test_reject_modified_worker_or_extra_activity(self):
        path = self.kotlin / "PreviewFullReplayService.kt"
        content = path.read_bytes()
        path.write_bytes(content + b"// modified")
        with self.assertRaisesRegex(ValueError, "host source differs"):
            gate.audit(self.root)
        path.write_bytes(content)
        (self.kotlin / "ForeignActivity.kt").write_bytes(b"not approved")
        with self.assertRaisesRegex(ValueError, "host|Activity"):
            gate.audit(self.root)

    def test_reject_android_identity_permissions_and_sdk_drift(self):
        original = self.manifest.read_text()
        for altered in (original.replace("<manifest ", '<manifest android:sharedUserId="preview33" '),
                        original.replace("<application ", '<application android:backupAgent=".Agent" '),
                        original.replace("<application ", '<uses-permission android:name="android.permission.CAMERA"/><application ')):
            self.manifest.write_text(altered)
            with self.assertRaises(ValueError):
                gate.audit(self.root)
        self.manifest.write_text(original)
        file = self.root / "build.gradle.kts"
        file.write_text(file.read_text() + '\napplicationIdSuffix = ".other"')
        with self.assertRaisesRegex(ValueError, "SDK or identity variant"):
            gate.audit(self.root)
