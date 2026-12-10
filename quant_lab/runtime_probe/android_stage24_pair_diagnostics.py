"""Diagnostic addon for the verified TradeLab Termux bundle, ADB loopback only."""
from __future__ import annotations

import argparse
from contextlib import redirect_stderr
from io import StringIO
import os
from getpass import GetPassWarning, getpass
import json
from pathlib import Path
import re
import subprocess
import sys
import warnings


HINTS = {
    "SERVER_TIMEOUT": "Local ADB did not start in time. Reopen Termux and run prepare.",
    "SERVER_START": "Local ADB failed to start. Check android-tools and run prepare.",
    "PORT_INVALID": "Enter the port number only, not an IP address.",
    "CODE_INPUT": "Enter six digits in Termux when prompted, then press Enter. Typing is hidden.",
    "PAIR_TIMEOUT": "Pairing timed out. If the dialog closed, prefer the direct runner. Use a fresh dialog only if trying again.",
    "PAIR_REFUSED": "Nothing is listening on this local pairing port. Verify the temporary dialog is still open.",
    "PAIR_CLOSED": "The pairing connection closed before confirmation. If the dialog closes on focus change, use the direct runner.",
    "PAIR_PROTOCOL": "Pairing protocol did not finish. Verify the temporary pairing port; if it shows as paired, use check with the main-screen port.",
    "PAIR_AUTH": "The peer rejected authentication. If retrying, use a new code from the same open dialog.",
    "PAIR_UNKNOWN": "ADB did not return a recognized pairing confirmation. Do not retry repeatedly.",
    "CONNECT_TIMEOUT": "Connecting timed out. Use the connection port from the main Wireless debugging screen.",
    "CONNECT_REFUSED": "The local connection port is not listening. Verify Wireless debugging is still enabled.",
    "CONNECT_AUTH": "The connection did not authorize this key. Check the paired-devices list.",
    "CONNECT_STATE": "ADB is not ready. Use the main-screen connection port, not the pairing-dialog port.",
    "PREFLIGHT": "Phone or bundle preflight did not pass. No success receipt was written.",
    "CONTEXT": "Termux or its official ADB client could not be verified.",
}


class DiagnosticError(ValueError):
    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


def _classify(out: bytes, stage: str) -> str:
    # Never emit adb output: it may include the port, addresses, identifiers or paths.
    message = out[:65536].lower()
    if b"connection refused" in message:
        return stage + "_REFUSED"
    if stage == "PAIR" and any(e in message for e in (b"connection reset", b"connection closed", b"unexpected eof")):
        return "PAIR_CLOSED"
    if stage == "PAIR" and (b"protocol fault" in message or b"couldn't read status message" in message):
        return "PAIR_PROTOCOL"
    if any(token in message for token in (
        b"failed to authenticate", b"wrong pairing code", b"invalid pairing code",
        b"authentication failed", b"unauthorized",
    )):
        return stage + "_AUTH"
    if b"timed out" in message or b"timeout" in message:
        return stage + "_TIMEOUT"
    if stage == "PAIR":
        return "PAIR_UNKNOWN"
    return "CONNECT_STATE"


def _command(adb, words, phase: str, seconds: int, code: bytes | None = None):
    try:
        return subprocess.run(
            [*adb, *words], **({"input": code} if code is not None else {"stdin": subprocess.DEVNULL}),
            capture_output=True, check=False, timeout=seconds,
            env={**os.environ, "LANG": "C", "LC_ALL": "C"},
        )
    except subprocess.TimeoutExpired:
        raise DiagnosticError(phase + "_TIMEOUT") from None
    except (OSError, subprocess.SubprocessError):
        raise DiagnosticError("SERVER_START" if phase == "SERVER" else (
            "PAIR_UNKNOWN" if phase == "PAIR" else "CONNECT_STATE"
        )) from None


def _secret() -> bytes:
    with warnings.catch_warnings():
        warnings.simplefilter("error", GetPassWarning)
        try:
            entered = getpass("Enter the six-digit pairing code (typing is hidden), then press Enter: ")
        except (EOFError, GetPassWarning):
            raise DiagnosticError("CODE_INPUT") from None
    if re.fullmatch(r"[0-9]{6}", entered) is None:
        raise DiagnosticError("CODE_INPUT")
    return (entered + "\n").encode("ascii")


def pair(adb, endpoint):
    outcome = _command(adb, ("pair", endpoint), "PAIR", 24, _secret())
    if outcome.returncode == 0 and re.search(rb"(?mi)^(?:Enter pairing code:[ \t]*)?Successfully paired to ", outcome.stdout):
        return "PAIR_OK"
    raise DiagnosticError(_classify(outcome.stderr + outcome.stdout, "PAIR"))


def connect(adb, endpoint):
    outcome = _command(adb, ("connect", endpoint), "CONNECT", 15)
    diagnostic = _classify(outcome.stderr + outcome.stdout, "CONNECT")
    if outcome.returncode != 0 or diagnostic != "CONNECT_STATE":
        raise DiagnosticError(diagnostic)
    # ADB can exit zero and write a failure message; require an actual device state.
    state = _command(adb, ("-s", endpoint, "get-state"), "CONNECT", 10)
    if state.returncode or state.stdout.strip() != b"device":
        raise DiagnosticError(_classify(state.stderr + state.stdout, "CONNECT"))


def package_root() -> Path:
    base = Path.home().resolve()
    for candidate in (Path.cwd(), base / "tradelab23" / "TradeLab_Android_Native_CLI"):
        p = candidate.resolve()
        if p.is_relative_to(base) and (p / "cli/package-receipt.json").is_file() and (
            p / "host/quant_lab/runtime_probe/android_stage23_termux.py"
        ).is_file():
            return p
    raise DiagnosticError("CONTEXT")


def main() -> int:
    parser = argparse.ArgumentParser(description="TradeLab: local-only pairing diagnostic, with private details redacted")
    parser.add_argument("operation", choices=("prepare", "pair", "check", "run", "off"))
    parser.add_argument("port", nargs="?")
    args = parser.parse_args()
    try:
        root = package_root()
        sys.path.insert(0, str(root / "host/quant_lab"))
        from runtime_probe import android_stage23_termux as legacy

        try:
            local = legacy.local_android()
            adb = legacy.session_command()
        except (ValueError, OSError, subprocess.SubprocessError):
            raise DiagnosticError("CONTEXT") from None
        if args.operation in ("prepare", "off"):
            action = "start-server" if args.operation == "prepare" else "kill-server"
            result = _command(adb, (action,), "SERVER", 12)
            if result.returncode:
                raise DiagnosticError("SERVER_START")
            print("TL-ADB-SERVER-READY - Local test server is ready." if args.operation == "prepare"
                  else "TL-ADB-OFF - Local test server stopped.")
            return 0
        try:
            endpoint = legacy.local_endpoint(args.port or "")
        except ValueError:
            raise DiagnosticError("PORT_INVALID") from None
        if args.operation == "pair":
            pair(adb, endpoint)
            print("TL-ADB-PAIR-OK - Paired. Use the main-screen connection port next.")
            return 0
        connect(adb, endpoint)
        try:
            with redirect_stderr(StringIO()):
                value = legacy.usb.run(adb, root / "cli", legacy.PIN,
                                       root / "guest-termux" if args.operation == "run" else None,
                                       _transport=legacy.inspect_endpoint(adb, endpoint, local))
        except (ValueError, OSError, subprocess.SubprocessError):
            raise DiagnosticError("PREFLIGHT") from None
        print(json.dumps(value, sort_keys=True, indent=2))
        return 0
    except DiagnosticError as error:
        print(f"TL-ADB-{error.code.replace('_', '-')} - {HINTS[error.code]}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("TL-ADB-CANCELLED - Cancelled; no diagnostic details were printed.", file=sys.stderr)
        return 130
    except (ImportError, OSError, ValueError, TypeError, subprocess.SubprocessError):
        print("TL-ADB-CONTEXT - The local setup or verified host modules could not be opened.", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
