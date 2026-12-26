// Synthetic host interop only. No Android keystore, user data or persistent keys.
import java.io.*;
import java.net.*;
import java.security.*;
import java.util.Arrays;
import com.google.crypto.tink.*;
import com.google.crypto.tink.aead.AeadConfig;
import com.google.crypto.tink.daead.DeterministicAeadConfig;
import com.google.crypto.tink.subtle.AesGcmJce;

public final class Ep39Storage {
  public static final class Worker {
    public static byte[][] run(byte[] master, byte[][] previous) throws Exception {
      AeadConfig.register();
      DeterministicAeadConfig.register();
      Aead wrapping = new AesGcmJce(master);
      String[] types = {"AES256_SIV", "AES256_GCM"};
      byte[][] state = new byte[4][];
      KeysetHandle[] keys = new KeysetHandle[2];
      for (int i = 0; i < 2; ++i) {
        keys[i] = previous == null ? KeysetHandle.generateNew(KeyTemplates.get(types[i]))
            : KeysetHandle.read(BinaryKeysetReader.withBytes(previous[i]), wrapping);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        keys[i].write(BinaryKeysetWriter.withOutputStream(out), wrapping);
        state[i] = out.toByteArray();
      }
      DeterministicAead names = keys[0].getPrimitive(DeterministicAead.class);
      Aead values = keys[1].getPrimitive(Aead.class);
      byte[] context = "synthetic-preferences".getBytes("UTF-8");
      byte[] name = "session-placeholder".getBytes("UTF-8");
      byte[] value = "اختبار • settings 39".getBytes("UTF-8");
      state[2] = names.encryptDeterministically(name, context);
      state[3] = values.encrypt(value, state[2]);
      if (previous != null) {
        if (!Arrays.equals(previous[2], state[2]) ||
            !Arrays.equals(name, names.decryptDeterministically(previous[2], context)) ||
            !Arrays.equals(value, values.decrypt(previous[3], previous[2]))) throw new AssertionError();
        byte[] damaged = previous[3].clone();
        damaged[damaged.length-1] ^= 1;
        try { values.decrypt(damaged, previous[2]); throw new AssertionError(); }
        catch (GeneralSecurityException expected) {}
        try { values.decrypt(previous[3], context); throw new AssertionError(); }
        catch (GeneralSecurityException expected) {}
      }
      return state;
    }
  }

  static byte[][] round(String jar, byte[] master, byte[][] state) throws Exception {
    URL[] urls = {Ep39Storage.class.getProtectionDomain().getCodeSource().getLocation(),
                  new File(jar).toURI().toURL()};
    try (URLClassLoader cl = new URLClassLoader(urls, ClassLoader.getPlatformClassLoader())) {
      return (byte[][])cl.loadClass("Ep39Storage$Worker")
          .getMethod("run", byte[].class, byte[][].class).invoke(null, master, state);
    }
  }

  public static void main(String[] args) throws Exception {
    try (URLClassLoader candidate = new URLClassLoader(
        new URL[]{new File(args[1]).toURI().toURL()}, ClassLoader.getPlatformClassLoader())) {
      Class<?> runtime = candidate.loadClass("com.google.crypto.tink.shaded.protobuf.RuntimeVersion");
      for (String prefix : new String[]{"OSS_", ""}) {
        String version = runtime.getField(prefix+"MAJOR").get(null)+"."+
            runtime.getField(prefix+"MINOR").get(null)+"."+
            runtime.getField(prefix+"PATCH").get(null)+runtime.getField(prefix+"SUFFIX").get(null);
        if (!"4.33.6".equals(version)) throw new AssertionError("Unexpected embedded version");
      }
      System.out.println("PASS candidate embedded protobuf RuntimeVersion 4.33.6");
    }
    byte[] master = new byte[32];
    new SecureRandom().nextBytes(master);
    byte[][] original = round(args[0], master, null);
    byte[][] next = round(args[1], master, original);
    round(args[0], master, next);
    round(args[1], master, next);
    System.out.println("PASS synthetic JVM old-new, new-old, new-new and six negative checks");
  }
}
