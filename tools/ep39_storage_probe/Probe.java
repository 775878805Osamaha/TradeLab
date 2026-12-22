package com.tradelab.storageprobe.ep39;

import android.os.Build;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import dalvik.system.InMemoryDexClassLoader;
import java.io.*;
import java.lang.reflect.InvocationTargetException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.*;
import java.util.*;
import javax.crypto.*;
import javax.crypto.spec.GCMParameterSpec;

/** Test-only. No credential, path or alias supplied by external callers. */
public final class Probe {
  private static final String PREFIX = "TradeLab.StorageProbe.EP39.";
  private static final byte[] AAD = "com.tradelab.storageprobe.ep39/v1".getBytes(StandardCharsets.UTF_8);
  private final Class<?> old, next;
  private final File root;
  private final Path state, marker;
  private static final String KS = "AndroidKeyStore";

  Probe(File root, byte[] legacy, byte[] candidate) throws Exception {
    this.root = root;
    state = root.toPath().resolve("fixture.bin");
    marker = root.toPath().resolve("identity");
    old = worker(legacy);
    next = worker(candidate);
    check(old.getClassLoader() != next.getClassLoader());
    for (Class<?> w : new Class<?>[]{old, next}) {
      ClassLoader loader = w.getClassLoader();
      check(loader.loadClass("com.google.crypto.tink.KeysetHandle").getClassLoader() == loader);
    }
    Class<?> ver = next.getClassLoader().loadClass("com.google.crypto.tink.shaded.protobuf.RuntimeVersion");
    check(ver.getClassLoader() == next.getClassLoader());
    String version = ver.getField("MAJOR").get(null)+"."+ver.getField("MINOR").get(null)+"."+
        ver.getField("PATCH").get(null)+ver.getField("SUFFIX").get(null);
    check("4.33.6".equals(version));
  }

  static Class<?> worker(byte[] dex) throws Exception {
    return new InMemoryDexClassLoader(ByteBuffer.wrap(dex), Probe.class.getClassLoader())
        .loadClass("Ep39Storage$Worker");
  }
  static void check(boolean condition) {
    if (!condition) throw new IllegalStateException("Probe invariant failed");
  }
  static byte[][] run(Class<?> reader, byte[] master, byte[][] previous) throws Exception {
    try {
      return (byte[][])reader.getMethod("run", byte[].class, byte[][].class).invoke(null, master, previous);
    } catch (InvocationTargetException error) {
      if (error.getCause() instanceof GeneralSecurityException) throw (GeneralSecurityException)error.getCause();
      throw error;
    }
  }
  interface Attempt { void perform() throws Exception; }
  static void reject(Attempt op) throws Exception {
    try { op.perform(); } catch (GeneralSecurityException expected) { return; }
    throw new AssertionError("Expected safe failure");
  }
  static byte[] random() {
    byte[] b = new byte[32];
    new SecureRandom().nextBytes(b);
    return b;
  }
  void checkTink() throws Exception {
    byte[] master = random();
    byte[][] original = run(old, master, null);
    byte[][] changed = run(next, master, original);
    run(old, master, changed);
    run(next, master, changed);
    reject(() -> run(next, random(), original));
    check(!Arrays.equals(original[0], changed[0]));
    run(next, master, original);
  }
  static KeyStore store() throws Exception {
    KeyStore store = KeyStore.getInstance(KS);
    store.load(null);
    return store;
  }
  static SecretKey existing(String alias) throws Exception {
    check(alias.startsWith(PREFIX));
    Key key = store().getKey(alias, null);
    if (!(key instanceof SecretKey)) throw new GeneralSecurityException("Unavailable");
    return (SecretKey)key;
  }
  static byte[] seal(SecretKey key, byte[] value) throws Exception {
    Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
    c.init(Cipher.ENCRYPT_MODE, key);
    c.updateAAD(AAD);
    byte[] data = c.doFinal(value);
    check(c.getIV().length == 12);
    return ByteBuffer.allocate(data.length + 12).put(c.getIV()).put(data).array();
  }
  static byte[] open(SecretKey key, byte[] data, byte[] aad) throws Exception {
    if (data.length < 28) throw new GeneralSecurityException();
    Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
    c.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, data, 0, 12));
    c.updateAAD(aad);
    return c.doFinal(data, 12, data.length-12);
  }
  static byte[] encode(byte[] master, byte[][] fields) throws IOException {
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    try (DataOutputStream out = new DataOutputStream(bytes)) {
      out.write(master);
      for (byte[] b : fields) { out.writeInt(b.length); out.write(b); }
    }
    return bytes.toByteArray();
  }
  static byte[] migrate(byte[] plain, Class<?> reader) throws Exception {
    DataInputStream in = new DataInputStream(new ByteArrayInputStream(plain));
    byte[] master = new byte[32];
    in.readFully(master);
    byte[][] fields = new byte[4][];
    for (int i=0; i<4; i++) {
      int n = in.readInt();
      check(n > 0 && n <= 65536);
      fields[i] = new byte[n];
      in.readFully(fields[i]);
    }
    check(in.read() == -1);
    return encode(master, run(reader, master, fields));
  }
  // This is the only creation path. A partial setup requires review, never a reset.
  synchronized void seed() throws Exception {
    check(!Files.exists(marker) && !Files.exists(state) && Objects.requireNonNull(root.list()).length == 0);
    String alias = PREFIX+UUID.randomUUID();
    Files.write(marker, alias.getBytes(StandardCharsets.UTF_8), StandardOpenOption.CREATE_NEW, StandardOpenOption.SYNC);
    check(!store().containsAlias(alias));
    KeyGenerator gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KS);
    gen.init(new KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
        .setKeySize(256).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
    SecretKey key = gen.generateKey();
    byte[] master = random();
    Files.write(state, seal(key, encode(master, run(old, master, null))),
        StandardOpenOption.CREATE_NEW, StandardOpenOption.SYNC);
  }
  synchronized void reopen(boolean interrupt) throws Exception {
    String alias = new String(Files.readAllBytes(marker), StandardCharsets.UTF_8);
    check(alias.matches("TradeLab\\.StorageProbe\\.EP39\\.[0-9a-f-]{36}"));
    byte[] original = Files.readAllBytes(state);
    Set<String> before = new TreeSet<>(Collections.list(store().aliases()));
    check(before.contains(alias));
    reject(() -> existing(PREFIX+UUID.randomUUID()));
    SecretKey key = existing(alias);
    reject(() -> open(key, original, new byte[0]));
    byte[] bad = original.clone();
    bad[bad.length-1] ^= 1;
    reject(() -> open(key, bad, AAD));
    check(Arrays.equals(original, Files.readAllBytes(state)));
    byte[] clear = open(existing(alias), original, AAD);
    Path pin = root.toPath().resolve("original.sha256");
    byte[] digest = MessageDigest.getInstance("SHA-256").digest(original);
    if (interrupt) Files.write(pin, digest, StandardOpenOption.CREATE_NEW, StandardOpenOption.SYNC);
    check(MessageDigest.isEqual(digest, Files.readAllBytes(pin)));
    Path draft = root.toPath().resolve("pending.bin");
    Path committed = root.toPath().resolve("verified.bin");
    if (!Files.exists(committed)) {
      if (!Files.exists(draft)) {
        byte[] candidate = seal(key, migrate(clear, next));
        Files.write(draft, candidate, StandardOpenOption.CREATE_NEW, StandardOpenOption.SYNC);
      }
      if (interrupt) {
        check(before.equals(new TreeSet<>(Collections.list(store().aliases()))));
        check(Arrays.equals(original, Files.readAllBytes(state)));
        return;
      }
      byte[] recovered = open(existing(alias), Files.readAllBytes(draft), AAD);
      check(recovered.length > 32 && MessageDigest.isEqual(
          Arrays.copyOf(clear,32), Arrays.copyOf(recovered,32)));
      migrate(recovered, old);
      migrate(recovered, next);
      check(Arrays.equals(original, Files.readAllBytes(state)));
      Files.move(draft, committed, StandardCopyOption.ATOMIC_MOVE);
    }
    check(!Files.exists(draft));
    migrate(open(existing(alias), Files.readAllBytes(committed), AAD), next);
    migrate(open(existing(alias), Files.readAllBytes(state), AAD), old);
    check(before.equals(new TreeSet<>(Collections.list(store().aliases()))));
    check(Arrays.equals(original, Files.readAllBytes(state)));
  }

  // Only the ephemeral emulator job invokes this entry. No access to app directories.
  public static void main(String[] args) throws Exception {
    check(Build.VERSION.SDK_INT == 33 && Build.SUPPORTED_ABIS[0].equals("x86_64"));
    File folder = new File("/data/local/tmp/ep39-probe");
    Probe probe = new Probe(new File(folder,"data"),
        Files.readAllBytes(folder.toPath().resolve("old.dex")),
        Files.readAllBytes(folder.toPath().resolve("next.dex")));
    probe.checkTink();
    System.out.println("PASS ART API33 x86_64 Tink 1.9.0 -> 1.24.0 -> 1.9.0, 4.33.6, negative cases");
    if (Security.getProviders("KeyStore.AndroidKeyStore") == null) {
      System.out.println("NOT RUN AndroidKeyStore not registered for shell process");
      return;
    }
    switch (args[0]) {
      case "seed": probe.seed(); break;
      case "interrupt": probe.reopen(true); break;
      case "recover": probe.reopen(false); break;
      default: throw new IllegalArgumentException();
    }
    System.out.println("PASS AndroidKeyStore "+args[0]);
  }
}
