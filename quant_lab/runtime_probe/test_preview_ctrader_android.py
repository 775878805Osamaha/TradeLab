"""Public Android association and signing contract; no build or credentials."""
import importlib.util
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from xml.etree import ElementTree as ET

p = Path(__file__).resolve().parents[2] / "flutter_app/tool/engineering_preview/preview_ctrader_android.py"
spec = importlib.util.spec_from_file_location("preview_ctrader_android", p)
host = importlib.util.module_from_spec(spec)
spec.loader.exec_module(host)
SIGN = ":".join(f"{i:02X}" for i in range(32))
ORIGIN = "https://preview-connection.example.com"


class PreviewCTraderAndroidTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.app = Path(tmp.name)
        android = self.app / "android/app"
        kotlin = android / "src/main/kotlin/com/example/tradelab_flutter"
        kotlin.mkdir(parents=True)
        self.transport = kotlin / "PreviewFullReplayTransport.kt"
        self.transport.write_text(f'if (context.packageName != "{host.BASE_PACKAGE}") return false')
        self.manifest = android / "src/main/AndroidManifest.xml"
        self.manifest.write_text(
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
            '<application><activity android:name=".MainActivity" android:exported="true"/>'
            '<service android:name="com.example.tradelab_flutter.PreviewFullReplayService" '
            'android:exported="false" android:process=":full_replay"/>'
            '</application></manifest>')
        self.gradle = android / "build.gradle.kts"
        self.gradle.write_text(
            f'android {{\ndefaultConfig {{ applicationId = "{host.BASE_PACKAGE}" }}\n'
            'buildTypes { release { signingConfig = signingConfigs.getByName("debug") } }\n}')

    def test_produces_exact_https_return_and_distinct_stable_release_config(self):
        result = host.prepare(self.app, ORIGIN, SIGN)
        data = ET.parse(self.manifest).find("./application/activity/intent-filter")
        self.assertEqual(data.get(host.TAG + "autoVerify"), "true")
        self.assertEqual([node.attrib for node in data.findall("data")], [{
            host.TAG + "scheme": "https", host.TAG + "host": "preview-connection.example.com",
            host.TAG + "path": host.RETURN_PATH,
        }])
        self.assertEqual(result["scope"], "accounts")
        self.assertEqual(result["redirect_uri"], ORIGIN + host.CALLBACK_PATH)
        self.assertEqual(result["assetlinks"][0]["target"]["package_name"], host.PACKAGE)
        self.assertEqual(result["assetlinks"][0]["target"]["sha256_cert_fingerprints"], [SIGN])
        self.assertIn(host.PACKAGE, self.transport.read_text())
        self.assertIn('getByName("brokerPreview")', self.gradle.read_text())
        self.assertNotIn('getByName("debug")', self.gradle.read_text())

    def test_rejects_prod_noncanonical_origins_or_wrong_template_before_changes(self):
        original = self.manifest.read_text()
        for uri in ("http://preview.example.com", "https://" + host.PRODUCTION_HOST,
                    ORIGIN + ":443", ORIGIN + "/", ORIGIN + "?x=1",
                    "https://preview.example.com@other.example.com", "https://a.invalid"):
            with self.subTest(uri=uri), self.assertRaises(ValueError):
                host.prepare(self.app, uri, SIGN)
        self.transport.write_text("different generated app")
        with self.assertRaisesRegex(ValueError, "template"):
            host.prepare(self.app, ORIGIN, SIGN)
        self.assertEqual(self.manifest.read_text(), original)

    def test_attestation_rejects_other_package_cert_abi_and_android_minimum(self):
        badging = f"package: name='{host.PACKAGE}'\nnative-code: 'arm64-v8a'\nsdkVersion:'24'\n"
        certline = "Signer #1 certificate SHA-256 digest: " + SIGN.replace(":", "").lower() + "\n"
        host.assert_attestation(badging, certline, SIGN)
        for base, cert in ((badging.replace(host.PACKAGE, host.BASE_PACKAGE), certline),
                           (badging.replace("'24'", "'34'"), certline),
                           (badging.replace("'arm64-v8a'", "'arm64-v8a' 'x86_64'"), certline),
                           (badging, certline.replace("000102", "000103")),
                           (badging, certline + certline.replace("#1", "#2"))):
            with self.assertRaises(ValueError):
                host.assert_attestation(base, cert, SIGN)

    def test_update_report_rejects_wrong_identity_or_nonincreasing_version(self):
        def report(code):
            return (f"package: name='{host.PACKAGE}' versionCode='{code}' versionName='0.58.0'\n"
                    "native-code: 'arm64-v8a'\nsdkVersion:'24'\n")
        cert = "Signer #1 certificate SHA-256 digest: " + SIGN.replace(":", "") + "\n"
        old, new = report(582001), report(582002)
        receipt = host.check_update_reports(old, cert, new, cert, SIGN)
        self.assertEqual(receipt['installed_code'], 582001)
        self.assertEqual(receipt['candidate_code'], 582002)
        self.assertFalse(receipt['device_verified'])
        for invalid in [old, report(582000), report(0), report('582002.5'),
                        report(''), report(2147483648), new + new,
                        new.replace(host.PACKAGE, host.BASE_PACKAGE),
                        new.replace("arm64-v8a", "x86_64"),
                        new + "application-debuggable\n",
                        new.replace("versionName", "versionCode")]:
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                host.check_update_reports(old, cert, invalid, cert, SIGN)
        for invalid in (cert.replace("#1", "#2"), cert + "Signer #2 certificate SHA-256 digest: malformed\n",
                        cert + "Signer #1 certificate DN: O=Android, CN=Android Debug\n"):
            with self.assertRaises(ValueError):
                host.check_update_reports(old, cert, new, invalid, SIGN)
        wrong = cert.replace("000102", "000103")
        for a, b in [(wrong, cert), (cert, wrong), (wrong, wrong)]:
            with self.assertRaises(ValueError):
                host.check_update_reports(old, a, new, b, SIGN)
        with self.assertRaises(ValueError):
            host.check_update_reports(report(582003), cert, new, cert, SIGN)
        with self.assertRaises(ValueError):
            host.check_update_reports(report(562001), cert, report(572001), cert, SIGN)

    def test_update_cli_checks_both_local_packages_without_build_or_network(self):
        from contextlib import redirect_stdout
        from io import StringIO
        import json
        from unittest.mock import patch

        def inspect(command, **kwargs):
            self.assertIn(command[-1].name, ('installed.apk', 'candidate.apk'))
            if command[0].name == 'apksigner':
                self.assertEqual(command[1:3], ['verify', '--print-certs'])
                return "Signer #1 certificate SHA-256 digest: " + SIGN.replace(":", "")
            self.assertEqual(command[0].name, 'aapt')
            code = 582001 if command[-1].name == 'installed.apk' else 582002
            return (f"package: name='{host.PACKAGE}' versionCode='{code}'\n"
                    "native-code: 'arm64-v8a'\nsdkVersion:'24'\n")

        arguments = ['preview', '--origin', ORIGIN, '--signer-sha256', SIGN,
                     'attest', '--apk', 'candidate.apk', '--installed-apk', 'installed.apk',
                     '--android-build-tools', 'tools']
        registered = arguments.copy()
        registered[2] = "https://" + host.REGISTERED_VERCEL_HOST
        with patch("sys.argv", registered), patch.object(host.subprocess, "check_output") as probe:
            with self.assertRaisesRegex(ValueError, "approved public signer"):
                host.main()
            probe.assert_not_called()
        out = StringIO()
        with patch('sys.argv', arguments), redirect_stdout(out), \
                patch.object(host.subprocess, 'check_output', side_effect=inspect) as invoked:
            host.main()
        self.assertEqual(invoked.call_count, 4)
        self.assertEqual(json.loads(out.getvalue()), {
            'package': host.PACKAGE, 'installed_code': 582001, 'candidate_code': 582002,
            'scope': 'local_package_metadata_only', 'device_verified': False,
        })

    def test_registered_prepare_requires_ready_provider_and_pinned_signer(self):
        import json

        origin = "https://" + host.REGISTERED_VERCEL_HOST
        signer = host.REGISTERED_VERCEL_SIGNER
        expected = [{"relation": ["delegate_permission/common.handle_all_urls"],
                     "target": {"namespace": "android_app", "package_name": host.PACKAGE,
                                "sha256_cert_fingerprints": [signer]}}]
        original = [p.read_bytes() for p in (self.manifest, self.gradle, self.transport)]
        ready = {"protocol": "tradelab.preview34.ctrader.v1", "enabled": False,
                 "scope": "accounts", "readOnly": True}
        urls = []

        def fetch(url):
            urls.append(url)
            return json.dumps(expected if url.endswith("/assetlinks.json") else ready).encode()

        with self.assertRaisesRegex(ValueError, "approved host and public signer"):
            host.prepare_registered(self.app, origin, SIGN, fetch=fetch)
        self.assertEqual(urls, [])
        with self.assertRaisesRegex(ValueError, "readiness is not live"):
            host.prepare_registered(self.app, origin, signer, fetch=fetch)
        self.assertEqual(original, [p.read_bytes() for p in (self.manifest, self.gradle, self.transport)])
        ready["enabled"] = True
        result = host.prepare_registered(self.app, origin, signer, fetch=fetch)
        self.assertEqual(result["dart_define"], "TRADELAB_PREVIEW_CTRADER_ORIGIN=" + origin)
        self.assertTrue(result["verified_public_gate"])
        self.assertFalse(result["apk_built"])
        self.assertFalse(result["owner_authorization_attempted"])
        self.assertEqual(set(urls), {origin + "/.well-known/assetlinks.json",
                                     origin + "/auth/ctrader/preview34/readiness"})
