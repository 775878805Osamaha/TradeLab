"""Offline Termux receiver for a single approved EP39 handoff. No installation."""
import getpass
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import warnings
import zipfile

SOURCE = "b80486f9cf147aefc411a05a4ff90e6ac213d627"
BINDING = "af2cc152a3f23333b586203c1c6aab4186b0015f55a0c4d26b08dbc198699dc0"
APK = "TradeLab-EP39-592001-arm64-v8a.apk"
MAX = 384 << 20


def check(value):
    if not value:
        raise ValueError("Rejected")


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def extract(bundle, dest):
    check(bundle.is_file() and 0 < bundle.stat().st_size <= MAX)
    with zipfile.ZipFile(bundle) as archive:
        member, = archive.infolist()
        check(member.orig_filename == APK + ".cms" and 0 < member.file_size <= MAX)
        check(member.compress_type in (0, 8) and not member.flag_bits & 1)
        with archive.open(member) as stream, dest.open("xb") as file:
            shutil.copyfileobj(stream, file, 256 * 1024)
        check(dest.stat().st_size == member.file_size)


def authenticate(cipher, cert, size, apk_sha, receipt):
    pem = cert.read_bytes()
    check(hashlib.sha256(("EP39/592001/"+SOURCE).encode()+b"\0"+pem).hexdigest() == BINDING)
    check(0 < size <= MAX and re.fullmatch("[0-9a-f]{64}", apk_sha))
    record = dict(name=APK, bytes=size, recipient=hashlib.sha256(pem).hexdigest(),
                  source=SOURCE, encrypted_sha256=digest(cipher), sha256=apk_sha)
    raw = (json.dumps(record, sort_keys=True, separators=(",", ":"))+"\n").encode()
    check(hashlib.sha256(raw).hexdigest() == receipt)


def recover(cipher, cert, key, dest, password, size, expected):
    check(16 <= len(password) <= 512 and not any(x in password for x in (0,10,13)))
    with dest.open("xb") as file:
        subprocess.run(["openssl","cms","-decrypt","-binary","-inform","DER",
                        "-in",cipher,"-recip",cert,"-inkey",key,"-passin","stdin"],
                       input=password+b"\n",stdout=file,stderr=subprocess.DEVNULL,
                       timeout=180,check=True)
        file.flush()
        os.fsync(file.fileno())
    check(dest.stat().st_size == size and digest(dest) == expected)


def publish(verified, target):
    with zipfile.ZipFile(verified) as apk:
        names = apk.namelist()
        check(len(set(names)) == len(names))
        check({"AndroidManifest.xml","classes.dex","assets/tl_runtime.zip",
               "assets/THIRD-PARTY-NOTICES.zip","lib/arm64-v8a/libtradelab_pine.so",
               "lib/arm64-v8a/libpython3.14.so","lib/arm64-v8a/libsqlite3_python.so",
               "lib/arm64-v8a/libtl_full_replay_jni.so"} <= set(names))
        check(apk.testzip() is None)
    # Android Python may omit os.link. Create exclusively in private HOME.
    with verified.open("rb") as source, target.open("xb") as out:
        shutil.copyfileobj(source, out, 256 * 1024)
        out.flush()
        os.fsync(out.fileno())
    check(target.stat().st_size == verified.stat().st_size and digest(target) == digest(verified))


def main():
    os.umask(0o077)
    warnings.simplefilter("error", getpass.GetPassWarning)
    check(sys.stdin.isatty())
    _, bundle, size, expected, receipt = sys.argv
    home = Path.home().resolve(strict=True)
    root = home / ".tradelab-ep39-receiver"
    cert, key = root/"recipient-public.pem", root/"delivery-key.pem"
    check(root.resolve(strict=True)==root and root.stat().st_mode & 0o077 == 0)
    for p in (cert,key):
        check(p.is_file() and not p.is_symlink() and p.stat().st_uid == os.getuid())
    check(key.stat().st_mode & 0o077 == 0)
    target = home / APK
    check(not os.path.lexists(target))
    with tempfile.TemporaryDirectory(dir=home) as tmp:
        cipher, plain = Path(tmp)/"sealed", Path(tmp)/"pending"
        extract(Path(bundle), cipher)
        authenticate(cipher, cert, int(size), expected, receipt)
        print("Recipient and manifest verified")
        recover(cipher, cert, key, plain, getpass.getpass("Delivery passphrase: ").encode(),
                int(size), expected)
        publish(plain, target)
        check(digest(target) == expected)
    print("VERIFIED APK SHA-256", expected)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        sys.exit("STOP. No overwrite. Verify the archive, receipt and local setup.")
