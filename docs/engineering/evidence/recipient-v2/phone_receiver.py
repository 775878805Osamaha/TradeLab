"""Proposed EP39 phone receiver. Offline, challenge only, no APK export."""
import getpass
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import warnings
import ssl

SOURCE = "b80486f9cf147aefc411a05a4ff90e6ac213d627"
RETIRED = "386bf543688b45c03b72a08c14d947277d44d6df0563599c73c24eb1a2990c05"
RETIRED_SPKI = "e6d525cd90b38c5cabc213abc27180c7200ae32519e615bcfb2b08707505028d"
NAME = "TradeLab-EP39-592001-arm64-v8a.fixture"
PREFIX = b"NON-INSTALLABLE\n"
DOMAIN = b"TradeLab EP39 recipient proof v1\0"


def check(ok):
    if not ok:
        raise ValueError("recipient check failed")


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def openssl(*args, data=b""):
    return subprocess.run(["openssl", *args], input=data, capture_output=True,
                          check=True, timeout=90).stdout


def check_cert(cert, pin):
    raw = cert.read_bytes()
    check(raw.startswith(b"-----BEGIN CERTIFICATE-----") and raw.strip().endswith(b"-----END CERTIFICATE-----"))
    check(digest(raw) == pin and pin != RETIRED and raw.count(b"-----BEGIN ") == 1)
    dates = openssl("x509", "-noout", "-dates", data=raw).decode().splitlines()
    start, end = [ssl.cert_time_to_seconds(x.split("=", 1)[1]) for x in dates]
    check(start <= time.time() < end and end - start <= 30 * 86400)
    public = openssl("x509", "-noout", "-pubkey", data=raw)
    check(digest(openssl("pkey", "-pubin", "-outform", "DER", data=public)) != RETIRED_SPKI)
    info = openssl("rsa", "-pubin", "-noout", "-text", data=public)
    check(b"(3072 bit)" in info and b"65537 (0x10001)" in info)


def enroll(folder, password):
    check(folder.parent.resolve(strict=True) == folder.parent)
    check(16 <= len(password) <= 512 and not any(b in password for b in (0, 10, 13)))
    folder.mkdir(mode=0o700, exist_ok=False)
    key = folder / "delivery-key.pem"
    cert = folder / "recipient-public.pem"
    # The password travels through a pipe only. No clear key file.
    openssl("genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:3072",
            "-aes-256-cbc", "-pass", "stdin", "-out", key, data=password+b"\n")
    check(key.read_bytes().startswith(b"-----BEGIN ENCRYPTED PRIVATE KEY-----")
          and key.stat().st_mode & 0o077 == 0)
    openssl("req", "-new", "-x509", "-sha256", "-key", key, "-passin", "stdin",
            "-days", "30", "-subj", "/CN=TradeLab EP39 delivery only",
            "-addext", "basicConstraints=critical,CA:FALSE",
            "-addext", "keyUsage=critical,keyEncipherment", "-out", cert,
            data=password+b"\n")
    pin = digest(cert.read_bytes())
    check_cert(cert, pin)
    return pin


def prove(folder, password, manifest, ciphertext, trusted_hash, pin):
    # A digest from the same untrusted bundle is never a trust anchor.
    check(len(manifest) <= 4096 and digest(manifest) == trusted_hash)
    m = json.loads(manifest)
    check(type(m) is dict and set(m) == {
        "name","source","recipient","bytes","sha256","encrypted_sha256"})
    check((json.dumps(m, sort_keys=True, separators=(",", ":"))+"\n").encode() == manifest)
    check(m["name"] == NAME and m["source"] == SOURCE and m["recipient"] == pin)
    check(type(m["bytes"]) is int and m["bytes"] == len(PREFIX)+32)
    check(0 < len(ciphertext) <= 8192 and digest(ciphertext) == m["encrypted_sha256"])
    check(folder.resolve(strict=True) == folder and folder.stat().st_mode & 0o077 == 0)
    key, cert = folder / "delivery-key.pem", folder / "recipient-public.pem"
    check(not key.is_symlink() and not cert.is_symlink() and key.stat().st_mode & 0o077 == 0)
    check_cert(cert, pin)
    # Only the verified digest is returned. No decrypted file is written.
    read_fd, write_fd = os.pipe()
    with os.fdopen(read_fd, "rb") as secret:
        with os.fdopen(write_fd, "wb") as sink:
            check(0 < len(password) <= 512)
            sink.write(password+b"\n")
        plain = subprocess.run(
            ["openssl","cms","-decrypt","-binary","-inform","DER","-inkey",key,
             "-recip",cert,"-passin","fd:"+str(read_fd)], pass_fds=(read_fd,),
            input=ciphertext, capture_output=True, check=True, timeout=30).stdout
    check(len(plain) == m["bytes"] and digest(plain) == m["sha256"] and plain.startswith(PREFIX))
    return digest(DOMAIN + bytes.fromhex(pin) + bytes.fromhex(trusted_hash) + plain)


def main():
    os.umask(0o077)
    warnings.simplefilter("error", getpass.GetPassWarning)
    check(sys.stdin.isatty() and len(sys.argv) == 2)
    folder = Path.home().resolve() / ".tradelab-ep39-receiver"
    check(sys.argv[1] in ("enroll", "prove"))
    password = getpass.getpass("Local delivery passphrase: ").encode()
    check(16 <= len(password) <= 512)
    if sys.argv[1] == "enroll":
        check(password == getpass.getpass("Repeat passphrase: ").encode())
        pin = enroll(folder, password)
        print("Public certificate SHA-256:", pin)
        print((folder / "recipient-public.pem").read_text())
    else:
        pin = input("Confirmed public certificate SHA-256: ").strip()
        trusted = input("Independent manifest SHA-256: ").strip()
        check(all(re.fullmatch("[0-9a-f]{64}", s) for s in (pin,trusted)))
        with open("manifest.json","rb") as f:
            manifest = f.read(4097)
        with open(NAME+".cms","rb") as f:
            ciphertext = f.read(8193)
        print("Inert proof:", prove(folder, password, manifest, ciphertext, trusted, pin))


if __name__ == "__main__":
    try:
        main()
    except (getpass.GetPassWarning, OSError, ValueError, subprocess.SubprocessError, EOFError):
        sys.exit("Stopped. Check local setup, pins and recipient. No replacement performed.")
