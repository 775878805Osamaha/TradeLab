"""Run with the pinned ep39_delivery module on PYTHONPATH. Synthetic Linux only."""
import hashlib
import os
from pathlib import Path
import secrets
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import issue

import ep39_delivery as sender
import phone_receiver as phone


class RoundTrip(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.root = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.root.cleanup)
        root = Path(cls.root.name).resolve()
        cls.a, cls.b = root / "a", root / "b"
        cls.password = secrets.token_hex(24).encode()
        cls.pin = phone.enroll(cls.a, cls.password)
        cls.other = phone.enroll(cls.b, cls.password)
        cls.plain = b"NON-INSTALLABLE\n"+secrets.token_bytes(32)
        cls.cipher, cls.record = sender.seal(cls.plain, cls.a/"recipient-public.pem",
            cls.pin, phone.SOURCE, fixture=True)
        cls.manifest = sender.manifest_bytes(cls.record)
        cls.out = root/"transport"
        cls.out.mkdir(mode=0o700)
        cls.trusted = sender.write_transport(cls.out, cls.cipher, cls.record, fixture=True)

    def proof(self, **kw):
        args = dict(folder=self.a,password=self.password,manifest=self.manifest,
                    ciphertext=self.cipher,trusted_hash=self.trusted,pin=self.pin)
        args.update(kw)
        return phone.prove(**args)

    def test_bound_transport(self):
        import bound_transport as route
        cert = self.a/"recipient-public.pem"
        with tempfile.TemporaryDirectory() as tmp, patch.object(
                route, "BINDING", route.commitment(cert.read_bytes())):
            out = Path(tmp).resolve()
            receipt = route.handoff(cert, phone.SOURCE, out, sample=self.plain)
            proof = phone.prove(self.a, self.password, (out/"manifest.json").read_bytes(),
                               (out/(phone.NAME+".cms")).read_bytes(), receipt, self.pin)
            self.assertEqual(proof, phone.digest(phone.DOMAIN + bytes.fromhex(self.pin)
                             + bytes.fromhex(receipt) + self.plain))

    def test_binding_no_override(self):
        import bound_transport as route
        cert = self.a/"recipient-public.pem"
        with self.assertRaises(ValueError):
            route.recipient(cert, phone.SOURCE)
        with patch.object(route, "BINDING", route.commitment(cert.read_bytes())):
            for wrong, source in [(self.b/"recipient-public.pem", phone.SOURCE), (cert, "a"*40)]:
                with self.assertRaises(ValueError):
                    route.recipient(wrong, source)
            with patch.object(phone, "RETIRED_SPKI", phone.digest(phone.openssl(
                    "pkey", "-pubin", "-outform", "DER", data=phone.openssl(
                    "x509","-noout","-pubkey",data=cert.read_bytes())))):
                with self.assertRaises(ValueError):
                    route.recipient(cert, phone.SOURCE)

    def test_binding_no_mixed_mode(self):
        import bound_transport as route
        cert = self.a/"recipient-public.pem"
        with patch.object(route, "BINDING", route.commitment(cert.read_bytes())):
            for args in [{}, dict(sample=self.plain, signed=cert), dict(sample=b"PK")]:
                with self.assertRaises(ValueError):
                    route.handoff(cert, phone.SOURCE, self.out, **args)

    def test_sender_compatible(self):
        expected = hashlib.sha256(b"TradeLab EP39 recipient proof v1\0" +
            bytes.fromhex(self.pin)+bytes.fromhex(self.trusted)+self.plain).hexdigest()
        self.assertEqual(self.proof(),expected)
        self.assertEqual(sorted(p.name for p in self.out.iterdir()),
                         [phone.NAME+".cms","manifest.json"])
        self.assertEqual((self.out/"manifest.json").read_bytes(), self.manifest)
        self.assertEqual((self.out/(phone.NAME+".cms")).read_bytes(), self.cipher)

    def test_fresh_challenge(self):
        commitments = set()
        for label in ("first","second"):
            folder = self.out.parent/label
            folder.mkdir(mode=0o700)
            manifest_pin, commitment = issue.issue(self.a/"recipient-public.pem",self.pin,folder)
            answer = self.proof(manifest=(folder/"manifest.json").read_bytes(),
                                ciphertext=(folder/(phone.NAME+".cms")).read_bytes(),
                                trusted_hash=manifest_pin)
            self.assertEqual(sender.sha(answer.encode("ascii")),commitment)
            commitments.add(commitment)
        self.assertEqual(len(commitments),2)

    def test_reject_retired_public_key_even_with_new_certificate_pin(self):
        cert = self.a/"recipient-public.pem"
        key = phone.openssl("x509","-in",cert,"-pubkey","-noout")
        der = phone.openssl("pkey","-pubin","-outform","DER",data=key)
        with patch.object(phone,"RETIRED_SPKI",phone.digest(der)):
            with self.assertRaises(ValueError):
                issue.issue(cert,self.pin,self.out.parent/"unused")

    def test_local_phone_round_trip_without_replacement(self):
        from enroll_check import round_trip
        key = self.a / "delivery-key.pem"
        original = key.read_bytes()
        self.assertEqual(round_trip(self.a, self.password), self.pin)
        with self.assertRaises(subprocess.CalledProcessError):
            round_trip(self.a, secrets.token_hex(24).encode())
        self.assertEqual(round_trip(self.a, self.password), self.pin)
        self.assertEqual(original, key.read_bytes())
        self.assertEqual(len(list(self.a.iterdir())), 2)

    def test_no_overwrite(self):
        with self.assertRaises(FileExistsError):
            phone.enroll(self.a,self.password)

    def test_wrong_key(self):
        m = sender.manifest_bytes(dict(self.record,recipient=self.other))
        with self.assertRaises(subprocess.CalledProcessError):
            self.proof(folder=self.b,pin=self.other,manifest=m,trusted_hash=sender.sha(m))

    def test_wrong_password(self):
        with self.assertRaises(subprocess.CalledProcessError):
            self.proof(password=b"incorrect local test passphrase")

    def test_corrupt_cipher(self):
        damaged = self.cipher[:-1]+bytes([self.cipher[-1]^1])
        with self.assertRaises(ValueError):
            self.proof(ciphertext=damaged)
        m = sender.manifest_bytes(dict(self.record, encrypted_sha256=sender.sha(damaged)))
        with self.assertRaises(subprocess.CalledProcessError):
            self.proof(ciphertext=damaged, manifest=m,trusted_hash=sender.sha(m))

    def test_reject_unauthenticated_manifest(self):
        with self.assertRaises(ValueError):
            self.proof(trusted_hash="0"*64)

    def test_reject_swapped_recipient(self):
        with self.assertRaises(ValueError):
            self.proof(pin=self.other)

    def test_no_installable_name(self):
        m = sender.manifest_bytes(dict(self.record,name=sender.APK))
        with self.assertRaises(ValueError):
            self.proof(manifest=m,trusted_hash=sender.sha(m))

    def test_other_source(self):
        m = sender.manifest_bytes(dict(self.record,source="a"*40))
        with self.assertRaises(ValueError):
            self.proof(manifest=m,trusted_hash=sender.sha(m))

    def test_reject_retired_recipient(self):
        with patch.object(phone,"RETIRED",self.pin):
            with self.assertRaises(ValueError):
                phone.check_cert(self.a/"recipient-public.pem", self.pin)


if __name__ == "__main__":
    os.umask(0o077)
    from test_offline import Offline  # Include isolated Linux terminal coverage in CI.
    unittest.main()
