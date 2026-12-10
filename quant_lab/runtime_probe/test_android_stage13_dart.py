"""Opt-in Linux Dart/FFI executable test; never reports an Android device result."""
import json
import os
from pathlib import Path
import subprocess
import sys
import sysconfig
import tempfile
import unittest

from .android_stage11_vectors import compare, fixtures

SRC = Path(__file__).resolve().parent


class Stage13DartPoolTests(unittest.TestCase):
    def test_persistent_isolates_cancel_independently_and_recover(self):
        executable = os.environ.get("TRADELAB_DART")
        if not executable:
            self.skipTest("set TRADELAB_DART to the pinned Dart SDK executable")
        dart = Path(executable)
        self.assertTrue(dart.is_absolute() and dart.is_file(), "absolute Dart path required")
        self.assertTrue(sys.platform.startswith("linux"), "this is the Linux Dart test")
        include = Path(sysconfig.get_path("include"))
        linked = sysconfig.get_config_var("LDLIBRARY")
        self.assertTrue(linked and linked.endswith(".so"))
        directories = (Path(sys.base_prefix) / "lib", Path(sysconfig.get_config_var("LIBDIR")))
        pyfile = next((d / linked for d in directories if (d / linked).is_file()), None)
        self.assertTrue((include / "Python.h").is_file() and pyfile is not None)
        with tempfile.TemporaryDirectory(prefix="tradelab-stage13-dart-") as directory:
            work = Path(directory)
            home = work / "home"
            home.mkdir()
            bridge = work / "libtradelab_pine.so"
            subprocess.run(["cc", "-std=c11", "-fPIC", "-shared", "-fvisibility=hidden",
                            "-pthread", "-Wall", "-Wextra", "-Werror", "-Wl,-z,defs",
                            f"-I{include}", f"-Wl,-rpath,{pyfile.parent}",
                            "-Wl,-soname,libtradelab_pine.so", str(SRC / "native.c"),
                            str(pyfile), "-o", str(bridge)], check=True, timeout=30)
            fixtures(work)
            env = {"PATH": os.defpath, "HOME": str(home), "DART_SUPPRESS_ANALYTICS": "true"}
            result = subprocess.run([str(dart), "run", str(SRC / "android_stage13_dart_pool.dart"),
                                     str(bridge), sys.base_prefix, str(SRC.parent), str(work)],
                                    cwd=work, env=env, capture_output=True, text=True,
                                    check=True, timeout=45)
            actual = work / "dart.ndjson"
            actual.write_text(result.stdout)
            self.assertEqual(compare(work / "expected.txt", actual), 5)
            receipt = json.loads(result.stderr.splitlines()[-1])
            self.assertTrue(receipt["cancelled_isolated"])
            self.assertEqual(receipt["ffi"], "persistent_two_isolates")
            for field in ("python_init_us", "two_workers_us", "jobs_us"):
                self.assertGreater(receipt[field], 0)
