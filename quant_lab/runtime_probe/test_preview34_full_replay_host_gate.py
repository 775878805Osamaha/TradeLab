"""Check the generated host configuration without Gradle or an APK."""
import importlib.util
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
import unittest
from xml.etree import ElementTree as ET


ROOT = Path(__file__).resolve().parents[2]
PREPARE = ROOT / "flutter_app/tool/engineering_preview/prepare.py"
TAG = "{http://schemas.android.com/apk/res/android}"


class AndroidHostGateTests(unittest.TestCase):
    @staticmethod
    def _module():
        spec = importlib.util.spec_from_file_location("preview_host_prepare", PREPARE)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module

    def test_default_has_no_worker_and_opt_in_uses_independent_app_id(self):
        module = self._module()
        for opt, identifier in ((False, module.ID), (True, module.FULL_REPLAY_ID)):
            with self.subTest(opt_in=opt), TemporaryDirectory() as directory:
                app = Path(directory)
                android = app / "android/app"
                kotlin = android / "src/main/kotlin/com/example/tradelab_flutter"
                kotlin.mkdir(parents=True)
                (kotlin / "MainActivity.kt").write_text("", encoding="utf-8")
                manifest = android / "src/main/AndroidManifest.xml"
                manifest.write_text(
                    '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
                    '<application/></manifest>', encoding="utf-8")
                gradle = android / "build.gradle.kts"
                gradle.write_text(
                    'android {\ndefaultConfig {\napplicationId = "com.example.tradelab_flutter"\n'
                    'minSdk = flutter.minSdkVersion\n}\n}\n', encoding="utf-8")
                module.host(app, full_replay=opt)
                self.assertFalse((android / "src/androidTest").exists())
                self.assertNotIn("testInstrumentationRunner", gradle.read_text(encoding="utf-8"))
                self.assertIn(f'applicationId = "{identifier}"', gradle.read_text(encoding="utf-8"))
                application = ET.parse(manifest).getroot().find("application")
                self.assertEqual(application.get(TAG + "allowBackup"), "false")
                services = application.findall("service")
                self.assertEqual(len(services), int(opt))
                if opt:
                    self.assertEqual(services[0].get(TAG + "exported"), "false")
                    self.assertEqual(services[0].get(TAG + "process"), ":full_replay")
                else:
                    self.assertNotIn(module.FULL_REPLAY_ID, gradle.read_text(encoding="utf-8"))
        self.assertNotEqual(module.ID, module.FULL_REPLAY_ID)

    def test_policy_fixture_is_separate_and_rejects_every_other_identity(self):
        module = self._module()
        with TemporaryDirectory() as directory:
            app = Path(directory)
            android = app / "android/app"
            kotlin = android / "src/main/kotlin/com/example/tradelab_flutter"
            kotlin.mkdir(parents=True)
            (kotlin / "MainActivity.kt").write_text("", encoding="utf-8")
            manifest = android / "src/main/AndroidManifest.xml"
            seed = ('<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
                    '<application/></manifest>')
            manifest.write_text(seed, encoding="utf-8")
            gradle = android / "build.gradle.kts"
            gradle.write_text(
                'android {\ndefaultConfig {\napplicationId = "com.example.tradelab_flutter"\n'
                'minSdk = flutter.minSdkVersion\n}\n}\n', encoding="utf-8")
            for opt, identity in (
                (False, module._DEVICE_TEST_ID), (True, module.FULL_REPLAY_ID),
                (True, module.ID), (True, "com.tradelab.engineeringpreview34.stage36"),
            ):
                with self.subTest(full_replay=opt, identity=identity), patch.object(module, "FULL_REPLAY_ID", identity):
                    with self.assertRaisesRegex(ValueError, "requires its own"):
                        module.host(app, full_replay=opt, device_policy_test=True)
                    self.assertEqual(manifest.read_text(encoding="utf-8"), seed)
                    self.assertFalse((android / "src/androidTest").exists())
            with patch.object(module, "FULL_REPLAY_ID", module._DEVICE_TEST_ID):
                module.host(app, full_replay=True, device_policy_test=True)
            config = gradle.read_text(encoding="utf-8")
            self.assertIn('testBuildType = "profile"', config)
            runner = "PreviewReplayDirectoryInstrumentation"
            self.assertIn(f'testInstrumentationRunner = "com.example.tradelab_flutter.{runner}"', config)
            self.assertFalse((kotlin / f"{runner}.kt").exists())
            test = android / "src/androidTest/kotlin/com/example/tradelab_flutter" / f"{runner}.kt"
            source = PREPARE.parent / "android_device_test" / test.name
            self.assertEqual(test.read_bytes(), source.read_bytes())
            self.assertFalse(ET.parse(manifest).getroot().findall("instrumentation"))
