"""Local private handoff. No build, signing, upload, publication or credentials in logs."""
from hashlib import sha256
from io import BytesIO
from pathlib import Path, PurePosixPath
from stat import S_ISLNK
import os
import ssl
import time
import json
from copy import deepcopy
import re
import subprocess
import tempfile
from zipfile import ZipFile

import ep39_source
import ep39_native
from ep39_payload import inventory
import preview_ctrader_android as broker

STEM = "TradeLab-EP39-592001-arm64-v8a"
APK = STEM + ".apk"
ANCHOR = "a5a4fdbeabb69680358e9e866628676767e5fc92a54a614507edae596cd10e5f"
MEMBER = "modules/runtime_probe/tl_history_owner_sha256"


def sha(data):
    return sha256(data).hexdigest()


def require(condition):
    if not condition:
        raise ValueError("EP39 identity or transport mismatch")


def identity(badging, cert):
    require(broker.REGISTERED_VERCEL_SIGNER.replace(":", "").lower() == ep39_source.EP38_CERT)
    broker.assert_attestation(badging, cert, broker.REGISTERED_VERCEL_SIGNER)
    require(len(re.findall("^package:", badging, re.M)) == 1 and
            len(re.findall("^sdkVersion:", badging, re.M)) == 1 and
            len(re.findall("^native-code:", badging, re.M)) == 1 and
            badging.count("versionCode=") == 1 and
            re.search("^package: name='" + re.escape(broker.PACKAGE) +
                      "' versionCode='592001' ", badging, re.M) and
            not re.search("^application-debuggable", badging, re.M))


def owner_contract():
    report = json.loads((ep39_native.EVIDENCE/"55e067d5-research.json").read_text())
    ep39_native.verify(report, "research")
    target = deepcopy(report)
    target["runtime_sha256"] = "090f656a5ff0bb5374b901d0bce2e1443dea00aed28b51965f1921c9900abf8a"
    target["project_hashes"][MEMBER] = sha(bytes.fromhex(ANCHOR))
    target["inspected_member_count"] += 1
    target["runtime_members"] += 1
    return target


def verify_members(z):
    """Validate the outer archive before reading payloads or running CRC checks."""
    seen = set()
    for member in z.infolist():
        raw = member.filename
        path = PurePosixPath(raw)
        name = raw.lower()
        require(raw == member.orig_filename and path.parts and not path.is_absolute()
                and raw == path.as_posix() + ("/" if member.is_dir() else "")
                and "\\" not in raw and ":" not in raw and raw.isprintable()
                and not S_ISLNK(member.external_attr >> 16) and not member.flag_bits & 1
                and not name.endswith((".apk", ".pine", ".jks", ".keystore", ".p12", ".pem", ".env"))
                and "holdout" not in name.split("/") and ".." not in path.parts
                and path not in seen)
        seen.add(path)
    require(seen and z.testzip() is None)


def verify_apk(path, sdk):
    """Only for the future authorized private workstation after assembly."""
    owner_receipt = owner_contract()
    require(path.name == APK and not path.is_symlink())
    def run(tool, *args):
        return subprocess.check_output([sdk/tool, *args, path], text=True)
    cert = run("apksigner", "verify", "--verbose", "--print-certs",
               "--min-sdk-version", "33", "--max-sdk-version", "33")
    identity(run("aapt", "dump", "badging"), cert)
    run("zipalign", "-c", "-P", "16", "4")
    with ZipFile(path) as z:
        verify_members(z)
        notices = z.read("assets/THIRD-PARTY-NOTICES.zip")
        require(sha(notices) == ep39_source.NOTICE_PIN)
        expected = owner_receipt["arm64_library_sha256"]
        libs = {n for n in z.namelist() if n.startswith("lib/") and not n.endswith("/")}
        required = {"lib/arm64-v8a/"+n for n in set(expected) | {"libapp.so","libflutter.so"}}
        require(required <= libs and libs <= required | {"lib/arm64-v8a/libvmservice_snapshot.so"})
        engine = {"libflutter.so": "1e948464431b81e41a86a960c8a2cc4f424550f10f2b8f7c7e5edae64398f0f8",
                  "libvmservice_snapshot.so": "8c73bd85b5b02c3e4c82675c469f4efc64cc3f85fec83ab100c3147771c0fd6b"}
        for name, digest in engine.items():
            entry = "lib/arm64-v8a/" + name
            if entry in libs:
                require(sha(z.read(entry)) == digest)
        for name, pin in expected.items():
            require(sha(z.read("lib/arm64-v8a/"+name)) == pin)
        require(sha(z.read("assets/tl_history_owner_spki.der")) == ANCHOR)
        raw = z.read("assets/tl_runtime.zip")
        require(sha(raw) == owner_receipt["runtime_sha256"] ==
                z.read("assets/tl_runtime.sha256").decode("ascii").strip())
        info = inventory(BytesIO(raw))
        for key in ("project_hashes","extension_sha256","python_license_sha256"):
            require(info[key] == owner_receipt[key])
        with ZipFile(BytesIO(raw)) as runtime:
            require(runtime.read(MEMBER) == bytes.fromhex(ANCHOR))
    return sha(path.read_bytes())


def cms(args, data):
    return subprocess.run(["openssl","cms",*args], input=data, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, check=True).stdout


def validate_recipient(certificate, pin, *, now=None):
    """Check a separately pinned recipient, without opening any private key."""
    require(certificate.is_file() and not certificate.is_symlink())
    pem = certificate.read_bytes()
    require(sha(pem) == pin and pem.count(b"-----BEGIN ") == 1 and
            pem.strip().startswith(b"-----BEGIN CERTIFICATE-----") and
            pem.strip().endswith(b"-----END CERTIFICATE-----"))
    dates = subprocess.run(["openssl","x509","-noout","-dates"], input=pem,
                           check=True, capture_output=True).stdout.decode("ascii")
    validity = dict(line.split("=", 1) for line in dates.splitlines())
    instant = time.time() if now is None else now
    require(ssl.cert_time_to_seconds(validity["notBefore"]) <= instant <
            ssl.cert_time_to_seconds(validity["notAfter"]))


def manifest_bytes(record):
    return (json.dumps(record, sort_keys=True, separators=(",", ":"), allow_nan=False) + "\n").encode()


def read_manifest(raw, independent_digest):
    """Digest must arrive through the authenticated channel, never the same archive."""
    require(len(raw) <= 4096 and sha(raw) == independent_digest)
    record = json.loads(raw)
    require(type(record) is dict and manifest_bytes(record) == raw)
    return record


def write_transport(folder, encrypted, manifest, *, fixture=False):
    """Only sealed data, in a fresh private directory. No path from the receipt."""
    name = STEM + ".fixture" if fixture else APK
    require(manifest["name"] == name and sha(encrypted) == manifest["encrypted_sha256"])
    if not fixture:
        require(encrypted[:1] == bytes([0x30]))
        cms(["-cmsout","-inform","DER","-noout"], encrypted)
        # ContentInfo begins with the authEnvelopedData object identifier.
        tag = bytes.fromhex("060b2a864886f70d0109100117")
        require(tag in encrypted[:20])
    require(folder.is_absolute() and folder.resolve(strict=True) == folder)
    directory = os.open(folder, os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY)
    try:
        info = os.fstat(directory)
        require(info.st_uid == os.getuid() and info.st_mode & 0o077 == 0 and not os.listdir(directory))
        raw = manifest_bytes(manifest)
        for leaf, content in [(name + ".cms", encrypted), ("manifest.json", raw)]:
            fd = os.open(leaf, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                         0o600, dir_fd=directory)
            with os.fdopen(fd, "wb") as dest:
                dest.write(content)
                dest.flush()
                os.fsync(dest.fileno())
        os.fsync(directory)
        return sha(raw)
    finally:
        os.close(directory)


def seal(raw, certificate, cert_pin, source, *, fixture=False):
    validate_recipient(certificate, cert_pin)
    require(sha(certificate.read_bytes()) == cert_pin and re.fullmatch("[0-9a-f]{40}",source))
    name = STEM + ".fixture" if fixture else APK
    if fixture:
        require(raw.startswith(b"NON-INSTALLABLE\n"))
    require(raw and (fixture or raw.startswith(b"PK\x03\x04")))
    encrypted = cms(["-encrypt","-binary","-outform","DER","-aes-256-gcm",
                     "-recip",certificate,"-keyopt","rsa_padding_mode:oaep",
                     "-keyopt","rsa_oaep_md:sha256"],raw)
    require(bytes.fromhex("060b2a864886f70d0109100117") in encrypted[:20])
    return encrypted, dict(name=name, source=source, bytes=len(raw), sha256=sha(raw),
                           encrypted_sha256=sha(encrypted), recipient=cert_pin)


def recover(encrypted, trusted_manifest, key, source, *, certificate, cert_pin, fixture=False):
    # Manifest must arrive via an authenticated channel independent of the ciphertext.
    m = trusted_manifest
    require(type(m) is dict and set(m) == {
        "name", "source", "bytes", "sha256", "encrypted_sha256", "recipient"})
    require(re.fullmatch("[0-9a-f]{40}", source) and sha(certificate.read_bytes()) == cert_pin
            and m["recipient"] == cert_pin and type(m["bytes"]) is int and m["bytes"] > 0)
    require(m["source"] == source and m["name"] == (STEM+".fixture" if fixture else APK)
            and m["encrypted_sha256"] == sha(encrypted))
    data = cms(["-decrypt","-binary","-inform","DER","-inkey",key,"-recip",certificate], encrypted)
    require(len(data) == m["bytes"] and sha(data) == m["sha256"])
    if fixture:
        require(data.startswith(b"NON-INSTALLABLE\n"))
    return data


def smoke(source):
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        key, cert = folder/"temporary.key", folder/"fixture.crt"
        subprocess.run(["openssl","req","-x509","-newkey","rsa:3072","-nodes","-days","1",
                        "-subj","/CN=Non-installable fixture","-keyout",key,"-out",cert],
                       stderr=subprocess.DEVNULL,check=True)
        raw = b"NON-INSTALLABLE\nTradeLab private handoff test\n"
        receiver = dict(certificate=cert, cert_pin=sha(cert.read_bytes()), fixture=True)
        ciphertext, m = seal(raw, cert, receiver["cert_pin"], source, fixture=True)
        out = folder / "encrypted"
        out.mkdir(mode=0o700)
        pin_manifest = write_transport(out,ciphertext,m,fixture=True)
        trusted = read_manifest((out/"manifest.json").read_bytes(), pin_manifest)
        target = out/(m["name"]+".cms")
        require(recover(target.read_bytes(),trusted,key,source,**receiver) == raw)
        for instant in (0, time.time() + 172800):
            try:
                validate_recipient(cert, receiver["cert_pin"], now=instant)
            except ValueError:
                continue
            raise ValueError("recipient outside validity window")
        damaged = ciphertext[:-1]+bytes([ciphertext[-1]^1])
        other = ("1" if source[0] == "0" else "0") + source[1:]
        cases = [(ciphertext,dict(m,source=other)), (ciphertext,dict(m,bytes=True)),
                 (ciphertext,dict(m,path="../extra")), (ciphertext,dict(m,name="../"+m["name"])),
                 (damaged,m), (damaged,dict(m,encrypted_sha256=sha(damaged))),
                                  (ciphertext,dict(m,sha256="0"*64)),
                                  (ciphertext,dict(m,name=APK)), (ciphertext,dict(m,source="invalid")),
                                  (ciphertext,dict(m,recipient="0"*64)),
                                  (ciphertext,dict(m,bytes=len(raw)+1))]
        for payload, contract in cases:
            try:
                recover(payload,contract,key,source,**receiver)
            except (ValueError,subprocess.CalledProcessError):
                continue
            raise ValueError("damaged delivery accepted")
        # A different recipient with an internally consistent pin still cannot open it.
        other_key, other_cert = folder/"other.key", folder/"other.crt"
        subprocess.run(["openssl","req","-x509","-newkey","rsa:3072","-nodes","-days","1",
                        "-subj","/CN=Unrelated fixture","-keyout",other_key,"-out",other_cert],
                       stderr=subprocess.DEVNULL,check=True)
        pin = sha(other_cert.read_bytes())
        try:
            recover(ciphertext,dict(m,recipient=pin),other_key,source,
                    certificate=other_cert,cert_pin=pin,fixture=True)
        except subprocess.CalledProcessError:
            pass
        else:
            raise ValueError("wrong recipient accepted")
        return {"scope":"non-installable temporary recipient only", "manifest":m,
                "round_trip":True,"negative_cases":len(cases)+1,"apk_built":False}


if __name__ == "__main__":
    import sys
    print(json.dumps(smoke(sys.argv[1]),indent=2))
