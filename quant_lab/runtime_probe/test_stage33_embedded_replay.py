"""Optional real Linux C/CPython/Dart Replay transport acceptance."""
import json
import os
from pathlib import Path
import subprocess
import sys
import sysconfig
import tempfile
import unittest


HERE = Path(__file__).resolve().parent


class EmbeddedReplayPreviewTest(unittest.TestCase):
    def test_preview_matches_real_process_and_retires_state(self):
        dart = os.environ.get("TRADELAB_DART")
        if not dart or not sys.platform.startswith("linux"):
            self.skipTest("requires TRADELAB_DART and host C/Python toolchain")
        filename = sysconfig.get_config_var("LDLIBRARY")
        library = next((root / filename for root in (
            Path(sys.base_prefix) / "lib", Path(sysconfig.get_config_var("LIBDIR"))
        ) if (root / filename).is_file()), None)
        self.assertIsNotNone(library)
        with tempfile.TemporaryDirectory(prefix="tl-embedded-replay-") as directory:
            bridge = Path(directory) / "libtradelab_pine.so"
            subprocess.run([
                "cc", "-std=c11", "-shared", "-fPIC", "-fvisibility=hidden",
                "-DTL_ENABLE_EMBEDDED_REPLAY=1",
                "-pthread", "-Wall", "-Wextra", "-Werror", "-Wl,-z,defs",
                "-I" + sysconfig.get_path("include"),
                "-Wl,-rpath," + str(library.parent),
                str(HERE / "native.c"), str(library), "-o", str(bridge),
            ], check=True, timeout=30)
            test = subprocess.run([
                dart, str(HERE / "stage33_embedded_replay.dart"),
                str(bridge), sys.base_prefix, str(HERE.parent), sys.executable,
            ], check=True, timeout=45, capture_output=True, text=True)
        self.assertEqual(json.loads(test.stdout), {
            "embedded_native_cli_parity": 9,
            "independent_sessions": True,
            "cancel_fence_and_reopen": True,
        })
