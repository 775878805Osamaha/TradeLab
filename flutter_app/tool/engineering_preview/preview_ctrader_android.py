"""Prepare, never build, a separately signed read-only Android Preview."""
import argparse
import json
from pathlib import Path
import re
import subprocess
from urllib.parse import urlsplit
from urllib.request import build_opener, HTTPRedirectHandler, Request
from xml.etree import ElementTree as ET

PACKAGE = "com.tradelab.integratedpreview.ctrader"
BASE_PACKAGE = "com.tradelab.engineeringpreview34"
RETURN_PATH = "/tradelab-preview34/ctrader-return"
CALLBACK_PATH = "/auth/ctrader/preview34/callback"
TAG = "{http://schemas.android.com/apk/res/android}"
PRODUCTION_HOST = "tradelab-vercel-gateway.vercel.app"
REGISTERED_VERCEL_HOST = "tradelab-ctrader-preview-ro.vercel.app"
REGISTERED_VERCEL_APPLICATION_ID = "46509"
REGISTERED_VERCEL_SIGNER = (
    "7C:BC:A4:27:E3:0F:20:9D:05:BD:20:D1:B1:FF:A5:AB:"
    "47:5C:2F:CF:68:66:59:6E:B4:40:E2:11:0A:9D:44:68"
)
CERT = re.compile(r"(?:[0-9A-F]{2}:){31}[0-9A-F]{2}")
DOMAIN = re.compile(r"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{1,62}")


def identity(origin, signer):
    url = urlsplit(origin)
    hostname = url.hostname or ""
    if (len(hostname) > 253 or not DOMAIN.fullmatch(hostname) or
            origin != "https://" + hostname or hostname == PRODUCTION_HOST or
            hostname.endswith((".localhost", ".local", ".test", ".invalid"))):
        raise ValueError("requires a dedicated canonical HTTPS origin")
    if not CERT.fullmatch(signer) or len(set(signer.split(":"))) == 1:
        raise ValueError("requires a stable public SHA-256 signer fingerprint")
    return hostname


def one(source, old, new):
    if source.count(old) != 1:
        raise ValueError("unexpected generated Android template")
    return source.replace(old, new, 1)


def prepare(app, origin, signer):
    host = identity(origin, signer)
    android = app / "android/app"
    manifest = android / "src/main/AndroidManifest.xml"
    gradle = android / "build.gradle.kts"
    kotlin = android / "src/main/kotlin/com/example/tradelab_flutter/PreviewFullReplayTransport.kt"
    tree = ET.parse(manifest)
    app_node = tree.getroot().find("application")
    activity = next((node for node in app_node.findall("activity")
                     if node.get(TAG + "name") in (".MainActivity",
                        "com.example.tradelab_flutter.MainActivity")), None)
    services = [node for node in app_node.findall("service")
                if node.get(TAG + "name") ==
                "com.example.tradelab_flutter.PreviewFullReplayService" and
                node.get(TAG + "exported") == "false"]
    if (activity is None or activity.get(TAG + "exported") != "true" or
            len(services) != 1 or app_node.findall(".//intent-filter/data") or
            any(n.get(TAG + "name") == "flutter_deeplinking_enabled"
                for n in activity.findall("meta-data"))):
        raise ValueError("requires an isolated generated Full Replay host")
    gradle_text = one(gradle.read_text(), f'applicationId = "{BASE_PACKAGE}"',
                      f'applicationId = "{PACKAGE}"')
    gradle_text = one(gradle_text, 'signingConfig = signingConfigs.getByName("debug")',
                      'signingConfig = signingConfigs.getByName("brokerPreview")')
    gradle_text = one(gradle_text, "android {", """android {
    signingConfigs {
        create("brokerPreview") {
            storeFile = file(providers.environmentVariable("TL_BROKER_PREVIEW_KEYSTORE").get())
            storePassword = providers.environmentVariable("TL_BROKER_PREVIEW_STORE_PASSWORD").get()
            keyAlias = providers.environmentVariable("TL_BROKER_PREVIEW_KEY_ALIAS").get()
            keyPassword = providers.environmentVariable("TL_BROKER_PREVIEW_KEY_PASSWORD").get()
        }
    }
""")
    transport = one(kotlin.read_text(), f'context.packageName != "{BASE_PACKAGE}"',
                    f'context.packageName != "{PACKAGE}"')
    # Let the existing app_links plugin consume precisely the official return
    # URL instead of treating it as a Flutter navigation route.
    ET.SubElement(activity, "meta-data", {
        TAG + "name": "flutter_deeplinking_enabled", TAG + "value": "false",
    })
    intent = ET.SubElement(activity, "intent-filter", {TAG + "autoVerify": "true"})
    ET.SubElement(intent, "action", {TAG + "name": "android.intent.action.VIEW"})
    for name in ("DEFAULT", "BROWSABLE"):
        ET.SubElement(intent, "category", {TAG + "name": "android.intent.category." + name})
    ET.SubElement(intent, "data", {TAG + "scheme": "https", TAG + "host": host,
                                  TAG + "path": RETURN_PATH})
    public = {
        "package": PACKAGE,
        "origin": origin,
        "scope": "accounts",
        "redirect_uri": origin + CALLBACK_PATH,
        "android_return_uri": origin + RETURN_PATH,
        "dart_define": "TRADELAB_PREVIEW_CTRADER_ORIGIN=" + origin,
        "assetlinks": [{
            "relation": ["delegate_permission/common.handle_all_urls"],
            "target": {"namespace": "android_app", "package_name": PACKAGE,
                       "sha256_cert_fingerprints": [signer]},
        }],
    }
    # Every template gate has been checked before writing generated sources.
    ET.register_namespace("android", TAG[1:-1])
    tree.write(manifest, encoding="utf-8", xml_declaration=True)
    gradle.write_text(gradle_text)
    kotlin.write_text(transport)
    return public


def assert_attestation(badging, certificate_report, signer):
    digests = re.findall(r"^Signer #1 certificate SHA-256 digest: ([a-fA-F0-9]{64})[ \t]*$",
                         certificate_report, re.MULTILINE)
    if (not CERT.fullmatch(signer) or
            len(re.findall(r"^Signer #\d+ certificate SHA-256 digest:", certificate_report, re.M)) != 1 or
            re.search(r"^Signer #\d+ certificate DN: .*\bCN\s*=\s*Android Debug(?:,|$)",
                      certificate_report, re.MULTILINE | re.IGNORECASE) or
            [d.lower() for d in digests] != [signer.replace(":", "").lower()] or
            not re.search(r"^package: name='" + re.escape(PACKAGE) + r"'", badging, re.M) or
            not re.search(r"^native-code: 'arm64-v8a'\s*$", badging, re.M) or
            not re.search(r"^sdkVersion:'(?:2[4-9]|3[0-3])'\s*$", badging, re.M)):
        raise ValueError("generated APK does not match the isolated Android 13 ARM64 signing contract")


# Final EP38 workflow 50635332235 uses Flutter 580001 + 2000 for ARM64.
EP38_ARM64_CODE = 582001


def check_update_reports(installed, installed_cert, candidate, candidate_cert, signer):
    """Compare local aapt/apksigner outputs. Does not attest an installed device."""
    def version(badging, certificate):
        assert_attestation(badging, certificate, signer)
        for prefix in ("package:", "native-code:", "sdkVersion:"):
            if sum(line.startswith(prefix) for line in badging.splitlines()) != 1:
                raise ValueError("ambiguous package metadata")
        package = next(line for line in badging.splitlines() if line.startswith("package:"))
        match = re.search(r" versionCode='([1-9][0-9]{0,9})'(?: |$)", package)
        if (not match or package.count("versionCode=") != 1 or
                int(match[1]) > 2147483647 or
                re.search(r"^application-debuggable", badging, re.M)):
            raise ValueError("invalid release metadata")
        return int(match[1])

    before = version(installed, installed_cert)
    after = version(candidate, candidate_cert)
    if after <= max(before, EP38_ARM64_CODE):
        raise ValueError("candidate must advance both installed and EP38 version codes")
    return {"package": PACKAGE, "installed_code": before, "candidate_code": after,
            "scope": "local_package_metadata_only", "device_verified": False}


class _NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def _public_reader(origin, fetch):
    if fetch is None:
        opener = build_opener(_NoRedirect())
        def fetch(url):
            request = Request(url, headers={"Accept":"application/json",
                                            "Accept-Encoding":"identity"})
            with opener.open(request,timeout=8.0) as response:
                if (response.status != 200 or response.geturl() != url or
                        response.headers.get_content_type() != "application/json" or
                        response.headers.get("Content-Encoding","identity") != "identity"):
                    raise ValueError("public association or readiness was not verified")
                return response.read(8193)

    def payload(path):
        data = fetch(origin + path)
        if type(data) is not bytes or not 1 <= len(data) <= 8192:
            raise ValueError("public broker gate response exceeded limits")
        def unique(items):
            checked = dict(items)
            if len(checked) != len(items):
                raise ValueError("ambiguous public broker metadata")
            return checked
        return json.loads(data,object_pairs_hook=unique)

    return payload


def _verify_association(payload, signer):
    expected = [{"relation":["delegate_permission/common.handle_all_urls"],"target":{
        "namespace":"android_app","package_name":PACKAGE,
        "sha256_cert_fingerprints":[signer]}}]
    if payload("/.well-known/assetlinks.json") != expected:
        raise ValueError("Android domain and signer association is not exact")


def verify_app_links(origin, signer, *, fetch=None):
    """Check the exact public association even on an OAuth-disabled staging origin."""
    identity(origin, signer)
    _verify_association(_public_reader(origin, fetch), signer)
    return {"origin":origin, "package":PACKAGE, "verified_public_association":True,
            "owner_authorization_attempted":False, "provider_readiness_checked":False}


def verify_public_gate(origin, signer, *, fetch=None, registered_application_id=None,
                       registered_callback=None):
    """Verify public evidence only. Never initiate OAuth, login or account use."""
    host = identity(origin, signer)
    registered_vercel = (host == REGISTERED_VERCEL_HOST and
                         registered_application_id == REGISTERED_VERCEL_APPLICATION_ID and
                         registered_callback == "https://" + REGISTERED_VERCEL_HOST + CALLBACK_PATH)
    if host.endswith(".example") or (host.endswith(".vercel.app") and not registered_vercel):
        raise ValueError("the unverified staging origin cannot authorize a broker account")
    payload = _public_reader(origin, fetch)
    _verify_association(payload, signer)
    ready = payload("/auth/ctrader/preview34/readiness")
    if (not isinstance(ready,dict) or
            ready != {"protocol":"tradelab.preview34.ctrader.v1","enabled":True,
                      "scope":"accounts","readOnly":True} or
            ready.get("enabled") is not True or ready.get("readOnly") is not True):
        raise ValueError("read-only provider readiness is not live")
    return {"origin":origin,"package":PACKAGE,"scope":"accounts",
            "verified_public_gate":True,"owner_authorization_attempted":False}


def prepare_registered(app, origin, signer, *, fetch=None):
    """Prepare only a private generated checkout, never authorize or build."""
    if origin != "https://" + REGISTERED_VERCEL_HOST or signer != REGISTERED_VERCEL_SIGNER:
        raise ValueError("registered broker preview requires the approved host and public signer")
    verify_public_gate(origin, signer, fetch=fetch,
                       registered_application_id=REGISTERED_VERCEL_APPLICATION_ID,
                       registered_callback=origin + CALLBACK_PATH)
    result = prepare(app, origin, signer)
    return {**result, "verified_public_gate": True, "owner_authorization_attempted": False,
            "apk_built": False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--origin", required=True)
    parser.add_argument("--signer-sha256", required=True)
    command = parser.add_subparsers(dest="command", required=True)
    prep = command.add_parser("prepare")
    prep.add_argument("--generated-flutter-app", required=True, type=Path)
    qualified = command.add_parser("prepare-registered")
    qualified.add_argument("--generated-flutter-app", required=True, type=Path)
    gate = command.add_parser("public-gate")
    gate.add_argument("--registered-application-id")
    gate.add_argument("--registered-callback")
    command.add_parser("app-links")
    attest = command.add_parser("attest")
    attest.add_argument("--apk", required=True, type=Path)
    attest.add_argument("--android-build-tools", required=True, type=Path)
    attest.add_argument("--installed-apk", type=Path,
                        help="Also compare an existing, owner-supplied installed package copy")
    args = parser.parse_args()
    identity(args.origin, args.signer_sha256)
    if args.command == "prepare":
        print(json.dumps(prepare(args.generated_flutter_app, args.origin, args.signer_sha256), indent=2))
    elif args.command == "prepare-registered":
        print(json.dumps(prepare_registered(args.generated_flutter_app, args.origin, args.signer_sha256)))
    elif args.command == "app-links":
        print(json.dumps(verify_app_links(args.origin,args.signer_sha256)))
    elif args.command == "public-gate":
        print(json.dumps(verify_public_gate(
            args.origin, args.signer_sha256, registered_application_id=args.registered_application_id,
            registered_callback=args.registered_callback)))
    else:
        if (args.origin == "https://" + REGISTERED_VERCEL_HOST and
                args.signer_sha256 != REGISTERED_VERCEL_SIGNER):
            raise ValueError("registered preview requires the approved public signer")
        def inspect(apk, tool, *arguments):
            return subprocess.check_output(
                [args.android_build_tools / tool, *arguments, apk],
                text=True, stderr=subprocess.DEVNULL,
            )
        def reports(apk):
            return (inspect(apk, "aapt", "dump", "badging"),
                    inspect(apk, "apksigner", "verify", "--print-certs"))

        candidate = reports(args.apk)
        if args.installed_apk:
            print(json.dumps(check_update_reports(
                *reports(args.installed_apk), *candidate, args.signer_sha256)))
            return
        assert_attestation(*candidate, args.signer_sha256)
        print("Isolated Android 13 ARM64 signature contract verified")


if __name__ == "__main__":
    main()
