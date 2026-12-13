"""Prepare, never build, a separately signed read-only Android Preview."""
import argparse
import json
from pathlib import Path
import re
import subprocess
from urllib.parse import urlsplit
from xml.etree import ElementTree as ET

PACKAGE = "com.tradelab.integratedpreview.ctrader"
BASE_PACKAGE = "com.tradelab.engineeringpreview34"
RETURN_PATH = "/tradelab-preview34/ctrader-return"
CALLBACK_PATH = "/auth/ctrader/preview34/callback"
TAG = "{http://schemas.android.com/apk/res/android}"
PRODUCTION_HOST = "tradelab-vercel-gateway.vercel.app"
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
    digests = re.findall(r"^Signer #\d+ certificate SHA-256 digest: ([a-fA-F0-9]{64})\s*$",
                         certificate_report, re.MULTILINE)
    if (not CERT.fullmatch(signer) or
            re.search(r"^Signer #\d+ certificate DN: .*CN\s*=\s*Android Debug(?:,|$)",
                      certificate_report, re.MULTILINE | re.IGNORECASE) or
            [d.lower() for d in digests] != [signer.replace(":", "").lower()] or
            not re.search(r"^package: name='" + re.escape(PACKAGE) + r"'", badging, re.M) or
            not re.search(r"^native-code: 'arm64-v8a'\s*$", badging, re.M) or
            not re.search(r"^sdkVersion:'(?:2[4-9]|3[0-3])'\s*$", badging, re.M)):
        raise ValueError("generated APK does not match the isolated Android 13 ARM64 signing contract")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--origin", required=True)
    parser.add_argument("--signer-sha256", required=True)
    command = parser.add_subparsers(dest="command", required=True)
    prep = command.add_parser("prepare")
    prep.add_argument("--generated-flutter-app", required=True, type=Path)
    attest = command.add_parser("attest")
    attest.add_argument("--apk", required=True, type=Path)
    attest.add_argument("--android-build-tools", required=True, type=Path)
    args = parser.parse_args()
    identity(args.origin, args.signer_sha256)
    if args.command == "prepare":
        print(json.dumps(prepare(args.generated_flutter_app, args.origin, args.signer_sha256), indent=2))
    else:
        def inspect(tool, *arguments):
            return subprocess.check_output(
                [args.android_build_tools / tool, *arguments, args.apk],
                text=True, stderr=subprocess.DEVNULL,
            )
        assert_attestation(inspect("aapt", "dump", "badging"),
                           inspect("apksigner", "verify", "--print-certs"),
                           args.signer_sha256)
        print("Isolated Android 13 ARM64 signature contract verified")


if __name__ == "__main__":
    main()
