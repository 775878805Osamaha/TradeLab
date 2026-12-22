import unittest
import ep39_delivery as d


class Gate(unittest.TestCase):
    def test_identity(self):
        badge = ("package: name='"+d.broker.PACKAGE+"' versionCode='592001' versionName='0.59.0'\n"
                 "sdkVersion:'24'\nnative-code: 'arm64-v8a'\n")
        signer = "Signer #1 certificate SHA-256 digest: "+d.ep39_source.EP38_CERT+"\n"
        d.identity(badge, signer)
        for k,v in [('592001','582001'),('arm64-v8a','x86'),('ctrader','other'),('24','34')]:
            with self.assertRaises(ValueError):
                d.identity(badge.replace(k,v), signer)
        for text in [signer+signer, signer.replace(d.ep39_source.EP38_CERT,'0'*64)]:
            with self.assertRaises(ValueError):
                d.identity(badge,text)
        with self.assertRaises(ValueError):
            d.identity(badge+'application-debuggable\n',signer)

    def test_outer_member_policy(self):
        from io import BytesIO
        from zipfile import ZipFile, ZipInfo
        def verify(path, mode=0):
            with ZipFile(BytesIO(), 'w') as archive:
                info = ZipInfo(path)
                info.external_attr = mode << 16
                archive.writestr(info, b'inert')
                d.verify_members(archive)
        verify('assets/')
        verify('assets/tl_runtime.zip')
        verify('META-INF/CERT.RSA')
        for path in ('assets/./key', 'assets//key', 'assets/../key', '/assets/key',
                     'assets/holdout/data', 'assets/key.PEM', 'assets/a.apk',
                     r'assets\key', 'C:/key', 'assets/line\nbreak', 'assets//'):
            with self.subTest(path=path), self.assertRaises(ValueError):
                verify(path)
        with self.assertRaises(ValueError):
            verify('assets/link', 0o120777)

    def test_owner_receipt_is_separate(self):
        receipt = d.owner_contract()
        self.assertEqual(receipt["runtime_members"], 961)
        self.assertEqual(receipt["project_hashes"][d.MEMBER], d.sha(bytes.fromhex(d.ANCHOR)))
        self.assertEqual(len(receipt["extension_sha256"]), 52)
        with self.assertRaises(ValueError):
            d.ep39_native.verify(receipt, "research")

    def test_generated_notices_cannot_replace_existing_asset(self):
        from pathlib import Path
        from tempfile import TemporaryDirectory
        with TemporaryDirectory() as tmp:
            app = Path(tmp).resolve()
            path = d.ep39_source.stage_notices(app)
            self.assertEqual(path, app / "src/main/assets/THIRD-PARTY-NOTICES.zip")
            self.assertEqual(d.sha(path.read_bytes()), d.ep39_source.NOTICE_PIN)
            with self.assertRaises(FileExistsError):
                d.ep39_source.stage_notices(app)

    def test_inert_round_trip(self):
        self.assertEqual(d.smoke('a'*40)['negative_cases'],12)
