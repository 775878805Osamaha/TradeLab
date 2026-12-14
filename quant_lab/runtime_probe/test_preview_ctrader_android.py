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
