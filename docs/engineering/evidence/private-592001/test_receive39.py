"""Disposable CMS tests only. No application assembly, APK output or user data."""
import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zipfile
import receive39 as r


class Receipt(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        cls.key, cls.cert, cls.cms = [cls.folder/n for n in ("key","public","cipher")]
        cls.pw = secrets.token_hex(24).encode()
        subprocess.run(["openssl","req","-newkey","rsa:3072","-x509","-days","1",
                        "-keyout",cls.key,"-out",cls.cert,"-subj","/CN=fixture","-passout","stdin"],
                       input=cls.pw+b"\n",capture_output=True,check=True)
        cls.data = b"NON-INSTALLABLE\n"+secrets.token_bytes(524288)
        subprocess.run(["openssl","cms","-encrypt","-binary","-outform","DER",
                        "-aes-256-gcm","-recip",cls.cert,"-keyopt","rsa_padding_mode:oaep",
                        "-keyopt","rsa_oaep_md:sha256","-out",cls.cms],input=cls.data,check=True)
        cls.sha = hashlib.sha256(cls.data).hexdigest()
        cls.record = dict(bytes=len(cls.data),name=r.APK,source=r.SOURCE,sha256=cls.sha,
                          recipient=r.digest(cls.cert),encrypted_sha256=r.digest(cls.cms))
        cls.receipt = hashlib.sha256((json.dumps(cls.record,sort_keys=True,
                                          separators=(",",":"))+"\n").encode()).hexdigest()
        cls.pin = hashlib.sha256(("EP39/592001/"+r.SOURCE).encode()+b"\0"+cls.cert.read_bytes()).hexdigest()

    def test_round_trip(self):
        archive = self.folder/"bundle"
        with zipfile.ZipFile(archive,"x") as z:
            z.write(self.cms,r.APK+".cms")
        c=self.folder/"extracted"
        r.extract(archive,c)
        with patch.object(r,"BINDING",self.pin):
            r.authenticate(c,self.cert,len(self.data),self.sha,self.receipt)
        dest=self.folder/"plain"
        r.recover(c,self.cert,self.key,dest,self.pw,len(self.data),self.sha)
        self.assertTrue(dest.read_bytes()==self.data)
        with self.assertRaises(zipfile.BadZipFile):
            r.publish(dest,self.folder/"rejected")

    def test_unbound_identity(self):
        with self.assertRaises(ValueError):
            r.authenticate(self.cms,self.cert,len(self.data),self.sha,self.receipt)

    def test_mismatches(self):
        modified=self.folder/"changed"
        modified.write_bytes(self.cms.read_bytes()[:-1]+bytes([self.cms.read_bytes()[-1]^1]))
        with patch.object(r,"BINDING",self.pin):
            for c,h in [(modified,self.receipt),(self.cms,"0"*64)]:
                with self.assertRaises(ValueError):
                    r.authenticate(c,self.cert,len(self.data),self.sha,h)
        with self.assertRaises(subprocess.CalledProcessError):
            r.recover(modified,self.cert,self.key,self.folder/"bad",self.pw,len(self.data),self.sha)

    def test_wrong_password(self):
        with self.assertRaises(subprocess.CalledProcessError):
            r.recover(self.cms,self.cert,self.key,self.folder/"wrong",b"x"*32,len(self.data),self.sha)

    def test_no_overwrite(self):
        old=r.digest(self.cms)
        with self.assertRaises(FileExistsError):
            r.recover(self.cms,self.cert,self.key,self.cms,self.pw,len(self.data),self.sha)
        self.assertEqual(r.digest(self.cms),old)

    def test_publish_without_link(self):
        archive = self.folder/"synthetic"
        target = self.folder/"saved"
        with zipfile.ZipFile(archive,"x") as z:
            for name in ("AndroidManifest.xml","classes.dex","assets/tl_runtime.zip",
                         "assets/THIRD-PARTY-NOTICES.zip","lib/arm64-v8a/libtradelab_pine.so",
                         "lib/arm64-v8a/libpython3.14.so","lib/arm64-v8a/libsqlite3_python.so",
                         "lib/arm64-v8a/libtl_full_replay_jni.so"):
                z.writestr(name, b"fixture")
        with patch.object(r.os,"link",create=True) as link:
            r.publish(archive,target)
            link.assert_not_called()
        self.assertEqual(r.digest(target),r.digest(archive))
        with self.assertRaises(FileExistsError):
            r.publish(archive,target)
        self.assertEqual(r.digest(target),r.digest(archive))

    def test_extra_members(self):
        archive=self.folder/"extra"
        with zipfile.ZipFile(archive,"x") as z:
            z.write(self.cms,r.APK+".cms")
            z.writestr("../oops",b"x")
        with self.assertRaises(ValueError):
            r.extract(archive,self.folder/"never")


if __name__=="__main__":
    os.umask(0o077)
    unittest.main()
