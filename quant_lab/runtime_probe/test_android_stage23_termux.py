"""Verify the local transport boundary without claiming Android execution."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from . import android_stage23_termux as termux


class TermuxTransportTest(unittest.TestCase):
    def test_only_numeric_dynamic_ports_and_fixed_loopback(self):
        self.assertEqual(termux.local_endpoint("37911"), "127.0.0.1:37911")
        for invalid in ("0", "5037", "5039", "5555", "65536", "192.168.0.4:37911",
                        "127.0.0.1:37911", "65530;id", "-11", "٣٧٩١١"):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                termux.local_endpoint(invalid)

    def test_session_uses_only_pinned_local_server_with_separate_keys(self):
        with tempfile.TemporaryDirectory() as temp:
            adb = Path(temp) / "bin/adb"
            adb.parent.mkdir()
            adb.touch(mode=0o700)
            with patch.dict(os.environ, {"ADB_SERVER_SOCKET": "tcp:remote", "HOME": temp}), patch.object(
                termux.sys, "executable", f"{temp}/bin/python3"
            ):
                result = termux.session_command()
                self.assertEqual(result, (str(adb), "-L", "tcp:localhost:5039"))
                self.assertNotIn("ADB_SERVER_SOCKET", os.environ)
                self.assertEqual(os.environ["ADB_MDNS_AUTO_CONNECT"], "0")
                self.assertEqual(Path(os.environ["HOME"]).stat().st_mode & 0o777, 0o700)

    def test_pair_supplies_code_on_stdin_and_requires_positive_response(self):
        with patch.object(termux, "getpass", return_value="123456"), patch.object(
            termux.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, b"Successfully paired")
        ) as child:
            termux.execute(("adb",), "pair", "37003", {}, Path("cli"), Path("out"))
            self.assertEqual(child.call_args.args[0], ["adb", "pair", "127.0.0.1:37003"])
            self.assertEqual(child.call_args.kwargs["input"], b"123456\n")
            self.assertNotIn("123456", child.call_args.args[0])
            child.return_value = subprocess.CompletedProcess([], 0, b"Failed: Cannot connect")
            with self.assertRaises(ValueError):
                termux.execute(("adb",), "pair", "37003", {}, Path("cli"), Path("out"))

    def test_check_and_run_scope_and_local_destination(self):
        calls = []
        local = {"abi": "arm64-v8a", "android_api": 36, "device_fingerprint": "same"}
        with patch.object(termux, "_bounded", side_effect=lambda *args: calls.append(args[1:])), patch.object(
            termux.usb, "run", return_value={}
        ) as run:
            for action in ("check", "run"):
                termux.execute(("adb",), action, "37005", local, Path("cli"), Path("out"))
                selected = run.call_args.kwargs["_transport"]
                self.assertEqual(selected[0], "127.0.0.1:37005")
                self.assertIn("same-phone", selected[3])
                self.assertEqual(run.call_args.args[3], Path("out") if action == "run" else None)
            self.assertEqual(calls, [("connect", "127.0.0.1:37005")] * 2)

    def test_other_target_and_root_are_rejected(self):
        local = {"abi": "arm64-v8a", "device_fingerprint": "expected"}
        _, check, context, _ = termux.inspect_endpoint(("adb",), "127.0.0.1:37911", local)
        with patch.object(termux, "_bounded", side_effect=(b"device\n", b"0\n")):
            with self.assertRaisesRegex(ValueError, "Root"):
                check()
        with patch.object(termux.usb, "_device_context", return_value={**local, "device_fingerprint": "other"}):
            with self.assertRaises(ValueError):
                context()

    def test_off_targets_only_owned_server(self):
        command = ("adb", "-L", "tcp:localhost:5039")
        with patch.object(termux, "_bounded") as bounded:
            self.assertIsNone(termux.execute(command, "off", None, {}, Path("cli"), Path("out")))
            bounded.assert_called_once_with(command, "kill-server")


if __name__ == "__main__":
    unittest.main()
