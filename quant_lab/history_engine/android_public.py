"""Android-only read-through public chart data; never an archive trust source."""
from contextlib import contextmanager
from datetime import datetime, timezone
from functools import partial
from pathlib import Path
import re
from threading import Lock
import sys

from .binance_archive import BinanceArchiveError, download_binance_archive
from .on_demand import ArchivePageCache, reviewed_binance_1m
from .schema import PAGE_ROWS, require

FRAME_MS = 60_000
SCOPE_FIELDS = frozenset((
    "provider", "venue", "symbol", "timeframe_ms", "start_ms", "end_ms", "closed_at_ms",
))
_SYMBOLS = frozenset(("BTCUSDT", "ETHUSDT"))
_OWNER = Lock()


def _utc_now():
    return datetime.now(timezone.utc)


def _system_tls():
    import ssl

    # Android 14+ moves the system roots into Conscrypt's APEX. Do not use
    # the user store, bundled fallback CA, environment override or plaintext.
    if sys.platform != "android":
        raise BinanceArchiveError("Android public archive transport unavailable")
    for name in ("/apex/com.android.conscrypt/cacerts", "/system/etc/security/cacerts"):
        directory = Path(name)
        if not directory.is_dir():
            continue
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        roots = [path for path in directory.iterdir()
                 if re.fullmatch(r"[0-9a-f]{8}\.[0-9]{1,3}", path.name)]
        if not 0 < len(roots) <= 400:
            break
        for root in roots:
            # Android root filenames use OpenSSL's legacy subject hash;
            # loading each PEM avoids relying on OpenSSL capath lookup.
            if not root.is_file() or not 0 < root.stat().st_size <= (64 << 10):
                raise BinanceArchiveError("Android trust file unavailable")
            context.load_verify_locations(cafile=str(root))
        if context.cert_store_stats()["x509_ca"] > 0:
            return context
        break
    raise BinanceArchiveError("Android public archive transport unavailable")


class _OnePartition:
    """Hold one anonymous sealed ZIP; retire it before admitting a replacement.

    Only the verified downloader produces a handle. The context owns its
    bounded spool, which in Android is app-private and unlinked. A repeat page
    in the same partition does not re-fetch the ZIP or the remote checksum.
    """

    def __init__(self, downloader):
        self._download = downloader
        self._identity = self._handle = self._context = None

    def close(self):
        context, self._context = self._context, None
        self._identity = self._handle = None
        if context is not None:
            context.__exit__(None, None, None)

    @contextmanager
    def open(self, key, *, expected_sha256, now, check_cancelled):
        identity = key, expected_sha256
        if self._identity != identity:
            self.close()
            context = self._download(key, expected_sha256=expected_sha256,
                                     now=now, check_cancelled=check_cancelled)
            handle = context.__enter__()
            self._context, self._identity, self._handle = context, identity, handle
        try:
            check_cancelled()
            yield self._handle
        except BaseException:
            self.close()
            raise


class AndroidPublicWindows:
    """Exclusive bounded catalog lease, separate from signed archives/HMAC."""

    def __init__(self, work_directory=None, *, downloader=None, utc_now=_utc_now,
                 catalog_factory=reviewed_binance_1m):
        self._directory = work_directory
        self._partition = _OnePartition(downloader or self._open)
        self._owns_process_slot = False
        self._now = utc_now
        self._catalog_factory = catalog_factory
        self._cache = self._symbol = self._tls = None

    def _open(self, *args, **kwargs):
        if self._tls is None:
            self._tls = _system_tls()
        # Download one sealed ZIP, with short network waits inside the
        # current native command deadline. No persistent data file or resume
        # state is trusted after cancellation or process death.
        return download_binance_archive(*args, **kwargs, tls_context=self._tls,
                                        spool_directory=self._directory,
                                        timeout=3.0, deadline_seconds=11.0)

    def execute(self, scope, *, check_cancelled=lambda: None):
        require(type(scope) is dict and scope.keys() == SCOPE_FIELDS,
                "history_public_scope")
        require(type(scope["symbol"]) is str and scope["symbol"] in _SYMBOLS
                and scope["provider"] == "binance" and scope["venue"] == "spot"
                and type(scope["timeframe_ms"]) is int and scope["timeframe_ms"] == FRAME_MS,
                "history_public_identity")
        first,end,closed = (scope[k] for k in ("start_ms","end_ms","closed_at_ms"))
        now = int(self._now().timestamp() * 1000)
        require(all(type(x) is int and x >= 0 and not x % FRAME_MS for x in (first,end,closed))
                and 0 < end-first <= PAGE_ROWS*FRAME_MS and end <= closed <= now,
                "history_public_window")
        check_cancelled()
        if not self._owns_process_slot:
            require(_OWNER.acquire(blocking=False), "history_public_busy")
            self._owns_process_slot = True
        try:
            if scope["symbol"] != self._symbol:
                self._partition.close()
                self._cache = ArchivePageCache(self._catalog_factory(scope["symbol"]),
                                               downloader=self._partition.open, utc_now=self._now)
                self._symbol = scope["symbol"]
            page = self._cache.window(start_ms=first,end_ms=end,closed_at_ms=closed,
                                      check_cancelled=check_cancelled)
            check_cancelled()
            return {**scope, "rows": [list(row) for row in page.rows],
                    "gaps": [list(gap) for gap in page.gaps]}
        except BaseException:
            self.close()
            raise

    def close(self):
        try:
            self._partition.close()
        finally:
            self._cache = self._symbol = None
            if self._owns_process_slot:
                self._owns_process_slot = False
                _OWNER.release()
