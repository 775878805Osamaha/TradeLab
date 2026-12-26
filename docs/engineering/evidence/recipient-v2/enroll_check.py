"""Local, offline Termux enrollment and inert round-trip. No network or APK."""
import getpass
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import warnings

import phone_receiver as phone


def round_trip(root, password):
    cert = root / "recipient-public.pem"
    pin = phone.digest(cert.read_bytes())
    phone.check_cert(cert, pin)
    with tempfile.TemporaryDirectory(dir=root) as work:
        base = Path(work)
        sample = base / "sample.fixture"
        sample.write_bytes(phone.PREFIX + secrets.token_bytes(32))
        raw = sample.read_bytes()
        cipher = phone.openssl("cms", "-encrypt", "-binary", "-outform", "DER",
            "-aes-256-gcm", "-recip", cert, "-keyopt", "rsa_padding_mode:oaep",
            "-keyopt", "rsa_oaep_md:sha256", data=raw)
        path = base / (phone.NAME + ".cms")
        path.write_bytes(cipher)
        record = dict(name=phone.NAME, source=phone.SOURCE, recipient=pin,
                      bytes=len(raw), sha256=phone.digest(raw),
                      encrypted_sha256=phone.digest(cipher))
        receipt = (json.dumps(record, sort_keys=True, separators=(",", ":")) + "\n").encode()
        trusted = phone.digest(receipt)
        proof = phone.prove(root, password, receipt, path.read_bytes(), trusted, pin)
        expected = phone.digest(phone.DOMAIN + bytes.fromhex(pin) +
                                bytes.fromhex(trusted) + raw)
        phone.check(secrets.compare_digest(proof, expected))
    return pin


def main():
    os.umask(0o077)
    warnings.simplefilter("error", getpass.GetPassWarning)
    phone.check(sys.stdin.isatty() and len(sys.argv) == 1)
    root = Path.home().resolve() / ".tradelab-ep39-receiver"
    phone.check(not root.is_symlink())
    exists = root.exists()
    prompt = "Existing delivery passphrase: " if exists else "New delivery passphrase: "
    password = getpass.getpass(prompt).encode()
    phone.check(16 <= len(password) <= 512)
    if not exists:
        phone.check(secrets.compare_digest(password, getpass.getpass("Repeat passphrase: ").encode()))
        phone.enroll(root, password)
    pin = round_trip(root, password)
    print("LOCAL RECOVERY SHA-256 PASS")
    print("Public certificate SHA-256:", pin)
    print((root / "recipient-public.pem").read_text())


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError, EOFError, getpass.GetPassWarning):
        sys.exit("STOP. Keep existing files. Do not share passwords or private keys.")
