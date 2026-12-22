package com.it_nomads.fluttersecurestorage.ciphers;

import android.content.Context;
import android.content.SharedPreferences;
import java.io.*;
import java.nio.file.*;
import java.security.*;
import java.util.Arrays;
import java.util.Map;

public final class DefaultStore {
  static void check(boolean ok) { if (!ok) throw new IllegalStateException(); }
  static final String ID = "com.tradelab.storageprobe.ep39";
  static final String ALIAS = ID+".FlutterSecureStoragePluginKey";
  static byte[] fingerprint() throws Exception {
    KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
    ks.load(null);
    return MessageDigest.getInstance("SHA-256").digest(ks.getCertificate(ALIAS).getEncoded());
  }
  public static StorageCipher reopen(Context context) throws Exception {
    check(context.getPackageName().equals(ID));
    return new StorageCipher18Implementation(context, new RSACipher18Implementation(context, false), false);
  }
  public static synchronized void exercise(Context context, boolean fresh) throws Exception {
    check(context.getPackageName().equals(ID));
    SharedPreferences prefs = context.getSharedPreferences("FlutterSecureKeyStorage", Context.MODE_PRIVATE);
    Path folder = context.getNoBackupFilesDir().toPath();
    Path started = folder.resolve("default-started");
    Path payload = folder.resolve("default-sealed");
    Path pin = folder.resolve("default-cert");
    byte[] value = "حالة جلسة اختبارية 38".getBytes("UTF-8");
    if (fresh) {
      check(!Files.exists(payload) && !Files.exists(pin) && prefs.getAll().isEmpty());
      Files.write(started, new byte[]{1}, StandardOpenOption.CREATE_NEW, StandardOpenOption.SYNC);
      KeyCipher rsa = new RSACipher18Implementation(context, true);
      StorageCipher cipher = new StorageCipher18Implementation(context, rsa, true);
      check(prefs.edit().commit());
      Files.write(pin, fingerprint(), StandardOpenOption.CREATE_NEW, StandardOpenOption.SYNC);
      Files.write(payload, cipher.encrypt(value), StandardOpenOption.CREATE_NEW, StandardOpenOption.SYNC);
    }
    check(Files.exists(started) && Files.exists(payload) && Files.exists(pin));
    check(Arrays.equals(fingerprint(), Files.readAllBytes(pin)));
    Map<String, ?> before = prefs.getAll();
    check(!before.isEmpty());
    KeyCipher unavailable = new KeyCipher() {
      public byte[] wrap(Key key) { throw new AssertionError("Unexpected wrap"); }
      public Key unwrap(byte[] wrapped, String algorithm) throws Exception { throw new GeneralSecurityException(); }
    };
    try {
      new StorageCipher18Implementation(context, unavailable, false);
      throw new AssertionError("Expected read failure");
    } catch (GeneralSecurityException expected) {}
    check(before.equals(prefs.getAll()));
    StorageCipher restored = new StorageCipher18Implementation(context,
        new RSACipher18Implementation(context, false), false);
    check(Arrays.equals(value, restored.decrypt(Files.readAllBytes(payload))));
    check(before.equals(prefs.getAll()) && Arrays.equals(fingerprint(), Files.readAllBytes(pin)));
  }
}
