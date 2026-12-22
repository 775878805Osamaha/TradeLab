"""Linux-only regression. No real HOME, secret, network endpoint or Android build."""
import ctypes
import hashlib
import os
from pathlib import Path
import pty
import resource
import secrets
import select
import signal
import sys
import tempfile
import termios
import unittest

HERE = Path(__file__).resolve().parent
RUN = 'import sys,runpy;sys.path.append(".");runpy.run_path("enroll_check.py",run_name="__main__")'


def restrict():
    lib = ctypes.CDLL("libseccomp.so.2")
    lib.seccomp_init.restype = ctypes.c_void_p
    ctx = ctypes.c_void_p(lib.seccomp_init(0x7fff0000))
    if not ctx:
        raise RuntimeError()
    for name in b"socket socketpair connect bind listen accept accept4 sendto sendmsg sendmmsg io_uring_setup".split():
        num = lib.seccomp_syscall_resolve_name(name)
        if num < 0 or lib.seccomp_rule_add(ctx, 0x80000000, num, 0):
            raise RuntimeError()
    if lib.seccomp_load(ctx):
        raise RuntimeError()


def exercise(home, code, password):
    pid, fd = pty.fork()
    if not pid:
        try:
            os.chdir(HERE)
            resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
            os.closerange(3, os.sysconf("SC_OPEN_MAX"))
            restrict()
            os.execve(sys.executable, [sys.executable, "-I", "-S", "-B", "-c", code],
                      {"HOME": str(home), "PATH": "/usr/bin:/bin", "TMPDIR": str(home)})
        finally:
            os._exit(77)
    output = b""
    prompts = 0
    try:
        while True:
            if not select.select([fd], [], [], 45)[0]:
                raise TimeoutError()
            try:
                part = os.read(fd, 8192)
            except OSError as e:
                if e.errno != 5:
                    raise
                break
            if not part:
                break
            output += part
            if output.count(b"passphrase: ") > prompts:
                if termios.tcgetattr(fd)[3] & termios.ECHO or prompts >= 2:
                    raise RuntimeError("unsafe prompt")
                os.write(fd, password + b"\n")
                prompts += 1
    except BaseException:
        os.kill(pid, signal.SIGKILL)
        raise
    finally:
        os.close(fd)
        status = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
    if password in output or b"PRIVATE KEY" in output:
        raise RuntimeError("unexpected terminal disclosure")
    return status, output, prompts


class Offline(unittest.TestCase):
    def test_socket_control(self):
        with tempfile.TemporaryDirectory() as tmp:
            code = "import socket;socket.socket()"
            self.assertEqual(exercise(tmp, code, secrets.token_hex().encode())[0], -signal.SIGSYS)

    def test_terminal_and_openssl(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            pw = secrets.token_hex().encode()
            root = home / ".tradelab-ep39-receiver"
            baseline = None
            for password, expected, count in [(pw,0,2),(secrets.token_hex().encode(),1,1),(pw,0,1)]:
                status, out, prompts = exercise(home, RUN, password)
                self.assertEqual((status,prompts), (expected,count))
                self.assertEqual(b"LOCAL RECOVERY SHA-256 PASS" in out, expected == 0)
                self.assertEqual(b"BEGIN CERTIFICATE" in out, expected == 0)
                self.assertEqual(set(home.iterdir()), {root})
                self.assertEqual({f.name for f in root.iterdir()}, {"delivery-key.pem","recipient-public.pem"})
                key = root / "delivery-key.pem"
                self.assertEqual(key.stat().st_mode & 0o777, 0o600)
                self.assertTrue(key.read_bytes().startswith(b"-----BEGIN ENCRYPTED PRIVATE KEY-----"))
                hashes = {f.name: hashlib.sha256(f.read_bytes()).digest() for f in root.iterdir()}
                if baseline is None:
                    baseline = hashes
                self.assertTrue(hashes == baseline)


if __name__ == "__main__":
    unittest.main()
