#!/usr/bin/env python3
"""Owner workstation: authorize one already independently verified public archive."""
import argparse
from hashlib import sha256
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile

DOMAIN = b"TradeLab Android owner history v1\0"
SHA = re.compile(r"[a-f0-9]{64}\Z")
MAX_ARCHIVE = 28 * 1024 * 1024


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("archive", "signing-key", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    p.add_argument("--symbol", choices=("BTCUSDT", "ETHUSDT"), required=True)
    p.add_argument("--frame-ms", type=int, required=True)
    p.add_argument("--closed-ms", type=int, required=True)
    p.add_argument("--mintick", required=True)
    p.add_argument("--manifest-sha256", required=True)
    p.add_argument("--source-receipt-sha256", required=True)
    o = p.parse_args()
    for value in (o.manifest_sha256, o.source_receipt_sha256):
        if not SHA.fullmatch(value):
            p.error("independent SHA-256 pins are required")
    if not re.fullmatch(r"[0-9]{1,16}(?:\.[0-9]{1,32})?", o.mintick) or not any(c in "123456789" for c in o.mintick):
        p.error("invalid mintick")
    if not 0 < o.frame_ms <= 999_999_999 or not 0 < o.closed_ms < (1 << 53) or o.closed_ms % o.frame_ms:
        p.error("invalid closed candle horizon")
    # No secret key on argv. The archive HMAC key is an integrity input, NOT
    # owner authority; the separate offline public-key signature grants admission.
    key = os.environ.get("TL_HISTORY_SEAL_KEY", "")
    if not SHA.fullmatch(key):
        p.error("set TL_HISTORY_SEAL_KEY locally to the archived integrity key")
    sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "quant_lab"))
    from history_engine.schema import SeriesKey, update_row_digest
    from history_engine.sealed import SealedHistory
    series = SeriesKey("binance", o.symbol, o.frame_ms)
    # Copy first so validation, digest and published bytes describe one immutable
    # private snapshot, not a path that can be swapped between the phases.
    with tempfile.TemporaryDirectory() as work:
        snap = Path(work) / "archive"
        digest = sha256()
        size = 0
        with o.archive.open("rb") as source, snap.open("xb") as target:
            os.chmod(snap, 0o600)
            while block := source.read(65536):
                size += len(block)
                if size > MAX_ARCHIVE:
                    p.error("archive exceeds mount byte bound")
                digest.update(block)
                target.write(block)
        with SealedHistory(snap, secret=bytes.fromhex(key), series=series,
                           expected_manifest_sha256=o.manifest_sha256) as archive:
            c = archive.coverage
            if archive.source_receipt_sha256 != o.source_receipt_sha256 or c.gaps or c.end_ms > o.closed_ms:
                p.error("wrong source, incomplete archive, or future candles")
            n, rows_digest = 0, sha256()
            for row in archive.iter_rows(series, from_open_ms=c.first_open_ms,
                                         before_open_ms=c.end_ms, closed_at_ms=o.closed_ms):
                if row.open_ms != c.first_open_ms + n * o.frame_ms:
                    p.error("archive contains a gap")
                update_row_digest(rows_digest, row)
                n += 1
            if n != c.row_count or rows_digest.hexdigest() != c.row_sha256:
                p.error("archive digest mismatch")
        metadata = "\n".join(("TLANDROID1", o.symbol, str(o.frame_ms), str(o.closed_ms),
                              o.mintick, o.manifest_sha256, key, digest.hexdigest(), str(size))).encode("ascii")
        result = subprocess.run(["openssl", "dgst", "-sha256", "-sign", str(o.signing_key)],
                                input=DOMAIN + metadata, check=True, stdout=subprocess.PIPE)
        signature = result.stdout
        if not 8 <= len(signature) <= 80:
            p.error("expected P-256 ECDSA private signing key")
        # Refuse overwrite. Use a same-directory staging file; only complete
        # envelopes appear at the output path, including after I/O errors.
        with tempfile.NamedTemporaryFile(dir=o.output.parent) as stage:
            stage.write(struct.pack(">I", len(metadata)) + metadata +
                        struct.pack(">H", len(signature)) + signature)
            with snap.open("rb") as source:
                while block := source.read(65536):
                    stage.write(block)
            stage.flush()
            os.fsync(stage.fileno())
            os.link(stage.name, o.output)


if __name__ == "__main__":
    main()
