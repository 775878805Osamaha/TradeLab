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
        (self.root / "build.gradle.kts").write_text(f'applicationId = "{gate._ID}"')
        for name in gate._REQUIRED:
            (self.arm / name).write_bytes(b"elf-test-input")
        self._make_zip()

    def _make_zip(self, extra=(), exclude=()):
        path = self.assets / "tl_runtime.zip"
        with zipfile.ZipFile(path, "w") as archive:
            for name in (gate._SYNTHETIC - set(exclude)) | set(extra):
                archive.writestr(name, "test")
        (self.assets / "tl_runtime.sha256").write_text(hashlib.sha256(path.read_bytes()).hexdigest() + "\n")

    def test_preflight_is_not_device_or_build_evidence(self):
        with patch.object(gate.subprocess, "check_output", return_value="fixture"), \
                patch.object(gate, "inspect", return_value={"needed": ["libc.so"]}):
            receipt = gate.audit(self.root)
        self.assertEqual(receipt["arm64_libraries"], len(gate._REQUIRED))
        self.assertFalse(receipt["apk_built"])
        self.assertFalse(receipt["installed"])
        self.assertFalse(receipt["android_runtime_tested"])

    def test_reject_broker_scheme_or_shared_identity(self):
        path = self.root / "build.gradle.kts"
        path.write_text('applicationId = "com.tradelab.engineeringpreview33"')
        with self.assertRaises(ValueError):
            gate.audit(self.root)
        path.write_text(f'applicationId = "{gate._ID}"')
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
