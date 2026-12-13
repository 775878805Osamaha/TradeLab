"""One-time signing setup, never an APK build or an OAuth enablement."""

import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
from tempfile import TemporaryDirectory

REPOSITORY = "775878805Osamaha/TradeLab"
ENVIRONMENT = "ctrader-signing"
SECRET = "TL_CTRADER_RELEASE_SIGNING_BUNDLE_V1"
PACKAGE = "com.tradelab.integratedpreview.ctrader"
ALIAS = "tradelab-ctrader-preview"


class ProvisioningError(RuntimeError):
    pass


def _run(args, *, payload=None, env=None):
    # Do not log compiler output, authentication failures or a secret payload.
    try:
        result = subprocess.run(args, input=payload, env=env, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, check=False, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise ProvisioningError("A required tool or authenticated service is unavailable.") from error
    if result.returncode != 0:
        raise ProvisioningError("A protected signing operation could not be confirmed.")
    return result.stdout


def _api(path, run):
    try:
        return json.loads(run(["gh", "api", "--hostname", "github.com",
                               f"repos/{REPOSITORY}/environments/{ENVIRONMENT}{path}"]))
    except (ValueError, TypeError) as error:
        raise ProvisioningError("The protected GitHub environment could not be verified.") from error


def _check_store(run):
    config = _api("", run)
    if not isinstance(config, dict) or config.get("name") != ENVIRONMENT:
        raise ProvisioningError("The exact signing environment is unavailable.")
    policy = config.get("deployment_branch_policy")
    rules = config.get("protection_rules")
    if (not isinstance(policy, dict) or policy.get("protected_branches") is not True or
            not isinstance(rules, list) or not any(isinstance(rule, dict) and
                rule.get("type") == "required_reviewers" and rule.get("reviewers")
                for rule in rules)):
        raise ProvisioningError("Require protected branches and reviewers in the signing environment.")
    if _has_bundle(run):
        raise ProvisioningError("The signing secret already exists. Will not replace or rotate it.")


def _has_bundle(run):
    # Query only metadata, never an existing secret payload. Refuse ambiguous
    # pagination rather than overwriting a name that may be on another page.
    record = _api("/secrets?per_page=100", run)
    if (not isinstance(record, dict) or type(record.get("total_count")) is not int or
            not isinstance(record.get("secrets"), list) or
            record["total_count"] != len(record["secrets"])):
        raise ProvisioningError("Signing secret metadata is incomplete.")
    return any(isinstance(item, dict) and item.get("name") == SECRET
               for item in record["secrets"])


def provision(public_certificate, *, run=_run):
    destination = Path(public_certificate)
    if destination.exists() or destination.is_symlink():
        raise ProvisioningError("The destination already exists; use a new public certificate path.")
    if not destination.parent.is_dir():
        raise ProvisioningError("The destination directory must already exist.")
    _check_store(run)  # No signing key is created without verified vault access.
    # Keep the staging keystore only in a chmod-0700 temporary directory.
    # Password via environment, never process arguments or stdout.
    password = secrets.token_urlsafe(48)
    env = dict(os.environ, TL_EPHEMERAL_STORE_PASSWORD=password)
    with TemporaryDirectory(prefix="tl-ctrader-sign-") as scratch:
        keystore = Path(scratch) / "release.p12"
        opts = ["-keystore", str(keystore), "-storetype", "PKCS12",
                "-storepass:env", "TL_EPHEMERAL_STORE_PASSWORD", "-alias", ALIAS]
        run(["keytool", "-genkeypair", *opts, "-keyalg", "RSA", "-keysize", "3072",
             "-sigalg", "SHA256withRSA", "-validity", "9125",
             "-dname", "CN=TradeLab cTrader Preview Release,O=TradeLab", "-noprompt"], env=env)
        certificate = run(["keytool", "-exportcert", *opts], env=env)  # DER, public only
        if not 128 <= len(certificate) <= 4096 or certificate[:1] != b"\x30":
            raise ProvisioningError("The public certificate export is not bounded DER.")
        fingerprint = ":".join(f"{byte:02X}" for byte in hashlib.sha256(certificate).digest())
        bundle = json.dumps({
            "version":1, "package":PACKAGE, "alias":ALIAS, "storeType":"PKCS12",
            "storePassword":password, "keyPassword":password,
            "keystoreBase64":base64.b64encode(keystore.read_bytes()).decode("ascii"),
            "publicSha256":fingerprint,
        }, separators=(",",":")).encode("ascii")
        if len(bundle) > 47 * 1024:
            raise ProvisioningError("The bundle exceeds the protected secret limit.")
        # CI secret updates are upserts. Run this once, as a single operator;
        # never retry an uncertain upload or run two provisioning sessions.
        if _has_bundle(run):
            raise ProvisioningError("The signing secret appeared during provisioning. No overwrite.")
        try:
            run(["gh", "secret", "set", SECRET, "--repo", REPOSITORY, "--env", ENVIRONMENT],
                payload=bundle)
            if not _has_bundle(run):
                raise ProvisioningError("The expected signing secret has not been confirmed.")
        except ProvisioningError as error:
            raise ProvisioningError("Vault write status uncertain; inspect secret metadata before a retry.") from error
        with destination.open("xb") as file:
            file.write(certificate)
        return {"package":PACKAGE, "certificate":str(destination), "sha256":fingerprint}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--public-certificate", required=True, type=Path)
    parser.add_argument("--provision-once", action="store_true",
                        help="Owner-authorized single operator; never rotates an existing secret")
    args = parser.parse_args()
    if not args.provision_once:
        parser.error("explicit --provision-once required")
    try:
        print(json.dumps(provision(args.public_certificate), ensure_ascii=False))
    except (ProvisioningError, OSError) as error:
        message = str(error) if isinstance(error, ProvisioningError) else "The local public export failed."
        parser.exit(1, message+"\n")


if __name__ == "__main__":
    main()
