"""Host validation of Android CLI logic and ELF gate refusal paths."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import sysconfig
import tempfile
import unittest

from .android_stage11_gate import EXPORTS, audit_elf
from .android_stage11_vectors import compare, fixtures

SRC = Path(__file__).resolve().parent

ELF = """  Class: ELF64
  Type: DYN (Shared object file)
  Machine: AArch64
  LOAD 0x004000 0x0000000000004000 0x0 0x30 0x30 R E 0x4000
  (NEEDED) Shared library: [libpython3.14.so]
  (NEEDED) Shared library: [libc.so]
  (SONAME) Library soname: [libtradelab_pine.so]
  Android 0x00000084 NT_ANDROID_TYPE_IDENT
   description data: 18 00 00 00
""" + "\n".join(f"  {i}: 000f 12 FUNC GLOBAL DEFAULT 12 {name}"
                for i, name in enumerate(sorted(EXPORTS)))


class AndroidStage11Test(unittest.TestCase):
    def test_elf_gate_rejects_wrong_api_glibc_exports_and_alignment(self):
        self.assertEqual(audit_elf(ELF, "bridge")["min_api"], 24)
        x86 = ELF.replace("AArch64", "Advanced Micro Devices X86-64")
        self.assertEqual(audit_elf(x86, "bridge", "x86_64")["machine"],
                         "Advanced Micro Devices X86-64")
        with self.assertRaises(ValueError):
            audit_elf(x86, "bridge", "arm64-v8a")
        for bad in (
            ELF.replace("AArch64", "X86-64"),
            ELF.replace("18 00", "17 00"),
            ELF.replace("E 0x4000", "E 0x1000"),
            ELF.replace("0x004000", "0x002000"),
            ELF.replace("[libc.so]", "[libc.so.6]"),
            ELF + "\n (RUNPATH) Library runpath: [/home/agent]",
            ELF.replace("tl_job_run", "unexpected_export"),
        ):
            with self.assertRaises(ValueError):
                audit_elf(bad, "bridge")

    def test_cli_host_executes_offline_frames_and_recovers(self):
        include = Path(sysconfig.get_path("include"))
        linked = sysconfig.get_config_var("LDLIBRARY")
        if not (sys.platform.startswith("linux") and shutil.which("cc") and
                (include / "Python.h").is_file() and linked and linked.endswith(".so")):
            self.skipTest("Linux C compiler with embeddable shared CPython needed")
        pyfile = next((p / linked for p in (Path(sys.base_prefix) / "lib",
                      Path(sysconfig.get_config_var("LIBDIR"))) if (p / linked).is_file()), None)
        if pyfile is None:
            self.skipTest("matching CPython shared library required")
        with tempfile.TemporaryDirectory(prefix="tradelab-stage11-host-") as d:
            d = Path(d)
            bridge, smoke = d / "libtradelab_pine.so", d / "smoke"
            subprocess.run(["cc", "-std=c11", "-fPIC", "-shared", "-fvisibility=hidden",
                            "-pthread", "-Wall", "-Wextra", "-Werror", "-Wl,-z,defs",
                            f"-I{include}", f"-Wl,-rpath,{pyfile.parent}",
                            "-Wl,-soname,libtradelab_pine.so", str(SRC / "native.c"),
                            str(pyfile), "-o", str(bridge)], check=True, timeout=20)
            subprocess.run(["cc", "-std=c11", "-Wall", "-Wextra", "-Werror",
                            f"-Wl,-rpath,{d}", f"-Wl,-rpath-link,{pyfile.parent}",
                            "-pthread", str(SRC / "android_stage11_smoke.c"), str(bridge), "-o",
                            str(smoke)], check=True, timeout=20)
            fixtures(d)
            out = d / "actual.ndjson"
            with out.open("wb") as stream:
                subprocess.run([str(smoke), sys.base_prefix, str(SRC.parent),
                                "historical.json", "replay.json", "realtime.json",
                                "-cancel", "-cancel-in-flight", "cancel_inflight.json",
                                "compile_error.json", "recovery.json"],
                               cwd=d, env={"PATH": os.defpath}, stdout=stream,
                               check=True, timeout=30)
            self.assertEqual(compare(d / "expected.txt", out), 5)
            lines = out.read_text().splitlines()
            lines[-1] = json.dumps({"ok": False, "error": {"phase": "compile"}})
            out.write_text("\n".join(lines))
            with self.assertRaises(ValueError):
                compare(d / "expected.txt", out)
