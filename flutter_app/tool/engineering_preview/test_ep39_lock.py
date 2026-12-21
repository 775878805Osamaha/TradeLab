import json
from pathlib import Path
import shutil
import tempfile
import unittest

import ep39_lock as lock
import ep39_native as native
from ep39_profile import product_manifest


class LockTests(unittest.TestCase):
    def test_drift(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            for file in ("pubspec.lock", "gradle.lockfile"):
                shutil.copyfile(lock.LOCKS / file, out / file)
            (out / "pubspec.yaml").write_text(product_manifest((lock.ROOT.parents[1] / "pubspec.yaml").read_text()))
            shutil.copyfile(lock.EVIDENCE / "845ad6da-profile.cdx.json", out / "profile.cdx.json")
            for name in ("online.txt", "offline.txt"):
                (out / name).write_text("\n".join(sorted(lock.expected())) + "\n")
            lock.verify(out)
            for p in out.iterdir():
                data = p.read_bytes()
                p.write_bytes(data + b"junit:junit:4.12\n")
                with self.subTest(name=p.name), self.assertRaises(ValueError):
                    lock.verify(out)
                p.write_bytes(data)

    def test_native(self):
        for mode in ["research", "replay"]:
            r = json.loads((native.EVIDENCE / f"55e067d5-{mode}.json").read_text())
            native.verify(r, mode)
            for name in ("arm64_library_sha256", "extension_sha256", "python_license_sha256",
                         "abi", "project_hashes", "runtime_sha256", "runtime_members", "inspected_member_count"):
                with self.assertRaises(ValueError):
                    native.verify({**r, name: None}, mode)

    def test_license_metadata_distinguishes_missing_and_declared(self):
        from ep39_notices import metadata
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.assertEqual(metadata(root, 'org.sample:lib:1'), [])
            pom = root / 'org.sample/lib/1/cache/lib.pom'
            pom.parent.mkdir(parents=True)
            pom.write_text('<project xmlns="urn:sample"><licenses><license><name>MIT</name>'
                           '</license></licenses></project>')
            self.assertEqual(metadata(root, 'org.sample:lib:1')[0]['license_names'], ['MIT'])
            pom.write_text('<!DOCTYPE invalid>')
            with self.assertRaises(ValueError):
                metadata(root, 'org.sample:lib:1')

    def test_binary_notices_and_exclusions(self):
        from io import BytesIO
        from zipfile import ZipFile
        from ep39_binaries import inspect, review

        def archive(name, content):
            output = BytesIO()
            with ZipFile(output, "w") as z:
                z.writestr(name, content)
            return output.getvalue()

        aar = archive("classes.jar", archive("META-INF/LICENSE.txt", b"terms"))
        notices, _ = inspect(BytesIO(aar))
        self.assertIn("classes.jar!/META-INF/LICENSE.txt", notices)
        for data in (archive("classes.jar", archive("org/junit/Test.class", b"")),
                     archive("jni/x86/test.so", b"wrong architecture"),
                     archive("classes.jar", aar)):
            with self.assertRaises(ValueError):
                inspect(BytesIO(data))
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "files"
            path.write_text("")
            with self.assertRaises(ValueError):
                review(path, Path(tmp))
