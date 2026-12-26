"""Exercise the offline packaging boundary using invented bytes only."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import assemble_arm64_owner_review as module

class AssembleTest(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.root = Path(d.name)
        self.source = self.root / "code.zip"
        self.files = {k: b"example" for k in module.PUBLIC_FILES}
        self.files.update({f"engine/pine_fake_{i}.py": b"# invented" for i in range(30)})
        self.frozen = {k: b"synthetic example" for k in module.PRIVATE}

    def capsule(self, extra=(), manifest=None):
        with zipfile.ZipFile(self.source, "w") as out:
            for name, raw in [*self.files.items(), *extra]:
                item = zipfile.ZipInfo(module.PUBLIC_ROOT + name)
                item.external_attr = 0o100600 << 16
                out.writestr(item, raw)
            item = zipfile.ZipInfo(module.PUBLIC_ROOT + "source-manifest.json")
            item.external_attr = 0o100600 << 16
            out.writestr(item, module._json(manifest or {
                "schema": 1, "commit": "1"*40, "git_tree": "2"*40,
                "members": {k: module._pin(v) for k, v in self.files.items()},
            }))
        return module._pin(self.source.read_bytes())

    def test_assemble_exact_sealed_reproducible_and_no_running(self):
        sha = self.capsule()
        with patch.object(module, "read_verified_input", return_value=self.frozen):
            first = module.assemble(self.source, sha, self.root/"old", self.root/"A")
            second = module.assemble(self.source, sha, self.root/"old", self.root/"B",
                                     first["manifest_sha256"])
            self.assertEqual(first, second)
            self.assertFalse(first["replay_executed"])
            self.assertEqual((self.root/"A").stat().st_mode & 0o777, 0o600)
            self.assertEqual((self.root/"A").read_bytes(), (self.root/"B").read_bytes())
            with zipfile.ZipFile(self.root/"A") as f:
                self.assertEqual(f.read(module.COLD_QA_ROOT + "private/ahv.pine"), b"synthetic example")
            with self.assertRaises(FileExistsError):
                module.assemble(self.source, sha, self.root/"old", self.root/"A")
            with self.assertRaisesRegex(ValueError, "does not match reviewed manifest"):
                module.assemble(self.source, sha, self.root/"old", self.root/"C", "0"*64)
            self.assertFalse((self.root/"C").exists())

    def test_capsule_pin_checked_before_private_read(self):
        self.capsule()
        with patch.object(module, "read_verified_input") as private:
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                module.assemble(self.source, "0"*64, self.root/"old", self.root/"out")
            private.assert_not_called()

    def test_capsule_rejects_private_inputs_and_traversal(self):
        for name in ("private/ahv.pine", "engine/../escape", "engine/_tz/UTC"):
            with self.subTest(name=name):
                sha = self.capsule(extra=[(name, b"invented")])
                with self.assertRaisesRegex(ValueError, "Unexpected capsule member"):
                    module.read_capsule(self.source, sha)

    def test_refuses_symlink_input_and_output(self):
        sha = self.capsule()
        link = self.root/"link"
        link.symlink_to(self.source)
        with self.assertRaises(OSError):
            module.read_capsule(link, sha)
        with patch.object(module, "read_verified_input", return_value=self.frozen):
            with self.assertRaises(OSError):
                module.assemble(self.source, sha, self.root/"old", link)
        self.assertEqual(module._pin(self.source.read_bytes()), sha)

    def test_rejects_member_digest_mismatch_even_with_correct_zip_hash(self):
        sha = self.capsule(manifest={"schema": 1, "git_tree": "2"*40,
                                    "commit": "1"*40, "members": {}})
        with self.assertRaisesRegex(ValueError, "manifest mismatch"):
            module.read_capsule(self.source, sha)

if __name__ == "__main__":
    unittest.main()
