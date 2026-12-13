"""Optional local curl transport for the same canonical archive endpoint."""
from contextlib import contextmanager
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from .binance_archive import (
    BinanceArchiveError, BinanceArchiveKey, MAX_ARCHIVE_BYTES, MAX_CHECKSUM_BYTES,
    verify_binance_archive,
)


def _pair(key, checksum, archive, connect, deadline):
    def transfer(url, target, maximum):
        return [
            "--silent", "--fail", "--proto", "=https", "--tlsv1.2",
            "--connect-timeout", str(connect), "--max-time", str(deadline),
            "--max-filesize", str(maximum), "--header", "Accept-Encoding: identity",
            "--output", str(target), "--write-out", "%{http_code}\n", url,
        ]
    # --disable must be first; do not inherit curlrc redirects, host rewrites,
    # credentials or output flags. The already configured HTTPS proxy is
    # respected by curl. Only the connection is reused; no URL is changed.
    return ["--disable", "--fail-early", *transfer(
        key.url+".CHECKSUM", checksum, MAX_CHECKSUM_BYTES), "--next",
        *transfer(key.url, archive, MAX_ARCHIVE_BYTES)]


@contextmanager
def download_binance_keepalive(key, *, expected_sha256=None, now=None,
                                timeout=28, deadline_seconds=85,
                                check_cancelled=lambda: None):
    if (type(key) is not BinanceArchiveKey or not 1 <= timeout <= 30 or
            not timeout <= deadline_seconds <= 120):
        raise BinanceArchiveError("invalid official archive transport budget")
    key.require_closed(now)
    check_cancelled()
    tool = shutil.which("curl")
    if not tool:
        raise BinanceArchiveError("optional curl archive transport is unavailable")
    expires = time.monotonic()+deadline_seconds
    with tempfile.TemporaryDirectory(prefix="tl-binance-pair-") as path:
        checksum = Path(path,"official.checksum")
        archive = Path(path,"official.zip")
        command = [tool,*_pair(key,checksum,archive,timeout,deadline_seconds)]
        try:
            with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                  stdin=subprocess.DEVNULL) as child:
                try:
                    while True:
                        check_cancelled()
                        left = expires-time.monotonic()
                        if left <= 0:
                            raise BinanceArchiveError("official archive transport timed out")
                        try:
                            statuses,_ = child.communicate(timeout=min(.2,left))
                            break
                        except subprocess.TimeoutExpired:
                            continue
                    if child.returncode != 0 or statuses.splitlines() != [b"200", b"200"]:
                        raise BinanceArchiveError("official archive transfer did not complete")
                finally:
                    if child.poll() is None:
                        child.kill()
                        child.wait()
            with checksum.open("rb") as receipt:
                raw = receipt.read(MAX_CHECKSUM_BYTES+1)
            if len(raw) > MAX_CHECKSUM_BYTES or archive.stat().st_size > MAX_ARCHIVE_BYTES:
                raise BinanceArchiveError("official archive transfer exceeded its limit")
            with archive.open("rb") as body:
                with verify_binance_archive(key,body,raw,expected_sha256=expected_sha256,
                                            now=now,check_cancelled=check_cancelled) as verified:
                    yield verified
        except OSError as exc:
            raise BinanceArchiveError("official archive transport was unavailable") from exc
