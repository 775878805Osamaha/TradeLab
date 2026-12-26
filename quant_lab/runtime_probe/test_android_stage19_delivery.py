import hashlib
from pathlib import Path
import tarfile
import tempfile
import unittest

from runtime_probe.android_stage19_delivery import archive, C_SOURCES, NAME, verify_native_sources


class AndroidStage19DeliveryTest(unittest.TestCase):
    def test_native_sources_changed_or_unreviewed_are_not_reused(self):
        with tempfile.TemporaryDirectory() as root:
            source = Path(root) / "runtime_probe"
            source.mkdir()
            for name in C_SOURCES:
                (source / name).write_bytes(name.encode())
            reviewed = {name: hashlib.sha256(name.encode()).hexdigest() for name in C_SOURCES}
            self.assertEqual(verify_native_sources(Path(root), reviewed), reviewed)
            (source / C_SOURCES[0]).write_text("new C source")
            with self.assertRaisesRegex(ValueError, "rebuild"):
                verify_native_sources(Path(root), reviewed)
            with self.assertRaisesRegex(ValueError, "independently reviewed"):
                verify_native_sources(Path(root), {})

    def test_deterministic_archive_and_member_permissions(self):
        with tempfile.TemporaryDirectory() as root:
            staging = Path(root) / "staging"
            staging.mkdir()
            (staging / "nested").mkdir()
            (staging / "nested" / "file.txt").write_text("fixture")
            (staging / "tradelab_pine_smoke").write_text("executable fixture")
            paths = [Path(root) / name for name in ("one.tar.gz", "two.tar.gz")]
            self.assertEqual(archive(staging, paths[0]), archive(staging, paths[1]))
            self.assertEqual(paths[0].stat().st_mode & 0o777, 0o600)
            with tarfile.open(paths[0], "r:gz") as delivered:
                self.assertEqual(delivered.getmember(NAME + "/nested/file.txt").mode, 0o600)
                self.assertEqual(delivered.getmember(NAME + "/tradelab_pine_smoke").mode, 0o700)
            with self.assertRaises(FileExistsError):
                archive(staging, paths[0])


if __name__ == "__main__":
    unittest.main()
