"""Check the generated host configuration without Gradle or an APK."""
import importlib.util
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from xml.etree import ElementTree as ET


ROOT = Path(__file__).resolve().parents[2]
PREPARE = ROOT / "flutter_app/tool/engineering_preview/prepare.py"
TAG = "{http://schemas.android.com/apk/res/android}"


class AndroidHostGateTests(unittest.TestCase):
    def test_default_has_no_worker_and_opt_in_uses_independent_app_id(self):
        spec = importlib.util.spec_from_file_location("preview_host_prepare", PREPARE)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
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
