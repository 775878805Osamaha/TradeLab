from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from runtime_probe.android_stage15_package import (
    cpython_test_suite_path, inspect, inventory, pine_only_sqlite, stage,
)
from runtime_probe.android_stage12_bundle import digest


MODEL = """  Class: ELF64
  Data: 2's complement, little endian
  Type: DYN (Shared object file)
  Machine: AArch64
  LOAD 0x1000 0x5000 0x5000 0x020 0x020 R E 0x4000
  (NEEDED) Shared library: [libc.so]
  (SONAME) Library soname: [libsample.so]
  Android 0x00000084 NT_VERSION (version) description data: 18 00 00 00
"""


class AndroidPackageTest(unittest.TestCase):
    def test_gnu_note_and_memory_congruence(self):
        answer = inspect(MODEL, "arm64-v8a")
        self.assertEqual([16384], answer["load_alignments"])
        self.assertEqual(24, answer["minimum_android_api"])
        self.assertEqual("libsample.so", answer["soname"])

    def test_llvm_multiline_note(self):
        self.assertEqual(24, inspect(MODEL.replace(
            "NT_VERSION (version) description", "NT_ANDROID_TYPE_IDENT\n description"),
            "arm64-v8a")["minimum_android_api"])

    def test_reject_wrong_machine_or_api(self):
        for text in (MODEL.replace("AArch64", "Advanced Micro Devices X86-64"),
                     MODEL.replace("18 00 00 00", "19 00 00 00")):
            with self.subTest(text=text), self.assertRaises(ValueError):
                inspect(text, "arm64-v8a")

    def test_reject_incompatible_loads(self):
        for altered in (MODEL.replace("0x4000", "0x1000"),
                        MODEL.replace("0x5000", "0x5001"),
                        MODEL.replace("R E", "RWE"),
                        MODEL.replace("0x4000", "0x6000")):
            with self.subTest(altered=altered), self.assertRaises(ValueError):
                inspect(altered, "arm64-v8a")

    def test_reject_host_paths_abi_dependencies_and_wrong_interpreter(self):
        for extra in ("(RUNPATH) Library runpath: [/usr/local/lib]",
                      "(NEEDED) Shared library: [/host/libc.so]",
                      "1: abort@GLIBC_2.0",
                      "[Requesting program interpreter: /lib64/ld-linux.so.2]"):
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                inspect(MODEL + extra, "arm64-v8a")

    def test_allow_only_standard_android_pie_interpreter(self):
        pie = MODEL.replace("  (SONAME) Library soname: [libsample.so]\n", "")
        with self.assertRaises(ValueError):
            inspect(pie, "arm64-v8a", executable=True)
        self.assertEqual(24, inspect(pie + "[Requesting program interpreter: /system/bin/linker64]",
                                     "arm64-v8a", executable=True)["minimum_android_api"])

    def test_reject_lib_tree_link_escape(self):
        with tempfile.TemporaryDirectory() as folder:
            parent = Path(folder)
            root = parent / "lib"
            root.mkdir()
            outside = parent / "outside.so"
            outside.write_bytes(b"test")
            (root / "escape.so").symlink_to(outside)
            with self.assertRaises(ValueError):
                inventory(root)

    def test_sqlite_profile_does_not_drop_unrelated_extensions(self):
        self.assertTrue(pine_only_sqlite("libsqlite3.so.0"))
        self.assertTrue(pine_only_sqlite(
            "python3.14/lib-dynload/_sqlite3.cpython-314-aarch64-linux-android.so"))
        self.assertFalse(pine_only_sqlite("python3.14/lib-dynload/_sqlite3-custom.so"))
        self.assertFalse(pine_only_sqlite("libssl_python.so"))

    def test_slim_profile_omits_only_cpython_test_tree(self):
        self.assertTrue(cpython_test_suite_path("python3.14/test/libregrtest/main.py"))
        self.assertTrue(cpython_test_suite_path("python3.14/test/certdata/fixture.pem"))
        for name in ("python3.14/test.py", "python3.14/testdata/file.txt",
                     "python3.14/unittest/test/test_case.py",
                     "python3.14/encodings/__init__.py", "python3.14/lib-dynload/_json.so"):
            self.assertFalse(cpython_test_suite_path(name))

    def test_atomic_materialization_checks_every_file_after_copy(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            prefix = root / "prefix"
            (prefix / "lib").mkdir(parents=True)
            probe = root / "probe"
            probe.mkdir()
            path = probe / "tradelab_pine_smoke"
            path.write_bytes(b"sealed")
            evidence = {"files": {"probe/tradelab_pine_smoke":
                                  {"size": 6, "sha256": digest(path)}}}
            output = root / "output"
            with patch("runtime_probe.android_stage15_package.check", return_value=evidence):
                stage(prefix, probe, output, "arm64-v8a")
                self.assertEqual(0o700, (output / "probe" / path.name).stat().st_mode & 0o777)
                self.assertTrue((output / "package-receipt.json").is_file())
                with self.assertRaises(FileExistsError):
                    stage(prefix, probe, output, "arm64-v8a")
                path.write_bytes(b"edited")
                rejected = root / "rejected"
                with self.assertRaisesRegex(ValueError, "source changed"):
                    stage(prefix, probe, rejected, "arm64-v8a")
                self.assertFalse(rejected.exists())
