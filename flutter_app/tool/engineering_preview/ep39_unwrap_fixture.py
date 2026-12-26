"""Disposable host regression only, with no platform credentials or app writes."""
from hashlib import sha256
from pathlib import Path
import subprocess
import sys
import tarfile
from tempfile import TemporaryDirectory

ROOT = "android/src/main/java/com/it_nomads/fluttersecurestorage/ciphers/"
ARCHIVE = "9cad52d75ebc511adfae3d447d5d13da15a55a92c9410e50f67335b6d21d16ea"
SOURCE = "027cc72595ba41176e60e7500676f1f2eed67e63955dca6db1853a4e3c324048"
FAILURE = 'Log.e("StorageCipher18Impl", "unwrap key failed", e);'
STOP = 'throw new java.security.GeneralSecurityException("Stored key unavailable", e);'

# This harness models the preference and key handles. It cannot validate Android Keystore.
STUBS = {
    "Context": """package android.content;
public abstract class Context {
  public static final int MODE_PRIVATE = 0;
  public abstract SharedPreferences getSharedPreferences(String name, int mode);
}""",
    "SharedPreferences": """package android.content;
public interface SharedPreferences {
  String getString(String name, String fallback);
  Editor edit();
  interface Editor { Editor putString(String name, String value); void apply(); }
}""",
    "Base64": """package android.util;
public class Base64 {
  public static final int DEFAULT = 0;
  public static byte[] decode(String s, int flags) { return java.util.Base64.getDecoder().decode(s); }
  public static String encodeToString(byte[] b, int flags) { return java.util.Base64.getEncoder().encodeToString(b); }
}""",
    "Log": """package android.util;
public class Log { public static int e(String t, String m, Throwable e) { return 0; } }""",
    "Regression": """import android.content.*;
import java.security.*;
import javax.crypto.Cipher;
import java.util.Arrays;
import com.it_nomads.fluttersecurestorage.ciphers.*;

public class Regression extends Context implements SharedPreferences, SharedPreferences.Editor, KeyCipher {
  String existing;
  int writes, wraps;
  boolean unavailable;
  Key handle;
  public SharedPreferences getSharedPreferences(String name, int mode) { return this; }
  public String getString(String name, String fallback) { return existing; }
  public Editor edit() { return this; }
  public Editor putString(String name, String value) { existing = value; writes++; return this; }
  public void apply() {}
  public byte[] wrap(Key key) {
    handle = key;
    return new byte[]{(byte)++wraps};
  }
  public Key unwrap(byte[] id, String algorithm) throws Exception {
    if (unavailable || id.length != 1 || id[0] != wraps) throw new GeneralSecurityException();
    return handle;
  }
  static class Host extends StorageCipher18Implementation {
    Host(Regression env) throws Exception { super(env, env); }
    // SunJCE names AES block padding PKCS5Padding. This override exists only in the fixture.
    protected Cipher getCipher() throws Exception { return Cipher.getInstance("AES/CBC/PKCS5Padding"); }
  }
  public static void main(String[] args) throws Exception {
    Regression db = new Regression();
    Host first = new Host(db);
    byte[] value = "synthetic-preferences".getBytes("UTF-8");
    byte[] encrypted = first.encrypt(value);
    if (!Arrays.equals(value, new Host(db).decrypt(encrypted))) throw new AssertionError();
    String before = db.existing;
    Key original = db.handle;
    db.unavailable = true;
    boolean rejected = false;
    try { new Host(db); } catch (GeneralSecurityException expected) { rejected = true; }
    if (args[0].equals("control")) {
      if (rejected || db.writes != 2 || db.wraps != 2) throw new AssertionError();
      System.out.println("CONTROL observed second write on simulated unwrap failure");
      return;
    }
    if (!rejected || db.writes != 1 || db.wraps != 1 ||
        original != db.handle || !before.equals(db.existing)) throw new AssertionError();
    db.unavailable = false;
    if (!Arrays.equals(value, new Host(db).decrypt(encrypted))) throw new AssertionError();
    System.out.println("PASS guarded fixture zero replacement writes and recovered original value");
  }
}"""
}


def exercise(archive):
    if sha256(archive.read_bytes()).hexdigest() != ARCHIVE:
        raise ValueError("unexpected plugin")
    with tarfile.open(archive) as src:
        originals = {n: src.extractfile(ROOT+n+".java").read() for n in
                     ("StorageCipher", "StorageCipher18Implementation", "KeyCipher")}
    raw = originals["StorageCipher18Implementation"]
    if sha256(raw).hexdigest() != SOURCE or raw.count(FAILURE.encode()) != 1:
        raise ValueError("unexpected constructor")
    for mode in ("control", "guarded"):
        with TemporaryDirectory() as name:
            root = Path(name)
            for k, v in STUBS.items():
                (root/(k+".java")).write_text(v)
            for k, v in originals.items():
                if mode == "guarded":
                    v = v.replace(FAILURE.encode(), STOP.encode())
                (root/(k+".java")).write_bytes(v)
            subprocess.run(["java", "-m", "jdk.compiler/com.sun.tools.javac.Main", "-proc:none", "-sourcepath", "no-implicit-sources",
                            "-d", ".", *sorted(p.name for p in root.glob("*.java"))], cwd=root, check=True)
            subprocess.run(["java", "-cp", ".", "Regression", mode], cwd=root, check=True)


if __name__ == "__main__":
    exercise(Path(sys.argv[1]))
