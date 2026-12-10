"""Real Linux C/CPython and Dart integration for the opt-in local editor."""
import json
import os
from pathlib import Path
import subprocess
import sys
import sysconfig
import tempfile
import unittest

from .chart_adapter_vector import SCRIPT, rows
from .contract import execute

HERE = Path(__file__).resolve().parent
INDICATOR = '''//@version=6
indicator("Workspace fixture")
factor = input.int(2, "Multiplier")
plot(close * factor, "Product")
plot(timeframe.period == "5" ? high : low, "Switch")
'''


class Stage16AppWorkspace(unittest.TestCase):
    def test_workspace_against_direct_python(self):
        dart = os.environ.get("TRADELAB_DART")
        if not dart:
            self.skipTest("set TRADELAB_DART for the Linux C/CPython Dart bridge")
        lib_name = sysconfig.get_config_var("LDLIBRARY")
        library = next((directory / lib_name for directory in (
            Path(sys.base_prefix) / "lib", Path(sysconfig.get_config_var("LIBDIR")),
            Path(sysconfig.get_config_var("LIBPL"))
        ) if (directory / lib_name).is_file()), None)
        self.assertIsNotNone(library, "shared Python library required")

        def digest(script, factor=None, frame="1", symbol="TEST:PAIR", edge=None):
            outcome = execute({
                "version": 1, "script": script,
                "inputs": {} if factor is None else {"Multiplier": factor},
                "context": {"symbol": symbol, "timeframe": frame,
                            "mode": "historical" if edge is None else "replay",
                            "statement_budget": 10000},
                "updates": rows if edge is None else rows[:edge],
                "response": "events",
            })
            self.assertTrue(outcome["ok"], outcome)
            return outcome["output_sha256"]

        fixture = {"rows": rows, "indicator": INDICATOR, "strategy": SCRIPT,
                   "indicator_hash": digest(INDICATOR, 2), "strategy_hash": digest(SCRIPT),
                   "edited_hash": digest(INDICATOR, 3, "5", "OTHER:PAIR"),
                   "prefix_hash": digest(INDICATOR, 3, edge=2)}
        with tempfile.TemporaryDirectory(prefix="stage16-pine-app-") as temporary:
            root = Path(temporary)
            bridge = root / "libtradelab_pine.so"
            subprocess.run([
                "cc", "-std=c11", "-fPIC", "-shared", "-fvisibility=hidden",
                "-pthread", "-Wall", "-Wextra", "-Werror", "-Wl,-z,defs",
                f"-I{sysconfig.get_path('include')}", f"-Wl,-rpath,{library.parent}",
                str(HERE / "native.c"), str(library), "-o", str(bridge),
            ], check=True, timeout=30)
            output = subprocess.run([
                dart, str(HERE.parents[1] / "flutter_app/tool/test_pine_workspace_ffi.dart"),
                str(bridge), sys.base_prefix, str(HERE.parent),
            ], input=json.dumps(fixture), cwd=root, env={
                "PATH": os.defpath, "HOME": str(root), "DART_SUPPRESS_ANALYTICS": "true",
                # CPython extension modules on shared distro builds resolve the
                # Python C ABI in the global loader scope. Dart opens our bridge
                # locally; model a native host that already links libpython.
                "LD_PRELOAD": str(library.resolve()),
            }, capture_output=True, text=True, timeout=60)
            self.assertEqual(output.returncode, 0, output.stdout + output.stderr)
            self.assertEqual(json.loads(output.stdout), {"assertions": 27, "ok": True})
