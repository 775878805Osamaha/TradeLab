from hashlib import sha256
import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

_SOURCE = (Path(__file__).resolve().parents[2] /
           "flutter_app/tool/engineering_preview/provision_ctrader_signing.py")
_spec = importlib.util.spec_from_file_location("provision_ctrader_signing", _SOURCE)
signing = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(signing)
PUBLIC_DER = bytes([0x30]) + b"x" * 180


class Harness:
    def __init__(self, *, protected=True, exists=False, uncertain=False):
        self.calls, self.bundle = [], None
        self.protected, self.exists, self.uncertain = protected, exists, uncertain
        self.key = None

    def run(self, args, *, payload=None, env=None):
        self.calls.append(tuple(args))
        if args[:2] == ["gh", "api"]:
            if "/secrets?" in args[-1]:
                return json.dumps({"total_count":int(self.exists),
                                   "secrets":[{"name":signing.SECRET}] if self.exists else []}).encode()
            return json.dumps({"name":signing.ENVIRONMENT,
                               "deployment_branch_policy":{"protected_branches":self.protected},
                               "protection_rules":[{"type":"required_reviewers","reviewers":[{"id":42}]}]}).encode()
        if args[:2] == ["keytool", "-genkeypair"]:
            self.key = Path(args[args.index("-keystore")+1])
            self.key.write_bytes(b"fake test keystore only")
            return b""
        if args[:2] == ["keytool", "-exportcert"]:
            return PUBLIC_DER
        if args[:3] == ["gh", "secret", "set"]:
            self.bundle = json.loads(payload)
            if self.uncertain:
                raise signing.ProvisioningError("test transport timed out")
            self.exists = True
            return b""
        raise AssertionError("unexpected tool invocation")


class SigningProvisionTests(TestCase):
    def test_vault_must_be_protected_before_generating(self):
        for h in (Harness(protected=False), Harness(exists=True)):
            with TemporaryDirectory() as scratch:
                dest = Path(scratch) / "public.der"
                with self.assertRaises(signing.ProvisioningError):
                    signing.provision(dest,run=h.run)
                self.assertFalse(dest.exists())
                self.assertIsNone(h.key)

    def test_one_scoped_bundle_then_only_public_outputs(self):
        h = Harness()
        with TemporaryDirectory() as scratch:
            dest = Path(scratch) / "public.der"
            result = signing.provision(dest,run=h.run)
            self.assertEqual(dest.read_bytes(),PUBLIC_DER)
            self.assertEqual(result["package"],signing.PACKAGE)
            self.assertEqual(result["sha256"].replace(":",""),sha256(PUBLIC_DER).hexdigest().upper())
            self.assertEqual(set(result),{"package","certificate","sha256"})
            self.assertEqual(h.bundle["publicSha256"],result["sha256"])
            put = [call for call in h.calls if call[:3] == ("gh","secret","set")]
            self.assertEqual(put, [("gh","secret","set",signing.SECRET,"--repo",signing.REPOSITORY,
                                    "--env",signing.ENVIRONMENT)])
            self.assertFalse(h.key.exists())
            self.assertFalse(any(h.bundle["storePassword"] in arg for call in h.calls for arg in call))

    def test_uncertain_write_does_not_retry_or_export_certificate(self):
        h = Harness(uncertain=True)
        with TemporaryDirectory() as scratch:
            dest = Path(scratch) / "public.der"
            with self.assertRaisesRegex(signing.ProvisioningError,"uncertain"):
                signing.provision(dest,run=h.run)
            self.assertFalse(dest.exists())
            self.assertFalse(h.key.exists())
            self.assertEqual(sum(call[:3] == ("gh","secret","set") for call in h.calls),1)
