import contextlib
import io
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

from . import android_stage24_pair_diagnostics as diag


class PairDiagnosticTest(unittest.TestCase):
    def test_known_error_classes_are_fixed_and_redacted(self):
        raw = b"10.9.7.6:37521 serial-here 987654 "
        for stage, result, code in [
            ("PAIR", b"protocol fault (couldn't read status message): Success", "PAIR_PROTOCOL"),
            ("PAIR", b"failed to authenticate", "PAIR_AUTH"),
            ("PAIR", b"connection refused", "PAIR_REFUSED"),
            ("PAIR", b"connect timed out", "PAIR_TIMEOUT"),
            ("PAIR", b"not categorized", "PAIR_UNKNOWN"),
            ("CONNECT", b"connection refused", "CONNECT_REFUSED"),
            ("CONNECT", b"unauthorized", "CONNECT_AUTH"),
        ]:
            self.assertEqual(diag._classify(result + raw, stage), code)

    def test_passes_secret_only_on_standard_input_and_accepts_aosp_prompt(self):
        for output in (b"Successfully paired to 127.0.0.1:37911 [guid=x]",
                       b"Enter pairing code: Successfully paired to 127.0.0.1:37911 [guid=x]"):
            with patch.object(diag, "getpass", return_value="123456"), patch.object(
                diag.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, output, b"")
            ) as ran:
                self.assertEqual(diag.pair(("adb",), "127.0.0.1:37911"), "PAIR_OK")
                self.assertEqual(ran.call_args.kwargs["input"], b"123456\n")
                self.assertNotIn("123456", " ".join(ran.call_args.args[0]))
                self.assertEqual(ran.call_args.kwargs["timeout"], 24)

    def test_timeout_drops_exception_output_and_does_not_retry(self):
        failure = subprocess.TimeoutExpired(["adb", "127.0.0.1:37911"], 24, output=b"987654")
        with patch.object(diag.subprocess, "run", side_effect=failure) as ran:
            with self.assertRaisesRegex(diag.DiagnosticError, "^PAIR_TIMEOUT$") as err:
                diag._command(("adb",), ("pair", "127.0.0.1:37911"), "PAIR", 24, b"987654\n")
            self.assertTrue(err.exception.__suppress_context__)
            self.assertEqual(ran.call_count, 1)

    def test_exit_zero_does_not_imply_authenticated_transport(self):
        for result, reason in [(b"failed to authenticate at private:37114", "CONNECT_AUTH"),
                               (b"already connected", "CONNECT_STATE")]:
            with patch.object(diag.subprocess, "run", side_effect=[
                subprocess.CompletedProcess([], 0, result, b""),
                subprocess.CompletedProcess([], 0, b"offline", b""),
            ]):
                with self.assertRaisesRegex(diag.DiagnosticError, reason):
                    diag.connect(("adb",), "127.0.0.1:37114")
        with patch.object(diag.subprocess, "run", side_effect=[
            subprocess.CompletedProcess([], 0, b"already connected", b""),
            subprocess.CompletedProcess([], 0, b"device\n", b""),
        ]):
            self.assertIsNone(diag.connect(("adb",), "127.0.0.1:37114"))

    def test_public_error_message_never_prints_raw_values(self):
        from . import android_stage23_termux as old
        capture = io.StringIO()
        with contextlib.redirect_stderr(capture), patch.object(diag, "package_root", return_value=Path(".")), patch.object(
            old, "local_android", return_value={"device_fingerprint": "hidden-fingerprint"}
        ), patch.object(old, "session_command", return_value=("adb",)), patch.object(
            diag, "_secret", return_value=b"019837\n"
        ), patch.object(sys, "argv", ["phone.py", "pair", "37911"]), patch.object(
            diag.subprocess, "run", return_value=subprocess.CompletedProcess(
                [], 0, b"", b"protocol fault ID=private 127.0.0.1:37911 019837"
            )
        ), patch.object(sys, "path", sys.path.copy()):
            self.assertEqual(diag.main(), 2)
        self.assertIn("TL-ADB-PAIR-PROTOCOL", capture.getvalue())
        for private in ("019837", "37911", "127.0.0.1", "hidden-fingerprint", "private"):
            self.assertNotIn(private, capture.getvalue())

    def test_local_setup_errors_do_not_print_exception_paths(self):
        capture = io.StringIO()
        with contextlib.redirect_stderr(capture), patch.object(
            diag, "package_root", side_effect=OSError("private-path device-address 738921")
        ), patch.object(sys, "argv", ["phone.py", "prepare"]):
            self.assertEqual(diag.main(), 2)
        self.assertIn("TL-ADB-CONTEXT", capture.getvalue())
        for private in ("private-path", "device-address", "738921", "Traceback"):
            self.assertNotIn(private, capture.getvalue())
