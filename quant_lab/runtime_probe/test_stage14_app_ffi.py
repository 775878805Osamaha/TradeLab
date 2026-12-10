"""Compare the Flutter lib's actual Dart FFI integration to direct Python."""
import json
import os
from pathlib import Path
import subprocess
import sys
import sysconfig
import tempfile
import unittest

from .android_stage11_vectors import fixtures
from .benchmark import example
from .contract import encode, execute

HERE = Path(__file__).resolve().parent


class Stage14AppFfi(unittest.TestCase):
    def test_preview_editor_pool_with_real_library(self):
        if not os.environ.get("TRADELAB_DART"):
            self.skipTest("set TRADELAB_DART to run the actual Linux C/CPython Dart bridge")
        dart = Path(os.environ["TRADELAB_DART"])
        self.assertTrue(dart.is_absolute() and dart.is_file())
        self.assertTrue(sys.platform.startswith("linux"))
        library = sysconfig.get_config_var("LDLIBRARY")
        library = next(p / library for p in (Path(sys.base_prefix) / "lib",
                       Path(sysconfig.get_config_var("LIBDIR"))) if (p / library).is_file())
        with tempfile.TemporaryDirectory(prefix="stage14-pine-app-") as d:
            root = Path(d)
            bridge = root / "libtradelab_pine.so"
            subprocess.run(["cc", "-std=c11", "-fPIC", "-shared", "-fvisibility=hidden",
                           "-pthread", "-Wall", "-Wextra", "-Werror", "-Wl,-z,defs",
                           f"-I{sysconfig.get_path('include')}", f"-Wl,-rpath,{library.parent}",
                           str(HERE / "native.c"), str(library), "-o", str(bridge)],
                           check=True, timeout=30)
            fixtures(root)
            example_with_line = example(8, "historical", "events")
            example_with_line["script"] = ('//@version=6\nindicator("offline drawing", overlay=true)\n'
                'if bar_index == 1\n    line.new(0, low, 1, high, color=color.red, width=3)\nplot(close)')
            (root / "historical.json").write_bytes(encode(example_with_line))
            request = example(8, "historical", "events")
            request["script"] = ('//@version=6\nstrategy("offline sizing")\n'
                                 'if bar_index == 0\n    strategy.entry("id", strategy.long, qty=1)\n'
                                 'if bar_index == 3\n    strategy.close("id")\nplot(close)')
            (root / "strategy.json").write_bytes(encode(request))
            linked=example(4,"replay","events")
            linked["script"]='//@version=6\nindicator("peer")\nplot(request.security("EX:B", "2", close))'
            linked.update(version=2,feeds=[{"symbol":"EX:B","timeframe":"2",
                         "rows":[[0,120_000,10,11,9,11,3],[120_000,240_000,20,21,19,21,3]]}])
            (root / "supplemental.json").write_bytes(encode(linked))
            hashes = {}
            for name in ("historical", "replay", "realtime", "strategy", "recovery", "supplemental"):
                req = json.loads((root / f"{name}.json").read_bytes())
                python = execute(req)
                self.assertTrue(python["ok"], python)
                hashes[name] = python["output_sha256"]
                if name == "replay":
                    req["updates"] = req["updates"][:3]
                    hashes["editor_replay_prefix"] = execute(req)["output_sha256"]
                if name == "supplemental":
                    req["updates"] = req["updates"][:3]
                    req["feeds"][0]["rows"] = req["feeds"][0]["rows"][:1]
                    hashes["supplemental_replay_prefix"] = execute(req)["output_sha256"]
            env = {"PATH": os.defpath, "HOME": str(root), "DART_SUPPRESS_ANALYTICS": "true"}
            for _ in range(3):
                result = subprocess.run(
                    [str(dart), str(HERE / "stage14_app_smoke.dart"), str(bridge),
                     sys.base_prefix, str(HERE.parent), str(root)],
                    cwd=root, env=env, capture_output=True, text=True, timeout=60,
                )
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                parsed = json.loads(result.stdout)
                self.assertEqual(parsed["digests"], hashes)
                self.assertEqual(parsed["cancelled"], 4)
                self.assertTrue(parsed["bounded_queue"] and parsed["closed_and_drained"])
                self.assertGreater(parsed["startup_us"], 0)
                if os.environ.get("TRADELAB_STAGE14_VERBOSE"):
                    print(json.dumps(parsed, sort_keys=True))
