"""Local private handoff. No build, signing, upload, publication or credentials in logs."""
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import json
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


def verify_apk(path, sdk, owner_receipt):
    """Only for the future authorized private workstation after assembly."""
    require(path.name == APK and not path.is_symlink())
    def run(tool, *args):
        return subprocess.check_output([sdk/tool, *args, path], text=True)
    cert = run("apksigner", "verify", "--verbose", "--print-certs",
               "--min-sdk-version", "33", "--max-sdk-version", "33")
    identity(run("aapt", "dump", "badging"), cert)
    run("zipalign", "-c", "-P", "16", "4")
    with ZipFile(path) as z:
        require(len(z.namelist()) == len(set(z.namelist())) and z.testzip() is None)
        expected = owner_receipt["arm64_library_sha256"]
        libs = {n for n in z.namelist() if n.startswith("lib/") and not n.endswith("/")}
        require(libs == {"lib/arm64-v8a/"+n for n in set(expected) | {"libapp.so","libflutter.so"}})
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


def seal(raw, certificate, cert_pin, source, *, fixture=False):
    require(sha(certificate.read_bytes()) == cert_pin and re.fullmatch("[0-9a-f]{40}",source))
    name = STEM + ".fixture" if fixture else APK
    if fixture:
        require(raw.startswith(b"NON-INSTALLABLE\n"))
    encrypted = cms(["-encrypt","-binary","-outform","DER","-aes-256-gcm",
                     "-recip",certificate,"-keyopt","rsa_padding_mode:oaep",
                     "-keyopt","rsa_oaep_md:sha256"],raw)
    return encrypted, dict(name=name, source=source, bytes=len(raw), sha256=sha(raw),
                           encrypted_sha256=sha(encrypted), recipient=cert_pin)


def recover(encrypted, trusted_manifest, key, source, *, fixture=False):
    # Manifest must arrive via an authenticated channel independent of the ciphertext.
    m = trusted_manifest
    require(m["source"] == source and m["name"] == (STEM+".fixture" if fixture else APK)
            and m["encrypted_sha256"] == sha(encrypted))
    data = cms(["-decrypt","-binary","-inform","DER","-inkey",key], encrypted)
    require(len(data) == m["bytes"] and sha(data) == m["sha256"])
    return data


def smoke(source):
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        key, cert = folder/"temporary.key", folder/"fixture.crt"
        subprocess.run(["openssl","req","-x509","-newkey","rsa:3072","-nodes","-days","1",
                        "-subj","/CN=Non-installable fixture","-keyout",key,"-out",cert],
                       stderr=subprocess.DEVNULL,check=True)
        raw = b"NON-INSTALLABLE\nTradeLab private handoff test\n"
        ciphertext, m = seal(raw, cert, sha(cert.read_bytes()), source, fixture=True)
        target = folder/(m["name"]+".cms")
        target.write_bytes(ciphertext)
        require(recover(target.read_bytes(),m,key,source,fixture=True) == raw)
        damaged = ciphertext[:-1]+bytes([ciphertext[-1]^1])
        for payload, contract in [(damaged,m), (damaged,dict(m,encrypted_sha256=sha(damaged))),
                                  (ciphertext,dict(m,sha256="0"*64)),
                                  (ciphertext,dict(m,name=APK)), (ciphertext,dict(m,source="invalid"))]:
            try:
                recover(payload,contract,key,source,fixture=True)
            except (ValueError,subprocess.CalledProcessError):
                continue
            raise ValueError("damaged delivery accepted")
        return {"scope":"non-installable temporary recipient only", "manifest":m,
                "round_trip":True,"negative_cases":5,"apk_built":False}


if __name__ == "__main__":
    import sys
    print(json.dumps(smoke(sys.argv[1]),indent=2))
