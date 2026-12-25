package com.example.tradelab_flutter;

import static com.example.tradelab_flutter.Ep40Protocol.require;

import android.app.Application;
import android.app.KeyguardManager;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.os.Build;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyInfo;
import android.security.keystore.KeyProperties;
import android.util.AtomicFile;

import java.io.DataInputStream;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.nio.file.Files;
import java.security.KeyFactory;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.PrivateKey;
import java.security.cert.Certificate;
import java.security.cert.X509Certificate;
import java.security.spec.ECGenParameterSpec;
import java.util.Locale;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.SecretKeyFactory;

/** EP40 only. Must be called on the serial device worker, never on the UI thread. */
public final class Ep40Device implements Ep40Protocol.Backend {
    private static final String PROVIDER = "AndroidKeyStore";
    private static final String SIGN = "tradelab.ep40.installation.v1";
    private static final String WRAP = "tradelab.ep40.resume.v1";
    private static final String SIGNER =
            "7cbca427e30f209d05bd20d1b1ffa5ab475c2fcf6866596eb440e2110a9d4468";
    private static final long RELEASE = 592002L;

    private final KeyStore store;
    private final File record;
    private final AtomicFile atomic;

    private Ep40Device(Context app) throws Exception {
        require(Build.VERSION.SDK_INT >= 31 && Ep40Protocol.APP.equals(app.getPackageName())
                && Ep40Protocol.APP.equals(Application.getProcessName()));
        checkRelease(app);
        KeyguardManager lock = app.getSystemService(KeyguardManager.class);
        require(lock != null && lock.isDeviceSecure() && !lock.isDeviceLocked());
        store = KeyStore.getInstance(PROVIDER);
        store.load(null);
        record = new File(app.getNoBackupFilesDir(), "tl_ep40_resume_v1");
        for (String suffix : new String[]{"", ".bak", ".new"}) {
            File candidate = new File(record.getPath() + suffix);
            require(candidate.equals(candidate.getCanonicalFile())
                    && !Files.isSymbolicLink(candidate.toPath()));
        }
        atomic = new AtomicFile(record);
    }

    // Public release metadata is only a local guard, not remote evidence.
    @SuppressWarnings("deprecation")
    private static void checkRelease(Context app) throws Exception {
        PackageInfo info = app.getPackageManager().getPackageInfo(Ep40Protocol.APP,
                PackageManager.GET_SIGNING_CERTIFICATES);
        require(info.getLongVersionCode() == RELEASE && info.signingInfo != null
                && (app.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) == 0);
        Signature[] signers = info.signingInfo.getApkContentsSigners();
        require(signers != null && signers.length == 1);
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(signers[0].toByteArray());
        StringBuilder hex = new StringBuilder();
        for (byte b : digest) hex.append(String.format(Locale.ROOT, "%02x", b & 255));
        require(SIGNER.contentEquals(hex));
    }

    private static void hardware(KeyInfo info, int purposes) {
        int level = info.getSecurityLevel();
        require((level == KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT ||
                 level == KeyProperties.SECURITY_LEVEL_STRONGBOX)
                && info.getOrigin() == KeyProperties.ORIGIN_GENERATED
                && info.getKeySize() == 256 && info.getPurposes() == purposes);
    }

    @Override
    public boolean hasSigningKey() throws Exception {
        return store.containsAlias(SIGN);
    }

    @Override
    public Ep40Protocol.Identity identity(byte[] initialChallenge) throws Exception {
        if (!store.containsAlias(SIGN)) {
            // A missing signing alias with any former session evidence is
            // an explicit recovery event. Never overwrite an installation.
            require(initialChallenge != null && initialChallenge.length == 32
                    && !store.containsAlias(WRAP) && read() == null);
            KeyPairGenerator generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, PROVIDER);
            generator.initialize(new KeyGenParameterSpec.Builder(SIGN, KeyProperties.PURPOSE_SIGN)
                    .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
                    .setDigests(KeyProperties.DIGEST_SHA256)
                    .setAttestationChallenge(initialChallenge)
                    .build());
            generator.generateKeyPair();
        }
        PrivateKey signing = (PrivateKey) store.getKey(SIGN, null);
        require(signing != null);
        hardware(KeyFactory.getInstance(KeyProperties.KEY_ALGORITHM_EC, PROVIDER)
                .getKeySpec(signing, KeyInfo.class), KeyProperties.PURPOSE_SIGN);
        Certificate[] chain = store.getCertificateChain(SIGN);
        require(chain != null && chain.length >= 2 && chain.length <= 8);
        byte[][] certificates = new byte[chain.length][];
        for (int i = 0; i < chain.length; i++) {
            require(chain[i] instanceof X509Certificate);
            certificates[i] = chain[i].getEncoded();
        }
        return new Ep40Protocol.Identity(signing, chain[0].getPublicKey(), certificates);
    }

    @Override
    public SecretKey wrappingKey(boolean allowCreate) throws Exception {
        int purposes = KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT;
        if (!store.containsAlias(WRAP)) {
            require(allowCreate && store.containsAlias(SIGN) && read() == null);
            KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER);
            generator.init(new KeyGenParameterSpec.Builder(WRAP, purposes)
                    .setKeySize(256).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setRandomizedEncryptionRequired(true).build());
            generator.generateKey();
        }
        SecretKey key = (SecretKey) store.getKey(WRAP, null);
        require(key != null);
        hardware((KeyInfo) SecretKeyFactory.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER)
                .getKeySpec(key, KeyInfo.class), purposes);
        return key;
    }

    @Override
    public byte[] read() throws Exception {
        try (DataInputStream input = new DataInputStream(atomic.openRead())) {
            long size = record.length();
            require(size > 0 && size <= Ep40Protocol.MAX_BLOB);
            byte[] raw = new byte[(int) size];
            input.readFully(raw);
            require(input.read() == -1);
            return raw;
        } catch (FileNotFoundException e) {
            require(!record.exists() && !new File(record.getPath() + ".bak").exists()
                    && !new File(record.getPath() + ".new").exists() && !store.containsAlias(WRAP));
            return null;
        }
    }

    @Override
    public void write(byte[] sealed) throws Exception {
        FileOutputStream output = atomic.startWrite();
        try {
            output.write(sealed);
            output.getFD().sync();
        } catch (Exception e) {
            atomic.failWrite(output);
            throw e;
        }
        atomic.finishWrite(output);
        // Ep40Protocol authenticates the result from a fresh read.
    }

    public static Object invoke(Context context, String method, Object args) throws Exception {
        return Ep40Protocol.invoke(new Ep40Device(context.getApplicationContext()), method, args);
    }
}
