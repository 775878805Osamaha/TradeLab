"""EP40 overlay contract and real JVM crypto. No Android build or phone attestation."""
import importlib.util
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from xml.etree import ElementTree as ET

TOOLS = Path(__file__).resolve().parents[2] / "flutter_app/tool/engineering_preview"


def module(name):
    spec = importlib.util.spec_from_file_location(name, TOOLS / (name + ".py"))
    obj = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(obj)
    return obj


source = module("ep40_source")
broker = module("preview_ctrader_android")


class Ep40AndroidOverlayTests(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.main = self.root / "android/app/src/main"
        self.activity = self.main / "kotlin" / source.NS / "MainActivity.kt"
        self.activity.parent.mkdir(parents=True)
        self.activity.touch()
        self.manifest = self.main / "AndroidManifest.xml"
        self.manifest.write_text(
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
            '<application><activity android:name=".MainActivity" android:exported="true"/>'
            '</application></manifest>')
        self.gradle = self.root / "android/app/build.gradle.kts"
        self.gradle.write_text("""android {
    defaultConfig {
        applicationId = "com.example.tradelab_flutter"
        minSdk = flutter.minSdkVersion
    }
    buildTypes {
        release { signingConfig = signingConfigs.getByName("debug") }
    }
}""")
        # Exercise the real host generator and App Link setup against a minimal
        # disposable Flutter template. No dependency lock or APK qualification.
        prepare = module("prepare")
        prepare.FULL_REPLAY_LABEL = "TradeLab Engineering Preview 39"
        prepare.host(self.root, full_replay=True, research=True)
        info = broker.prepare(self.root, "https://" + broker.REGISTERED_VERCEL_HOST,
                              broker.REGISTERED_VERCEL_SIGNER)
        self.gradle.write_text(self.gradle.read_text().replace('    buildTypes {', '''    buildTypes {
        getByName("profile").apply {
            signingConfig = signingConfigs.getByName("brokerPreview")
            isDebuggable = false
        }'''))
        self.host = dict(label=prepare.FULL_REPLAY_LABEL, package=info['package'],
                         ep38_signer_sha256=broker.REGISTERED_VERCEL_SIGNER.replace(':', '').lower(),
                         scope_requested=info["scope"], app_link=info["android_return_uri"],
                         expected_arm64_version_code=592001, flutter_build=590001,
                         signed=False, device_tested=False)
        self.receipt = self.root / "host.json"
        self.receipt.write_text(json.dumps(self.host))

    def test_opt_in_preserves_signing_dependencies_services_and_app_links(self):
        before = self.gradle.read_bytes()
        manifest = ET.parse(self.manifest).getroot()
        app = manifest.find('application')
        app.set(source.TAG + "label", "TradeLab Engineering Preview 40")
        self.assertNotIn("tradelab.ep40.device", self.activity.read_text())
        source._overlay(self.root, self.root)
        self.assertEqual(self.gradle.read_bytes(), before)
        self.assertEqual(ET.tostring(ET.parse(self.manifest).getroot()), ET.tostring(manifest))
        self.assertEqual(len(app.findall("service")), 2)
        self.assertEqual(json.loads(self.receipt.read_text()), self.host)
        record = json.loads((self.root / "ep40-host.json").read_text())
        self.assertEqual(record['expected_arm64_version_code'], 592002)
        self.assertEqual(record['target'], 'lib/engineering_preview/main_preview40.dart')
        for key in ('signed', 'device_tested', 'attestation_verified', 'installation_verified'):
            self.assertIs(record[key], False)
        channel = self.activity.read_text()
        self.assertEqual(channel.count('"tradelab.ep40.device"'), 1)
        self.assertIn('Ep40Device.invoke(app, call.method, call.arguments)', channel)
        self.assertIn('ep40Worker.shutdownNow()', channel)
        for name in source.JAVA_FILES:
            self.assertEqual((self.main / "java" / source.NS / name).read_bytes(),
                             (TOOLS / "ep40" / name).read_bytes())
        with self.assertRaises(ValueError):
            source._overlay(self.root, self.root)

    def test_rejects_receipt_drift_and_redirection_before_source_changes(self):
        before = self.activity.read_bytes()
        for key, val in (("signed", True), ("ep38_signer_sha256", "0" * 64),
                         ("scope_requested", "trading"), ("package", "unqualified"),
                         ("expected_arm64_version_code", 592002)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.receipt.write_text(json.dumps(dict(self.host, **{key: val})))
                source._overlay(self.root, self.root)
        self.receipt.write_text(json.dumps(self.host))
        target = self.main / "java" / source.NS / "Ep40Device.java"
        target.symlink_to(self.root / "outside")
        with self.assertRaises(ValueError):
            source._overlay(self.root, self.root)
        self.assertEqual(self.activity.read_bytes(), before)
        self.assertFalse((self.root / "outside").exists())
        self.assertFalse(target.with_name("Ep40Protocol.java").exists())

    def test_fails_closed_on_unverified_native_template(self):
        for file, old, new in ((self.manifest, 'allowBackup="false"', 'allowBackup="true"'),
                               (self.manifest, 'autoVerify="true"', 'autoVerify="false"'),
                               (self.gradle, 'brokerPreview', 'debug'),
                               (self.activity, 'configureFlutterEngine', 'different')):
            original = file.read_text()
            file.write_text(original.replace(old, new))
            with self.subTest(old=old), self.assertRaises(ValueError):
                source._overlay(self.root, self.root)
            file.write_text(original)
            self.assertFalse((self.root / "ep40-host.json").exists())

    def test_device_adapter_requires_attested_hardware_and_separate_private_storage(self):
        adapter = (TOOLS / "ep40/Ep40Device.java").read_text()
        for required in (source.SIGNER, str(source.ARM64_CODE) + "L", "AndroidKeyStore",
                         "getNoBackupFilesDir()", "getSecurityLevel()", "getCertificateChain(SIGN)",
                         "SECURITY_LEVEL_TRUSTED_ENVIRONMENT", "SECURITY_LEVEL_STRONGBOX",
                         "Application.getProcessName()", "setAttestationChallenge(initialChallenge)",
                         "setRandomizedEncryptionRequired(true)", "AtomicFile(record)",
                         "!store.containsAlias(WRAP)", "lock.isDeviceSecure()", "!lock.isDeviceLocked()"):
            self.assertIn(required, adapter)
        for forbidden in ("deleteEntry", ".delete(", "Log.", "printStackTrace", "signing.getEncoded"):
            self.assertNotIn(forbidden, adapter)


# The in-memory fixture has synthetic certificate bytes, no Android trust assertions.
PROBE = r"""
package com.example.tradelab_flutter;

import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.spec.ECGenParameterSpec;
import java.util.*;
import java.util.concurrent.*;
import javax.crypto.*;

public final class Probe implements Ep40Protocol.Backend {
    byte[] blob, firstNonce;
    Ep40Protocol.Identity id;
    SecretKey aes;
    boolean abandon;

    public boolean hasSigningKey() { return id != null; }
    public byte[] read() { return blob; }
    public void write(byte[] value) { if (!abandon) blob = value; }
    public Ep40Protocol.Identity identity(byte[] nonce) throws Exception {
        if (id == null) {
            if (nonce == null) throw new IllegalStateException();
            firstNonce = nonce;
            KeyPairGenerator gen = KeyPairGenerator.getInstance("EC");
            gen.initialize(new ECGenParameterSpec("secp256r1"));
            KeyPair keys = gen.generateKeyPair();
            id = new Ep40Protocol.Identity(keys.getPrivate(), keys.getPublic(),
                                           new byte[][]{{1}, {2}});
        }
        return id;
    }
    public SecretKey wrappingKey(boolean create) throws Exception {
        if (aes == null) {
            if (!create) throw new IllegalStateException();
            KeyGenerator gen = KeyGenerator.getInstance("AES");
            gen.init(256);
            aes = gen.generateKey();
        }
        return aes;
    }

    static String enc(byte[] data) { return Base64.getUrlEncoder().withoutPadding().encodeToString(data); }
    static byte[] dec(String data) { return Base64.getUrlDecoder().decode(data); }
    static String sample(int n) { byte[] bytes = new byte[32]; Arrays.fill(bytes, (byte)n); return enc(bytes); }
    static void check(boolean ok) { if (!ok) throw new AssertionError(); }
    interface Attempt { void run() throws Exception; }
    static void rejected(Attempt operation) {
        try { operation.run(); } catch (Exception expected) { return; }
        throw new AssertionError("accepted invalid operation");
    }
    Object call(String name, Object payload) throws Exception { return Ep40Protocol.invoke(this, name, payload); }
    Object readHandle() throws Exception { return call("load", null); }
    boolean save(String from, String to) throws Exception {
        Map<String,Object> input = new HashMap<>();
        input.put("expected", from);
        input.put("reference", to);
        return (boolean)call("store", input);
    }
    Map<?,?> proof(String operation, String nonce, String app) throws Exception {
        return (Map<?,?>)call("proof", Map.of("operation",operation,"challenge",nonce,"appChallenge",app));
    }
    boolean valid(String op, String nonce, String digest, byte[] signature) throws Exception {
        Signature verifier = Signature.getInstance("SHA256withECDSA");
        verifier.initVerify(id.verify);
        String message = String.join("\n","tradelab.ep40.device.v1",
            "https://tradelab-ctrader-preview-ro.vercel.app",op,nonce,digest);
        verifier.update(message.getBytes(StandardCharsets.UTF_8));
        return verifier.verify(signature);
    }
    void binding() throws Exception {
        String n = sample(1), app = sample(2);
        rejected(() -> proof("sign", n, app));
        rejected(() -> proof("pair", n, n));
        rejected(() -> proof("pair", n + "=", app));
        rejected(() -> proof("pair", n.substring(0,42) + "R", app));
        rejected(() -> proof("resume", n, app));
        rejected(() -> call("proof", Map.of("operation","pair","challenge",n,"appChallenge",app,"data",n)));
        check(id == null);
        check("fresh".equals(call("installation", null)));
        rejected(() -> call("installation", "extra"));
        for (String op : List.of("pair","resume","disconnect")) {
            Map<?,?> result = proof(op, n, app);
            check(Arrays.equals(dec(n),firstNonce));
            check(result.keySet().equals(Set.of("signature","chain","keyId")));
            check(result.get("chain").equals(List.of("AQ", "Ag")));
            check(enc(MessageDigest.getInstance("SHA-256").digest(id.verify.getEncoded()))
                .equals(result.get("keyId")));
            byte[] sig = dec((String)result.get("signature"));
            check(valid(op,n,app,sig));
            check(!valid(op + "x",n,app,sig) && !valid(op,app,n,sig));
            if (op.equals("pair")) {
                check("incomplete".equals(call("installation", null)));
                rejected(() -> proof("pair", sample(4), sample(5)));
                rejected(() -> proof("resume", sample(4), sample(5)));
                check(save(null, sample(3)));
            }
        }
        id.chain[0] = new byte[8193];
        rejected(() -> proof("resume", n, app));
    }
    void persistence() throws Exception {
        String a = sample(3), b = sample(4);
        check(readHandle() == null);
        rejected(() -> save(null, a));
        proof("pair",sample(1),sample(2));
        rejected(() -> save(null, "invalid"));
        check(save(null, a));
        rejected(() -> proof("pair",sample(5),sample(6)));
        check(blob.length == 61 && !enc(blob).contains(a) && a.equals(readHandle()));
        Probe cold = new Probe();
        cold.blob = blob.clone();
        rejected(cold::readHandle);
        cold.wrappingKey(true);
        cold.id = id;
        rejected(cold::readHandle);
        cold.id = null;
        cold.identity(new byte[32]);
        cold.aes = aes;
        rejected(cold::readHandle);
        cold.id = id;
        check(a.equals(cold.readHandle()));
        for (int i : new int[]{0, 12, blob.length - 1}) {
            cold.blob[i] ^= 1;
            byte[] damaged = cold.blob.clone();
            rejected(cold::readHandle);
            rejected(() -> cold.save(a,b));
            check(Arrays.equals(damaged, cold.blob));
            cold.blob = blob.clone();
        }
        cold.blob = Arrays.copyOf(blob, 17);
        rejected(cold::readHandle);
        abandon = true;
        rejected(() -> save(a,b));
        check(a.equals(readHandle()));
        abandon = false;
        byte[] original = blob;
        rejected(() -> save(a, a));
        check(save(a,b));
        check(!Arrays.equals(Arrays.copyOf(blob,12), Arrays.copyOf(original,12)));
        check(!(boolean)call("clear",Map.of("expected",a)));
        check(b.equals(readHandle()));
        check(!(boolean)call("clear",Map.of("expected",b)));
        check((boolean)call("retire",Map.of("expected",b)));
        check((boolean)call("retiring",null));
        check("bound".equals(call("installation", null)));
        check((boolean)call("retire",Map.of("expected",b)));
        rejected(() -> proof("resume", sample(4),sample(5)));
        check(!save(b, sample(8)));
        check((boolean)call("clear",Map.of("expected",b)));
        check(!(boolean)call("retiring",null));
        check(blob.length == 29 && readHandle() == null && aes == cold.aes && id == cold.id);
        check(!(boolean)call("clear",Map.of("expected",b)));
        rejected(() -> proof("disconnect", sample(4), sample(5)));
        check("disconnected".equals(call("installation", null)));
        rejected(() -> proof("pair", sample(7), sample(8)));
        check(!save(null,sample(7)));
        check(readHandle() == null);
        blob[blob.length-1] ^= 1;
        rejected(() -> call("installation", null));
    }
    void race() throws Exception {
        proof("pair",sample(1),sample(2));
        String a = sample(3);
        check(save(null,a));
        ExecutorService workers = Executors.newFixedThreadPool(6);
        try {
            CountDownLatch gate = new CountDownLatch(1);
            List<Future<Boolean>> tasks = new ArrayList<>();
            for (int i = 0; i < 24; i++) {
                String to = sample(4+i);
                tasks.add(workers.submit(() -> { gate.await(); return save(a,to); }));
            }
            gate.countDown();
            int wins = 0;
            for (int i=0; i<tasks.size(); i++) {
                if (tasks.get(i).get()) { wins++; check(sample(4+i).equals(readHandle())); }
            }
            check(wins == 1);
            check(!(boolean)call("clear",Map.of("expected",a)));
        } finally { workers.shutdownNow(); }
    }
    public static void main(String[] args) throws Exception {
        Probe p = new Probe();
        switch (args[0]) {
            case "binding": p.binding(); break;
            case "persistence": p.persistence(); break;
            case "race": p.race(); break;
            default: throw new AssertionError();
        }
    }
}
"""


class Ep40JvmProtocolTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.out = tmp.name
        fixture = Path(tmp.name) / "Probe.java"
        fixture.write_text(PROBE)
        subprocess.run(["java", "-m", "jdk.compiler/com.sun.tools.javac.Main", "-source", "17", "-target", "17", "-Xlint:-options",
                        "-d", cls.out, str(TOOLS / "ep40/Ep40Protocol.java"), str(fixture)],
                       check=True, timeout=30)

    def probe(self, case):
        subprocess.run(["java", "-cp", self.out, "com.example.tradelab_flutter.Probe", case],
                       check=True, timeout=20)

    def test_jvm_challenge_and_operation_bound_proofs(self):
        self.probe("binding")

    def test_jvm_aead_cold_read_tamper_wrong_identity_and_disconnect(self):
        self.probe("persistence")

    def test_jvm_concurrent_rotations_and_stale_disconnect(self):
        self.probe("race")
